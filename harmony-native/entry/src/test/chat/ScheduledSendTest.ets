import { describe, it, expect } from '@ohos/hypium';
import { ScheduledSend } from '../../main/ets/core/chat/ScheduledSend';
import { ThreadSummary } from '../../main/ets/core/networking/AlmaApi';
import { Wire } from '../../main/ets/core/herdr/HerdrModels';

function object(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

export default function scheduledSendTest() {
  describe('scheduled send model', () => {
    it('parses a valid host value and rejects empty or invalid values', 0, () => {
      const send = ScheduledSend.from(object('{"text":"Continue","at":1800000000000}'));
      expect(send?.text).assertEqual('Continue');
      expect(send?.at).assertEqual(1800000000000);
      expect(ScheduledSend.from(object('{"text":"  ","at":1800000000000}')) === undefined)
        .assertTrue();
      expect(ScheduledSend.from(object('{"text":"Continue","at":"later"}')) === undefined)
        .assertTrue();
      expect(ScheduledSend.from(undefined) === undefined).assertTrue();
    });

    it('reads thread metadata and keeps it in a copied summary', 0, () => {
      const raw = object('{"id":"thread-1","metadata":{"scheduledSend":{"text":"Continue","at":1800000000000}}}');
      const thread = ThreadSummary.from(raw);
      expect(thread?.scheduledSend?.text).assertEqual('Continue');
      const copy = thread?.copy();
      expect(copy?.scheduledSend?.at).assertEqual(1800000000000);
      expect(copy?.scheduledSend === thread?.scheduledSend).assertFalse();
    });

    it('builds the host route and PUT body without changing the milliseconds contract', 0, () => {
      expect(ScheduledSend.path('thread/a b')).assertEqual('/api/threads/thread%2Fa%20b/scheduled-send');
      const body = ScheduledSend.requestBody('Continue', 1800000000000);
      expect(body['text']).assertEqual('Continue');
      expect(body['at']).assertEqual(1800000000000);
    });

    it('keeps picked times within the server’s 30-day window and in the future', 0, () => {
      const now = 1800000000000;
      expect(ScheduledSend.pickerTime(now - 10, now)).assertEqual(now + 60000);
      expect(ScheduledSend.pickerTime(now + ScheduledSend.MAX_AHEAD_MS + 1, now))
        .assertEqual(now + ScheduledSend.MAX_AHEAD_MS);
    });
  });
}
