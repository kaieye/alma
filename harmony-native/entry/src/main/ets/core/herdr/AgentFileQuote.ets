/**
 * A passage picked in an agent pane's Files preview, on its way to that
 * pane's composer: Quote rides over the composer and on top of the message as
 * a blockquote ending with where it is from; Add as Reference is a
 * `path:line` file tile sent in front of the message, like the composer's
 * other files; Mention is `@path` from the Files list's Add to Chat.
 *
 * Port of `ios-native/Alma/Agents/AgentQuote.swift` (`AgentFileQuote`) and
 * Android `agents/AgentQuote.kt`.
 */
export enum AgentFileQuoteKind {
  Quote = 'quote',
  Reference = 'reference',
  Mention = 'mention'
}

export class AgentFileQuote {
  readonly kind: AgentFileQuoteKind;
  /** The file, relative to the pane's folder. */
  readonly path: string;
  /** 1-based, inclusive; 0 when there are no lines (a mention). */
  readonly start: number;
  readonly end: number;
  readonly text: string;
  readonly token: string;

  constructor(kind: AgentFileQuoteKind, path: string, start: number, end: number, text: string) {
    this.kind = kind;
    this.path = path;
    this.start = start;
    this.end = end;
    this.text = text;
    this.token = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }

  private lines(): string {
    return this.end > this.start ? `${this.start}-${this.end}` : `${this.start}`;
  }

  /** "NOTES.md:3", "NOTES.md:3-5"; the bare path with no lines. */
  place(): string {
    return this.start > 0 ? `${this.path}:${this.lines()}` : this.path;
  }

  /** A reference tile's name: "NOTES.md L5", "SKILL.md L158-160". */
  tileName(): string {
    const name = this.path.substring(this.path.lastIndexOf('/') + 1);
    return this.start > 0 ? `${name} L${this.lines()}` : name;
  }

  /** The blockquote over the composer: the passage, then where it is from. */
  quoteText(): string {
    const passage = this.text.trim();
    return `${passage}\n\n— ${this.place()}`;
  }

  /** Add to Chat from the Files list: a file, or a folder ("src/"). */
  static mention(path: string, isDirectory: boolean): AgentFileQuote {
    const place = isDirectory && !path.endsWith('/') ? `${path}/` : path;
    return new AgentFileQuote(AgentFileQuoteKind.Mention, place, 0, 0, '');
  }

  /** `@path ` after what is typed, quoted when the path has a space. */
  static mentioning(path: string, after: string): string {
    const quoted = path.includes(' ') || path.includes('\t') ? `"${path}"` : path;
    let mention = `@${quoted} `;
    if (after.length > 0 && !after.endsWith(' ') && !after.endsWith('\n')) {
      mention = ` ${mention}`;
    }
    return after + mention;
  }

  /**
   * The 1-based lines a UTF-16 selection `from`..`to` covers; a trailing line
   * break is not counted as the next line.
   */
  static linesOf(text: string, from: number, to: number): number[] {
    const a = Math.min(Math.max(from, 0), text.length);
    let b = Math.min(Math.max(to, a), text.length);
    while (b > a && text.charAt(b - 1) === '\n') {
      b -= 1;
    }
    const lineAt = (at: number): number => {
      let n = 1;
      for (let i = 0; i < at; i += 1) {
        if (text.charAt(i) === '\n') {
          n += 1;
        }
      }
      return n;
    };
    const start = lineAt(a);
    return [start, b > a ? lineAt(b - 1) : start];
  }
}
