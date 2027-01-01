import { describe, it, expect } from '@ohos/hypium';
import {
  AgentChatItem,
  HerdrPR,
  HerdrPrChecks,
  HerdrPrState,
  HerdrRecap,
  HerdrRecapAnswer,
  HerdrRecaps,
  HerdrRecapThrottle,
  Wire
} from '../../main/ets/core/herdr/HerdrModels';

function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

export default function herdrPrRecapTest() {
  describe('HerdrPR', () => {
    it('parses a pull request and its checks', 0, () => {
      const pr = HerdrPR.from(obj(`{"number":812,"url":"https://github.com/o/r/pull/812","title":"Fix","state":"OPEN","draft":false,"branch":"fix","base":"main","checks":"failure","mergeable":"MERGEABLE"}`));
      expect(pr !== undefined).assertTrue();
      expect((pr as HerdrPR).number).assertEqual(812);
      expect((pr as HerdrPR).state).assertEqual(HerdrPrState.Open);
      expect((pr as HerdrPR).checks).assertEqual(HerdrPrChecks.Failure);
      expect((pr as HerdrPR).failing()).assertTrue();
      expect((pr as HerdrPR).canMerge()).assertFalse();
    });

    it('defaults missing fields as iOS does', 0, () => {
      const pr = HerdrPR.from(obj(`{"number":7,"url":"https://example.com/pull/7"}`));
      expect(pr !== undefined).assertTrue();
      expect((pr as HerdrPR).state).assertEqual(HerdrPrState.Open);
      expect((pr as HerdrPR).mergeable).assertEqual('UNKNOWN');
      expect((pr as HerdrPR).checks === undefined).assertTrue();
      expect((pr as HerdrPR).canMerge()).assertTrue();
    });

    it('refuses a row with no number or url', 0, () => {
      expect(HerdrPR.from(obj(`{"url":"https://example.com"}`)) === undefined).assertTrue();
      expect(HerdrPR.from(obj(`{"number":1}`)) === undefined).assertTrue();
    });

    it('offers merge only for an open, ready, conflict-free PR', 0, () => {
      const ready = HerdrPR.from(obj(`{"number":1,"url":"https://e/p/1","checks":"success"}`)) as HerdrPR;
      expect(ready.canMerge()).assertTrue();
      const draft = HerdrPR.from(obj(`{"number":2,"url":"https://e/p/2","draft":true,"checks":"success"}`)) as HerdrPR;
      expect(draft.canMerge()).assertFalse();
      const conflict = HerdrPR.from(obj(`{"number":3,"url":"https://e/p/3","mergeable":"CONFLICTING"}`)) as HerdrPR;
      expect(conflict.canMerge()).assertFalse();
      const pending = HerdrPR.from(obj(`{"number":4,"url":"https://e/p/4","checks":"pending"}`)) as HerdrPR;
      expect(pending.canMerge()).assertFalse();
      expect(pending.failing()).assertFalse();
    });
  });

  describe('HerdrRecap', () => {
    it('parses recaps from the answer and drops malformed rows', 0, () => {
      const answer = HerdrRecapAnswer.from(obj(`{"session_id":"s1","made":true,"recaps":[{"id":"r1","text":" Summary ","after":"m1","ask":" Do it ","time":"2026-12-29T00:00:00Z"},{"id":"r2","text":"","after":"m1"}]}`));
      expect(answer !== undefined).assertTrue();
      expect((answer as HerdrRecapAnswer).sessionID).assertEqual('s1');
      expect((answer as HerdrRecapAnswer).made).assertTrue();
      expect((answer as HerdrRecapAnswer).recaps.length).assertEqual(1);
      const recap = (answer as HerdrRecapAnswer).recaps[0];
      expect(recap.text).assertEqual('Summary');
      expect(recap.ask).assertEqual('Do it');
      expect(recap.time !== undefined).assertTrue();
    });

    it('refuses an error answer or one without a session', 0, () => {
      expect(HerdrRecapAnswer.from(obj(`{"error":"nope","session_id":"s1","recaps":[]}`)) === undefined).assertTrue();
      expect(HerdrRecapAnswer.from(obj(`{"recaps":[]}`)) === undefined).assertTrue();
    });

    it('matches a rewound session id', 0, () => {
      expect(HerdrRecaps.sameSession('s1~a', 's1')).assertTrue();
      expect(HerdrRecaps.sameSession('s1', 's1~b')).assertTrue();
      expect(HerdrRecaps.sameSession('s1~a', 's1~b')).assertTrue();
      expect(HerdrRecaps.sameSession('s1', 's2')).assertFalse();
      expect(HerdrRecaps.sameSession('', 's1')).assertFalse();
      expect(HerdrRecaps.sameSession('s1', undefined)).assertFalse();
    });

    it('places only recaps whose anchor item is loaded and keeps the newest', 0, () => {
      const older = HerdrRecap.from(obj(`{"id":"r1","text":"old","after":"m1","time":"2026-12-28T00:00:00Z"}`)) as HerdrRecap;
      const newer = HerdrRecap.from(obj(`{"id":"r2","text":"new","after":"m1","time":"2026-12-29T00:00:00Z"}`)) as HerdrRecap;
      const missing = HerdrRecap.from(obj(`{"id":"r3","text":"x","after":"gone"}`)) as HerdrRecap;
      const placed = HerdrRecaps.placed([older, newer, missing], ['m1']);
      expect(placed.size).assertEqual(1);
      expect((placed.get('m1') as HerdrRecap).text).assertEqual('new');
    });

    it('builds a chat row with a recap: id that cannot clash with a transcript', 0, () => {
      const recap = HerdrRecap.from(obj(`{"id":"r1","text":"Summary","after":"m1","ask":"Q"}`)) as HerdrRecap;
      const item = AgentChatItem.recap(recap);
      expect(item.id).assertEqual('recap:r1');
      expect(item.kind).assertEqual('recap');
      expect(item.text).assertEqual('Summary');
      expect(item.ask).assertEqual('Q');
    });

    it('throttles one recap ask per pane a minute and one in flight', 0, () => {
      const throttle = new HerdrRecapThrottle(60000);
      expect(throttle.take('p1', 1000)).assertTrue();
      expect(throttle.take('p1', 2000)).assertFalse();
      throttle.done('p1');
      expect(throttle.take('p1', 3000)).assertFalse();
      expect(throttle.take('p1', 61000)).assertTrue();
      expect(throttle.take('p2', 61000)).assertTrue();
    });
  });
}
