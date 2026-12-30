import { liveViewManager } from '@kit.LiveViewKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { Logger } from './Logger';
import { Notifications } from './Notifications';

/**
 * Foreground Live View for the active herdr agent task summary.
 *
 * The Live View lifecycle APIs and text fields exist from API 11, but Huawei
 * lists the PROGRESS sub-scenarios from API 26. Keep this path behind that
 * runtime gate; API 24 devices continue to use the ordinary notification.
 * AGC Live View authorization is also required. The ordinary ongoing
 * notification remains the caller's fallback when Live View is not enabled
 * or authorization is missing.
 */
export class AgentLiveView {
  private static readonly EVENT: string = 'PROGRESS';
  private static readonly queues: Map<string, Promise<boolean>> = new Map<string, Promise<boolean>>();

  /** Starts or refreshes while foreground; otherwise ends the local view. */
  static sync(hostKey: string, paneId: string, headline: string, detail: string,
    counts: string, lines: string[], active: boolean, foreground: boolean): Promise<boolean> {
    return AgentLiveView.serial(hostKey, async (): Promise<boolean> => {
      if (!active || !foreground) {
        await AgentLiveView.stopCurrent(hostKey);
        return false;
      }
      return AgentLiveView.publishCurrent(hostKey, paneId, headline, detail, counts, lines);
    });
  }

  /** Stops a view on Herdr offline or after the reconnect grace period. */
  static stop(hostKey: string): Promise<void> {
    return AgentLiveView.serial(hostKey, async (): Promise<boolean> => {
      await AgentLiveView.stopCurrent(hostKey);
      return false;
    }).then((): void => {});
  }

  private static serial(hostKey: string, operation: () => Promise<boolean>): Promise<boolean> {
    const previous = AgentLiveView.queues.get(hostKey) ?? Promise.resolve(false);
    const next = previous.catch((): boolean => false).then(async (): Promise<boolean> => {
      try {
        return await operation();
      } catch (e) {
        Logger.warn(`Agents Live View failed: ${JSON.stringify(e)}`);
        return false;
      }
    });
    AgentLiveView.queues.set(hostKey, next);
    void next.then((): void => {
      if (AgentLiveView.queues.get(hostKey) === next) {
        AgentLiveView.queues.delete(hostKey);
      }
    });
    return next;
  }

  private static async publishCurrent(hostKey: string, paneId: string, headline: string,
    detail: string, counts: string, lines: string[]): Promise<boolean> {
    if (deviceInfo.sdkApiVersion < 26) {
      return false;
    }
    let enabled = false;
    try {
      enabled = await liveViewManager.isLiveViewEnabled();
    } catch (e) {
      Logger.warn(`Agents Live View availability query failed: ${JSON.stringify(e)}`);
      return false;
    }
    if (!enabled) {
      return false;
    }
    const id = AgentLiveView.id(hostKey);
    let liveView: liveViewManager.LiveView;
    try {
      liveView = await AgentLiveView.build(id, hostKey, paneId, headline, detail, counts, lines);
    } catch (e) {
      Logger.warn(`Agents Live View payload build failed: ${JSON.stringify(e)}`);
      return false;
    }
    const exists = await AgentLiveView.hasActive(id);
    if (exists === undefined) {
      return false;
    }
    let result: liveViewManager.LiveViewResult;
    try {
      result = exists
        ? await liveViewManager.updateLiveView(liveView)
        : await liveViewManager.startLiveView(liveView);
    } catch (e) {
      Logger.warn(`Agents Live View update failed: ${JSON.stringify(e)}`);
      return false;
    }
    if (result.resultCode !== 0) {
      Logger.warn(`Agents Live View returned ${result.resultCode}: ${result.message}`);
      return false;
    }
    return true;
  }

  private static async build(id: number, hostKey: string, paneId: string, headline: string,
    detail: string, counts: string, lines: string[]): Promise<liveViewManager.LiveView> {
    const requestCode = Notifications.idFor(`agents:liveview:open:${hostKey}`);
    const clickAction = await Notifications.agentsActivityAgent(requestCode, paneId, hostKey);
    const content: string[] = [
      Notifications.clamp(detail, 160),
      Notifications.clamp(counts, 100),
      ...lines.slice(0, 3).map((line: string): string => Notifications.clamp(line, 140))
    ].filter((part: string): boolean => part.length > 0);
    const text = content.length > 0 ? content.join('\n') : Notifications.clamp(detail, 160);
    return {
      id: id,
      event: AgentLiveView.EVENT,
      isMute: true,
      liveViewData: {
        primary: {
          title: Notifications.clamp(headline, Notifications.TITLE_MAX),
          content: [{ text: text }],
          clickAction: clickAction
        }
      }
    };
  }

  private static async hasActive(id: number): Promise<boolean | undefined> {
    try {
      await liveViewManager.getActiveLiveView(id);
      return true;
    } catch (e) {
      const error = e as BusinessError;
      if (error.code === 1003500009) {
        return false;
      }
      Logger.warn(`Agents Live View state query failed: ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  private static async stopCurrent(hostKey: string): Promise<void> {
    const id = AgentLiveView.id(hostKey);
    try {
      await liveViewManager.getActiveLiveView(id);
    } catch (e) {
      const error = e as BusinessError;
      if (error.code !== 1003500009 && error.code !== 1003500004) {
        Logger.warn(`Agents Live View state query failed: ${JSON.stringify(e)}`);
      }
      return;
    }
    try {
      const result = await liveViewManager.stopLiveView({
        id: id,
        event: AgentLiveView.EVENT,
        liveViewData: { primary: { keepTime: 0 } }
      });
      if (result.resultCode !== 0) {
        Logger.warn(`Agents Live View stop returned ${result.resultCode}: ${result.message}`);
      }
    } catch (e) {
      const error = e as BusinessError;
      if (error.code !== 1003500009 && error.code !== 1003500004) {
        Logger.warn(`Agents Live View stop failed: ${JSON.stringify(e)}`);
      }
    }
  }

  private static id(hostKey: string): number {
    return Notifications.idFor(`agents:liveview:${hostKey}`);
  }
}
