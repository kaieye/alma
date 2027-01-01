import { common, Want, WantAgent, wantAgent } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';
import { notificationManager } from '@kit.NotificationKit';
import { AgentNotificationPrompt } from '../core/herdr/AgentNotificationPrompt';
import { NotifyPrefs } from '../core/settings/NotifyPrefs';
import { Sha256 } from '../core/relay/Sha256';
import { RemotePushRoute } from './DeepLink';
import { Logger } from './Logger';

const BUNDLE_NAME: string = 'me.yetone.alma.harmony';
const ABILITY_NAME: string = 'EntryAbility';
const HERDR_ACTION: string = 'me.yetone.alma.notification.herdrAction';
const HERDR_ACTION_PARAMETER: string = 'alma.notification.herdrAction';
const HERDR_PANE_PARAMETER: string = 'alma.notification.paneId';
const HERDR_HOST_PARAMETER: string = 'alma.notification.hostKey';
const HERDR_SCREEN_PARAMETER: string = 'alma.notification.screen';
const HERDR_REPLY_PARAMETER: string = 'alma.notification.herdrReplyText';
const APPROVAL_ACTION: string = 'me.yetone.alma.notification.approvalAction';
const APPROVAL_PAIRING_PARAMETER: string = 'alma.notification.approvalPairingId';
const APPROVAL_HOST_PARAMETER: string = 'alma.notification.approvalHostKey';
const APPROVAL_REQUEST_PARAMETER: string = 'alma.notification.approvalRequestId';
const APPROVAL_DECISION_PARAMETER: string = 'alma.notification.approvalDecision';
const APPROVAL_IDENTITY_PARAMETER: string = 'alma.notification.approvalIdentity';
// NotificationFlagStatus.TYPE_CLOSE is 2; NotificationKit does not re-export that enum.
const NOTIFICATION_SOUND_CLOSE = 2;

/**
 * Local notifications while Alma is alive: a reply that finished, a question,
 * an approval. Port of the event → notification rules of
 * `android-native/.../app/PushNotifications.kt` (`noteGenerating`,
 * `noteQuestion`, `noteApproval`, `clamp`).
 *
 * Remote Push Kit delivery is registered by `AppShell` against each connected
 * paired host. Local notifications from the live sockets remain available
 * independently, sharing the same collapse keys as the remote path.
 */
export class Notifications {
  static readonly HERDR_WANT_ACTION: string = HERDR_ACTION;
  static readonly HERDR_ACTION_KEY: string = HERDR_ACTION_PARAMETER;
  static readonly HERDR_PANE_KEY: string = HERDR_PANE_PARAMETER;
  static readonly HERDR_HOST_KEY: string = HERDR_HOST_PARAMETER;
  static readonly HERDR_SCREEN_KEY: string = HERDR_SCREEN_PARAMETER;
  static readonly HERDR_REPLY_INPUT: string = HERDR_REPLY_PARAMETER;
  static readonly APPROVAL_WANT_ACTION: string = APPROVAL_ACTION;
  static readonly APPROVAL_PAIRING_KEY: string = APPROVAL_PAIRING_PARAMETER;
  static readonly APPROVAL_HOST_KEY: string = APPROVAL_HOST_PARAMETER;
  static readonly APPROVAL_REQUEST_KEY: string = APPROVAL_REQUEST_PARAMETER;
  static readonly APPROVAL_DECISION_KEY: string = APPROVAL_DECISION_PARAMETER;
  static readonly APPROVAL_IDENTITY_KEY: string = APPROVAL_IDENTITY_PARAMETER;
  static readonly TITLE_MAX: number = 80;
  static readonly BODY_MAX: number = 180;

  /** Current app-level notification permission, for the Settings screen. */
  static isEnabled(): boolean {
    try {
      return notificationManager.isNotificationEnabledSync();
    } catch (e) {
      Logger.warn(`notification permission query failed: ${JSON.stringify(e)}`);
      return false;
    }
  }

  /** Opens Harmony's app notification settings sheet. */
  static async openSettings(context: common.UIAbilityContext): Promise<void> {
    if (!canIUse('SystemCapability.Notification.Notification')) {
      return;
    }
    if (deviceInfo.sdkApiVersion >= 18) {
      try {
        await notificationManager.openNotificationSettings(context);
      } catch (e) {
        Logger.warn(`notification settings open failed: ${JSON.stringify(e)}`);
      }
    }
  }
  static herdrCollapseKey(hostKey: string, paneId: string): string {
    return `herdr:${hostKey}:${paneId}`;
  }
  /** Collapse key: one notification per chat and kind replaces its last. */
  static collapseKey(kind: string, threadId: string): string {
    return `${kind}:${threadId}`;
  }

  /** A stable integer id for a collapse key (Android's `hashCode`). */
  static idFor(key: string): number {
    let h = 0;
    for (let i = 0; i < key.length; i++) {
      h = ((h << 5) - h + key.charCodeAt(i)) | 0;
    }
    return Math.abs(h) % 2147483647;
  }

  /** Clamps a string to `max` characters, collapsing whitespace. */
  static clamp(text: string, max: number): string {
    const flat = text.replace(/\s+/g, ' ').trim();
    if (flat.length <= max) {
      return flat;
    }
    return `${flat.substring(0, Math.max(0, max - 1)).trimEnd()}…`;
  }

  /**
   * The text of a reply notification: the chat's title (else "Alma") and the
   * last Alma reply, else "Reply finished". Mirrors Android's `noteGenerating`.
   */
  static replyContent(threadTitle: string, lastReply: string): NotificationContent {
    const title = Notifications.clamp(threadTitle, Notifications.TITLE_MAX);
    const body = Notifications.clamp(lastReply, Notifications.BODY_MAX);
    return new NotificationContent(title.length > 0 ? title : 'Alma', body.length > 0 ? body : 'Reply finished');
  }

  /** The text of a question notification. */
  static questionContent(threadTitle: string, header: string, question: string): NotificationContent {
    const title = Notifications.clamp(threadTitle, Notifications.TITLE_MAX);
    const parts: string[] = [];
    if (header.trim().length > 0) {
      parts.push(header.trim());
    }
    if (question.trim().length > 0) {
      parts.push(question.trim());
    }
    const body = Notifications.clamp(parts.join(' — '), Notifications.BODY_MAX);
    return new NotificationContent(title.length > 0 ? title : 'Alma',
      body.length > 0 ? body : 'Alma has a question for you');
  }

  /** The text of an approval notification. */
  static approvalContent(threadTitle: string, title: string, detail: string): NotificationContent {
    const t = Notifications.clamp(threadTitle, Notifications.TITLE_MAX);
    const parts: string[] = [];
    if (title.trim().length > 0) {
      parts.push(title.trim());
    }
    const safeDetail = Notifications.redactApprovalDetail(detail).trim();
    if (safeDetail.length > 0) {
      parts.push(safeDetail);
    }
    const body = Notifications.clamp(parts.join(' — '), Notifications.BODY_MAX);
    return new NotificationContent(t.length > 0 ? t : 'Alma', body.length > 0 ? body : 'Alma needs your OK');
  }

  /**
   * Stable identity for the exact approval text that was used to create a
   * notification. The action Want carries this digest instead of a possibly
   * sensitive or unbounded command. AppShell recomputes it from the current
   * pending approval before it answers.
   */
  static approvalIdentity(title: string, detail: string): string {
    return Sha256.hexOf(`alma.chat-approval.v1\u0000${title}\u0000${detail}`);
  }

  /** Lockscreen masking used for phone notifications that show a command. */
  private static redactApprovalDetail(text: string): string {
    return text
      .replace(/:\/\/[^/\s:@]+:[^/\s@]+@/g, '://•••@')
      .replace(/\b(?:[spr]k[-_]|gh[opsu]_|github_pat_|glpat-|xox[abprs]-|AKIA|AIza)[-_A-Za-z0-9]{12,}/g, '•••')
      .replace(/(\bbearer\s+|(?:token|api[_-]?key|secret|password|passwd)["']?[=:]\s*|\s--?[\w-]*(?:token|key|secret|password|passwd)\s+)(["']?)[^\s"'$][^\s"']{7,}/gi, '$1$2•••');
  }

  /** The title and body of a local Herdr pane notice. */
  static herdrContent(title: string, detail: string, done: boolean): NotificationContent {
    const t = Notifications.clamp(title, Notifications.TITLE_MAX);
    const body = Notifications.clamp(detail, Notifications.BODY_MAX);
    const fallback = done
      ? Notifications.words('Finished', '已完成')
      : Notifications.words('Needs your input', '需要你的输入');
    return new NotificationContent(t.length > 0 ? t : 'Alma', body.length > 0 ? body : fallback);
  }

  /** Publishes a chat notification that opens its conversation. */
  static async publish(kind: string, threadId: string, content: NotificationContent, urgent: boolean = false): Promise<void> {
    const delivery = NotifyPrefs.delivery(urgent || kind === 'question');
    if (delivery === 'none') {
      return;
    }
    const key = Notifications.collapseKey(kind, threadId);
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      isAlertOnce: true,
      notificationSlotType: delivery === 'sound'
        ? notificationManager.SlotType.SOCIAL_COMMUNICATION
        : notificationManager.SlotType.CONTENT_INFORMATION,
      notificationFlags: delivery === 'quiet'
        ? { soundEnabled: NOTIFICATION_SOUND_CLOSE }
        : undefined,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: content.title,
          text: content.text
        }
      }
    };
    try {
      request.wantAgent = await Notifications.startAbilityAgent(
        Notifications.idFor(`${key}:open`),
        'alma://thread/' + encodeURIComponent(threadId));
    } catch (e) {
      // A failure to create the open WantAgent must not suppress the local
      // notification itself.
      Logger.warn(`notification action setup failed: ${JSON.stringify(e)}`);
    }
    try {
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`notification publish failed: ${JSON.stringify(e)}`);
    }
  }

  /** The remote alert text, already selected by the paired computer. */
  static remoteContent(title: string, body: string): NotificationContent {
    const t = Notifications.clamp(title, Notifications.TITLE_MAX);
    return new NotificationContent(t.length > 0 ? t : 'Alma',
      Notifications.clamp(body, Notifications.BODY_MAX));
  }

  /**
   * Re-publishes a Huawei alert that Push Kit withheld in the foreground.
   * It uses remote preference semantics (the computer already applied batch)
   * and a Want accepted by EntryAbility as the same DeepLink remote route.
   * A blocked agent carries the same bounded screen snapshot as iOS and
   * Android, so a foreground-republished alert may use Allow/Deny; a
   * completed agent may have the separate Reply action.
   */
  static async publishRemote(route: RemotePushRoute, content: NotificationContent,
    urgent: boolean, quiet: boolean, digest: boolean): Promise<void> {
    if (!NotifyPrefs.allows(urgent)) return;
    const paneId = route.paneId.length > 0 ? route.paneId
      : route.kind === 'agent' && route.threadId.startsWith('herdr:')
        ? route.threadId.substring('herdr:'.length) : '';
    const hostKey = route.mac.length > 0 ? route.mac : 'current';
    const agentKey = route.mesh.length > 0
      ? `herdr:mesh:${route.mesh}` : Notifications.herdrCollapseKey(hostKey, paneId);
    const key = digest ? 'digest'
      : route.kind === 'agent' && paneId.length > 0
        ? agentKey
        : Notifications.collapseKey(route.kind, route.threadId);
    const silent = quiet || !NotifyPrefs.sound();
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      // Android's separate digest tag may alert again when a new summary
      // replaces it; ordinary and agent notifications alert only once.
      isAlertOnce: !digest,
      notificationSlotType: silent
        ? notificationManager.SlotType.CONTENT_INFORMATION
        : notificationManager.SlotType.SOCIAL_COMMUNICATION,
      notificationFlags: silent ? { soundEnabled: NOTIFICATION_SOUND_CLOSE } : undefined,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: content.title, text: content.text }
      }
    };
    try {
      request.wantAgent = await Notifications.remotePushAgent(Notifications.idFor(`${key}:open`), route);
    } catch (e) {
      Logger.warn(`remote notification route setup failed: ${JSON.stringify(e)}`);
    }
    if (route.kind === 'agent' && paneId.length > 0 && !digest &&
      route.category === 'herdr.blocked' && route.screen.length > 0 &&
      AgentNotificationPrompt.canAnswer(route.screen)) {
      try {
        request.actionButtons = [
          {
            title: Notifications.words('Allow', '允许'),
            wantAgent: await Notifications.herdrActionAgent(
              Notifications.idFor(`${key}:allow`), 'allow', paneId, route.mac, route.screen)
          },
          {
            title: Notifications.words('Deny', '拒绝'),
            wantAgent: await Notifications.herdrActionAgent(
              Notifications.idFor(`${key}:deny`), 'deny', paneId, route.mac, route.screen)
          }
        ];
      } catch (e) {
        Logger.warn(`remote agent decision actions setup failed: ${JSON.stringify(e)}`);
      }
    } else if (route.kind === 'agent' && paneId.length > 0 && !urgent && !digest) {
      try {
        request.actionButtons = [{
          title: Notifications.words('Reply', '回复'),
          wantAgent: await Notifications.herdrActionAgent(
            Notifications.idFor(`${key}:reply`), 'reply', paneId, route.mac, undefined),
          userInput: { inputKey: HERDR_REPLY_PARAMETER }
        }];
      } catch (e) {
        Logger.warn(`remote agent reply action setup failed: ${JSON.stringify(e)}`);
      }
    }
    try {
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`remote notification publish failed: ${JSON.stringify(e)}`);
    }
  }

  /** Publishes a question notification with one-request Allow and Deny actions. */
  static async publishApproval(threadId: string, pairingId: string, hostKey: string,
    requestId: string, title: string, detail: string, content: NotificationContent): Promise<void> {
    if (threadId.length === 0 || pairingId.length === 0 || requestId.length === 0) {
      return;
    }
    const delivery = NotifyPrefs.delivery(true);
    if (delivery === 'none') {
      return;
    }
    const key = Notifications.collapseKey('question', threadId);
    const identity = Notifications.approvalIdentity(title, detail);
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      isAlertOnce: true,
      notificationSlotType: delivery === 'sound'
        ? notificationManager.SlotType.SOCIAL_COMMUNICATION
        : notificationManager.SlotType.CONTENT_INFORMATION,
      notificationFlags: delivery === 'quiet'
        ? { soundEnabled: NOTIFICATION_SOUND_CLOSE }
        : undefined,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: content.title, text: content.text }
      }
    };
    try {
      request.wantAgent = await Notifications.startAbilityAgent(
        Notifications.idFor(`${key}:open`), 'alma://thread/' + encodeURIComponent(threadId));
      request.actionButtons = [
        {
          title: Notifications.words('Allow', '允许'),
          wantAgent: await Notifications.approvalActionAgent(
            Notifications.idFor(`${key}:approval:${requestId}:allow_once`),
            pairingId, hostKey, requestId, 'allow_once', identity)
        },
        {
          title: Notifications.words('Deny', '拒绝'),
          wantAgent: await Notifications.approvalActionAgent(
            Notifications.idFor(`${key}:approval:${requestId}:deny`),
            pairingId, hostKey, requestId, 'deny', identity)
        }
      ];
    } catch (e) {
      // Harmony notification actions cannot require device authentication.
      // Keep the tap target and let AppShell validate the exact pending
      // request before a decision is sent.
      Logger.warn(`approval notification action setup failed: ${JSON.stringify(e)}`);
      request.actionButtons = undefined;
    }
    try {
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`approval notification publish failed: ${JSON.stringify(e)}`);
    }
  }

  /** Clears the current notification for a chat and kind. */
  static async cancelChat(kind: string, threadId: string): Promise<void> {
    try {
      await notificationManager.cancel(Notifications.idFor(Notifications.collapseKey(kind, threadId)));
    } catch (e) {
      Logger.warn(`chat notification cancel failed: ${JSON.stringify(e)}`);
    }
  }

  /**
   * Publishes a Herdr blocked/done notice with the same actions as the phone
   * clients. Allow/Deny carry the exact screen the buttons were built for;
   * the receiver must re-read and compare that screen before sending keys.
   * `hostKey` identifies the computer whose pane raised this notice.
   */
  static async publishHerdr(kind: string, paneId: string, hostKey: string,
    content: NotificationContent, screen?: string): Promise<void> {
    const delivery = NotifyPrefs.delivery(kind === 'blocked');
    if (delivery === 'none') {
      return;
    }
    const key = Notifications.herdrCollapseKey(hostKey, paneId);
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      isAlertOnce: true,
      notificationSlotType: delivery === 'sound'
        ? notificationManager.SlotType.SOCIAL_COMMUNICATION
        : notificationManager.SlotType.CONTENT_INFORMATION,
      notificationFlags: delivery === 'quiet'
        ? { soundEnabled: NOTIFICATION_SOUND_CLOSE }
        : undefined,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: content.title, text: content.text }
      }
    };
    try {
      request.wantAgent = await Notifications.herdrActionAgent(
        Notifications.idFor(`${key}:open`), 'open', paneId, hostKey, screen);
      if (kind === 'blocked' && screen !== undefined && screen.length > 0) {
        request.actionButtons = [
          {
            title: Notifications.words('Allow', '允许'),
            wantAgent: await Notifications.herdrActionAgent(
              Notifications.idFor(`${key}:allow`), 'allow', paneId, hostKey, screen)
          },
          {
            title: Notifications.words('Deny', '拒绝'),
            wantAgent: await Notifications.herdrActionAgent(
              Notifications.idFor(`${key}:deny`), 'deny', paneId, hostKey, screen)
          }
        ];
      } else if (kind === 'done') {
        request.actionButtons = [{
          title: Notifications.words('Reply', '回复'),
          wantAgent: await Notifications.herdrActionAgent(
            Notifications.idFor(`${key}:reply`), 'reply', paneId, hostKey, undefined),
          userInput: { inputKey: HERDR_REPLY_PARAMETER }
        }];
      }
    } catch (e) {
      Logger.warn(`Herdr notification action setup failed: ${JSON.stringify(e)}`);
      request.actionButtons = undefined;
    }
    try {
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`Herdr notification publish failed: ${JSON.stringify(e)}`);
    }
  }

  /** Replaces a blocked agent notice with feedback after an action failed. */
  static async publishHerdrActionFailure(paneId: string, hostKey: string,
    content: NotificationContent): Promise<void> {
    // iOS and Android always report a failed action even when ordinary pane
    // notices are disabled. Keep only the phone's sound choice here.
    const delivery = NotifyPrefs.sound() ? 'sound' : 'quiet';
    const key = Notifications.herdrCollapseKey(hostKey, paneId);
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      isAlertOnce: true,
      notificationSlotType: delivery === 'sound'
        ? notificationManager.SlotType.SOCIAL_COMMUNICATION
        : notificationManager.SlotType.CONTENT_INFORMATION,
      notificationFlags: delivery === 'quiet'
        ? { soundEnabled: NOTIFICATION_SOUND_CLOSE }
        : undefined,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: content.title, text: content.text }
      }
    };
    try {
      request.wantAgent = await Notifications.herdrActionAgent(
        Notifications.idFor(`${key}:open`), 'open', paneId, hostKey, undefined);
    } catch (e) {
      Logger.warn(`Herdr action failure route setup failed: ${JSON.stringify(e)}`);
    }
    try {
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`Herdr action failure notification failed: ${JSON.stringify(e)}`);
    }
  }

  /**
   * Publishes the single Herdr status card shared by iOS AgentsActivity and
   * Android AgentsOngoing. While work is active it remains in the shade and
   * opens the selected pane. After the last agent stops, the non-ongoing
   * "All done" card expires after the native clients' 15-minute linger.
   */
  static async publishAgentsActivity(hostKey: string, paneId: string, headline: string,
    detail: string, counts: string, lines: string[], active: boolean): Promise<void> {
    const requestId = Notifications.agentsActivityId(hostKey);
    const title = Notifications.clamp(headline, Notifications.TITLE_MAX);
    const text = Notifications.clamp(detail, Notifications.BODY_MAX);
    const rows = lines.slice(0, 3).map((line: string) => Notifications.clamp(line, Notifications.BODY_MAX));
    let content: notificationManager.NotificationContent;
    if (active && rows.length > 1) {
      content = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_MULTILINE,
        multiLine: {
          title: title,
          text: text,
          additionalText: counts,
          briefText: text,
          longTitle: title,
          lines: rows
        }
      };
    } else {
      content = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: title, text: text, additionalText: counts }
      };
    }
    const request: notificationManager.NotificationRequest = {
      id: requestId,
      content: content,
      isOngoing: active,
      isUnremovable: active,
      isAlertOnce: true,
      tapDismissed: false
    };
    if (!active) request.autoDeletedTime = Date.now() + 15 * 60 * 1000;
    try {
      request.wantAgent = await Notifications.agentsActivityAgent(requestId, paneId, hostKey);
      await notificationManager.publish(request);
    } catch (e) {
      Logger.warn(`Agents activity notification failed: ${JSON.stringify(e)}`);
    }
  }

  /** Uses the same pane-opening action for the notification and Live View. */
  static agentsActivityAgent(requestCode: number, paneId: string, hostKey: string): Promise<WantAgent> {
    if (paneId.length > 0) {
      return Notifications.herdrActionAgent(requestCode, 'open', paneId, hostKey, undefined);
    }
    return Notifications.homeAbilityAgent(requestCode);
  }

  /** Removes the Herdr status card when its paired computer is disconnected. */
  static async cancelAgentsActivity(hostKey: string): Promise<void> {
    try {
      await notificationManager.cancel(Notifications.agentsActivityId(hostKey));
    } catch (e) {
      Logger.warn(`Agents activity notification cancel failed: ${JSON.stringify(e)}`);
    }
  }

  private static agentsActivityId(hostKey: string): number {
    return Notifications.idFor(`agents:ongoing:${hostKey}`);
  }

  /** Removes the Herdr notification for one pane on one paired computer. */
  static async cancelHerdr(hostKey: string, paneId: string): Promise<void> {
    try {
      await notificationManager.cancel(Notifications.idFor(Notifications.herdrCollapseKey(hostKey, paneId)));
    } catch (e) {
      Logger.warn(`Herdr notification cancel failed: ${JSON.stringify(e)}`);
    }
  }

  /** Builds the WantAgent for a notification tap. */
  private static startAbilityAgent(requestCode: number, uri: string): Promise<WantAgent> {
    const target: Want = {
      bundleName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      action: 'ohos.want.action.viewData',
      uri: uri,
      parameters: {}
    };
    try {
      return wantAgent.getWantAgent({
        wants: [target],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.CANCEL_PRESENT_FLAG]
      });
    } catch (e) {
      return Promise.reject(e);
    }
  }

  /** Builds the same bounded route parameters that Huawei puts on a tap. */
  private static remotePushAgent(requestCode: number, route: RemotePushRoute): Promise<WantAgent> {
    const parameters: Record<string, Object> = {};
    parameters['kind'] = route.kind;
    parameters['threadId'] = route.threadId;
    if (route.mac.length > 0) parameters['mac'] = route.mac;
    if (route.paneId.length > 0) parameters['paneId'] = route.paneId;
    if (route.mesh.length > 0) parameters['mesh'] = route.mesh;
    if (route.legionOp.length > 0) parameters['legionOp'] = route.legionOp;
    if (route.legionAsk.length > 0) parameters['legionAsk'] = route.legionAsk;
    if (route.lead.length > 0) parameters['lead'] = route.lead;
    if (route.computerId.length > 0) parameters['computerId'] = route.computerId;
    const target: Want = {
      bundleName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      action: 'ohos.want.action.viewData',
      uri: 'alma://thread/' + encodeURIComponent(route.threadId),
      parameters: parameters
    };
    try {
      return wantAgent.getWantAgent({
        wants: [target],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.CANCEL_PRESENT_FLAG]
      });
    } catch (e) {
      return Promise.reject(e);
    }
  }

  /** Opens the app without a Herdr pane, as Android's done-card tap does. */
  private static homeAbilityAgent(requestCode: number): Promise<WantAgent> {
    const target: Want = {
      bundleName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      action: 'ohos.want.action.home'
    };
    try {
      return wantAgent.getWantAgent({
        wants: [target],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.CANCEL_PRESENT_FLAG]
      });
    } catch (e) {
      return Promise.reject(e);
    }
  }

  private static herdrActionAgent(requestCode: number, action: string, paneId: string,
    hostKey: string, screen: string | undefined): Promise<WantAgent> {
    const parameters: Record<string, Object> = {};
    parameters[HERDR_ACTION_PARAMETER] = action;
    parameters[HERDR_PANE_PARAMETER] = paneId;
    if (hostKey.length > 0) {
      parameters[HERDR_HOST_PARAMETER] = hostKey;
    }
    if (screen !== undefined && screen.length > 0) {
      parameters[HERDR_SCREEN_PARAMETER] = screen;
    }
    const target: Want = {
      bundleName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      action: HERDR_ACTION,
      parameters: parameters
    };
    try {
      return wantAgent.getWantAgent({
        wants: [target],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.CANCEL_PRESENT_FLAG]
      });
    } catch (e) {
      return Promise.reject(e);
    }
  }

  private static approvalActionAgent(requestCode: number, pairingId: string, hostKey: string,
    requestId: string, decision: string, identity: string): Promise<WantAgent> {
    const parameters: Record<string, Object> = {};
    parameters[APPROVAL_PAIRING_PARAMETER] = pairingId;
    parameters[APPROVAL_HOST_PARAMETER] = hostKey;
    parameters[APPROVAL_REQUEST_PARAMETER] = requestId;
    parameters[APPROVAL_DECISION_PARAMETER] = decision;
    parameters[APPROVAL_IDENTITY_PARAMETER] = identity;
    const target: Want = {
      bundleName: BUNDLE_NAME,
      abilityName: ABILITY_NAME,
      action: APPROVAL_ACTION,
      parameters: parameters
    };
    try {
      return wantAgent.getWantAgent({
        wants: [target],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: requestCode,
        actionFlags: [wantAgent.WantAgentFlags.CANCEL_PRESENT_FLAG]
      });
    } catch (e) {
      return Promise.reject(e);
    }
  }


  private static words(en: string, zh: string): string {
    return i18n.System.getSystemLanguage().toLowerCase().startsWith('zh') ? zh : en;
  }

  /** Asks once for the notification permission (HarmonyOS shows a system dialog). */
  static async requestPermission(context: common.UIAbilityContext | undefined): Promise<boolean> {
    if (context === undefined) {
      return false;
    }
    try {
      await notificationManager.requestEnableNotification(context);
    } catch (e) {
      // The Harmony API returns Promise<void>, not the user's choice. Re-read
      // the setting even when the request fails so callers see the real state.
    }
    return Notifications.isEnabled();
  }
}

/** The two strings a notification shows. */
export class NotificationContent {
  readonly title: string;
  readonly text: string;

  constructor(title: string, text: string) {
    this.title = title;
    this.text = text;
  }
}
