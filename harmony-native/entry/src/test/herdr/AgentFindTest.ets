import { describe, it, expect } from '@ohos/hypium';
import { AgentFind } from '../../main/ets/core/herdr/AgentFind';
import { AgentChatItem } from '../../main/ets/core/herdr/HerdrModels';

function item(id: string, kind: string, text: string): AgentChatItem {
  const it = new AgentChatItem();
  it.id = id;
  it.kind = kind;
  it.text = text;
  return it;
}

export default function agentFindTest() {
  describe('AgentFind', () => {
    it('folds accents, case and curly quotes', 0, () => {
      expect(AgentFind.fold('Café')).assertEqual('cafe');
      expect(AgentFind.fold('DON’T')).assertEqual("don't");
      expect(AgentFind.fold('“quoted”')).assertEqual('"quoted"');
    });

    it('finds every nonoverlapping match in original ranges', 0, () => {
      const ranges = AgentFind.ranges('ab', 'abABab');
      expect(ranges.length).assertEqual(3);
      expect(ranges[0].start).assertEqual(0);
      expect(ranges[2].start).assertEqual(4);
    });

    it('maps an accented word back to its source span', 0, () => {
      const text = 'a café here';
      const ranges = AgentFind.ranges('cafe', text);
      expect(ranges.length).assertEqual(1);
      expect(text.substring(ranges[0].start, ranges[0].start + ranges[0].length)).assertEqual('café');
    });

    it('ignores an empty query or empty text', 0, () => {
      expect(AgentFind.ranges('   ', 'text').length).assertEqual(0);
      expect(AgentFind.ranges('x', '').length).assertEqual(0);
    });

    it('finds hits in user and assistant text but not in tools or notices', 0, () => {
      const items: AgentChatItem[] = [
        item('m1', 'user', 'hello there'),
        item('m2', 'tool', 'hello'),
        item('m3', 'assistant', 'say hello again'),
        item('m4', 'notice', 'hello')
      ];
      const hits = AgentFind.hits('hello', items);
      expect(hits.length).assertEqual(2);
      expect(hits[0].itemID).assertEqual('m1');
      expect(hits[1].itemID).assertEqual('m3');
    });

    it('counts occurrences per line and carries the line offset', 0, () => {
      const items: AgentChatItem[] = [item('m1', 'assistant', 'x hello y\nhello hello')];
      const hits = AgentFind.hits('hello', items);
      expect(hits.length).assertEqual(3);
      expect(hits[0].occurrence).assertEqual(0);
      expect(hits[1].occurrence).assertEqual(0);
      expect(hits[2].occurrence).assertEqual(1);
      expect(hits[1].start).assertEqual(10);
    });

    it('splits text into marked segments and marks only the current hit', 0, () => {
      const segments = AgentFind.segments('one two one', 'one', 8, 3);
      expect(segments.length).assertEqual(3);
      expect(segments[0].text).assertEqual('one');
      expect(segments[0].marked).assertTrue();
      expect(segments[0].current).assertFalse();
      expect(segments[1].text).assertEqual(' two ');
      expect(segments[2].marked).assertTrue();
      expect(segments[2].current).assertTrue();
    });

    it('returns the whole text when nothing matches', 0, () => {
      const segments = AgentFind.segments('nothing', 'zzz', 0, 0);
      expect(segments.length).assertEqual(1);
      expect(segments[0].marked).assertFalse();
    });
  });
}
