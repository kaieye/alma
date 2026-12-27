import { PairingLink } from '../features/pairing/PairingLink';
import { Logger } from './Logger';

/**
 * A pairing link that opened the app (`alma://connect?u=…`).
 *
 * Both existing clients parse the URL, hold it, and show a confirm dialog
 * before pairing (`RootView.swift:123-133`, `RootView.kt:136-149`): a link
 * opened from a browser should not pair the phone silently. The shell reads
 * `pending()` once it is mounted.
 *
 * The confirm dialog is the shell's job; this only holds the parsed link.
 */
export class DeepLink {
  private static pendingLink: PairingLink | undefined = undefined;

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
