import { describe, it, expect } from '@ohos/hypium';
import { SpeechText } from '../../main/ets/core/speech/SpeechText';

/**
 * SpeechText: markdown as a voice says it, and the sentence pieces the reader
 * speaks (ported from Android's `SpeechText` in `VoiceOut.kt`, the same rules
 * as iOS's `VoiceOut.swift`).
 */
export default function speechTextTest() {
  describe('SpeechText.spoken', () => {
    it('drops code fences, URLs, images and markup', 0, () => {
      const md = '# Title\n\nSee [the doc](https://example.com/x) and ![img](https://x/y.png).\n\n```js\nconst a = 1;\n```\n\n- item one\n> quote';
      const said = SpeechText.spoken(md);
      expect(said.indexOf('const a') === -1).assertTrue();
      expect(said.indexOf('https://') === -1).assertTrue();
      expect(said.indexOf('#') === -1).assertTrue();
      expect(said.indexOf('the doc') >= 0).assertTrue();
      expect(said.indexOf('item one') >= 0).assertTrue();
      expect(said.indexOf('quote') >= 0).assertTrue();
    });

    it('turns a table into words, not pipes', 0, () => {
      const said = SpeechText.spoken('| a | b |\n|---|---|\n| 1 | 2 |');
      expect(said.indexOf('|') === -1).assertTrue();
      expect(said.indexOf('---') === -1).assertTrue();
      expect(said.indexOf('a') >= 0).assertTrue();
    });

    it('removes emphasis markers and collapses spaces', 0, () => {
      expect(SpeechText.spoken('**bold** and *it* and ~~gone~~')).assertEqual('bold and it and gone');
    });
  });

  describe('SpeechText.sentences', () => {
    it('splits on sentence enders and newlines, keeping 3.14 whole', 0, () => {
      const s = SpeechText.sentences('Hello world. Pi is 3.14 today! Next\nline two。还有一句。');
      expect(s.length).assertEqual(5);
      expect(s[0]).assertEqual('Hello world.');
      expect(s[1]).assertEqual('Pi is 3.14 today!');
      expect(s[2]).assertEqual('Next');
      expect(s[3]).assertEqual('line two。');
      expect(s[4]).assertEqual('还有一句。');
    });

    it('keeps closing quotes and doubled enders with the sentence', 0, () => {
      const s = SpeechText.sentences('“真的吗？！”他说。好……');
      expect(s[0]).assertEqual('“真的吗？！”');
      expect(s[1]).assertEqual('他说。');
    });
  });

  describe('SpeechText.chunks', () => {
    it('cuts a long Chinese sentence at a comma near the limit', 0, () => {
      const text = '这是一句很长很长的话，'.repeat(5) + '结束。';
      const chunks = SpeechText.chunks(text);
      expect(chunks.length > 1).assertTrue();
      for (const c of chunks) {
        expect(c.length <= 30).assertTrue();
      }
      expect(chunks.join('')).assertEqual(text);
    });

    it('keeps a short sentence whole and drops punctuation-only pieces into the prior one', 0, () => {
      const chunks = SpeechText.chunks('Hello. ……');
      expect(chunks.length).assertEqual(1);
      expect(chunks[0]).assertEqual('Hello.……');
    });
  });

  describe('SpeechText.language', () => {
    it('picks zh-CN for Han, ja-JP for kana, en-US for Latin', 0, () => {
      expect(SpeechText.language('你好世界')).assertEqual('zh-CN');
      expect(SpeechText.language('こんにちは')).assertEqual('ja-JP');
      expect(SpeechText.language('Hello there')).assertEqual('en-US');
    });
  });
}
