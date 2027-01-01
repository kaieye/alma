/** Reads Claude Code's dim, untyped next-prompt suggestion from the ANSI
 *  terminal screen, matching the iOS and Android ClaudeSuggestion parsers. */
export class ClaudeSuggestion {
  private static readonly dimText: RegExp = /^(?:\u001b\[0m)?\u001b\[(?:0;)?2m([^\u001b]+)\u001b\[0m\s*$/;

  /** Returns only dim text after an empty prompt marker; typed text is ignored. */
  static parse(ansi: string): string | undefined {
    const lines = ansi.split(/\r\n|\n|\r/g).filter((line: string) => line.length > 0);
    for (let i = lines.length - 1; i >= 0; i--) {
      const line = lines[i];
      if (!line.startsWith('❯\u00a0') && !line.startsWith('❯ ')) continue;
      const rest = line.substring(2);
      const match = ClaudeSuggestion.dimText.exec(rest);
      if (match === null) return undefined;
      const text = match[1].trim();
      return text.length > 0 ? text : undefined;
    }
    return undefined;
  }
}
