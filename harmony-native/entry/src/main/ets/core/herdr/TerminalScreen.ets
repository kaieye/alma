import { TerminalScheme } from '../../design/TerminalScheme';
import { Wire } from './HerdrModels';
import { TerminalAnsi, TerminalStyle } from './TerminalAnsi';

const ESC = '\u001b';
const PLAIN = new TerminalStyle();
const EXTENDS_GRAPHEME = /[\p{Grapheme_Extend}\p{Mc}\p{Emoji_Modifier}]/u;
const EMOJI_PRESENTATION = /\p{Emoji_Presentation}/u;
const PICTOGRAPH = /\p{Extended_Pictographic}/u;

/** TerminalCells from both AgentScreen ports: CJK/emoji occupy two cells. */
class TerminalCells {
  static width(grapheme: string): number {
    const cp = grapheme.codePointAt(0) ?? 0;
    if (cp < 0x80 && grapheme.length === 1) {
      return 1;
    }
    if (grapheme.indexOf('\ufe0f') >= 0 || EMOJI_PRESENTATION.test(grapheme.charAt(0) + grapheme.substring(1, cp > 0xffff ? 2 : 1))) {
      return 2;
    }
    const wide = (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0x303e)
      || (cp >= 0x3041 && cp <= 0x4dbf) || (cp >= 0x4e00 && cp <= 0x9fff)
      || (cp >= 0xa000 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7a3)
      || (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe30 && cp <= 0xfe4f)
      || (cp >= 0xff00 && cp <= 0xff60) || (cp >= 0xffe0 && cp <= 0xffe6)
      || (cp >= 0x20000 && cp <= 0x3fffd);
    return wide ? 2 : 1;
  }

  /** Includes the marks and joined emoji that belong in the same grid cell. */
  static pastGrapheme(text: string, start: number): number {
    const cp = text.codePointAt(start) ?? 0;
    let end = start + (cp > 0xffff ? 2 : 1);
    let previous = cp;
    const next = text.codePointAt(end) ?? 0;
    if (next < 0x300) {
      return end;
    }
    if (TerminalCells.regional(cp) && TerminalCells.regional(next)) {
      end += 2;
      previous = next;
    }
    const pictographic = PICTOGRAPH.test(text.substring(start, end));
    while (end < text.length) {
      const code = text.codePointAt(end) ?? 0;
      const past = end + (code > 0xffff ? 2 : 1);
      if (TerminalCells.joinsHangul(previous, code)) {
        end = past;
        previous = code;
      } else if (code >= 0x300 && EXTENDS_GRAPHEME.test(text.substring(end, past))) {
        end = past;
        previous = code;
      } else if (code === 0x200d && pictographic && past < text.length) {
        const joined = text.codePointAt(past) ?? 0;
        const after = past + (joined > 0xffff ? 2 : 1);
        if (!PICTOGRAPH.test(text.substring(past, after))) {
          break;
        }
        end = after;
        previous = joined;
      } else {
        break;
      }
    }
    return end;
  }

  private static regional(cp: number): boolean {
    return cp >= 0x1f1e6 && cp <= 0x1f1ff;
  }

  /** Unicode grapheme rules GB6-GB8 for Hangul L, V, T, LV and LVT. */
  private static joinsHangul(left: number, right: number): boolean {
    const leftClass = TerminalCells.hangulClass(left);
    const rightClass = TerminalCells.hangulClass(right);
    return (leftClass === 1 && (rightClass === 1 || rightClass === 2 || rightClass === 4 || rightClass === 5))
      || ((leftClass === 2 || leftClass === 4) && (rightClass === 2 || rightClass === 3))
      || ((leftClass === 3 || leftClass === 5) && rightClass === 3);
  }

  private static hangulClass(cp: number): number {
    if ((cp >= 0x1100 && cp <= 0x115f) || (cp >= 0xa960 && cp <= 0xa97c)) {
      return 1; // L
    }
    if ((cp >= 0x1160 && cp <= 0x11a7) || (cp >= 0xd7b0 && cp <= 0xd7c6)) {
      return 2; // V
    }
    if ((cp >= 0x11a8 && cp <= 0x11ff) || (cp >= 0xd7cb && cp <= 0xd7fb)) {
      return 3; // T
    }
    if (cp >= 0xac00 && cp <= 0xd7a3) {
      return (cp - 0xac00) % 28 === 0 ? 4 : 5; // LV / LVT
    }
    return 0;
  }
}

export class TerminalCursor {
  static readonly MARK_BODY: string = 'alma-cursor';
  static readonly MARK: string = `${ESC}]${TerminalCursor.MARK_BODY}\u0007`;
  static readonly BLANK: string = '\u2007';

  readonly row: number;
  readonly col: number;

  constructor(row: number, col: number) {
    this.row = row;
    this.col = col;
  }

  static from(raw: Record<string, Object> | undefined): TerminalCursor | undefined {
    if (raw === undefined || Wire.bool(raw, 'visible') === false) {
      return undefined;
    }
    const row = Wire.num(raw, 'row');
    const col = Wire.num(raw, 'col');
    return row !== undefined && col !== undefined && row >= 0 && col >= 0
      ? new TerminalCursor(Math.floor(row), Math.floor(col)) : undefined;
  }

  static same(left: TerminalCursor | undefined, right: TerminalCursor | undefined): boolean {
    return left?.row === right?.row && left?.col === right?.col;
  }

  /** Mark the original terminal cell before any phone-width reflow. The OSC
   *  marker travels with its glyph through TerminalReflow, including for a
   *  plain-text pane read. */
  marking(raw: string): string {
    const lines = raw.split('\n');
    while (lines.length <= this.row) lines.push('');
    const line = lines[this.row];
    let used = 0;
    for (let at = 0; at < line.length;) {
      if (line.charAt(at) === ESC) {
        at = TerminalAnsi.pastEscape(line, at);
        continue;
      }
      if (line.charAt(at) === '\r') {
        at += 1;
        continue;
      }
      const end = TerminalCells.pastGrapheme(line, at);
      const glyph = line.substring(at, end);
      const width = TerminalCells.width(glyph);
      if (used + width > this.col) {
        const cell = glyph === ' ' ? TerminalCursor.BLANK : glyph;
        lines[this.row] = line.substring(0, at) + TerminalCursor.MARK + cell + line.substring(end);
        return lines.join('\n');
      }
      used += width;
      at = end;
    }
    const reset = line.indexOf(`${ESC}[`) >= 0 ? `${ESC}[0m` : '';
    lines[this.row] = line + reset + ' '.repeat(Math.max(0, this.col - used)) + TerminalCursor.MARK + TerminalCursor.BLANK;
    return lines.join('\n');
  }
}

export class TerminalRun {
  text: string;
  cells: number;
  readonly style: TerminalStyle;
  readonly cursor: boolean;
  /** Draw a fallback glyph in its own fixed-width box. */
  readonly mono: boolean;

  constructor(text: string, cells: number, style: TerminalStyle, cursor: boolean, mono: boolean) {
    this.text = text;
    this.cells = cells;
    this.style = style;
    this.cursor = cursor;
    this.mono = mono;
  }
}

export class TerminalRow {
  readonly runs: TerminalRun[];
  readonly columns: number;
  readonly text: string;
  readonly key: string;
  readonly blank: boolean;

  constructor(runs: TerminalRun[], columns: number) {
    this.runs = runs;
    this.columns = columns;
    this.text = runs.map((run: TerminalRun): string => run.text).join('');
    this.key = JSON.stringify(runs.map((run: TerminalRun): string => `${run.style.key()}:${run.cursor}:${run.text}`));
    this.blank = runs.every((run: TerminalRun): boolean =>
      !run.cursor && !run.style.inverse && run.style.bg === TerminalStyle.DEFAULT_INK && /^ *$/.test(run.text));
  }
}

/**
 * A run of cells painted through a TerminalScheme: the same shape the Terminal
 * tab's emulator renders, so the herdr pane screen paints its colours the same
 * way. Port of Android `ANSIText.parse` flush (`AgentScreen.kt`) and iOS
 * `ANSIText.parse(_:scheme:)` (`AgentScreen.swift`).
 */
export class TerminalPaintRun {
  text: string;
  readonly fg: string;
  readonly bg: string;
  readonly bold: boolean;
  readonly italic: boolean;
  readonly underline: boolean;
  readonly cursor: boolean;

  constructor(text: string, fg: string, bg: string, bold: boolean, italic: boolean, underline: boolean, cursor: boolean) {
    this.text = text;
    this.fg = fg;
    this.bg = bg;
    this.bold = bold;
    this.italic = italic;
    this.underline = underline;
    this.cursor = cursor;
  }

  key(): string {
    return `${this.cursor ? '1' : '0'}${this.bold ? 'b' : ''}${this.italic ? 'i' : ''}${this.underline ? 'u' : ''}${this.fg}|${this.bg}|${this.text}`;
  }
}

/** One screen row as painted runs, the unit TerminalPaneView draws. */
export class TerminalPaintRow {
  readonly runs: TerminalPaintRun[];
  readonly text: string;
  readonly key: string;

  constructor(runs: TerminalPaintRun[]) {
    this.runs = runs;
    this.text = runs.map((run: TerminalPaintRun): string => run.text).join('');
    this.key = runs.map((run: TerminalPaintRun): string => run.key()).join('\n');
  }
}

/** A whole screen painted for one scheme: what TerminalPaneView renders. */
export class TerminalPaintedScreen {
  readonly rows: TerminalPaintRow[];

  constructor(rows: TerminalPaintRow[]) {
    this.rows = rows;
  }

  /**
   * Resolves every run's SGR style through `scheme` and merges adjacent runs
   * whose paint agrees, exactly as the Terminal tab's emulator does
   * (`TerminalEmulator.runsOf`). Default ink and paper follow the scheme; an
   * explicit background is opaque, an unset one is left transparent so the
   * view's own scheme background shows through.
   */
  static from(screen: TerminalScreen, scheme: TerminalScheme): TerminalPaintedScreen {
    const out: TerminalPaintRow[] = [];
    for (const row of screen.styledRows) {
      const runs: TerminalPaintRun[] = [];
      let current: TerminalPaintRun | undefined = undefined;
      for (const run of row.runs) {
        const paint = run.style.paint(scheme, run.cursor);
        if (current !== undefined && current.fg === paint.foreground && current.bg === paint.background
          && current.bold === run.style.bold && current.italic === run.style.italic
          && current.underline === run.style.underline && current.cursor === run.cursor) {
          current.text += run.text;
          continue;
        }
        current = new TerminalPaintRun(run.text, paint.foreground, paint.background,
          run.style.bold, run.style.italic, run.style.underline, run.cursor);
        runs.push(current);
      }
      if (runs.length === 0) {
        // A blank row still needs one cell to keep its line height.
        runs.push(new TerminalPaintRun(' ', scheme.foregroundHex(), '#00000000', false, false, false, false));
      }
      out.push(new TerminalPaintRow(runs));
    }
    return new TerminalPaintedScreen(out);
  }
}

class ScreenGlyph {
  readonly text: string;
  readonly columns: number;
  readonly style: TerminalStyle;
  readonly cursor: boolean;

  constructor(text: string, style: TerminalStyle, cursor: boolean = false) {
    this.text = text;
    this.columns = TerminalCells.width(text);
    this.style = style;
    this.cursor = cursor;
  }
}

const SPACE = new ScreenGlyph(' ', PLAIN);

/** A logical row before wrapping. The two halves of a wide glyph refer to
 * the same object so overwriting either half clears the old glyph. */
class TerminalLine {
  private cells: Array<ScreenGlyph | undefined> = [];
  private position: number = 0;

  carriageReturn(): void {
    this.position = 0;
  }

  backspace(): void {
    if (this.position === 0) {
      return;
    }
    const atEnd = this.position === this.cells.length;
    this.position -= 1;
    const glyph = this.cells[this.position];
    if (glyph?.columns === 2 && this.cells[this.position - 1] === glyph) {
      this.position -= 1;
    }
    if (atEnd) {
      this.cells.length = this.position;
    }
  }

  tab(style: TerminalStyle, cursor: boolean = false): void {
    const stop = this.position + (8 - this.position % 8);
    if (cursor) {
      this.put(new ScreenGlyph(' ', style, true));
    }
    const blank = new ScreenGlyph(' ', style);
    while (this.position < stop) {
      this.put(blank);
    }
  }

  write(text: string, style: TerminalStyle, cursor: boolean = false): void {
    this.put(new ScreenGlyph(text, style, cursor));
  }

  private put(glyph: ScreenGlyph): void {
    for (let cell = this.position; cell < this.position + glyph.columns; cell++) {
      const old = this.cells[cell];
      if (old?.columns === 2) {
        const other = this.cells[cell - 1] === old ? cell - 1 : cell + 1;
        this.cells[other] = undefined;
      }
      this.cells[cell] = undefined;
    }
    for (let cell = this.position; cell < this.position + glyph.columns; cell++) {
      this.cells[cell] = glyph;
    }
    this.position += glyph.columns;
  }

  wrap(cols: number, cursorCol: number | undefined, out: TerminalRow[]): void {
    let runs: TerminalRun[] = [];
    let width = 0;
    const end = Math.max(this.cells.length, (cursorCol ?? -1) + 1);
    for (let cell = 0; cell < end;) {
      const glyph = this.cells[cell] ?? SPACE;
      const cursor = glyph.cursor || (cursorCol !== undefined && cursorCol >= cell && cursorCol < cell + glyph.columns);
      if (width > 0 && cols > 0 && width + glyph.columns > cols) {
        out.push(new TerminalRow(runs, width));
        runs = [];
        width = 0;
      }
      const mono = glyph.text.length === 1 && glyph.text.charCodeAt(0) < 0x80;
      const last = runs[runs.length - 1];
      if (mono && !cursor && last?.mono && !last.cursor && last.style === glyph.style) {
        last.text += glyph.text;
        last.cells += glyph.columns;
      } else {
        runs.push(new TerminalRun(glyph.text, glyph.columns, glyph.style, cursor, mono));
      }
      width += glyph.columns;
      cell += glyph.columns;
    }
    out.push(new TerminalRow(runs, width));
  }
}

/** One complete screen, laid out as independently paintable fixed-height rows. */
export class TerminalScreen {
  readonly styledRows: TerminalRow[];
  readonly columns: number;

  constructor(rows: TerminalRow[], columns: number = 0) {
    this.styledRows = rows;
    this.columns = columns;
  }

  get rows(): string[] {
    return this.styledRows.map((row: TerminalRow): string => row.text);
  }

  text(): string {
    return this.rows.join('\n');
  }

  /**
   * The screen's rows with each run's SGR style resolved through `scheme`,
   * the way Android's `screenColors()` + `ANSIText.parse` and iOS's
   * `ANSIText.parse(_:scheme:)` paint an agent's screen.
   */
  paint(scheme: TerminalScheme): TerminalPaintRow[] {
    return TerminalPaintedScreen.from(this, scheme).rows;
  }

  static from(raw: string, cols: number = 80, maxRows: number = 400, cursor?: TerminalCursor): TerminalScreen {
    const rows = TerminalScreen.layout(raw, cols, cursor, maxRows);
    while (rows.length > 0 && rows[rows.length - 1].blank) {
      rows.pop();
    }
    const visible = rows.slice(Math.max(0, rows.length - maxRows));
    let width = cols;
    for (const row of visible) {
      width = Math.max(width, row.columns);
    }
    return new TerminalScreen(visible, width);
  }

  private static layout(raw: string, cols: number, cursor?: TerminalCursor, maxRows: number = 400): TerminalRow[] {
    const out: TerminalRow[] = [];
    let style = PLAIN;
    let line = new TerminalLine();
    let row = 0;
    let cursorNext = false;
    const cursorCol = cursor !== undefined && cursor.row < maxRows && cursor.col < 4096 ? cursor.col : undefined;
    for (let i = 0; i < raw.length;) {
      const ch = raw.charAt(i);
      if (ch === ESC) {
        const end = TerminalAnsi.pastEscape(raw, i);
        if (raw.charAt(i + 1) === '[' && raw.charAt(end - 1) === 'm') {
          style = style.withSGR(raw.substring(i + 2, end - 1));
        } else if (raw.substring(i, end) === TerminalCursor.MARK) {
          cursorNext = true;
        }
        i = end;
      } else if (ch === '\n') {
        cursorNext = false;
        line.wrap(cols, cursor?.row === row ? cursorCol : undefined, out);
        line = new TerminalLine();
        row += 1;
        i += 1;
      } else if (ch < ' ' || ch === '\u007f') {
        if (ch === '\r') {
          line.carriageReturn();
        } else if (ch === '\t') {
          line.tab(style, cursorNext);
          cursorNext = false;
        } else if (ch === '\b') {
          line.backspace();
        }
        i += 1;
      } else {
        const end = TerminalCells.pastGrapheme(raw, i);
        line.write(raw.substring(i, end), style, cursorNext);
        cursorNext = false;
        i = end;
      }
    }
    while (cursorCol !== undefined && cursor !== undefined && row < cursor.row) {
      line.wrap(cols, undefined, out);
      line = new TerminalLine();
      row += 1;
    }
    line.wrap(cols, cursor?.row === row ? cursorCol : undefined, out);
    return out;
  }

  /** Drops ANSI escape sequences without applying cursor controls. */
  static stripAnsi(text: string): string {
    let clean = '';
    let start = 0;
    let escape = text.indexOf(ESC);
    while (escape >= 0) {
      clean += text.substring(start, escape);
      start = TerminalAnsi.pastEscape(text, escape);
      escape = text.indexOf(ESC, start);
    }
    return clean + text.substring(start);
  }

  static applyControls(line: string): string {
    return TerminalScreen.reflow(line, 0).join('\n');
  }

  static applyCarriageReturns(line: string): string {
    return TerminalScreen.reflow(line, 0).join('\n');
  }

  static reflow(line: string, cols: number): string[] {
    return TerminalScreen.layout(line, cols).map((row: TerminalRow): string => row.text);
  }

  static width(text: string): number {
    let width = 0;
    for (const row of TerminalScreen.layout(text, 0)) {
      width = Math.max(width, row.columns);
    }
    return width;
  }

  /** Grapheme clusters used when rewriting terminal input. */
  static graphemes(text: string): string[] {
    const out: string[] = [];
    for (let at = 0; at < text.length;) {
      const end = TerminalCells.pastGrapheme(text, at);
      out.push(text.substring(at, end));
      at = end;
    }
    return out;
  }
}
