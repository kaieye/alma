import { describe, it, expect } from '@ohos/hypium';
import { AgentFileQuote, AgentFileQuoteKind } from '../../main/ets/core/herdr/AgentFileQuote';

/**
 * The `path:line` tile, quote block and mention rules of
 * `ios-native/Alma/Agents/AgentQuote.swift` and Android `agents/AgentQuote.kt`
 * (`AgentFileQuote`), mirrored case for case.
 */
export default function agentFileQuoteTest() {
  describe('AgentFileQuote', () => {
    it('counts 1-based lines and ignores a trailing line break', 0, () => {
      const text = 'one\ntwo\nthree\n';
      expect(AgentFileQuote.linesOf(text, 0, 3)[0]).assertEqual(1);
      expect(AgentFileQuote.linesOf(text, 0, 3)[1]).assertEqual(1);
      expect(AgentFileQuote.linesOf(text, 4, 7)[0]).assertEqual(2);
      expect(AgentFileQuote.linesOf(text, 4, 7)[1]).assertEqual(2);
      expect(AgentFileQuote.linesOf(text, 0, text.length)[0]).assertEqual(1);
      expect(AgentFileQuote.linesOf(text, 0, text.length)[1]).assertEqual(3);
    });

    it('clamps a selection to the text', 0, () => {
      const lines = AgentFileQuote.linesOf('a\nb', -5, 99);
      expect(lines[0]).assertEqual(1);
      expect(lines[1]).assertEqual(2);
      expect(AgentFileQuote.linesOf('a\nb', 2, 1)[0]).assertEqual(2);
    });

    it('names a reference by file and line span', 0, () => {
      const one = new AgentFileQuote(AgentFileQuoteKind.Reference, 'src/NOTES.md', 5, 5, 'x');
      expect(one.place()).assertEqual('src/NOTES.md:5');
      expect(one.tileName()).assertEqual('NOTES.md L5');
      const span = new AgentFileQuote(AgentFileQuoteKind.Reference, 'SKILL.md', 158, 160, 'x');
      expect(span.place()).assertEqual('SKILL.md:158-160');
      expect(span.tileName()).assertEqual('SKILL.md L158-160');
      const bare = new AgentFileQuote(AgentFileQuoteKind.Reference, 'README.md', 0, 0, '');
      expect(bare.place()).assertEqual('README.md');
      expect(bare.tileName()).assertEqual('README.md');
    });

    it('quotes the passage with its place underneath', 0, () => {
      const quote = new AgentFileQuote(AgentFileQuoteKind.Quote, 'NOTES.md', 3, 4, '  keep this  ');
      expect(quote.quoteText()).assertEqual('keep this\n\n— NOTES.md:3-4');
    });

    it('mentions a file or folder with one trailing space', 0, () => {
      expect(AgentFileQuote.mention('src/a.ts', false).place()).assertEqual('src/a.ts');
      expect(AgentFileQuote.mention('src', true).place()).assertEqual('src/');
      expect(AgentFileQuote.mention('src/', true).place()).assertEqual('src/');
      expect(AgentFileQuote.mentioning('src/a.ts', 'look at')).assertEqual('look at @src/a.ts ');
      expect(AgentFileQuote.mentioning('src/a.ts', '')).assertEqual('@src/a.ts ');
      expect(AgentFileQuote.mentioning('my dir/a.ts', 'look')).assertEqual('look @"my dir/a.ts" ');
      expect(AgentFileQuote.mentioning('a.ts', 'look ')).assertEqual('look @a.ts ');
    });
  });
}
