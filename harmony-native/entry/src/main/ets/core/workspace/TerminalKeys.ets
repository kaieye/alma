/**
 * What a keystroke sends a shell, as bytes, for the phone's terminal.
 *
 * Port of iOS `Artifacts/TerminalView.swift` (`TerminalKey`,
 * `TerminalSessionState.press` / `.control`) and Android
 * `Artifacts/TerminalView.kt` with `Agents/ControlKey.kt`: the keys line input
 * still sends straight away, the arrow keys' application-cursor form, and
 * xterm's Ctrl table (Ctrl-B is 0x02, Ctrl-[ is ESC, Ctrl-? is DEL).
 *
 * Pure on purpose: the host previewer runs these cases without a phone.
 */

/** The keys line input sends straight away. */
export enum TerminalKey {
  Escape = 'escape',
  Backtick = 'backtick',
  Tab = 'tab',
  Interrupt = 'interrupt',
  Left = 'left',
  Up = 'up',
  Down = 'down',
  Right = 'right'
}

/** One key's label and accessible name. */
export class TerminalKeyInfo {
  readonly key: TerminalKey;
  readonly label: string;
  readonly accessibilityName: string;

  constructor(key: TerminalKey, label: string, accessibilityName: string) {
    this.key = key;
    this.label = label;
    this.accessibilityName = accessibilityName;
  }
}

export class TerminalKeys {
  static readonly ALL: TerminalKeyInfo[] = [
    new TerminalKeyInfo(TerminalKey.Escape, 'esc', 'Escape'),
    new TerminalKeyInfo(TerminalKey.Backtick, '`', 'Backtick'),
    new TerminalKeyInfo(TerminalKey.Tab, 'tab', 'Tab'),
    new TerminalKeyInfo(TerminalKey.Interrupt, '⌃C', 'Control C'),
    new TerminalKeyInfo(TerminalKey.Left, '←', 'Left arrow'),
    new TerminalKeyInfo(TerminalKey.Up, '↑', 'Up arrow'),
    new TerminalKeyInfo(TerminalKey.Down, '↓', 'Down arrow'),
    new TerminalKeyInfo(TerminalKey.Right, '→', 'Right arrow')
  ];

  /** The bytes this key sends. The arrows take the application-cursor form
   *  (`ESC O A`) when the program asked for it (`DECCKM`), as a terminal's
   *  arrow keys do. */
  static sequence(key: TerminalKey, applicationCursor: boolean): string {
    switch (key) {
      case TerminalKey.Escape:
        return '\u001b';
      case TerminalKey.Backtick:
        return '`';
      case TerminalKey.Tab:
        return '\t';
      case TerminalKey.Interrupt:
        return '\u0003';
      case TerminalKey.Left:
        return applicationCursor ? '\u001bOD' : '\u001b[D';
      case TerminalKey.Up:
        return applicationCursor ? '\u001bOA' : '\u001b[A';
      case TerminalKey.Down:
        return applicationCursor ? '\u001bOB' : '\u001b[B';
      case TerminalKey.Right:
        return applicationCursor ? '\u001bOC' : '\u001b[C';
      default:
        return '';
    }
  }

  private static isAsciiLetter(ch: string): boolean {
    if (ch.length !== 1) {
      return false;
    }
    const code = ch.charCodeAt(0);
    return (code >= 0x61 && code <= 0x7a) || (code >= 0x41 && code <= 0x5a);
  }

  /**
   * The control byte a terminal sends for Ctrl + `ch` (xterm's table), or
   * -1 for a character with no control form.
   */
  static controlByte(ch: string): number {
    if (TerminalKeys.isAsciiLetter(ch)) {
      return ch.toLowerCase().charCodeAt(0) - 96;
    }
    switch (ch) {
      case ' ':
      case '@':
      case '2':
      case '`':
        return 0x00;
      case '[':
      case '{':
      case '3':
        return 0x1b;
      case '\\':
      case '|':
      case '4':
        return 0x1c;
      case ']':
      case '}':
      case '5':
        return 0x1d;
      case '^':
      case '~':
      case '6':
        return 0x1e;
      case '_':
      case '/':
      case '-':
      case '7':
        return 0x1f;
      case '?':
      case '8':
        return 0x7f;
      default:
        return -1;
    }
  }

  /** A character typed while ⌃ is armed: its control byte, or the character
   *  as typed when it has no control form. */
  static control(ch: string): string {
    const byte = TerminalKeys.controlByte(ch);
    return byte >= 0 ? String.fromCharCode(byte) : ch;
  }

  /**
   * The one character a line-input edit inserted, if the edit was exactly one
   * character: a paste, a deletion or an autocorrect rewrite is not a
   * keystroke to take. Used while ⌃ is armed, so the chord's letter never
   * reaches the field.
   */
  static typedCharacter(before: string, after: string): string | undefined {
    const a = Array.from(before);
    const b = Array.from(after);
    if (b.length !== a.length + 1) {
      return undefined;
    }
    let prefix = 0;
    while (prefix < a.length && a[prefix] === b[prefix]) {
      prefix += 1;
    }
    for (let i = prefix; i < a.length; i++) {
      if (a[i] !== b[i + 1]) {
        return undefined;
      }
    }
    return b[prefix];
  }
}
