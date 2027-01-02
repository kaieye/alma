/** Pure state shared by the Mermaid card and its host tests. */
export class MermaidState {
  static readonly initialHeight: number = 120;
  static readonly copiedMs: number = 1500;

  static key(code: string, dark: boolean): string {
    let hash = 0;
    for (let i = 0; i < code.length; i++) {
      hash = ((hash << 5) - hash + code.charCodeAt(i)) | 0;
    }
    return `${dark ? 'd' : 'l'}${hash}`;
  }

  static acceptHeight(current: number, reported: number): number {
    if (!Number.isFinite(reported) || reported <= 0) return current;
    return Math.abs(reported - current) >= 1 ? Math.ceil(reported) : current;
  }

  static copiedUntil(now: number): number {
    return now + MermaidState.copiedMs;
  }

  static isCopied(now: number, until: number): boolean {
    return until > 0 && now < until;
  }
}
