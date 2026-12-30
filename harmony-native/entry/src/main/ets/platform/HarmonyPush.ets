import { bundleManager, UIAbility } from '@kit.AbilityKit';
import { pushCommon, pushService } from '@kit.PushKit';
import { Logger } from './Logger';

/** Push Kit token lifecycle, kept outside the page tree. */
export class HarmonyPush {
  private static started: boolean = false;
  private static current: string = '';
  private static version: string = '';
  private static listeners: Array<(token: string) => void> = [];
  private static messageListeners: Array<(data: string) => void> = [];
  private static pendingMessages: string[] = [];
  private static messageRegistered: boolean = false;
  private static ability: UIAbility | undefined = undefined;

  private static readonly tokenUpdate = (token: string): void => {
    HarmonyPush.accept(token);
  };

  private static readonly receiveMessage = (payload: pushCommon.PushPayload): void => {
    const data = payload.data;
    if (data.length === 0) return;
    if (HarmonyPush.messageListeners.length === 0) {
      HarmonyPush.pendingMessages.push(data);
      if (HarmonyPush.pendingMessages.length > 8) HarmonyPush.pendingMessages.splice(0, 1);
      return;
    }
    for (const listener of HarmonyPush.messageListeners.slice()) listener(data);
  };

  /** Call once from EntryAbility. A current token is refreshed on each launch. */
  static start(ability: UIAbility): void {
    if (HarmonyPush.started) return;
    HarmonyPush.started = true;
    HarmonyPush.ability = ability;
    try {
      pushService.on('tokenUpdate', ability, HarmonyPush.tokenUpdate);
    } catch (e) {
      Logger.warn(`Push Kit token listener could not start: ${JSON.stringify(e)}`);
    }
    if (!HarmonyPush.messageRegistered) {
      try {
        pushService.receiveMessage('DEFAULT', ability, HarmonyPush.receiveMessage);
        HarmonyPush.messageRegistered = true;
      } catch (e) {
        Logger.warn(`Push Kit message listener could not start: ${JSON.stringify(e)}`);
      }
    }
    HarmonyPush.refresh();
  }

  static stop(): void {
    if (!HarmonyPush.started) return;
    HarmonyPush.started = false;
    try {
      pushService.off('tokenUpdate', HarmonyPush.tokenUpdate);
    } catch (e) {
      Logger.warn(`Push Kit token listener could not stop: ${JSON.stringify(e)}`);
    }
    HarmonyPush.ability = undefined;
  }

  /** The token is memory-only; Push Kit returns the current value at launch. */
  static token(): string {
    return HarmonyPush.current;
  }

  /** The version string displayed for paired devices by the host. */
  static async appVersion(): Promise<string> {
    if (HarmonyPush.version.length > 0) return HarmonyPush.version;
    try {
      const info = await bundleManager.getBundleInfoForSelf(0);
      HarmonyPush.version = `${info.versionName} (${info.versionCode})`;
    } catch (e) {
      Logger.warn(`app version unavailable for push registration: ${JSON.stringify(e)}`);
    }
    return HarmonyPush.version;
  }

  static onToken(listener: (token: string) => void): () => void {
    HarmonyPush.listeners.push(listener);
    if (HarmonyPush.current.length > 0) listener(HarmonyPush.current);
    return () => {
      const at = HarmonyPush.listeners.indexOf(listener);
      if (at >= 0) HarmonyPush.listeners.splice(at, 1);
    };
  }

  /** Foreground notification messages; tap routing remains owned by DeepLink. */
  static onMessage(listener: (data: string) => void): () => void {
    HarmonyPush.messageListeners.push(listener);
    const pending = HarmonyPush.pendingMessages;
    HarmonyPush.pendingMessages = [];
    for (const data of pending) listener(data);
    return () => {
      const at = HarmonyPush.messageListeners.indexOf(listener);
      if (at >= 0) HarmonyPush.messageListeners.splice(at, 1);
    };
  }

  private static async refresh(): Promise<void> {
    try {
      const token = await pushService.getToken();
      HarmonyPush.accept(token);
    } catch (e) {
      // Push Kit is only available after AppGallery Connect has enabled it;
      // the app remains usable and keeps its live socket notifications.
      Logger.info(`Push Kit token unavailable: ${JSON.stringify(e)}`);
    }
  }

  private static accept(token: string): void {
    if (token.length === 0 || HarmonyPush.current === token) return;
    HarmonyPush.current = token;
    Logger.info('Push Kit token received');
    for (const listener of HarmonyPush.listeners.slice()) listener(token);
  }
}
