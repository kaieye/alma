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

  /** A conversation link (`alma://thread/<id>`) waiting for the shell. */
  private static pendingThread: string | undefined = undefined;
  /** A compose link's prefilled text (`alma://compose?text=…`), consumed once. */
  private static pendingCompose: string | undefined = undefined;
  private static threadListeners: Array<(id: string) => void> = [];
  private static composeListeners: Array<(text: string) => void> = [];

  /** Called from the ability with `want.uri`. */
  static accept(uri: string | undefined): void {
    if (uri === undefined || uri.length === 0) {
      return;
    }
    // `alma://thread/<id>` and `alma://compose?text=…` are not pairing links;
    // deliver them to the shell separately instead of warning about them.
    const threadId = threadLinkId(uri);
    if (threadId !== undefined) {
      Logger.info(`thread link accepted: ${threadId}`);
      DeepLink.pendingThread = threadId;
      if (DeepLink.threadListeners.length > 0) {
        DeepLink.pendingThread = undefined;
        for (const listener of DeepLink.threadListeners) {
          listener(threadId);
        }
      }
      return;
    }
    const compose = composeLinkText(uri);
    if (compose !== undefined) {
      Logger.info('compose link accepted');
      DeepLink.pendingCompose = compose;
      if (DeepLink.composeListeners.length > 0) {
        DeepLink.pendingCompose = undefined;
        for (const listener of DeepLink.composeListeners) {
          listener(compose);
        }
      }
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

  /** Subscribes to conversation links arriving while the app is running. */
  static onThreadLink(listener: (id: string) => void): () => void {
    DeepLink.threadListeners.push(listener);
    return () => {
      const at = DeepLink.threadListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.threadListeners.splice(at, 1);
      }
    };
  }

  /** The conversation link waiting for the shell, consumed once. */
  static takeThread(): string | undefined {
    const id = DeepLink.pendingThread;
    DeepLink.pendingThread = undefined;
    return id;
  }

  /** Subscribes to compose links arriving while the app is running. */
  static onComposeLink(listener: (text: string) => void): () => void {
    DeepLink.composeListeners.push(listener);
    return () => {
      const at = DeepLink.composeListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.composeListeners.splice(at, 1);
      }
    };
  }

  /** The compose link's prefilled text waiting for the shell, consumed once. */
  static takeCompose(): string | undefined {
    const text = DeepLink.pendingCompose;
    DeepLink.pendingCompose = undefined;
    return text;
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


/**
 * A link to one conversation: `alma://thread/<id>` (the Android
 * `AlmaActivity` / iOS `AlmaApp` intent the notifications and shortcuts use).
 * Returns the thread id, percent-decoded; undefined for anything else.
 */
export function threadLinkId(uri: string | undefined): string | undefined {
  if (uri === undefined || uri.length === 0) {
    return undefined;
  }
  const withoutScheme = uri.replace(/^alma:/i, '');
  if (withoutScheme === uri) {
    return undefined;
  }
  const head = withoutScheme.replace(/^\/\//, '').split('?')[0].split('#')[0];
  const parts = head.split('/').filter((s: string) => s.length > 0);
  if (parts.length < 2 || parts[0].toLowerCase() !== 'thread') {
    return undefined;
  }
  try {
    return decodeURIComponent(parts[1]);
  } catch (e) {
    return parts[1];
  }
}

/**
 * A link that asks to start a new chat with an optional prefilled draft:
 * `alma://compose?text=...` (iOS `compose` intent). The text is prefilled into
 * the new chat's composer and never sent by itself.
 */
export function composeLinkText(uri: string | undefined): string | undefined {
  if (uri === undefined || uri.length === 0) {
    return undefined;
  }
  const withoutScheme = uri.replace(/^alma:/i, '');
  if (withoutScheme === uri) {
    return undefined;
  }
  const head = withoutScheme.replace(/^\/\//, '').split('?')[0].split('#')[0].replace(/^\/+|\/+$/g, '');
  if (head.toLowerCase() !== 'compose') {
    return undefined;
  }
  const at = uri.indexOf('?');
  if (at < 0) {
    return '';
  }
  const query = uri.substring(at + 1);
  for (const pair of query.split('&')) {
    const eq = pair.indexOf('=');
    const name = eq < 0 ? pair : pair.substring(0, eq);
    if (name !== 'text') {
      continue;
    }
    const value = eq < 0 ? '' : pair.substring(eq + 1);
    try {
      return decodeURIComponent(value.replace(/\+/g, '%2B'));
    } catch (e) {
      return value;
    }
  }
  return '';
}
