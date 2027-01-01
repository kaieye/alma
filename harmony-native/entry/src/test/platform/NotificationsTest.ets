import { describe, it, expect } from '@ohos/hypium';
import { Notifications } from '../../main/ets/platform/Notifications';

/**
 * Notification copy rules (ported from Android's PushNotifications.kt):
 * clamped title/body, one collapse key per chat and kind, and the empty
 * reply/question fallbacks.
 */
export default function notificationsTest() {
  describe('Notifications', () => {
    it('clamps text and collapses whitespace', 0, () => {
      const long = 'word '.repeat(100);
      const out = Notifications.clamp(long, 40);
      expect(out.length <= 40).assertTrue();
      expect(out.charAt(out.length - 1)).assertEqual('…');
      expect(Notifications.clamp('  a\n  b  ', 80)).assertEqual('a b');
    });

    it('makes one collapse key per kind and chat, with a stable id', 0, () => {
      expect(Notifications.collapseKey('reply', 't1')).assertEqual('reply:t1');
      expect(Notifications.idFor('reply:t1')).assertEqual(Notifications.idFor('reply:t1'));
      expect(Notifications.idFor('reply:t1') >= 0).assertTrue();
    });

    it('a reply notification has the chat title and the reply, else "Reply finished"', 0, () => {
      const a = Notifications.replyContent('Planner', 'All done.');
      expect(a.title).assertEqual('Planner');
      expect(a.text).assertEqual('All done.');
      const b = Notifications.replyContent('', '');
      expect(b.title).assertEqual('Alma');
      expect(b.text).assertEqual('Reply finished');
    });

    it('a question notification joins header and question, else the fallback', 0, () => {
      const a = Notifications.questionContent('Planner', 'Which branch', 'main or dev?');
      expect(a.title).assertEqual('Planner');
      expect(a.text).assertEqual('Which branch — main or dev?');
      const b = Notifications.questionContent('', '', '');
      expect(b.title).assertEqual('Alma');
      expect(b.text).assertEqual('Alma has a question for you');
    });

    it('an approval notification joins title and detail, else the fallback', 0, () => {
      const a = Notifications.approvalContent('Planner', 'Allow Bash Command?', 'rm -rf build');
      expect(a.title).assertEqual('Planner');
      expect(a.text).assertEqual('Allow Bash Command? — rm -rf build');
      const b = Notifications.approvalContent('', '', '');
      expect(b.text).assertEqual('Alma needs your OK');
    });
  });
}
