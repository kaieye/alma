import { TerminalScheme } from '../../design/TerminalScheme';
import { TerminalPaint, TerminalStyle } from '../herdr/TerminalAnsi';

/**
 * The screen behind a PTY, rebuilt from the bytes the computer sends.
 *
 * HarmonyOS ships no terminal emulator (the iOS client uses SwiftTerm and
 * Android Termux's `TerminalEmulator`), so the slice of VT100/xterm a shell, a
 * pager and a full-screen TUI actually use is written here: cursor motion,
 * erase and insert/delete, SGR colours, the scroll region, the alternate
 * screen, and DECAWM pending-wrap.
 *
 * It is fed the exact stream `/ws/terminal/<id>` carries — the session's
 * replay of its scrollback, then `terminal_output` chunks — the way
 * `MirrorTerminalView.mirrorFeed` (iOS) and `TerminalHostView.mirrorFeed`
 * (Android) feed theirs.
 *
 * Queries the emulator would normally answer itself (DSR, DA, colour and
 * version queries) are deliberately never answered: those replies belong to
 * the computer's own xterm, and a second answer typed into the shell is the
 * "|SwiftTerm 1.20.0" garbage on the prompt both clients document. Only the
 * person's keys and explicit wheel actions go up the input path.
 *
 * `TerminalStyle` (SGR state and palette painting) is shared with the herdr
 * pane screen (`core/herdr/TerminalAnsi.ets`), so both paint one table.
 */
export class TerminalEmulator {
  private static readonly ESC: string = '\u001b';
  /** Blank cell; every erased position points at it. Built on first use so
   *  the class order below does not matter (ArkTS evaluates a static
   *  initialiser where it is written). */
  private static blankCell: TerminalCell | undefined = undefined;

  private static blank(): TerminalCell {
    if (TerminalEmulator.blankCell === undefined) {
      TerminalEmulator.blankCell = new TerminalCell(' ', new TerminalStyle());
    }
    return TerminalEmulator.blankCell;
  }
  /** History rows kept above the live screen. */
  static readonly SCROLLBACK_LIMIT: number = 400;

  cols: number = 80;
  rows: number = 24;

  private main: TerminalLineBuffer[] = [];
  private alt: TerminalLineBuffer[] = [];
  private scrollback: TerminalLineBuffer[] = [];
  private onAlternate: boolean = false;

  private cursorX: number = 0;
  private cursorY: number = 0;
  /** The last column was written with autowrap on: the next glyph starts the
   *  line below (xterm's pending wrap), it does not wrap mid-character. */
  private wrapPending: boolean = false;
  private autowrap: boolean = true;
  private cursorVisible: boolean = true;
  private cursorKeysApplication: boolean = false;
  /** DEC mouse tracking modes enabled by the program in the active buffer. */
  private mouseTrackingModes: number[] = [];
  /** SGR coordinates (1006) are the unambiguous mouse wire format. */
  private sgrMouse: boolean = false;
  /** Scroll region, inclusive and 0-based; the whole screen when unset. */
  private scrollTop: number = 0;
  private scrollBottom: number = 23;

  private style: TerminalStyle = new TerminalStyle();
  private saved: TerminalSavedCursor | undefined = undefined;
  private savedForAlt: TerminalSavedCursor | undefined = undefined;

  /** A partial escape sequence from the previous chunk: output arrives cut
   *  anywhere, and a CSI split across two chunks must apply once. */
  private pending: string = '';

  constructor(cols: number, rows: number) {
    this.reset(cols, rows);
  }

  /** A brand-new screen at this grid (a session's first frame, or RIS). */
  reset(cols: number = this.cols, rows: number = this.rows): void {
    this.cols = Math.max(2, cols);
    this.rows = Math.max(1, rows);
    this.main = TerminalEmulator.blankLines(this.cols, this.rows);
    this.alt = TerminalEmulator.blankLines(this.cols, this.rows);
    this.scrollback = [];
    this.onAlternate = false;
    this.cursorX = 0;
    this.cursorY = 0;
    this.wrapPending = false;
    this.autowrap = true;
    this.cursorVisible = true;
    this.cursorKeysApplication = false;
    this.mouseTrackingModes = [];
    this.sgrMouse = false;
    this.style = new TerminalStyle();
    this.saved = undefined;
    this.savedForAlt = undefined;
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
    this.pending = '';
  }

  /**
   * A new grid from `terminal_resize` (the tmux-style shared size).
   *
   * Not a reset: the modes the program set (cursor keys, the alternate
   * screen) stay, exactly as both clients' `enforceGrid` / `setGrid` keep
   * them — the PTY already got the real resize from the server.
   */
  resize(cols: number, rows: number): void {
    const nextCols = Math.max(2, cols);
    const nextRows = Math.max(1, rows);
    if (nextCols === this.cols && nextRows === this.rows) {
      return;
    }
    this.main = TerminalEmulator.refit(this.main, nextCols, nextRows);
    this.alt = TerminalEmulator.refit(this.alt, nextCols, nextRows);
    this.cols = nextCols;
    this.rows = nextRows;
    this.cursorX = Math.min(this.cursorX, this.cols - 1);
    this.cursorY = Math.min(this.cursorY, this.rows - 1);
    this.wrapPending = false;
    this.scrollTop = 0;
    this.scrollBottom = this.rows - 1;
  }

  /** Whether the program asked for application cursor keys (`\u001bOA`, not
   *  `\u001b[A`) — the arrow keys the line bar sends follow this. */
  applicationCursor(): boolean {
    return this.cursorKeysApplication;
  }

  /** Rows a scroll view draws: the scrollback, then the live screen. */
  visibleLines(): number {
    return this.scrollback.length + this.rows;
  }

  /** The row index (0 = top of the scrollback) the cursor sits on. */
  cursorLine(): number {
    return this.scrollback.length + this.cursorY;
  }

  cursorColumn(): number {
    return this.cursorX;
  }

  isCursorVisible(): boolean {
    return this.cursorVisible;
  }

  /** On the alternate screen: a full-screen program owns the picture, and a
   *  swipe asks the program (arrow keys), not the scrollback. */
  onAlternateScreen(): boolean {
    return this.onAlternate;
  }

  /** A one-finger swipe belongs to the program on a TUI or mouse-enabled PTY. */
  swipeIsWheel(): boolean {
    return this.onAlternate || this.mouseTrackingModes.length > 0;
  }

  /**
   * Encodes one wheel step at the touched terminal cell. Mouse-enabled
   * programs get xterm button 64/65; an alternate-screen program without mouse
   * tracking gets its application-cursor aware up/down key.
   */
  wheelInput(up: boolean, column: number, row: number): string {
    if (this.mouseTrackingModes.length > 0) {
      const button = up ? 64 : 65;
      const x = TerminalEmulator.clamp(Math.floor(column), 0, Math.max(0, this.cols - 1)) + 1;
      const y = TerminalEmulator.clamp(Math.floor(row), 0, Math.max(0, this.rows - 1)) + 1;
      if (this.sgrMouse) {
        return `${TerminalEmulator.ESC}[<${button};${x};${y}M`;
      }
      // Legacy X10 mouse reports add 32 to each value. Its coordinate range
      // ends at 223; phone grids stay well inside it.
      return `${TerminalEmulator.ESC}[M${String.fromCharCode(button + 32)}${String.fromCharCode(Math.min(223, x) + 32)}${String.fromCharCode(Math.min(223, y) + 32)}`;
    }
    if (this.onAlternate) {
      return this.cursorKeysApplication
        ? (up ? `${TerminalEmulator.ESC}OA` : `${TerminalEmulator.ESC}OB`)
        : (up ? `${TerminalEmulator.ESC}[A` : `${TerminalEmulator.ESC}[B`);
    }
    return '';
  }

  // MARK: - Feeding

  /** One chunk of the computer's output, applied to the screen. */
  feed(data: string): void {
    if (data.length === 0) {
      return;
    }
    const text = this.pending + data;
    this.pending = '';
    let i = 0;
    while (i < text.length) {
      const ch = text.charAt(i);
      if (ch === TerminalEmulator.ESC) {
        const end = this.escapeEnd(text, i);
        if (end < 0) {
          // Cut mid-sequence: hold it for the next chunk.
          this.pending = text.substring(i);
          break;
        }
        this.applyEscape(text.substring(i + 1, end));
        i = end;
        continue;
      }
      if (ch === '\u0007') {
        // BEL: the phone has no bell to ring; a buzz per bell would be noise.
        i += 1;
        continue;
      }
      if (ch === '\r') {
        this.carriageReturn();
        i += 1;
        continue;
      }
      if (ch === '\n' || ch === '\u000b' || ch === '\u000c') {
        this.lineFeed();
        i += 1;
        continue;
      }
      if (ch === '\b') {
        this.backspace();
        i += 1;
        continue;
      }
      if (ch === '\t') {
        this.tab();
        i += 1;
        continue;
      }
      const code = text.charCodeAt(i);
      if (code < 0x20 || code === 0x7f) {
        // Other C0 controls and DEL have no place in the grid.
        i += 1;
        continue;
      }
      const end = TerminalWidth.graphemeEnd(text, i);
      this.put(text.substring(i, end));
      i = end;
    }
  }

  // MARK: - Escape sequences

  /** Where the escape sequence starting at `from` ends, or -1 when the chunk
   *  ended inside it. */
  private escapeEnd(text: string, from: number): number {
    const next = text.charAt(from + 1);
    if (next.length === 0) {
      return -1;
    }
    if (next === '[') {
      let end = from + 2;
      while (end < text.length) {
        const code = text.charCodeAt(end);
        end += 1;
        if (code >= 0x40 && code <= 0x7e) {
          return end;
        }
      }
      return -1;
    }
    if (next === ']' || next === 'P' || next === '_' || next === '^' || next === 'X') {
      let end = from + 2;
      while (end < text.length) {
        const ch = text.charAt(end);
        if (ch === '\u0007') {
          return end + 1;
        }
        if (ch === TerminalEmulator.ESC && end + 1 < text.length && text.charAt(end + 1) === '\\') {
          return end + 2;
        }
        end += 1;
      }
      return -1;
    }
    // Two-byte escapes (ESC 7, ESC =) and a charset designator's extra byte
    // (ESC ( B).
    let end = from + 2;
    while (end < text.length) {
      const code = text.charCodeAt(end);
      if (code >= 0x20 && code <= 0x2f) {
        end += 1;
        continue;
      }
      return end + 1;
    }
    return -1;
  }

  /** `body` is the sequence after ESC. */
  private applyEscape(body: string): void {
    if (body.length === 0) {
      return;
    }
    const lead = body.charAt(0);
    if (lead === '[') {
      this.csi(body.substring(1));
      return;
    }
    if (lead === ']' || lead === 'P' || lead === '_' || lead === '^' || lead === 'X') {
      // OSC / DCS / APC / PM / SOS: titles, hyperlinks, pictures. Neither
      // the grid nor the palette is touched.
      return;
    }
    switch (lead) {
      case '7':
        this.saved = this.snapshotCursor();
        return;
      case '8':
        this.restoreCursor(this.saved);
        return;
      case 'D':
        this.lineFeed();
        return;
      case 'E':
        this.lineFeed();
        this.carriageReturn();
        return;
      case 'M':
        this.reverseIndex();
        return;
      case 'c':
        this.reset();
        return;
      default:
        // ESC = / ESC > (keypad), ESC # 8, charset designators: nothing the
        // screen shows.
        return;
    }
  }

  private csi(body: string): void {
    let split = body.length;
    for (let i = 0; i < body.length; i++) {
      const code = body.charCodeAt(i);
      if (code >= 0x40 && code <= 0x7e) {
        split = i;
        break;
      }
    }
    const final = split < body.length ? body.charAt(split) : '';
    const raw = body.substring(0, split);
    let privateMark = '';
    let paramText = '';
    let atStart = true;
    for (let i = 0; i < raw.length; i++) {
      const ch = raw.charAt(i);
      const code = raw.charCodeAt(i);
      if (atStart && (ch === '?' || ch === '>' || ch === '!' || ch === '=')) {
        privateMark += ch;
        continue;
      }
      atStart = false;
      if (code >= 0x20 && code <= 0x2f) {
        // Intermediates (CSI ! p, CSI SP q) change nothing here.
        continue;
      }
      paramText += ch;
    }
    const values = TerminalEmulator.params(paramText);
    const first = values.length > 0 ? values[0] : 0;
    switch (final) {
      case 'A':
        this.moveCursor(0, -(first > 0 ? first : 1));
        return;
      case 'B':
        this.moveCursor(0, first > 0 ? first : 1);
        return;
      case 'C':
        this.moveCursor(first > 0 ? first : 1, 0);
        return;
      case 'D':
        this.moveCursor(-(first > 0 ? first : 1), 0);
        return;
      case 'E':
        this.moveCursor(0, -(first > 0 ? first : 1));
        this.cursorX = 0;
        return;
      case 'F':
        this.moveCursor(0, first > 0 ? first : 1);
        this.cursorX = 0;
        return;
      case 'G':
        this.cursorX = TerminalEmulator.clamp(first - 1, 0, this.cols - 1);
        this.wrapPending = false;
        return;
      case 'H':
      case 'f': {
        const row = values.length > 0 ? first : 1;
        const col = values.length > 1 ? values[1] : 1;
        this.cursorY = TerminalEmulator.clamp(row - 1, 0, this.rows - 1);
        this.cursorX = TerminalEmulator.clamp(col - 1, 0, this.cols - 1);
        this.wrapPending = false;
        return;
      }
      case 'd':
        this.cursorY = TerminalEmulator.clamp(first - 1, 0, this.rows - 1);
        this.wrapPending = false;
        return;
      case 'J':
        this.eraseDisplay(first);
        return;
      case 'K':
        this.eraseLine(first);
        return;
      case 'L':
        this.insertLines(first > 0 ? first : 1);
        return;
      case 'M':
        this.deleteLines(first > 0 ? first : 1);
        return;
      case 'P':
        this.deleteChars(first > 0 ? first : 1);
        return;
      case '@':
        this.insertChars(first > 0 ? first : 1);
        return;
      case 'X':
        this.eraseChars(first > 0 ? first : 1);
        return;
      case 'S':
        this.scrollUp(first > 0 ? first : 1);
        return;
      case 'T':
        this.scrollDown(first > 0 ? first : 1);
        return;
      case 'm':
        if (privateMark.length === 0) {
          this.style = this.style.withSGR(paramText);
        }
        return;
      case 'r':
        this.setScrollRegion(values);
        return;
      case 'h':
        this.setModes(values, privateMark === '?', true);
        return;
      case 'l':
        this.setModes(values, privateMark === '?', false);
        return;
      case 's':
        this.saved = this.snapshotCursor();
        return;
      case 'u':
        this.restoreCursor(this.saved);
        return;
      case 'g':
        // Tab stops are fixed every 8 columns.
        return;
      case 'n':
      case 'c':
      case 't':
      case 'q':
        // DSR / DA / window ops / DECLL: the computer's own terminal answers
        // these; replying types a second answer into the shell.
        return;
      default:
        return;
    }
  }

  private static params(text: string): number[] {
    const out: number[] = [];
    if (text.length === 0) {
      return out;
    }
    for (const part of text.split(';')) {
      const colon = part.indexOf(':');
      const head = colon >= 0 ? part.substring(0, colon) : part;
      const value = Number(head);
      out.push(Number.isFinite(value) && value > 0 ? Math.floor(value) : 0);
    }
    return out;
  }

  private static clamp(value: number, low: number, high: number): number {
    return Math.min(high, Math.max(low, value));
  }

  private setModes(values: number[], privateMode: boolean, on: boolean): void {
    if (!privateMode) {
      // ANSI modes (4 insert, 20 LF/NL) change nothing a mirror shows.
      return;
    }
    for (const mode of values) {
      switch (mode) {
        case 1:
          this.cursorKeysApplication = on;
          break;
        case 7:
          this.autowrap = on;
          break;
        case 25:
          this.cursorVisible = on;
          break;
        case 47:
        case 1047:
        case 1049:
          this.alternateScreen(on, mode === 1049);
          break;
        case 9:
        case 1000:
        case 1002:
        case 1003:
          this.setModeIn(this.mouseTrackingModes, mode, on);
          break;
        case 1006:
          this.sgrMouse = on;
          break;
        default:
          // Bracketed paste, focus events and synchronized update are not
          // needed by the phone's terminal input path.
          break;
      }
    }
  }

  private setModeIn(modes: number[], mode: number, on: boolean): void {
    const at = modes.indexOf(mode);
    if (on && at < 0) {
      modes.push(mode);
    } else if (!on && at >= 0) {
      modes.splice(at, 1);
    }
  }

  private setScrollRegion(values: number[]): void {
    const top = values.length > 0 ? values[0] : 1;
    const bottom = values.length > 1 && values[1] > 0 ? values[1] : this.rows;
    const low = TerminalEmulator.clamp(top - 1, 0, this.rows - 1);
    const high = TerminalEmulator.clamp(bottom - 1, 0, this.rows - 1);
    if (low >= high) {
      return;
    }
    this.scrollTop = low;
    this.scrollBottom = high;
    this.cursorX = 0;
    this.cursorY = 0;
    this.wrapPending = false;
  }

  // MARK: - Cursor and lines

  private carriageReturn(): void {
    this.cursorX = 0;
    this.wrapPending = false;
  }

  private lineFeed(): void {
    if (this.cursorY === this.scrollBottom) {
      this.scrollUpAt(this.scrollTop, this.scrollBottom, 1);
    } else {
      this.cursorY = Math.min(this.rows - 1, this.cursorY + 1);
    }
    this.wrapPending = false;
  }

  private reverseIndex(): void {
    if (this.cursorY === this.scrollTop) {
      this.scrollDownAt(this.scrollTop, this.scrollBottom, 1);
    } else {
      this.cursorY = Math.max(0, this.cursorY - 1);
    }
    this.wrapPending = false;
  }

  private backspace(): void {
    if (this.wrapPending) {
      this.wrapPending = false;
      return;
    }
    this.cursorX = Math.max(0, this.cursorX - 1);
  }

  private tab(): void {
    this.cursorX = Math.min(this.cols - 1, (Math.floor(this.cursorX / 8) + 1) * 8);
    this.wrapPending = false;
  }

  private moveCursor(dx: number, dy: number): void {
    this.cursorX = TerminalEmulator.clamp(this.cursorX + dx, 0, this.cols - 1);
    this.cursorY = TerminalEmulator.clamp(this.cursorY + dy, 0, this.rows - 1);
    this.wrapPending = false;
  }

  private put(text: string): void {
    const width = TerminalWidth.of(text);
    if (width <= 0) {
      // A combining mark belongs on the cell before it.
      this.combine(text);
      return;
    }
    if (this.wrapPending) {
      this.cursorX = 0;
      this.lineFeed();
    }
    if (this.cursorX + width > this.cols) {
      if (!this.autowrap) {
        return;
      }
      this.cursorX = 0;
      this.lineFeed();
    }
    const line = this.lineAt(this.cursorY);
    line.cells[this.cursorX] = new TerminalCell(text, this.style);
    line.wide[this.cursorX] = width > 1;
    if (width > 1 && this.cursorX + 1 < this.cols) {
      // The right half points at the same glyph, so overwriting either half
      // clears the whole of it (see `clearWideAt`).
      line.cells[this.cursorX + 1] = new TerminalCell('', this.style);
      line.wide[this.cursorX + 1] = true;
    }
    this.cursorX += width;
    if (this.cursorX >= this.cols) {
      this.cursorX = this.cols - 1;
      this.wrapPending = this.autowrap;
    }
  }

  /** A zero-width mark joins the glyph to its left. */
  private combine(mark: string): void {
    const line = this.lineAt(this.cursorY);
    const at = this.wrapPending ? this.cursorX : this.cursorX - 1;
    if (at < 0) {
      return;
    }
    let target = at;
    if (line.cells[at].text.length === 0) {
      // The right half of a wide glyph: its text is one cell left.
      target = at - 1;
    }
    if (target < 0 || line.cells[target].text.length === 0) {
      return;
    }
    line.cells[target] = new TerminalCell(line.cells[target].text + mark, line.cells[target].style);
  }

  // MARK: - Erase and insert

  private eraseLine(mode: number): void {
    const line = this.lineAt(this.cursorY);
    if (mode === 0) {
      TerminalEmulator.blankRange(line, this.cursorX, this.cols);
    } else if (mode === 1) {
      TerminalEmulator.blankRange(line, 0, this.cursorX + 1);
    } else {
      TerminalEmulator.blankRange(line, 0, this.cols);
    }
    this.wrapPending = false;
  }

  private eraseDisplay(mode: number): void {
    if (mode === 0) {
      this.eraseLine(0);
      for (let y = this.cursorY + 1; y < this.rows; y++) {
        TerminalEmulator.blankRange(this.lineAt(y), 0, this.cols);
      }
    } else if (mode === 1) {
      this.eraseLine(1);
      for (let y = 0; y < this.cursorY; y++) {
        TerminalEmulator.blankRange(this.lineAt(y), 0, this.cols);
      }
    } else {
      for (let y = 0; y < this.rows; y++) {
        TerminalEmulator.blankRange(this.lineAt(y), 0, this.cols);
      }
      if (mode === 3) {
        // ESC[3J trims the scrollback too (a `clear` at the prompt).
        this.scrollback = [];
      }
    }
    this.wrapPending = false;
  }

  private eraseChars(count: number): void {
    TerminalEmulator.blankRange(this.lineAt(this.cursorY), this.cursorX, Math.min(this.cols, this.cursorX + count));
    this.wrapPending = false;
  }

  private insertChars(count: number): void {
    const line = this.lineAt(this.cursorY);
    const n = Math.min(count, this.cols - this.cursorX);
    for (let x = this.cols - 1; x >= this.cursorX + n; x--) {
      line.cells[x] = line.cells[x - n];
      line.wide[x] = line.wide[x - n];
    }
    TerminalEmulator.blankRange(line, this.cursorX, this.cursorX + n);
    this.wrapPending = false;
  }

  private deleteChars(count: number): void {
    const line = this.lineAt(this.cursorY);
    const n = Math.min(count, this.cols - this.cursorX);
    for (let x = this.cursorX; x < this.cols - n; x++) {
      line.cells[x] = line.cells[x + n];
      line.wide[x] = line.wide[x + n];
    }
    TerminalEmulator.blankRange(line, this.cols - n, this.cols);
    this.wrapPending = false;
  }

  private insertLines(count: number): void {
    if (this.cursorY < this.scrollTop || this.cursorY > this.scrollBottom) {
      return;
    }
    this.scrollDownAt(this.cursorY, this.scrollBottom, count);
  }

  private deleteLines(count: number): void {
    if (this.cursorY < this.scrollTop || this.cursorY > this.scrollBottom) {
      return;
    }
    this.scrollUpAt(this.cursorY, this.scrollBottom, count);
  }

  private scrollUp(count: number): void {
    this.scrollUpAt(this.scrollTop, this.scrollBottom, count);
  }

  private scrollDown(count: number): void {
    this.scrollDownAt(this.scrollTop, this.scrollBottom, count);
  }

  /** Pushes the top line into the scrollback (main screen only) and blanks
   *  the bottom of the region. */
  private scrollUpAt(top: number, bottom: number, count: number): void {
    const lines = this.lines();
    const n = Math.min(count, bottom - top + 1);
    for (let i = 0; i < n; i++) {
      const gone = lines[top];
      if (!this.onAlternate) {
        if (this.scrollback.length >= TerminalEmulator.SCROLLBACK_LIMIT) {
          this.scrollback.shift();
        }
        this.scrollback.push(gone);
      }
      lines.splice(top, 1);
      lines.splice(bottom, 0, TerminalEmulator.blankLine(this.cols));
    }
  }

  private scrollDownAt(top: number, bottom: number, count: number): void {
    const lines = this.lines();
    const n = Math.min(count, bottom - top + 1);
    for (let i = 0; i < n; i++) {
      lines.splice(bottom, 1);
      lines.splice(top, 0, TerminalEmulator.blankLine(this.cols));
    }
  }

  // MARK: - Alternate screen

  private alternateScreen(on: boolean, saveCursor: boolean): void {
    if (on === this.onAlternate) {
      return;
    }
    if (on) {
      this.main = this.lines();
      this.savedForAlt = saveCursor ? this.snapshotCursor() : undefined;
      this.onAlternate = true;
      this.alt = TerminalEmulator.blankLines(this.cols, this.rows);
      this.cursorX = 0;
      this.cursorY = 0;
    } else {
      this.alt = this.lines();
      this.onAlternate = false;
      this.cursorX = 0;
      this.cursorY = 0;
      this.restoreCursor(this.savedForAlt);
      this.savedForAlt = undefined;
    }
    this.wrapPending = false;
  }

  // MARK: - Saved cursor

  private snapshotCursor(): TerminalSavedCursor {
    return new TerminalSavedCursor(this.cursorX, this.cursorY, this.style, this.cursorKeysApplication);
  }

  private restoreCursor(saved: TerminalSavedCursor | undefined): void {
    if (saved === undefined) {
      return;
    }
    this.cursorX = TerminalEmulator.clamp(saved.x, 0, this.cols - 1);
    this.cursorY = TerminalEmulator.clamp(saved.y, 0, this.rows - 1);
    this.style = saved.style;
    this.cursorKeysApplication = saved.applicationCursor;
    this.wrapPending = false;
  }

  // MARK: - Lines

  private lines(): TerminalLineBuffer[] {
    return this.onAlternate ? this.alt : this.main;
  }

  private lineAt(y: number): TerminalLineBuffer {
    const lines = this.lines();
    return lines[TerminalEmulator.clamp(y, 0, lines.length - 1)];
  }

  private static blankLine(cols: number): TerminalLineBuffer {
    const line = new TerminalLineBuffer();
    for (let x = 0; x < cols; x++) {
      line.cells.push(TerminalEmulator.blank());
      line.wide.push(false);
    }
    return line;
  }

  private static blankLines(cols: number, rows: number): TerminalLineBuffer[] {
    const lines: TerminalLineBuffer[] = [];
    for (let y = 0; y < rows; y++) {
      lines.push(TerminalEmulator.blankLine(cols));
    }
    return lines;
  }

  /** A grid change keeps the text, clipped or blank-filled: the top-left
   *  stays put, as a real terminal's resize does. */
  private static refit(lines: TerminalLineBuffer[], cols: number, rows: number): TerminalLineBuffer[] {
    const out: TerminalLineBuffer[] = [];
    for (let y = 0; y < rows; y++) {
      const source: TerminalLineBuffer | undefined = y < lines.length ? lines[y] : undefined;
      const line = new TerminalLineBuffer();
      for (let x = 0; x < cols; x++) {
        if (source !== undefined && x < source.cells.length) {
          line.cells.push(source.cells[x]);
          line.wide.push(source.wide[x]);
        } else {
          line.cells.push(TerminalEmulator.blank());
          line.wide.push(false);
        }
      }
      out.push(line);
    }
    return out;
  }

  private static blankRange(line: TerminalLineBuffer, from: number, to: number): void {
    for (let x = Math.max(0, from); x < Math.min(line.cells.length, to); x++) {
      line.cells[x] = TerminalEmulator.blank();
      line.wide[x] = false;
    }
  }

  // MARK: - Rendering

  /**
   * The visible picture as runs of one style, one row per scroll-view line.
   * `cursor` paints the caret cell as the Mac's terminal does: the cell's text
   * in the page colour on the text colour.
   */
  render(scheme: TerminalScheme, cursor: boolean, nerdFont: boolean = false): TerminalRenderRow[] {
    const all: TerminalLineBuffer[] = this.scrollback.concat(this.lines());
    const cursorLine = cursor && this.cursorVisible ? this.scrollback.length + this.cursorY : -1;
    const out: TerminalRenderRow[] = [];
    for (let y = 0; y < all.length; y++) {
      const caret = y === cursorLine ? this.cursorX : -1;
      const runs = TerminalEmulator.runsOf(all[y], scheme, caret, nerdFont);
      out.push(new TerminalRenderRow(runs, y));
    }
    return out;
  }

  private static runsOf(line: TerminalLineBuffer, scheme: TerminalScheme, caret: number, nerdFont: boolean): TerminalRenderRun[] {
    const runs: TerminalRenderRun[] = [];
    let current: TerminalRenderRun | undefined = undefined;
    for (let x = 0; x < line.cells.length; x++) {
      if (line.wide[x] && x > 0 && line.cells[x].text.length === 0) {
        // The right half of a wide glyph: the glyph's text is on the left.
        continue;
      }
      const cell = line.cells[x];
      const paint = cell.style.paint(scheme, x === caret);
      const text = cell.text.length > 0
        ? (nerdFont ? cell.text : TerminalEmulator.substitutePrivateUse(cell.text))
        : ' ';
      if (current !== undefined && current.matches(cell.style, paint, x === caret)) {
        current.text += text;
        continue;
      }
      current = new TerminalRenderRun(text, paint.foreground, paint.background,
        cell.style.bold, cell.style.italic, cell.style.underline, x === caret);
      runs.push(current);
    }
    if (runs.length === 0) {
      runs.push(new TerminalRenderRun('', scheme.foregroundHex(), scheme.backgroundHex(), false, false, false, false));
    }
    return runs;
  }

  /**
   * The glyph to draw for a cell whose character lives in a Private Use Area.
   *
   * A shell renders Powerline separators, the branch mark and language icons
   * from a Nerd Font's PUA ranges (U+E000..F8FF, U+F0000..FFFFD); the system
   * `monospace` has no glyphs there, so a phone without that font draws empty
   * boxes (three per prompt line, seen on the emulator). Both existing clients
   * avoid the box only because they ship the font; this client draws a plain
   * ASCII stand-in instead, so the prompt stays readable without one: the
   * separators become the block/arrow they are, and an unknown icon a bullet.
   */
  static substitutePrivateUse(grapheme: string): string {
    const cp = grapheme.codePointAt(0);
    if (cp === undefined) {
      return grapheme;
    }
    // Outside the two Private Use Areas: the font has this glyph.
    if (!(cp >= 0xe000 && cp <= 0xf8ff) && !(cp >= 0xf0000 && cp <= 0xffffd)
      && !(cp >= 0x100000 && cp <= 0x10fffd)) {
      return grapheme;
    }
    // The Powerline separators (U+E0B0..U+E0B7) draw as the chevrons they are.
    if (cp >= 0xe0b0 && cp <= 0xe0b7) {
      return cp === 0xe0b0 || cp === 0xe0b4 ? '>' : (cp === 0xe0b2 || cp === 0xe0b6 ? '<' : '|');
    }
    // The common branch and folder marks. Nerd Fonts ship devicons in both
    // private-use areas — the BMP block (U+F07B folder, U+F126 branch,
    // U+E0A0 branch) and the supplementary one (U+F07B0 and up) — so both
    // code points are mapped here.
    if (cp === 0xe0a0 || cp === 0xf418 || cp === 0xf126) {
      return '⎇';
    }
    if (cp === 0xf07b || cp === 0xf07c || cp === 0xf115
      || cp === 0xf0000 || cp === 0xf07b0 || cp === 0xf1150) {
      return '▸';
    }
    return '•';
  }
}

/** One screen cell: its grapheme and the SGR state it was written in. */
export class TerminalCell {
  text: string;
  style: TerminalStyle;

  constructor(text: string, style: TerminalStyle) {
    this.text = text;
    this.style = style;
  }
}

/** One row of cells plus which are the right half of a wide glyph. */
export class TerminalLineBuffer {
  cells: TerminalCell[] = [];
  wide: boolean[] = [];
}

/** A cursor position and the state that went with it (DECSC / CSI s). */
export class TerminalSavedCursor {
  readonly x: number;
  readonly y: number;
  readonly style: TerminalStyle;
  readonly applicationCursor: boolean;

  constructor(x: number, y: number, style: TerminalStyle, applicationCursor: boolean) {
    this.x = x;
    this.y = y;
    this.style = style;
    this.applicationCursor = applicationCursor;
  }
}

/** A run of cells painted one way, the unit the view draws. */
export class TerminalRenderRun {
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

  matches(style: TerminalStyle, paint: TerminalPaint, cursor: boolean): boolean {
    return this.fg === paint.foreground && this.bg === paint.background
      && this.bold === style.bold && this.italic === style.italic
      && this.underline === style.underline && this.cursor === cursor;
  }
}

/** One row as the view draws it. */
export class TerminalRenderRow {
  readonly runs: TerminalRenderRun[];
  readonly line: number;

  constructor(runs: TerminalRenderRun[], line: number) {
    this.runs = runs;
    this.line = line;
  }

  text(): string {
    return this.runs.map((run: TerminalRenderRun): string => run.text).join('');
  }

  /** Same key, same picture: the view need not re-lay a row that did not
   *  change when a later one did. */
  key(): string {
    let out = '';
    for (const run of this.runs) {
      out += `${run.cursor ? '1' : '0'}${run.bold ? 'b' : ''}${run.italic ? 'i' : ''}${run.underline ? 'u' : ''}${run.fg}|${run.bg}|${run.text}\n`;
    }
    return out;
  }
}

/** Cell widths the way a terminal counts them: CJK and emoji take two. */
export class TerminalWidth {
  static of(grapheme: string): number {
    const cp = grapheme.codePointAt(0) ?? 0;
    if (cp < 0x300) {
      return 1;
    }
    if (cp >= 0x300 && cp <= 0x36f) {
      // Combining marks ride on the cell before them.
      return 0;
    }
    const wide = (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0x303e)
      || (cp >= 0x3041 && cp <= 0x4dbf) || (cp >= 0x4e00 && cp <= 0x9fff)
      || (cp >= 0xa000 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7a3)
      || (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe30 && cp <= 0xfe4f)
      || (cp >= 0xff00 && cp <= 0xff60) || (cp >= 0xffe0 && cp <= 0xffe6)
      || (cp >= 0x1f300 && cp <= 0x1f64f) || (cp >= 0x1f900 && cp <= 0x1f9ff)
      || (cp >= 0x20000 && cp <= 0x3fffd);
    return wide ? 2 : 1;
  }

  /** The end of one grapheme from `start`: its base plus the marks joined to
   *  it (variation selectors, combining marks, a ZWJ sequence). */
  static graphemeEnd(text: string, start: number): number {
    const cp = text.codePointAt(start) ?? 0;
    let end = start + (cp > 0xffff ? 2 : 1);
    while (end < text.length) {
      const code = text.charCodeAt(end);
      if (code === 0xfe0f || code === 0xfe0e || (code >= 0x300 && code <= 0x36f)
        || (code >= 0x1ab0 && code <= 0x1aff) || (code >= 0x20d0 && code <= 0x20ff)) {
        end += 1;
        continue;
      }
      if (code === 0x200d && end + 2 < text.length) {
        // A ZWJ keeps the next pictograph in this cell.
        const joined = text.codePointAt(end + 1) ?? 0;
        if (joined >= 0x1f00) {
          end += 1 + (joined > 0xffff ? 2 : 1);
          continue;
        }
      }
      break;
    }
    return end;
  }
}
