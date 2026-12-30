import { describe, it, expect } from '@ohos/hypium';
import { ReplyTo, Cite } from '../../main/ets/core/chat/MessageReply';
import { OutboxEntry, SendAttempt, SendDecision, SendOutbox } from '../../main/ets/core/chat/SendOutbox';

export default function sendOutboxTest() {
  describe('SendOutbox', () => {
    it('restores the same send identity, text, model, effort and quote after restart', 0, () => {
      const reply = ReplyTo.build('message-1', 'thread-1', 'assistant', 'Original reply')!;
      reply.cite = Cite.build('message-1', 'thread-1', 'Quoted passage');
      const entry = new OutboxEntry('optimistic-first', '再试一次\nplease', 100, 'model-id', 'high', reply);
      const restored = SendOutbox.decode(SendOutbox.encode([entry]), 1000)[0];
      expect(restored.id).assertEqual(entry.id);
      expect(restored.text).assertEqual(entry.text);
      expect(restored.model).assertEqual('model-id');
      expect(restored.effort).assertEqual('high');
      expect(restored.reply?.cite?.text).assertEqual('Quoted passage');
    });

    it('keeps the outbox separate for each host and thread', 0, () => {
      const first = SendOutbox.scope('host-a', 'thread-1');
      expect(first === SendOutbox.scope('host-b', 'thread-1')).assertFalse();
      expect(first === SendOutbox.scope('host-a', 'thread-2')).assertFalse();
      expect(SendOutbox.scope('host/a', 'thread/1')).assertEqual('host-host%2Fa/thread-thread%2F1.json');
      expect(SendOutbox.scope('', 'thread-1')).assertEqual('');
    });

    it('ignores expired, malformed and attachment-only records', 0, () => {
      expect(SendOutbox.decode('{ broken json').length).assertEqual(0);
      const restored = SendOutbox.decode('[null, {"id":"optimistic-wrong","text":9,"at":42}]', 100);
      expect(restored.length).assertEqual(0);
      const entry = new OutboxEntry('optimistic-old', 'Old send', 100, '', '', undefined);
      const image = new OutboxEntry('optimistic-photo', '', 100, '', '', undefined);
      expect(SendOutbox.decode(SendOutbox.encode([entry, image]), 100).length).assertEqual(1);
      expect(SendOutbox.decode(SendOutbox.encode([entry]), 100 + 7 * 24 * 60 * 60 * 1000).length).assertEqual(0);
    });

    it('does not resend a healthy socket send when a snapshot has not caught up', 0, () => {
      const attempt = new SendAttempt();
      attempt.wrote(1, 1000);
      expect(attempt.checkAfter).assertEqual(16000);
      expect(attempt.settle(2000, 1, 1, 3000)).assertEqual(SendDecision.Keep);
      expect(attempt.settle(6000, 1, 1, 6000)).assertEqual(SendDecision.Recheck);
      expect(attempt.settle(21000, 1, 1, 21000)).assertEqual(SendDecision.Recheck);
      expect(attempt.settle(36000, 1, 1, 36000)).assertEqual(SendDecision.Recheck);
      expect(attempt.settle(51000, 1, 1, 51000)).assertEqual(SendDecision.WaitForEcho);
      expect(attempt.checkAfter).assertEqual(0);
    });

    it('waits for a fresh snapshot on the replacement socket before resending', 0, () => {
      const attempt = new SendAttempt();
      attempt.wrote(1, 1000);
      expect(attempt.settle(2000, 1, 2, 7000)).assertEqual(SendDecision.Keep);
      expect(attempt.settle(2000, 2, 2, 2100)).assertEqual(SendDecision.Recheck);
      expect(attempt.checkAfter).assertEqual(6000);
      expect(attempt.settle(6000, 2, 2, 7000)).assertEqual(SendDecision.Resend);
      expect(attempt.settle(6000, 2, 0, 7000)).assertEqual(SendDecision.Keep);
    });

    it('stops automatic delivery after two resends across broken sessions', 0, () => {
      const attempt = new SendAttempt();
      attempt.wrote(1, 1000);
      expect(attempt.settle(6000, 2, 2, 6000)).assertEqual(SendDecision.Resend);
      attempt.resends += 1;
      attempt.wrote(2, 6000);
      expect(attempt.settle(11000, 3, 3, 11000)).assertEqual(SendDecision.Resend);
      attempt.resends += 1;
      attempt.wrote(3, 11000);
      expect(attempt.settle(16000, 4, 4, 16000)).assertEqual(SendDecision.ShowRetry);
    });
  });
}
