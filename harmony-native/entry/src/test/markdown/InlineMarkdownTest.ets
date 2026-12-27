import { describe, it, expect } from '@ohos/hypium';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../main/ets/core/markdown/InlineMarkdown';

/** The inline marks, from the behaviour the markdown renderers rely on. */
function styles(line: string): string {
  const out: string[] = [];
  for (const span of InlineMarkdown.parse(line)) {
    out.push(span.style === InlineStyle.Bold ? 'b'
      : span.style === InlineStyle.Italic ? 'i'
        : span.style === InlineStyle.Code ? 'c'
          : span.style === InlineStyle.Link ? 'l' : 'p');
  }
  return out.join(',');
}

export default function inlineMarkdownTest() {
  describe('InlineMarkdown', () => {
    it('reads bold', 0, () => {
      const spans = InlineMarkdown.parse('a **b** c');
      expect(styles('a **b** c')).assertEqual('p,b,p');
      expect(spans[1].text).assertEqual('b');
    });

    it('reads italic', 0, () => {
      const spans = InlineMarkdown.parse('a *b* c');
      expect(styles('a *b* c')).assertEqual('p,i,p');
      expect(spans[1].text).assertEqual('b');
    });

    it('reads inline code', 0, () => {
      const spans = InlineMarkdown.parse('use `x` here');
      expect(styles('use `x` here')).assertEqual('p,c,p');
      expect(spans[1].text).assertEqual('x');
    });

    it('reads a link with its href', 0, () => {
      const spans = InlineMarkdown.parse('see [docs](https://x.test/a) now');
      expect(styles('see [docs](https://x.test/a) now')).assertEqual('p,l,p');
      const link = spans[1];
      expect(link.text).assertEqual('docs');
      expect(link.href).assertEqual('https://x.test/a');
    });

    it('keeps the full destination with parentheses and a Markdown title', 0, () => {
      const spans = InlineMarkdown.parse('[docs](https://x.test/Section_(API) "Guide")');
      expect(spans.length).assertEqual(1);
      expect(spans[0].href).assertEqual('https://x.test/Section_(API)');
    });

    it('links bare and bracketed web addresses without consuming prose punctuation', 0, () => {
      const spans = InlineMarkdown.parse('<https://x.test/a> 和 (https://x.test/b)。');
      expect(spans[0].href).assertEqual('https://x.test/a');
      expect(spans[1].text).assertEqual(' 和 (');
      expect(spans[2].href).assertEqual('https://x.test/b');
      expect(spans[3].text).assertEqual(')。');
    });

    it('leaves unfinished link destinations and inline code untappable', 0, () => {
      expect(styles('[docs](https://x.test/Section_(API)')).assertEqual('p');
      expect(styles('`https://x.test/a`')).assertEqual('c');
    });

    it('leaves an unclosed bold mark as plain text', 0, () => {
      // Streaming: the closing ** may be the next delta; do not flip styles.
      expect(styles('a **b')).assertEqual('p');
      expect(InlineMarkdown.plainText('a **b')).assertEqual('a **b');
    });

    it('leaves an unclosed code mark as plain text', 0, () => {
      expect(styles('use `x')).assertEqual('p');
    });

    it('does not read * inside a ** pair as italic', 0, () => {
      const spans = InlineMarkdown.parse('**bold**');
      expect(styles('**bold**')).assertEqual('b');
      expect(spans[0].text).assertEqual('bold');
    });

    it('plainText drops the marks', 0, () => {
      expect(InlineMarkdown.plainText('a **b** and `c`')).assertEqual('a b and c');
      expect(InlineMarkdown.plainText('see [docs](https://x.test)')).assertEqual('see docs');
    });

    it('returns one plain span for plain text', 0, () => {
      const spans = InlineMarkdown.parse('just words');
      expect(spans.length).assertEqual(1);
      expect(spans[0].style).assertEqual(InlineStyle.Plain);
      expect(spans[0].text).assertEqual('just words');
    });

    it('handles an empty line', 0, () => {
      const spans = InlineMarkdown.parse('');
      expect(spans.length).assertEqual(1);
      expect(spans[0].text).assertEqual('');
    });
  });
}
