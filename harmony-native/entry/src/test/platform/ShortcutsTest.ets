import { describe, it, expect } from '@ohos/hypium';
import { Want } from '@kit.AbilityKit';
import { Shortcuts } from '../../main/ets/platform/Shortcuts';
import { PendingShortcut, widgetShortcutAction } from '../../main/ets/platform/DeepLink';
import { IncomingShare } from '../../main/ets/platform/ShareInbox';

export default function shortcutsTest() {
  describe('Shortcuts', () => {
    it('routes the Personal Chat shortcut action', 0, () => {
      const want = { parameters: { almaShortcut: 'personalChat' } } as Want;
      expect(Shortcuts.action(want)).assertEqual('personalChat');
    });

    it('ignores unknown and non-string shortcut actions', 0, () => {
      const unknown = { parameters: { almaShortcut: 'personal' } } as Want;
      const nonString = { parameters: { almaShortcut: 1 } } as Want;
      expect(Shortcuts.action(unknown) === undefined).assertTrue();
      expect(Shortcuts.action(nonString) === undefined).assertTrue();
    });

    it('parses the four Home Screen widget routes like Android AlmaWidgetRoute', 0, () => {
      expect(widgetShortcutAction('alma://widget/new-chat')).assertEqual('newChat');
      expect(widgetShortcutAction('alma://widget/personal?source=home')).assertEqual('personalChat');
      expect(widgetShortcutAction('alma://widget/voice#now')).assertEqual('voiceChat');
      expect(widgetShortcutAction('ALMA://WIDGET/AGENTS/')).assertEqual('agents');
    });

    it('rejects other widget routes and schemes', 0, () => {
      expect(widgetShortcutAction('alma://thread/123') === undefined).assertTrue();
      expect(widgetShortcutAction('alma://widget/') === undefined).assertTrue();
      expect(widgetShortcutAction('alma://widget/unknown') === undefined).assertTrue();
      expect(widgetShortcutAction('alma://widget/new-chat/extra') === undefined).assertTrue();
      expect(widgetShortcutAction('https://alma.now/widget/new-chat') === undefined).assertTrue();
    });

    it('drops a shortcut after the Android 30 s window', 0, () => {
      const pending = new PendingShortcut('voiceChat', 1000);
      expect(pending.expired(31000)).assertFalse();
      expect(pending.expired(31001)).assertTrue();
    });

    it('drops an unplaced share after the Android 10 min window', 0, () => {
      const fresh = new IncomingShare(1000);
      expect(fresh.expired(601000)).assertFalse();
      expect(fresh.expired(601001)).assertTrue();
    });
  });
}
