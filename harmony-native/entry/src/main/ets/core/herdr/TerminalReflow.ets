// A pane's screen laid out again at the phone's width. Lines the Mac's pane
// wrapped (the terminal's own soft wrap, or a TUI wrapping its paragraphs)
// are joined back into paragraphs, then wrapped at the phone's columns,
// keeping each paragraph's hanging indent, colors and styles.
// Port of ios-native/Alma/Agents/TerminalReflow.swift and
// android-native/.../agents/TerminalReflow.kt.

const ESC = '\u001b';
const PAINTED = '\u00a0';
const EXTENDS_GRAPHEME = /[\p{Grapheme_Extend}\p{Mc}\p{Emoji_Modifier}]/u;
const EMOJI_PRESENTATION = /\p{Emoji_Presentation}/u;
const PICTOGRAPH = /\p{Extended_Pictographic}/u;
const MARKER = /^(\d{1,3}[.)]|[^\p{L}\p{N}]{1,2})$/u;

const BAR_CELLS: Set<string> = new Set<string>(['█', '▉', '▊', '▋', '▌', '▍', '▎', '▏', '░', '▒', '▓', PAINTED]);
const BOX_LEADING: Set<string> = new Set<string>(['│', '┃', '║', '╭', '╮', '╰', '╯', '├', '┤', '┌', '┐', '└', '┘', '─', '━', '═', '▐', '▌', '█', PAINTED]);
const BOX_TRAILING: Set<string> = new Set<string>(['│', '┃', '║', '╮', '╯', '┐', '┘', '┤', '─', '━', '═']);

class TerminalToken {
  readonly kind: string;
  readonly value: string;
  readonly width: number;

  constructor(kind: string, value: string, width: number = 0) {
    this.kind = kind;
    this.value = value;
    this.width = width;
  }
}

class ReflowTextMatch {
  readonly start: number;
  readonly end: number;
  readonly value: string;

  constructor(start: number, end: number, value: string) {
    this.start = start;
    this.end = end;
    this.value = value;
  }
}

class ReflowBreakPoint {
  readonly index: number;
  readonly space: boolean;

  constructor(index: number, space: boolean) {
    this.index = index;
    this.space = space;
  }
}

/** The same grapheme and terminal-cell rules used by TerminalScreen. */
class ReflowCells {
  static width(grapheme: string): number {
    const cp = grapheme.codePointAt(0) ?? 0;
    if (cp < 0x80 && grapheme.length === 1) return 1;
    const first = grapheme.substring(0, cp > 0xffff ? 2 : 1);
    if (grapheme.indexOf('\ufe0f') >= 0 || EMOJI_PRESENTATION.test(first)) return 2;
    const wide = (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0x303e)
      || (cp >= 0x3041 && cp <= 0x4dbf) || (cp >= 0x4e00 && cp <= 0x9fff)
      || (cp >= 0xa000 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7a3)
      || (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe30 && cp <= 0xfe4f)
      || (cp >= 0xff00 && cp <= 0xff60) || (cp >= 0xffe0 && cp <= 0xffe6)
      || (cp >= 0x20000 && cp <= 0x3fffd);
    return wide ? 2 : 1;
  }

  static pastGrapheme(text: string, start: number): number {
    const cp = text.codePointAt(start) ?? 0;
    let end = start + (cp > 0xffff ? 2 : 1);
    let previous = cp;
    const next = text.codePointAt(end) ?? 0;
    if (next < 0x300) return end;
    if (ReflowCells.regional(cp) && ReflowCells.regional(next)) {
      end += 2;
      previous = next;
    }
    const pictographic = PICTOGRAPH.test(text.substring(start, end));
    while (end < text.length) {
      const code = text.codePointAt(end) ?? 0;
      const past = end + (code > 0xffff ? 2 : 1);
      if (ReflowCells.joinsHangul(previous, code)) {
        end = past;
        previous = code;
      } else if (code >= 0x300 && EXTENDS_GRAPHEME.test(text.substring(end, past))) {
        end = past;
        previous = code;
      } else if (code === 0x200d && pictographic && past < text.length) {
        const joined = text.codePointAt(past) ?? 0;
        const after = past + (joined > 0xffff ? 2 : 1);
        if (!PICTOGRAPH.test(text.substring(past, after))) break;
        end = after;
        previous = joined;
      } else {
        break;
      }
    }
    return end;
  }

  static graphemes(text: string): string[] {
    const out: string[] = [];
    for (let at = 0; at < text.length;) {
      const past = ReflowCells.pastGrapheme(text, at);
      out.push(text.substring(at, past));
      at = past;
    }
    return out;
  }

  private static regional(cp: number): boolean {
    return cp >= 0x1f1e6 && cp <= 0x1f1ff;
  }

  /** Unicode grapheme rules GB6-GB8 for Hangul L, V, T, LV and LVT. */
  private static joinsHangul(left: number, right: number): boolean {
    const leftClass = ReflowCells.hangulClass(left);
    const rightClass = ReflowCells.hangulClass(right);
    return (leftClass === 1 && (rightClass === 1 || rightClass === 2 || rightClass === 4 || rightClass === 5))
      || ((leftClass === 2 || leftClass === 4) && (rightClass === 2 || rightClass === 3))
      || ((leftClass === 3 || leftClass === 5) && rightClass === 3);
  }

  private static hangulClass(cp: number): number {
    if ((cp >= 0x1100 && cp <= 0x115f) || (cp >= 0xa960 && cp <= 0xa97c)) return 1;
    if ((cp >= 0x1160 && cp <= 0x11a7) || (cp >= 0xd7b0 && cp <= 0xd7c6)) return 2;
    if ((cp >= 0x11a8 && cp <= 0x11ff) || (cp >= 0xd7cb && cp <= 0xd7fb)) return 3;
    if (cp >= 0xac00 && cp <= 0xd7a3) return (cp - 0xac00) % 28 === 0 ? 4 : 5;
    return 0;
  }
}

class ReflowLine {
  readonly tokens: TerminalToken[];

  constructor(tokens: TerminalToken[]) {
    this.tokens = tokens;
  }

  static parsing(raw: string): ReflowLine {
    const chars = ReflowCells.graphemes(raw);
    const tokens: TerminalToken[] = [];
    for (let i = 0; i < chars.length;) {
      const ch = chars[i];
      if (ch === ESC) {
        const end = ReflowLine.pastEscape(chars, i);
        tokens.push(new TerminalToken('escape', chars.slice(i, end).join('')));
        i = end;
        continue;
      }
      if (ch !== '\r') tokens.push(new TerminalToken('char', ch, ReflowCells.width(ch)));
      i += 1;
    }
    return new ReflowLine(tokens);
  }

  get text(): string {
    let out = '';
    for (const token of this.tokens) out += token.value;
    return out;
  }

  get width(): number {
    let all = 0;
    let written = 0;
    for (const token of this.tokens) {
      if (token.kind !== 'char') continue;
      all += token.width;
      if (token.value !== ' ' && token.value !== PAINTED) written = all;
    }
    return written;
  }

  get isBlank(): boolean {
    return this.tokens.every((token: TerminalToken): boolean => token.kind !== 'char' || token.value === ' ');
  }

  trimmingTrailingSpaces(): ReflowLine {
    let end = this.tokens.length;
    let chars = false;
    while (end > 0) {
      const token = this.tokens[end - 1];
      if (token.kind === 'char') {
        if (token.value !== ' ' && token.value !== PAINTED) break;
        chars = true;
      }
      end -= 1;
    }
    if (!chars) return this;
    const kept = this.tokens.slice(end).filter((token: TerminalToken): boolean => token.kind === 'escape');
    return new ReflowLine(this.tokens.slice(0, end).concat(kept));
  }

  droppingIndent(n: number): TerminalToken[] {
    let left = n;
    const out: TerminalToken[] = [];
    for (const token of this.tokens) {
      if (left > 0 && token.kind === 'char' && token.value === ' ') {
        left -= 1;
      } else {
        out.push(token);
      }
    }
    return out;
  }

  static pastEscape(chars: string[], i: number): number {
    let j = i + 1;
    if (j < chars.length && chars[j] === '[') {
      j += 1;
      while (j < chars.length && !ReflowLine.isEscapeFinal(chars[j])) j += 1;
      j += 1;
    } else if (j < chars.length && chars[j] === ']') {
      while (j < chars.length && chars[j] !== '\u0007' && !(chars[j] === ESC && j + 1 < chars.length && chars[j + 1] === '\\')) j += 1;
      j += j < chars.length && chars[j] === ESC ? 2 : 1;
    } else {
      j += 1;
    }
    return Math.min(j, chars.length);
  }

  private static isEscapeFinal(ch: string): boolean {
    const code = ch.charCodeAt(0);
    return code >= 0x40 && code <= 0x7e;
  }
}

class ReflowShape {
  boxy: boolean = false;
  blank: boolean = true;
  width: number = 0;
  indent: number = 0;
  textStart: number = 0;
  firstWord: number = 0;
  firstWide: boolean = false;
  endsWide: boolean = false;
  count: number = 0;
  cells: number = 0;
  clean: boolean = true;

  static from(row: string): ReflowShape {
    const shape = new ReflowShape();
    const chars: string[] = [];
    const widths: number[] = [];
    const graphemes = ReflowCells.graphemes(row);
    for (let i = 0; i < graphemes.length;) {
      const ch = graphemes[i];
      if (ch === ESC) {
        i = ReflowLine.pastEscape(graphemes, i);
      } else {
        i += 1;
        if (ch === '\r') {
          shape.clean = false;
        } else {
          chars.push(ch);
          widths.push(ReflowCells.width(ch));
        }
      }
    }
    shape.count = chars.length;
    for (const width of widths) shape.cells += width;
    let first = 0;
    while (first < chars.length && chars[first] === ' ') first += 1;
    shape.indent = first;
    shape.textStart = first;
    if (first === chars.length) {
      if (chars.length > 0) shape.clean = false;
      return shape;
    }
    shape.blank = false;
    let last = chars.length - 1;
    while (chars[last] === ' ') last -= 1;
    shape.endsWide = widths[last] === 2;
    shape.boxy = BOX_LEADING.has(chars[first]) || BOX_TRAILING.has(chars[last]);
    let written = last;
    while (written >= 0 && (chars[written] === ' ' || chars[written] === PAINTED)) written -= 1;
    for (let i = 0; i <= written; i++) shape.width += widths[i];
    if (written < chars.length - 1) shape.clean = false;
    if (widths[first] === 2) {
      shape.firstWord = 2;
      shape.firstWide = true;
    } else {
      let i = first;
      while (i < chars.length && chars[i] !== ' ' && widths[i] === 1) i += 1;
      shape.firstWord = i - first;
    }
    let end = first;
    while (end < chars.length && chars[end] !== ' ') end += 1;
    if (end - first >= 5) return shape;
    let text = end;
    while (text < chars.length && chars[text] === ' ') text += 1;
    if (text < chars.length && MARKER.test(chars.slice(first, end).join(''))) shape.textStart = text;
    return shape;
  }
}

class ReflowRoom {
  readonly columns: number;
  readonly wrapAt: number;
  readonly width: number;

  constructor(shapes: ReflowShape[], columns: number, width: number) {
    this.columns = columns;
    this.width = width;
    let written = -1;
    if (width > 0) {
      for (const shape of shapes) if (!shape.boxy) written = Math.max(written, shape.width);
    }
    if (written < 0) written = columns;
    this.wrapAt = Math.max(1, Math.min(columns, written >= columns * 3 / 5 ? written : columns));
  }

  key(): string {
    return `${this.columns}:${this.wrapAt}:${this.width}`;
  }
}

class ReflowBrush {
  private background: boolean = false;
  private reverse: boolean = false;

  get state(): number {
    return (this.background ? 1 : 0) | (this.reverse ? 2 : 0);
  }

  set state(value: number) {
    this.background = (value & 1) !== 0;
    this.reverse = (value & 2) !== 0;
  }

  private number(row: string, from: number, to: number): number {
    let value = 0;
    for (let i = from; i < to; i++) {
      const ch = row.charAt(i);
      if (ch < '0' || ch > '9' || value > 1000000) return 0;
      value = value * 10 + ch.charCodeAt(0) - 0x30;
    }
    return value;
  }

  private apply(row: string, from: number, to: number): void {
    let skip = 0;
    let at = from;
    while (at <= to) {
      let end = at;
      let colon = -1;
      while (end < to && row.charAt(end) !== ';') {
        if (row.charAt(end) === ':' && colon < 0) colon = end;
        end += 1;
      }
      const here = at;
      at = end + 1;
      if (skip > 0) {
        skip -= 1;
        continue;
      }
      const code = this.number(row, here, colon < 0 ? end : colon);
      if (code === 0) {
        this.background = false;
        this.reverse = false;
      } else if (code === 7) {
        this.reverse = true;
      } else if (code === 27) {
        this.reverse = false;
      } else if ((code >= 40 && code <= 47) || (code >= 100 && code <= 107)) {
        this.background = true;
      } else if (code === 49) {
        this.background = false;
      } else if (code === 38 || code === 48 || code === 58) {
        if (code === 48) this.background = true;
        if (colon < 0 && at <= to) {
          const next = row.charAt(at);
          skip = next === '5' && (at + 1 === to || row.charAt(at + 1) === ';') ? 2 : 4;
        }
      }
    }
  }

  painting(row: string): string {
    if (!this.background && !this.reverse && row.indexOf(ESC) < 0) return row;
    let out: string[] | undefined = undefined;
    for (let i = 0; i < row.length;) {
      const ch = row.charAt(i);
      if (ch === ESC && i + 1 < row.length && row.charAt(i + 1) === '[') {
        let j = i + 2;
        while (j < row.length) {
          const code = row.charCodeAt(j);
          if (code >= 0x40 && code <= 0x7e) break;
          j += 1;
        }
        if (j < row.length && row.charAt(j) === 'm') this.apply(row, i + 2, j);
        i = Math.min(j + 1, row.length);
        continue;
      }
      if (ch === ' ' && (this.background || this.reverse)) {
        if (out === undefined) out = row.split('');
        out[i] = PAINTED;
      }
      i += 1;
    }
    return out === undefined ? row : out.join('');
  }
}

interface ReflowCachedRow {
  line: string;
  text: string;
  shape: ReflowShape;
  cells: number;
  brush: number;
  id: number;
  seen: number;
  room: string;
  paragraph: number[];
  laid: string[];
}

/** The rows of a pane screen laid out as the phone clients lay them. */
export class TerminalReflow {
  private readonly kept: Map<string, ReflowCachedRow> = new Map<string, ReflowCachedRow>();
  private rows: ReflowCachedRow[] = [];
  private pass: number = 0;
  private made: number = 0;

  /** `raw` as the pane drew it at `paneColumns`, laid out at `width`. */
  reflow(raw: string, paneColumns: number, width?: number): string {
    this.read(raw);
    if (width === undefined || width < 8) return raw;
    const shapes = this.rows.map((row: ReflowCachedRow): ReflowShape => row.shape);
    const room = new ReflowRoom(shapes, paneColumns, width);
    const out: string[] = [];
    let i = 0;
    while (i < this.rows.length) {
      const n = this.paragraph(i, room);
      const first = this.rows[i];
      const ids = this.rows.slice(i, i + n).map((row: ReflowCachedRow): number => row.id);
      if (first.room !== room.key() || !this.same(first.paragraph, ids)) {
        first.room = room.key();
        first.paragraph = ids;
        first.laid = this.lay(i, n, room, width);
      }
      out.push(...first.laid);
      i += n;
    }
    return out.join('\n');
  }

  private same(a: number[], b: number[]): boolean {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
  }

  private read(raw: string): void {
    this.pass += 1;
    this.rows = [];
    const brush = new ReflowBrush();
    for (const line of raw.split('\n')) {
      const key = `${brush.state}:${line}`;
      let row = this.kept.get(key);
      if (row !== undefined) {
        brush.state = row.brush;
      } else {
        const text = brush.painting(line);
        const shape = ReflowShape.from(text);
        this.made += 1;
        row = {
          line,
          text,
          shape,
          cells: text === line ? shape.cells : ReflowShape.from(line).cells,
          brush: brush.state,
          id: this.made,
          seen: this.pass,
          room: '',
          paragraph: [],
          laid: []
        };
        this.kept.set(key, row);
      }
      row.seen = this.pass;
      this.rows.push(row);
    }
    if (this.kept.size > 2 * this.rows.length + 32) {
      for (const entry of this.kept.entries()) {
        const key: string = entry[0];
        const row: ReflowCachedRow = entry[1];
        if (this.pass - row.seen >= 8) this.kept.delete(key);
      }
    }
  }

  private join(row: ReflowShape, next: ReflowShape, hang: number, room: ReflowRoom): number {
    if (next.blank || next.boxy) return 0;
    if (row.width >= room.columns && next.indent === 0) return 1;
    if (next.indent !== hang || next.textStart !== next.indent) return 0;
    const need = (next.firstWide || row.endsWide ? 0 : 1) + next.firstWord;
    return row.width + need > room.wrapAt - 3 ? 2 : 0;
  }

  private paragraph(first: number, room: ReflowRoom): number {
    let n = 1;
    if (room.width === 0 || this.rows[first].shape.boxy) return n;
    let row = this.rows[first].shape;
    let hang = row.textStart;
    while (first + n < this.rows.length) {
      const next = this.rows[first + n].shape;
      const join = this.join(row, next, hang, room);
      if (join === 0) break;
      if (join === 1) hang = 0;
      row = next;
      n += 1;
    }
    return n;
  }

  private lay(first: number, count: number, room: ReflowRoom, width: number): string[] {
    const shape = this.rows[first].shape;
    const raw = this.rows[first].text;
    if (shape.boxy) {
      if (shape.clean && shape.width <= width && shape.count <= width) return [raw];
      return this.wrap(this.fitBox(ReflowLine.parsing(raw), width), 0, width);
    }
    if (count === 1 && shape.clean && shape.width <= width) return [raw];
    let line = new ReflowLine(ReflowLine.parsing(raw).tokens.slice());
    let hang = shape.textStart;
    for (let i = first + 1; i < first + count; i++) {
      const row = this.rows[i - 1].shape;
      const next = this.rows[i].shape;
      const soft = this.join(row, next, hang, room) === 1;
      if (soft) hang = 0;
      const tokens = soft ? line.tokens.slice() : line.trimmingTrailingSpaces().tokens.slice();
      if (!soft && !(next.firstWide || row.endsWide)) tokens.push(new TerminalToken('char', ' ', 1));
      tokens.push(...ReflowLine.parsing(this.rows[i].text).droppingIndent(hang));
      line = new ReflowLine(tokens);
    }
    return this.wrap(line.trimmingTrailingSpaces(), Math.min(hang, Math.floor(width / 3)), width);
  }

  private fittingRules(text: string, width: number): string {
    let out = text;
    const visibleCount = ReflowLine.parsing(text).tokens.filter((token: TerminalToken): boolean => token.kind === 'char').length;
    let excess = visibleCount - width;
    if (excess <= 0) return text;
    const matches: ReflowTextMatch[] = [];
    const rules = /[─━═]{4,}/g;
    let match: RegExpExecArray | null;
    while ((match = rules.exec(text)) !== null) {
      matches.push(new ReflowTextMatch(match.index, match.index + match[0].length, match[0]));
    }
    for (let i = matches.length - 1; i >= 0 && excess > 0; i--) {
      const item = matches[i];
      const cut = Math.min(excess, item.value.length - 1);
      const replacement = item.value.charAt(0).repeat(item.value.length - cut);
      out = out.substring(0, item.start) + replacement + out.substring(item.end);
      excess -= cut;
    }
    return out;
  }

  private fitBox(line: ReflowLine, width: number): ReflowLine {
    const fitted = ReflowLine.parsing(this.fittingRules(line.text, width)).trimmingTrailingSpaces();
    let excess = fitted.width - width;
    let edge = -1;
    for (let i = fitted.tokens.length - 1; i >= 0; i--) {
      const token = fitted.tokens[i];
      if (token.kind === 'char' && BOX_TRAILING.has(token.value)) {
        edge = i;
        break;
      }
    }
    if (excess <= 0 || edge < 0) return fitted;
    let k = edge - 1;
    const gap: number[] = [];
    while (k >= 0) {
      const token = fitted.tokens[k];
      if (token.kind === 'char' && token.value === ' ') gap.push(k);
      else if (token.kind === 'char') break;
      k -= 1;
    }
    const drop = new Set<number>();
    for (let i = 0; i < gap.length - 1 && excess > 0; i++) {
      drop.add(gap[i]);
      excess -= 1;
    }
    return new ReflowLine(fitted.tokens.filter((_token: TerminalToken, i: number): boolean => !drop.has(i)));
  }

  private shrinkingBars(line: ReflowLine, width: number): ReflowLine {
    let excess = line.width - width;
    if (excess <= 0) return line;
    const runs: number[][] = [];
    let run: number[] = [];
    for (let i = 0; i < line.tokens.length; i++) {
      const token = line.tokens[i];
      if (token.kind !== 'char') continue;
      if (BAR_CELLS.has(token.value)) {
        run.push(i);
      } else {
        if (run.length >= 10) runs.push(run);
        run = [];
      }
    }
    if (run.length >= 10) runs.push(run);
    const drop = new Set<number>();
    runs.sort((a: number[], b: number[]): number => b.length - a.length);
    for (const bar of runs) {
      if (excess <= 0) break;
      const keep = Math.max(8, bar.length - excess);
      if (keep >= bar.length) continue;
      const kept = new Set<number>();
      for (let i = 0; i < keep; i++) kept.add(bar[Math.floor(i * bar.length / keep)]);
      for (const index of bar) if (!kept.has(index)) drop.add(index);
      excess -= bar.length - keep;
    }
    return drop.size === 0 ? line : new ReflowLine(line.tokens.filter((_token: TerminalToken, i: number): boolean => !drop.has(i)));
  }

  private closingGaps(line: ReflowLine, width: number): ReflowLine {
    let excess = line.width - width;
    if (excess <= 0) return line;
    let lead = 0;
    for (let i = 0; i < line.tokens.length; i++) {
      const token = line.tokens[i];
      if (token.kind === 'char') {
        if (token.value !== ' ') {
          lead = i;
          break;
        }
      }
    }
    const gaps: number[][] = [];
    let run: number[] = [];
    for (let i = lead; i < line.tokens.length; i++) {
      const token = line.tokens[i];
      if (token.kind !== 'char') continue;
      if (token.value === ' ') {
        run.push(i);
      } else {
        if (run.length >= 4) gaps.push(run);
        run = [];
      }
    }
    if (gaps.length === 0) return line;
    const drop = new Set<number>();
    gaps.sort((a: number[], b: number[]): number => b.length - a.length);
    for (const gap of gaps) {
      if (excess <= 0) break;
      const cut = Math.min(excess, gap.length - 2);
      for (let i = 0; i < cut; i++) drop.add(gap[i]);
      excess -= cut;
    }
    return new ReflowLine(line.tokens.filter((_token: TerminalToken, i: number): boolean => !drop.has(i)));
  }

  private wrap(input: ReflowLine, hang: number, width: number): string[] {
    const line = this.closingGaps(this.shrinkingBars(input, width), width);
    if (line.width <= width) return [line.text];
    const rows: string[] = [];
    let current: TerminalToken[] = [];
    let used = 0;
    let breakAt: ReflowBreakPoint | undefined = undefined;
    const pad: TerminalToken[] = [];
    for (let i = 0; i < hang; i++) pad.push(new TerminalToken('char', ' ', 1));
    const emit = (upTo: number, dropSpace: boolean): void => {
      const head = new ReflowLine(current.slice(0, dropSpace ? upTo - 1 : upTo)).trimmingTrailingSpaces();
      rows.push(head.text);
      const rest: TerminalToken[] = [];
      let dropping = true;
      for (const token of current.slice(upTo)) {
        if (dropping && token.kind === 'char' && token.value === ' ') continue;
        dropping = false;
        rest.push(token);
      }
      current = pad.concat(rest);
      used = 0;
      for (const token of current) if (token.kind === 'char') used += token.width;
      breakAt = undefined;
    };
    for (const token of line.tokens) {
      if (token.kind !== 'char') {
        current.push(token);
        continue;
      }
      const ch = token.value;
      const cellWidth = token.width;
      if (used + cellWidth > width && used > hang) {
        if (ch === ' ') {
          emit(current.length, false);
          continue;
        }
        if (breakAt !== undefined && breakAt.index > hang && new ReflowLine(current.slice(0, breakAt.index)).width * 2 >= width) {
          emit(breakAt.index, breakAt.space);
        } else {
          emit(current.length, false);
        }
      }
      if (cellWidth === 2 && used > hang) breakAt = new ReflowBreakPoint(current.length, false);
      current.push(token);
      used += cellWidth;
      if (ch === ' ') breakAt = new ReflowBreakPoint(current.length, true);
      else if (cellWidth === 2) breakAt = new ReflowBreakPoint(current.length, false);
    }
    const tail = new ReflowLine(current).trimmingTrailingSpaces();
    if (!tail.isBlank || rows.length === 0) rows.push(tail.text);
    return rows;
  }
}
