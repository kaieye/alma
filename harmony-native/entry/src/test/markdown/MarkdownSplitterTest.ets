import { describe, it, expect } from '@ohos/hypium';
import { MarkdownSplitter, BlockKind, MarkdownBlock } from '../../main/ets/core/markdown/MarkdownSplitter';

/**
 * The block splitter's contract, from the behaviour the iOS/Android renderers
 * rely on: prose and fenced code split apart, a fence that has not closed yet
 * is still code, and blank lines inside a fence never split it.
 */
function kinds(blocks: MarkdownBlock[]): string {
  const out: string[] = [];
  for (const b of blocks) {
    out.push(b.kind === BlockKind.Code ? 'code'
      : b.kind === BlockKind.List ? 'list'
        : b.kind === BlockKind.Table ? 'table' : 'prose');
  }
  return out.join(',');
}

export default function markdownSplitterTest() {
  describe('MarkdownSplitter', () => {
    it('splits prose around a fenced code block', 0, () => {
      const blocks = MarkdownSplitter.split('Hello\n\n```ts\nconst a = 1;\n```\n\nBye');
      expect(kinds(blocks)).assertEqual('prose,code,prose');
      expect(blocks[1].text).assertEqual('const a = 1;');
      expect(blocks[1].language).assertEqual('ts');
    });

    it('keeps a blank line inside a fence inside the code', 0, () => {
      const blocks = MarkdownSplitter.split('```\nline1\n\nline2\n```');
      expect(kinds(blocks)).assertEqual('code');
      expect(blocks[0].text).assertEqual('line1\n\nline2');
    });

    it('treats an unclosed fence as code (streaming)', 0, () => {
      // While the reply streams, the closing ``` has not arrived yet.
      const blocks = MarkdownSplitter.split('Here:\n\n```python\nprint(1)');
      expect(kinds(blocks)).assertEqual('prose,code');
      expect(blocks[1].text).assertEqual('print(1)');
      expect(blocks[1].language).assertEqual('python');
    });

    it('keeps an empty code block', 0, () => {
      const blocks = MarkdownSplitter.split('```\n```');
      expect(kinds(blocks)).assertEqual('code');
      expect(blocks[0].text).assertEqual('');
    });

    it('treats tilde fences the same way', 0, () => {
      const blocks = MarkdownSplitter.split('~~~js\nlet x;\n~~~');
      expect(kinds(blocks)).assertEqual('code');
      expect(blocks[0].language).assertEqual('js');
    });

    it('normalises Windows line endings', 0, () => {
      const blocks = MarkdownSplitter.split('a\r\n\r\n```\r\ncode\r\n```');
      expect(kinds(blocks)).assertEqual('prose,code');
      expect(blocks[1].text).assertEqual('code');
    });

    it('splits paragraphs on blank lines', 0, () => {
      const blocks = MarkdownSplitter.split('one\n\ntwo\n\nthree');
      expect(kinds(blocks)).assertEqual('prose,prose,prose');
      expect(blocks[1].text).assertEqual('two');
    });

    it('keeps a single paragraph with internal newlines', 0, () => {
      const blocks = MarkdownSplitter.split('line1\nline2\nline3');
      expect(kinds(blocks)).assertEqual('prose');
      expect(blocks[0].text).assertEqual('line1\nline2\nline3');
    });

    it('drops leading and trailing blank lines', 0, () => {
      const blocks = MarkdownSplitter.split('\n\nhello\n\n');
      expect(blocks.length).assertEqual(1);
      expect(blocks[0].text).assertEqual('hello');
    });

    it('returns nothing for empty text', 0, () => {
      expect(MarkdownSplitter.split('').length).assertEqual(0);
      expect(MarkdownSplitter.split('   \n\n  ').length).assertEqual(0);
    });

    it('reads a bullet list as a list block', 0, () => {
      const blocks = MarkdownSplitter.split('- one\n- two\n- three');
      expect(blocks.length).assertEqual(1);
      expect(blocks[0].kind === BlockKind.List).assertTrue();
      expect(blocks[0].text).assertEqual('- one\n- two\n- three');
    });

    it('reads an ordered list as a list block', 0, () => {
      const blocks = MarkdownSplitter.split('1. first\n2. second');
      expect(blocks.length).assertEqual(1);
      expect(blocks[0].kind === BlockKind.List).assertTrue();
    });

    it('a list ends at a blank line and prose follows', 0, () => {
      const blocks = MarkdownSplitter.split('- one\n- two\n\nAfter the list.');
      expect(kinds(blocks)).assertEqual('list,prose');
      expect(blocks[1].text).assertEqual('After the list.');
    });

    it('a list ends at a non-item line', 0, () => {
      const blocks = MarkdownSplitter.split('- one\nnot an item');
      expect(kinds(blocks)).assertEqual('list,prose');
      expect(blocks[0].text).assertEqual('- one');
      expect(blocks[1].text).assertEqual('not an item');
    });

    it('reads a GFM table as a table block', 0, () => {
      const blocks = MarkdownSplitter.split('| a | b |\n|---|---|\n| 1 | 2 |');
      expect(blocks.length).assertEqual(1);
      expect(blocks[0].kind === BlockKind.Table).assertTrue();
    });

    it('a table block splits the prose around it', 0, () => {
      const blocks = MarkdownSplitter.split('Before\n\n| a |\n|---|\n| 1 |\n\nAfter');
      expect(kinds(blocks)).assertEqual('prose,table,prose');
    });

    it('plainText joins the blocks', 0, () => {
      const text = MarkdownSplitter.plainText('Hello\n\n```\ncode\n```');
      expect(text).assertEqual('Hello\n\ncode');
    });
  });
}
