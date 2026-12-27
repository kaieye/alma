import { notificationManager } from '@kit.NotificationKit';
import { Logger } from './Logger';

/**
 * Local notifications while Alma is alive: a reply that finished, a question,
 * an approval. Port of the event → notification rules of
 * `android-native/.../app/PushNotifications.kt` (`noteGenerating`,
 * `noteQuestion`, `noteApproval`, `clamp`).
 *
 * **Remote push is not ported**: the desktop's push registration accepts only
 * `platform: 'ios' | 'android'` (`electron/mobile-push.ts` requires it) and
 * forwards through APNs/FCM, neither of which HarmonyOS uses. The HarmonyOS
 * Push Kit token cannot be registered without a server change, and this client
 * does not change the server (see PARITY.md). What works here are the local
 * notifications from the live sockets, which Android also posts independently
 * of push ("both paths share one collapse key").
 */
export class Notifications {
  static readonly TITLE_MAX: number = 80;
  static readonly BODY_MAX: number = 300;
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
    return `${flat.substring(0, Math.max(0, max - 1))}…`;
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
    if (detail.trim().length > 0) {
      parts.push(detail.trim());
    }
    const body = Notifications.clamp(parts.join(' — '), Notifications.BODY_MAX);
    return new NotificationContent(t.length > 0 ? t : 'Alma', body.length > 0 ? body : 'Alma needs your OK');
  }

  /** Publishes one notification; a device or build without the service is silent. */
  static publish(kind: string, threadId: string, content: NotificationContent): void {
    const key = Notifications.collapseKey(kind, threadId);
    const request: notificationManager.NotificationRequest = {
      id: Notifications.idFor(key),
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: content.title,
          text: content.text
        }
      }
    };
    notificationManager.publish(request)
      .catch((e: Error) => {
        Logger.warn(`notification publish failed: ${e.message}`);
      });
  }

  /** Asks once for the notification permission (HarmonyOS shows a system dialog). */
  static async requestPermission(context: Object | undefined): Promise<boolean> {
    try {
      await notificationManager.requestEnableNotification(context as Object as never);
      return true;
    } catch (e) {
      return false;
    }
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
