/**
 * Inline Markdown marks: `**bold**`, `*italic*`, `` `code` ``, `[text](url)`.
 *
 * Port of the inline half of `ios-native/Alma/Markdown/ProseView.swift` and
 * `android-native/.../markdown/TextMarks.kt`, reduced to the marks the chat
 * list needs. It returns a flat list of spans; the renderer draws each with its
 * own style. Pure logic, so it is tested.
 *
 * A mark that is still streaming (an unclosed `**`) stays literal text: the
 * closing marker may be the next delta, and flipping the style back and forth
 * is worse than showing the stars for one more frame.
 */
import { TeXProse } from './MarkdownExtras';

export enum InlineStyle {
  Plain,
  Bold,
  Italic,
  Code,
  Link,
  /** Inline `$…$`, `$$…$$`, or `\(…\)` LaTeX; text is the source. */
  Math
}

export class InlineSpan {
  readonly text: string;
  readonly style: InlineStyle;
  /** The href for a Link span, else empty. */
  readonly href: string;
  /** Offset of the visible span text in the source line. */
  readonly sourceStart: number;
  /** Math delimiters, kept for source fallback; empty for non-math spans. */
  readonly mathOpen: string;
  readonly mathClose: string;

  constructor(text: string, style: InlineStyle, href: string, sourceStart: number = 0,
    mathOpen: string = '', mathClose: string = '') {
    this.text = text;
    this.style = style;
    this.href = href;
    this.sourceStart = sourceStart;
    this.mathOpen = mathOpen;
    this.mathClose = mathClose;
  }
}

export class InlineMarkdown {
  private static readonly markdownTarget: RegExp = /^\(\s*(?:<([^>\s]+)>|((?:[^\s()]|\([^\s()]*\))+))(?:\s+"[^"]*")?\s*\)/;
  private static readonly bareWebAddress: RegExp = /^https?:\/\/[^\s<>"'`，。！？；：、（）【】《》「」『』“”‘’]+/i;

  /** Splits a line into styled spans. Unclosed marks stay plain. */
  static parse(line: string): InlineSpan[] {
    const spans: InlineSpan[] = [];
    let plainStart = 0;
    let i = 0;

    const pushPlain = (end: number): void => {
      if (end > plainStart) {
        spans.push(new InlineSpan(line.substring(plainStart, end), InlineStyle.Plain, '', plainStart));
      }
    };

    while (i < line.length) {
      const ch = line.charAt(i);

      // Inline code: `…` — the simplest mark, no nesting.
      if (ch === '`') {
        const close = line.indexOf('`', i + 1);
        if (close > i + 1) {
          pushPlain(i);
          spans.push(new InlineSpan(line.substring(i + 1, close), InlineStyle.Code, '', i + 1));
          i = close + 1;
          plainStart = i;
          continue;
        }
        i += 1;
        continue;
      }

      // Bold: **…** (must close; an unclosed mark stays plain).
      if (ch === '*' && line.charAt(i + 1) === '*') {
        const close = line.indexOf('**', i + 2);
        if (close > i + 2) {
          pushPlain(i);
          spans.push(new InlineSpan(line.substring(i + 2, close), InlineStyle.Bold, '', i + 2));
          i = close + 2;
          plainStart = i;
          continue;
        }
        i += 2;
        continue;
      }

      // Italic: *…* — only when not part of a ** pair.
      if (ch === '*' && line.charAt(i + 1) !== '*' && line.charAt(i - 1) !== '*') {
        const close = line.indexOf('*', i + 1);
        if (close > i + 1 && line.charAt(close + 1) !== '*') {
          pushPlain(i);
          spans.push(new InlineSpan(line.substring(i + 1, close), InlineStyle.Italic, '', i + 1));
          i = close + 1;
          plainStart = i;
          continue;
        }
        i += 1;
        continue;
      }

      // Inline display math in prose, matching both mobile MathText rewrites.
      // Block-level `$$` was already removed by MarkdownSplitter; this covers
      // the same delimiter when it appears inside a prose line.
      if (ch === '$' && line.charAt(i + 1) === '$') {
        const close = line.indexOf('$$', i + 2);
        if (close > i + 2) {
          pushPlain(i);
          spans.push(new InlineSpan(line.substring(i + 2, close), InlineStyle.Math, '', i + 2, '$$', '$$'));
          i = close + 2;
          plainStart = i;
          continue;
        }
        i += 2;
        continue;
      }

      // Inline `\(…\)` math is only converted when the body is not prose;
      // TeXProse is shared with Harmony's display-math parser and is ported
      // from both mobile renderers.
      if (ch === '\\' && line.charAt(i + 1) === '(') {
        const close = line.indexOf('\\)', i + 2);
        if (close > i + 2) {
          const body = line.substring(i + 2, close);
          if (!TeXProse.isProse(body)) {
            pushPlain(i);
            spans.push(new InlineSpan(body, InlineStyle.Math, '', i + 2, '\\(', '\\)'));
            i = close + 2;
            plainStart = i;
            continue;
          }
        }
        i += 2;
        continue;
      }

      // Inline math: $…$ under Pandoc's rule, so prices stay prices — the
      // opening $ is not preceded by a word char or another $, is followed by
      // a non-space, and the closing $ follows a non-space and is not
      // followed by a digit or another $. Port of MathText.rewrite's dollar
      // regex (MarkdownExtras.kt / MarkdownExtras.swift).
      if (ch === '$' && InlineMarkdown.opensDollarMath(line, i)) {
        const close = line.indexOf('$', i + 1);
        if (close > i + 1) {
          const prev = line.charAt(close - 1);
          const next = close + 1 < line.length ? line.charAt(close + 1) : '';
          const afterOk = next !== '$' && !(next >= '0' && next <= '9');
          if (prev !== ' ' && prev !== '\t' && prev !== '\\' && prev !== '$' && afterOk) {
            pushPlain(i);
            spans.push(new InlineSpan(line.substring(i + 1, close), InlineStyle.Math, '', i + 1, '$', '$'));
            i = close + 1;
            plainStart = i;
            continue;
          }
        }
        i += 1;
        continue;
      }

      // Link: [text](url)
      if (ch === '[' && line.charAt(i - 1) !== '\\') {
        const closeBracket = line.indexOf(']', i + 1);
        if (closeBracket > i && line.charAt(closeBracket + 1) === '(') {
          const target = InlineMarkdown.markdownTarget.exec(line.substring(closeBracket + 1));
          if (target !== null) {
            pushPlain(i);
            const text = line.substring(i + 1, closeBracket);
            const href = target[1] ?? target[2];
            spans.push(new InlineSpan(text, InlineStyle.Link, href, i + 1));
            i = closeBracket + 1 + target[0].length;
            plainStart = i;
            continue;
          }
          // Keep an unfinished Markdown link literal while a reply streams.
          break;
        }
        i += 1;
        continue;
      }

      if (ch === '<' || ch === 'h' || ch === 'H') {
        const address = InlineMarkdown.webAddressAt(line, i);
        if (address.length > 0) {
          pushPlain(i);
          spans.push(new InlineSpan(address, InlineStyle.Link, address, i + (ch === '<' ? 1 : 0)));
          i += address.length + (ch === '<' ? 2 : 0);
          plainStart = i;
          continue;
        }
      }

      i += 1;
    }
    pushPlain(line.length);
    if (spans.length === 0) {
      spans.push(new InlineSpan(line, InlineStyle.Plain, '', 0));
    }
    return spans;
  }

  private static webAddressAt(line: string, start: number): string {
    if (line.charAt(start) === '<') {
      const end = line.indexOf('>', start + 1);
      if (end < 0) {
        return '';
      }
      const enclosed = line.substring(start + 1, end);
      const match = InlineMarkdown.bareWebAddress.exec(enclosed);
      return match !== null && match[0] === enclosed ? enclosed : '';
    }
    if (start > 0 && /[\w<="'\\]/.test(line.charAt(start - 1))) {
      return '';
    }
    const match = InlineMarkdown.bareWebAddress.exec(line.substring(start));
    if (match === null) {
      return '';
    }
    let address = match[0].replace(/[.,;:!?*_~]+$/, '');
    const opening = address.match(/\(/g)?.length ?? 0;
    const closing = address.match(/\)/g)?.length ?? 0;
    let excess = closing - opening;
    while (excess > 0 && address.endsWith(')')) {
      address = address.slice(0, -1);
      excess -= 1;
    }
    if (address.endsWith(']') && !address.includes('[')) {
      address = address.slice(0, -1);
    }
    return address;
  }

  /** Whether the `$` at `at` opens inline math (Pandoc's rule). */
  private static opensDollarMath(line: string, at: number): boolean {
    const before = at > 0 ? line.charAt(at - 1) : '';
    if (before === '\\' || before === '$') {
      return false;
    }
    if ((before >= 'A' && before <= 'Z') || (before >= 'a' && before <= 'z')
      || (before >= '0' && before <= '9') || before === '_') {
      return false;
    }
    const next = at + 1 < line.length ? line.charAt(at + 1) : '';
    return next.length > 0 && next !== ' ' && next !== '\t' && next !== '$';
  }

  /** The line with every mark removed (for previews / search). */
  static plainText(line: string): string {
    let out = '';
    for (const span of InlineMarkdown.parse(line)) {
      out += span.text;
    }
    return out;
  }
}
