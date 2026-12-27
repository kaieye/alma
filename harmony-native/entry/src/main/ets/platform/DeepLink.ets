import { PairingLink } from '../features/pairing/PairingLink';
import { Logger } from './Logger';

/**
 * A pairing link that opened the app (`alma://connect?u=…`).
 *
 * Both existing clients parse the URL, hold it, and show a confirm dialog
 * before pairing (`RootView.swift:123-133`, `RootView.kt:136-149`): a link
 * opened from a browser should not pair the phone silently.
 *
 * Two arrival paths:
 *   - cold start: `EntryAbility.onCreate` parses the link before the shell is
 *     mounted; the shell calls `take()` in `aboutToAppear`.
 *   - running: `EntryAbility.onNewWant` parses a link while the shell is
 *     already mounted; `take()` has run already, so the shell subscribes with
 *     `onLink()` and shows the confirm dialog for the new link too.
 *
 * The confirm dialog is the shell's job; this only holds the parsed link and
 * carries it to whoever is listening.
 */
export class DeepLink {
  private static pendingLink: PairingLink | undefined = undefined;
  private static listeners: Array<(link: PairingLink) => void> = [];

  /** Called from the ability with `want.uri`. */
  static accept(uri: string | undefined): void {
    if (uri === undefined || uri.length === 0) {
      return;
    }
    const link = PairingLink.parse(uri);
    if (link === undefined) {
      Logger.warn('deep link is not an Alma pairing link');
      return;
    }
    DeepLink.pendingLink = link;
    Logger.info(`deep link accepted: e2e=${link.e2e} host=${link.host()}`);
    // A link arriving while a shell is already listening is delivered now;
    // keeping it pending as well would show the dialog twice on the next
    // aboutToAppear.
    if (DeepLink.listeners.length > 0) {
      const waiting = DeepLink.pendingLink;
      DeepLink.pendingLink = undefined;
      for (const listener of DeepLink.listeners) {
        listener(waiting);
      }
    }
  }

  /**
   * Subscribe to links arriving while the app is running. Returns an
   * unsubscribe function the shell calls from `aboutToDisappear`.
   */
  static onLink(listener: (link: PairingLink) => void): () => void {
    DeepLink.listeners.push(listener);
    return () => {
      const at = DeepLink.listeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.listeners.splice(at, 1);
      }
    };
  }

  /** The link waiting for confirmation, consumed once. */
  static take(): PairingLink | undefined {
    const link = DeepLink.pendingLink;
    DeepLink.pendingLink = undefined;
    return link;
  }

  static peek(): PairingLink | undefined {
    return DeepLink.pendingLink;
  }
}
