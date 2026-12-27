import { describe, it, expect } from '@ohos/hypium';
import { ChatTextStream, StreamTextPart } from '../../main/ets/core/chat/ChatTextStream';

function part(index: number, text: string, reasoning: boolean = false): StreamTextPart {
  const part = new StreamTextPart();
  part.index = index;
  part.text = text;
  part.reasoning = reasoning;
  return part;
}

function batch(raw: string): Object[] {
  return JSON.parse(raw) as Object[];
}

export default function chatTextStreamTest() {
  describe('ChatTextStream', () => {
    it('drains a gap when its missing delta arrives, without applying a duplicate', 0, () => {
      const stream = new ChatTextStream();
      stream.seed([part(0, 'A')], 'turn', 1);
      stream.apply(batch('[{"type":"text_append","seq":3,"partIndex":0,"text":"C"}]'));
      expect(stream.hasGap()).assertTrue();
      expect(stream.textParts()[0].text).assertEqual('A');
      stream.apply(batch('[{"type":"text_append","seq":2,"partIndex":0,"text":"B"},{"type":"text_append","seq":3,"partIndex":0,"text":"C"}]'));
      expect(stream.hasGap()).assertFalse();
      expect(stream.textParts()[0].text).assertEqual('ABC');
      expect(stream.watermark()).assertEqual(3);
    });

    it('uses a watermarked snapshot to fill a missing chunk and drain newer fragments', 0, () => {
      const stream = new ChatTextStream();
      stream.seed([part(0, 'A')], 'turn', 1);
      stream.apply(batch('[{"type":"text_append","seq":4,"partIndex":0,"text":"D"}]'));
      expect(stream.seed([part(0, 'ABC')], 'turn', 3)).assertTrue();
      expect(stream.seed([part(0, 'AB')], 'turn', 2)).assertFalse();
      expect(stream.textParts()[0].text).assertEqual('ABCD');
      expect(stream.hasGap()).assertFalse();
    });

    it('keeps reasoning separate and counts non-text in-band sequence positions', 0, () => {
      const stream = new ChatTextStream();
      stream.seed([part(0, 'Think', true)], 'turn', 1);
      stream.apply(batch('[{"type":"text_append","seq":2,"partIndex":0,"text":"ing"},'
        + '{"type":"part_update","seq":3,"partIndex":1},'
        + '{"type":"part_add","seq":4,"partIndex":2,"part":{"type":"text","text":"Reply"}},'
        + '{"type":"text_append","seq":5,"partIndex":2,"text":"."}]'));
      expect(stream.textParts()[0].text).assertEqual('Thinking');
      expect(stream.textParts()[0].reasoning).assertTrue();
      expect(stream.textParts()[1].text).assertEqual('Reply.');
      expect(stream.hasGap()).assertFalse();
    });

    it('rejects the retired epoch and a late fragment after the final snapshot', 0, () => {
      const stream = new ChatTextStream();
      stream.seed([part(0, 'Old')], 'old', 1);
      stream.seed([part(0, 'New')], 'new', 1);
      expect(stream.seed([part(0, 'Old')], 'old', 9)).assertFalse();
      stream.apply(batch('[{"type":"text_append","seq":2,"streamEpoch":"old","text":" stale"}]'));
      stream.finish([part(0, 'New reply.')]);
      stream.apply(batch('[{"type":"text_append","seq":2,"streamEpoch":"new","text":" reply."}]'));
      expect(stream.textParts()[0].text).assertEqual('New reply.');
    });
  });
}
