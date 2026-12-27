import { Utf8 } from '../markdown/Utf8';

/**
 * A terminal pane's screen text as rows: ANSI escape sequences stripped, the
 * cursor-free screen reflowed to a column width, carriage returns applied and
 * tabs expanded.
 *
 * Port of the screen half of `android-native/.../artifacts/TerminalView.kt` /
 * `TerminalRows.kt` / `TerminalReflow.kt` and iOS `TerminalView.swift` /
 * `TerminalRows.swift` / `TerminalReflow.swift`, reduced to what the phone's
 * terminal pane shows: plain text, no colour attributes (the ANSI escapes are
 * dropped). Pure logic, unit tested on the host previewer.
 */
export class TerminalScreen {
  /** The visible rows, top to bottom, already wrapped to `cols`. */
  readonly rows: string[];

  constructor(rows: string[]) {
    this.rows = rows;
  }

  /** A plain-text screen: rows joined by newlines. */
  text(): string {
    return this.rows.join('\n');
  }

  /**
   * Turns the host's screen text into rows:
   *  1. strips ANSI CSI (`ESC [ … final`) and OSC (`ESC ] … BEL/ST`) sequences,
   *     plus the two-character escapes (`ESC =`, `ESC (B`, …);
   *  2. expands tabs to 8-column stops and applies `\b` (backspace);
   *  3. splits on `\n`, applies `\r` (carriage return: the rest of the line
   *     overwrites from column 0, as a terminal does);
   *  4. reflows each line to `cols` characters;
   *  5. keeps the last `maxRows` rows.
   */
  static from(raw: string, cols: number = 80, maxRows: number = 400): TerminalScreen {
    const clean = TerminalScreen.stripAnsi(raw);
    const lines = clean.split('\n');
    const out: string[] = [];
    for (const line of lines) {
      const edited = TerminalScreen.applyControls(line);
      for (const row of TerminalScreen.reflow(edited, cols)) {
        out.push(row);
      }
    }
    // The last \n of the screen text usually leaves one empty row at the end.
    while (out.length > 0 && out[out.length - 1].length === 0) {
      out.pop();
    }
    const start = Math.max(0, out.length - maxRows);
    return new TerminalScreen(out.slice(start));
  }

  /** Drops ANSI escape sequences, keeping the printable text. */
  static stripAnsi(text: string): string {
    const out: string[] = [];
    let i = 0;
    while (i < text.length) {
      const ch = text.charAt(i);
      if (ch === '\u001b') {
        const next = i + 1 < text.length ? text.charAt(i + 1) : '';
        if (next === '[') {
          // CSI: ESC [ parameter/intermediate bytes, then a final 0x40..0x7e.
          let j = i + 2;
          while (j < text.length) {
            const c = text.charCodeAt(j);
            if (c >= 0x40 && c <= 0x7e) {
              break;
            }
            j += 1;
          }
          i = j < text.length ? j + 1 : j;
          continue;
        }
        if (next === ']') {
          // OSC: ESC ] … terminated by BEL (0x07) or ST (ESC \).
          let j = i + 2;
          while (j < text.length) {
            const c = text.charCodeAt(j);
            if (c === 0x07) {
              j += 1;
              break;
            }
            if (c === 0x1b && j + 1 < text.length && text.charAt(j + 1) === '\\') {
              j += 2;
              break;
            }
            j += 1;
          }
          i = j;
          continue;
        }
        // Two-byte escape (ESC =, ESC >, ESC ( B, …): skip ESC and the next
        // byte (and a charset designator's following byte).
        if (next === '(' || next === ')' || next === '*' || next === '+') {
          i += 3;
        } else {
          i += 2;
        }
        continue;
      }
      out.push(ch);
      i += 1;
    }
    return out.join('');
  }

  /** Applies tabs (8-column stops) and backspace within one line. */
  static applyControls(line: string): string {
    if (line.indexOf('\t') < 0 && line.indexOf('\b') < 0) {
      return line;
    }
    let out = '';
    for (let i = 0; i < line.length; i++) {
      const ch = line.charAt(i);
      if (ch === '\t') {
        const spaces = 8 - (out.length % 8);
        for (let k = 0; k < spaces; k++) {
          out += ' ';
        }
      } else if (ch === '\b') {
        if (out.length > 0) {
          out = out.substring(0, out.length - 1);
        }
      } else {
        out += ch;
      }
    }
    return out;
  }

  /**
   * Applies carriage returns in one line: text written after a `\r` overwrites
   * the line from column 0 (keeping any tail the shorter write didn't reach).
   */
  static applyCarriageReturns(line: string): string {
    if (line.indexOf('\r') < 0) {
      return line;
    }
    let buf = '';
    let cursor = 0;
    let i = 0;
    const put = (ch: string): void => {
      if (cursor < buf.length) {
        buf = buf.substring(0, cursor) + ch + buf.substring(cursor + 1);
      } else {
        while (buf.length < cursor) {
          buf += ' ';
        }
        buf += ch;
      }
      cursor += 1;
    };
    while (i < line.length) {
      const ch = line.charAt(i);
      if (ch === '\r') {
        cursor = 0;
      } else {
        put(ch);
      }
      i += 1;
    }
    return buf;
  }

  /** Reflows one logical line to chunks of at most `cols` characters. */
  static reflow(line: string, cols: number): string[] {
    const applied = TerminalScreen.applyCarriageReturns(line);
    if (cols <= 0 || applied.length <= cols) {
      return [applied];
    }
    const out: string[] = [];
    for (let i = 0; i < applied.length; i += cols) {
      out.push(applied.substring(i, i + cols));
    }
    return out;
  }

  /** Counts the printable columns of a UTF-8/UTF-16 string (no width tables). */
  static width(text: string): number {
    // Terminal cell width approximates code-point count; the host's pane
    // wraps already, so this is only used for the empty check.
    const bytes = Utf8.encode(text);
    return bytes.length;
  }
}
