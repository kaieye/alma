import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { DeepLink } from '../platform/DeepLink';
import { Notifications } from '../platform/Notifications';
import { WindowChrome } from '../platform/WindowChrome';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';
import { ShareInbox } from '../platform/ShareInbox';
import { Shortcuts } from '../platform/Shortcuts';
import { HarmonyPush } from '../platform/HarmonyPush';
import { LocalASRMemory } from '../core/speech/LocalASR';

const DOMAIN: number = 0x0000;
const TAG: string = 'AlmaHarmony';
const SHARE_ACTION: string = 'ohos.want.action.sendData';
const NOTIFICATION_REPLY_ACTION: string = 'me.yetone.alma.notification.reply';
const NOTIFICATION_REPLY_THREAD: string = 'alma.notification.threadId';
const NOTIFICATION_REPLY_TEXT: string = 'alma.notification.replyText';

/**
 * The single UIAbility of the Alma HarmonyOS client.
 *
 * It owns nothing but the window lifecycle: app wiring lives in
 * `app/Dependencies.ets` and the view tree starts at `app/AppShell.ets`,
 * so a page never reaches for a long-lived connection itself.
 */
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onCreate');
    HarmonyPush.start(this);
    this.acceptWant(want);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onDestroy');
    HarmonyPush.stop();
  }

  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    if (level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_LOW ||
      level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL) {
      // ASR workers own their models for one dictation and terminate on
      // finish/cancel/error. There is no idle recognizer cache to evict.
      LocalASRMemory.releaseIdle();
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    void this.loadWindowContent(windowStage);
  }

  /** Establish edge-to-edge geometry before Index takes its first measure. */
  private async loadWindowContent(windowStage: window.WindowStage): Promise<void> {
    // The saved appearance decides the bar icons, loaded first so a
    // dark-saved app does not flash dark-on-dark bars.
    try {
      await SettingsStore.load(this.context);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'Could not read the appearance preferences');
    }
    await WindowChrome.install(windowStage, SettingsStore.isDark(systemDark(this.context)));
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'Succeeded in loading the content');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onForeground');
    AppStorage.setOrCreate('alma.foreground', true);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.acceptWant(want);
  }

  /** Routes system share, shortcut, notification, and link entries. */
  private acceptWant(want: Want): void {
    if (want.action === SHARE_ACTION) {
      // Share Kit URIs are temporary grants, so copy their bytes before the
      // incoming share UI has a chance to wait for a host connection.
      ShareInbox.accept(want);
      return;
    }
    if (want.action === NOTIFICATION_REPLY_ACTION) {
      const thread = want.parameters?.[NOTIFICATION_REPLY_THREAD];
      const text = want.parameters?.[NOTIFICATION_REPLY_TEXT];
      if (typeof thread === 'string' && typeof text === 'string') {
        DeepLink.acceptNotificationReply(thread, text);
      }
      return;
    }
    if (want.action === Notifications.HERDR_WANT_ACTION) {
      const action = want.parameters?.[Notifications.HERDR_ACTION_KEY];
      const pane = want.parameters?.[Notifications.HERDR_PANE_KEY];
      const host = want.parameters?.[Notifications.HERDR_HOST_KEY];
      const screen = want.parameters?.[Notifications.HERDR_SCREEN_KEY];
      const text = want.parameters?.[Notifications.HERDR_REPLY_INPUT];
      if (typeof action === 'string' && typeof pane === 'string') {
        DeepLink.acceptHerdrNotificationAction(action, pane,
          typeof host === 'string' ? host : '',
          typeof screen === 'string' ? screen : '',
          typeof text === 'string' ? text : '');
      }
      return;
    }
    if (want.action === Notifications.APPROVAL_WANT_ACTION) {
      const pairing = want.parameters?.[Notifications.APPROVAL_PAIRING_KEY];
      const host = want.parameters?.[Notifications.APPROVAL_HOST_KEY];
      const request = want.parameters?.[Notifications.APPROVAL_REQUEST_KEY];
      const decision = want.parameters?.[Notifications.APPROVAL_DECISION_KEY];
      const identity = want.parameters?.[Notifications.APPROVAL_IDENTITY_KEY];
      if (typeof pairing === 'string' && typeof host === 'string' &&
        typeof request === 'string' && typeof decision === 'string' && typeof identity === 'string') {
        DeepLink.acceptApprovalNotificationAction(pairing, host, request, decision, identity);
      }
      return;
    }
    // Push Kit passes clickAction.data as Want parameters on cold and warm
    // starts. The shell waits for the referenced paired host to connect.
    if (DeepLink.acceptRemotePush(want.parameters as Record<string, Object> | undefined)) {
      return;
    }
    const shortcut = Shortcuts.action(want);
    if (shortcut !== undefined) {
      DeepLink.acceptShortcut(shortcut);
      return;
    }
    // A pairing or conversation link opened the app. Keep it until the shell
    // is up and can ask for confirmation or open the requested conversation.
    DeepLink.accept(want.uri);
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onBackground');
    AppStorage.setOrCreate('alma.foreground', false);
  }
}
