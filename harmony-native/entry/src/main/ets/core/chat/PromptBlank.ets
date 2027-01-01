/** The first {{slot}} in a saved prompt, measured in UTF-16 like TextArea. */
export class PromptBlankRange {
  readonly start: number;
  readonly end: number;

  constructor(start: number, end: number) {
    this.start = start;
    this.end = end;
  }
}

/** Result of replacing a slash command with one saved prompt. */
export class PickedPrompt {
  readonly text: string;
  readonly blank: PromptBlankRange | undefined;
  readonly sendNow: boolean;

  constructor(text: string, blank: PromptBlankRange | undefined, sendNow: boolean) {
    this.text = text;
    this.blank = blank;
    this.sendNow = sendNow;
  }
}

export class PromptBlank {
  static first(prompt: string, text: string): PromptBlankRange | undefined {
    const body = prompt.trim();
    if (body.length === 0) return undefined;
    const at = text.lastIndexOf(body);
    if (at < 0) return undefined;
    const found = /\{\{[^{}\n]{1,80}\}\}/.exec(text.substring(at));
    if (found === null || found.index === undefined) return undefined;
    return new PromptBlankRange(at + found.index, at + found.index + found[0].length);
  }

  /** Mobile's slash picker replaces only the `/query` before the caret. */
  static pick(content: string, draft: string, start: number, end: number): PickedPrompt {
    const from = Math.max(0, Math.min(start, draft.length));
    const to = Math.max(from, Math.min(end, draft.length));
    const head = draft.substring(0, from);
    const tail = draft.substring(to);
    const ownBlank = PromptBlank.first(content, content);
    const waits = ownBlank !== undefined || tail.length > 0;
    const body = content;
    const prefix = head + body;
    const joined = PromptBlank.join(prefix, tail);

    if (ownBlank !== undefined) {
      return new PickedPrompt(joined,
        new PromptBlankRange(head.length + ownBlank.start, head.length + ownBlank.end), false);
    }
    if (!waits) return new PickedPrompt(joined, undefined, true);

    const nextTailBlank = PromptBlank.first(tail, tail);
    if (nextTailBlank !== undefined) {
      const tailStart = joined.length - tail.length;
      return new PickedPrompt(joined,
        new PromptBlankRange(tailStart + nextTailBlank.start, tailStart + nextTailBlank.end), false);
    }
    return new PickedPrompt(joined, new PromptBlankRange(prefix.length, prefix.length), false);
  }

  /** Same whitespace join rule as ComposerTrigger.join on both phones. */
  static join(head: string, tail: string): string {
    if (head.length === 0 || tail.length === 0) return head + tail;
    const h = head.charAt(head.length - 1);
    const t = tail.charAt(0);
    if (h === ' ' && /\s/.test(t) && !/[\r\n\u2028\u2029\u0085\u000b\u000c]/.test(t)) {
      return head.substring(0, head.length - 1) + tail;
    }
    if (/\s/.test(h) || /\s/.test(t)) return head + tail;
    return head + ' ' + tail;
  }
}
