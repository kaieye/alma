import { describe, it, expect } from '@ohos/hypium';
import { MarkdownSplitter, BlockKind, MarkdownBlock } from '../../main/ets/core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineStyle } from '../../main/ets/core/markdown/InlineMarkdown';
import { Footnotes, TeXProse } from '../../main/ets/core/markdown/MarkdownExtras';

/** The kinds as a compact string, so a split's shape is one comparison. */
function kinds(blocks: MarkdownBlock[]): string {
  const out: string[] = [];
  for (const b of blocks) {
    out.push(b.kind === BlockKind.Code ? 'code'
      : b.kind === BlockKind.List ? 'list'
        : b.kind === BlockKind.Table ? 'table'
          : b.kind === BlockKind.Math ? 'math'
            : b.kind === BlockKind.Details ? 'details'
              : b.kind === BlockKind.Footnotes ? 'footnotes' : 'prose');
  }
  return out.join(',');
}

/**
 * Math, footnotes and `<details>` blocks, ported from Android's
 * `MarkdownBlocks.kt` / `MarkdownExtras.kt` and iOS's `MarkdownExtras.swift`.
 */
export default function markdownExtrasTest() {
  describe('MarkdownExtras', () => {
    it('reads a $$ display math block and keeps its LaTeX', 0, () => {
      const blocks = MarkdownSplitter.split('Before\n\n$$\nE = mc^2\n$$\n\nAfter');
      expect(kinds(blocks)).assertEqual('prose,math,prose');
      expect(blocks[1].text).assertEqual('E = mc^2');
    });

    it('reads single-line $$ math', 0, () => {
      const blocks = MarkdownSplitter.split('$$a^2 + b^2 = c^2$$');
      expect(kinds(blocks)).assertEqual('math');
      expect(blocks[0].text).assertEqual('a^2 + b^2 = c^2');
    });

    it('keeps an unclosed $$ block as math while streaming', 0, () => {
      const blocks = MarkdownSplitter.split('Here:\n\n$$\nx = 1');
      expect(kinds(blocks)).assertEqual('prose,math');
      expect(blocks[1].text).assertEqual('x = 1');
    });

    it('reads \\[ display math with its closing \\]', 0, () => {
      const blocks = MarkdownSplitter.split('\\[\n\\frac{a}{b}\n\\]');
      expect(kinds(blocks)).assertEqual('math');
      expect(blocks[0].text).assertEqual('\\frac{a}{b}');
    });

    it('treats escaped prose brackets as prose, not math', 0, () => {
      // TeXProse: \[Storage and delivery constraints\] is escaped brackets.
      const blocks = MarkdownSplitter.split('note=\\[Storage and delivery constraints\\] here');
      expect(kinds(blocks)).assertEqual('prose');
    });

    it('recognises TeX bodies in TeXProse', 0, () => {
      expect(TeXProse.isProse('x')).assertFalse();
      expect(TeXProse.isProse('dx dy')).assertFalse();
      expect(TeXProse.isProse('sin x')).assertFalse();
      expect(TeXProse.isProse('Storage and delivery constraints')).assertTrue();
      expect(TeXProse.isProse('存储与投递')).assertTrue();
    });

    it('reads inline $ math and leaves prices alone', 0, () => {
      const spans = InlineMarkdown.parse('value $x^2$ costs $5 and $10');
      // The first $ pair is math; "$5 and $10" has a space after $ so is not.
      let maths = 0;
      for (const span of spans) {
        if (span.style === InlineStyle.Math) {
          maths += 1;
          expect(span.text).assertEqual('x^2');
        }
      }
      expect(maths).assertEqual(1);
      expect(InlineMarkdown.plainText('price is $5 and $10')).assertEqual('price is $5 and $10');
    });

    it('reads a <details> block with its summary and body', 0, () => {
      const blocks = MarkdownSplitter.split('Intro\n\n<details>\n<summary>More</summary>\nHidden text\n\nSecond para\n</details>\n\nOutro');
      expect(kinds(blocks)).assertEqual('prose,details,prose');
      expect(blocks[1].summary).assertEqual('More');
      expect(blocks[1].text).assertEqual('Hidden text\n\nSecond para');
    });

    it('keeps an unclosed <details> as details while streaming', 0, () => {
      const blocks = MarkdownSplitter.split('<details><summary>Why</summary>\nbody so far');
      expect(kinds(blocks)).assertEqual('details');
      expect(blocks[0].summary).assertEqual('Why');
      expect(blocks[0].text).assertEqual('body so far');
    });

    it('reads nested <details> by tracking depth', 0, () => {
      const blocks = MarkdownSplitter.split('<details>\n<summary>Outer</summary>\n<details><summary>Inner</summary>x</details>\ny\n</details>');
      expect(kinds(blocks)).assertEqual('details');
      expect(blocks[0].summary).assertEqual('Outer');
    });

    it('extracts footnote definitions and numbers references in order', 0, () => {
      const blocks = MarkdownSplitter.split('Text with a note[^b] and another[^a].\n\n[^a]: Second note\n[^b]: First note');
      expect(kinds(blocks)).assertEqual('prose,footnotes');
      // b is mentioned first, so it becomes 1 and a becomes 2.
      expect(blocks[0].text).assertEqual('Text with a note¹ and another².');
      expect(blocks[1].text).assertEqual('1. First note\n2. Second note');
    });

    it('keeps an undefined footnote reference as written', 0, () => {
      const extract = Footnotes.extract('a[^x] b\n\n[^y]: only y');
      expect(extract.text).assertEqual('a[^x] b\n');
      expect(extract.notes).assertEqual('1. only y');
    });

    it('reads a multi-line footnote definition', 0, () => {
      const extract = Footnotes.extract('x[^1]\n\n[^1]: line one\n  line two');
      expect(extract.notes).assertEqual('1. line one line two');
    });

    it('ignores footnote syntax inside a code fence', 0, () => {
      const blocks = MarkdownSplitter.split('```\n[^1]: not a note\n```');
      expect(kinds(blocks)).assertEqual('code');
    });

    it('leaves prose with no footnotes unchanged', 0, () => {
      const extract = Footnotes.extract('just words');
      expect(extract.text).assertEqual('just words');
      expect(extract.notes).assertEqual('');
    });

    it('superscript maps digits', 0, () => {
      expect(Footnotes.superscript(12)).assertEqual('¹²');
      expect(Footnotes.superscript(105)).assertEqual('¹⁰⁵');
    });
  });
}
