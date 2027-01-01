import { PairingLink } from '../features/pairing/PairingLink';
import { Logger } from './Logger';

/** A quick reply returned by the notification system's text input. */
export class NotificationReply {
  readonly threadId: string;
  readonly text: string;
  readonly token: string;

  constructor(threadId: string, text: string) {
    this.threadId = threadId;
    this.text = text;
    this.token = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }
}

/** A Herdr action from an actionable notification, held until the shell is up. */
export class HerdrNotificationAction {
  readonly action: string;
  readonly paneId: string;
  readonly hostKey: string;
  readonly screen: string;
  readonly text: string;
  readonly token: string;

  constructor(action: string, paneId: string, hostKey: string, screen: string, text: string) {
    this.action = action;
    this.paneId = paneId;
    this.hostKey = hostKey;
    this.screen = screen;
    this.text = text;
    this.token = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }
}

/** A chat approval decision requested from the notification shade. */
export class ApprovalNotificationAction {
  readonly pairingId: string;
  readonly hostKey: string;
  readonly requestId: string;
  readonly decision: string;
  /** SHA-256 identity of the exact approval title and detail shown. */
  readonly identity: string;
  readonly token: string;

  constructor(pairingId: string, hostKey: string, requestId: string, decision: string, identity: string) {
    this.pairingId = pairingId;
    this.hostKey = hostKey;
    this.requestId = requestId;
    this.decision = decision;
    this.identity = identity;
    this.token = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }
}

/** A Push Kit notification tap, routed after its paired host is connected. */
export class RemotePushRoute {
  readonly threadId: string;
  readonly kind: string;
  readonly mac: string;
  readonly paneId: string;
  /** The original pane's screen and category, retained as routing context. */
  readonly screen: string;
  readonly category: string;
  /** Stable terminal identity across paired computers (`core|terminal`). */
  readonly mesh: string;
  /** Legion operation and optional question carried by a `legion` push. */
  readonly legionOp: string;
  readonly legionAsk: string;
  /** Lead context for a Legion member whose pane is on another computer. */
  readonly lead: string;
  readonly computerId: string;
  /** Click time, used to drop a Legion request after the mobile clients' 60s window. */
  readonly receivedAt: number;
  /** Distinguishes repeated taps with identical payloads. */
  readonly token: string;

  constructor(threadId: string, kind: string, mac: string, paneId: string,
    screen: string, category: string, mesh: string, legionOp: string, legionAsk: string,
    lead: string, computerId: string) {
    this.threadId = threadId;
    this.kind = kind;
    this.mac = mac;
    this.paneId = paneId;
    this.screen = screen;
    this.category = category;
    this.mesh = mesh;
    this.legionOp = legionOp;
    this.legionAsk = legionAsk;
    this.lead = lead;
    this.computerId = computerId;
    this.receivedAt = Date.now();
    this.token = `${this.receivedAt}-${Math.floor(Math.random() * 1000000)}`;
  }
}

/** The destination a compose link asks the app to open. */
export type ComposeLinkTarget = 'here' | 'new' | 'thread';

/** A draft link (`alma://compose?...` or `alma://thread/new`), never sent by itself. */
export class ComposeLink {
  readonly target: ComposeLinkTarget;
  readonly threadId: string;
  readonly text: string;
  /** Two taps of the same URL are two requests. */
  readonly id: string;

  constructor(target: ComposeLinkTarget, threadId: string, text: string) {
    this.target = target;
    this.threadId = threadId;
    this.text = text;
    this.id = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }
}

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
  /** The legacy draft text route, kept until the shell consumes it. */
  private static pendingCompose: string | undefined = undefined;
  /** A complete compose destination and draft, consumed once. */
  private static pendingComposeRoute: ComposeLink | undefined = undefined;
  private static threadListeners: Array<(id: string) => void> = [];
  private static composeListeners: Array<(text: string) => void> = [];
  private static composeRouteListeners: Array<(link: ComposeLink) => void> = [];
  private static pendingShortcut: PendingShortcut | undefined = undefined;
  private static shortcutListeners: Array<(shortcut: PendingShortcut) => void> = [];
  private static pendingNotificationReply: NotificationReply | undefined = undefined;
  private static notificationReplyListeners: Array<(reply: NotificationReply) => void> = [];
  private static pendingHerdrAction: HerdrNotificationAction | undefined = undefined;
  private static herdrActionListeners: Array<(action: HerdrNotificationAction) => void> = [];
  private static pendingApprovalAction: ApprovalNotificationAction | undefined = undefined;
  private static approvalActionListeners: Array<(action: ApprovalNotificationAction) => void> = [];
  private static pendingRemotePush: RemotePushRoute | undefined = undefined;
  private static remotePushListeners: Array<(route: RemotePushRoute) => void> = [];

  /** Accepts the bounded string map supplied by Huawei clickAction.data. */
  static acceptRemotePush(parameters: Record<string, Object> | undefined): boolean {
    if (parameters === undefined) return false;
    const text = (key: string): string => {
      const value = parameters[key];
      return typeof value === 'string' ? value as string : '';
    };
    const threadId = text('threadId').trim();
    if (threadId.length === 0) return false;
    const route = new RemotePushRoute(threadId, text('kind') || 'reply', text('mac'), text('paneId'),
      text('screen'), text('category'), text('mesh'), text('legionOp'), text('legionAsk'),
      text('lead'), text('computerId'));
    DeepLink.pendingRemotePush = route;
    if (DeepLink.remotePushListeners.length > 0) {
      DeepLink.pendingRemotePush = undefined;
      for (const listener of DeepLink.remotePushListeners) listener(route);
    }
    return true;
  }

  static takeRemotePush(): RemotePushRoute | undefined {
    const route = DeepLink.pendingRemotePush;
    DeepLink.pendingRemotePush = undefined;
    return route;
  }

  static onRemotePush(listener: (route: RemotePushRoute) => void): () => void {
    DeepLink.remotePushListeners.push(listener);
    return () => {
      const at = DeepLink.remotePushListeners.indexOf(listener);
      if (at >= 0) DeepLink.remotePushListeners.splice(at, 1);
    };
  }

  /** A Harmony launcher shortcut waiting for the shell to navigate. */
  static acceptShortcut(action: string): void {
    if (action.length === 0) {
      return;
    }
    const shortcut = new PendingShortcut(action, Date.now());
    DeepLink.pendingShortcut = shortcut;
    if (DeepLink.shortcutListeners.length > 0) {
      DeepLink.pendingShortcut = undefined;
      for (const listener of DeepLink.shortcutListeners) {
        listener(shortcut);
      }
    }
  }

  static takeShortcut(now: number = Date.now()): PendingShortcut | undefined {
    const action = DeepLink.pendingShortcut;
    DeepLink.pendingShortcut = undefined;
    return action !== undefined && !action.expired(now) ? action : undefined;
  }

  static onShortcut(listener: (shortcut: PendingShortcut) => void): () => void {
    DeepLink.shortcutListeners.push(listener);
    return () => {
      const at = DeepLink.shortcutListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.shortcutListeners.splice(at, 1);
      }
    };
  }

  /** Holds and delivers a quick reply while the shell is being created. */
  static acceptNotificationReply(threadId: string, text: string): void {
    const target = threadId.trim();
    const words = text.trim();
    if (target.length === 0 || words.length === 0) {
      return;
    }
    const reply = new NotificationReply(target, words);
    DeepLink.pendingNotificationReply = reply;
    if (DeepLink.notificationReplyListeners.length > 0) {
      DeepLink.pendingNotificationReply = undefined;
      for (const listener of DeepLink.notificationReplyListeners) {
        listener(reply);
      }
    }
  }

  static takeNotificationReply(): NotificationReply | undefined {
    const reply = DeepLink.pendingNotificationReply;
    DeepLink.pendingNotificationReply = undefined;
    return reply;
  }

  static onNotificationReply(listener: (reply: NotificationReply) => void): () => void {
    DeepLink.notificationReplyListeners.push(listener);
    return () => {
      const at = DeepLink.notificationReplyListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.notificationReplyListeners.splice(at, 1);
      }
    };
  }

  /** Holds and delivers a Herdr notification action while the shell starts. */
  static acceptHerdrNotificationAction(action: string, paneId: string, hostKey: string,
    screen: string, text: string): void {
    const target = paneId.trim();
    if (target.length === 0) {
      return;
    }
    const received = new HerdrNotificationAction(action, target, hostKey, screen, text);
    DeepLink.pendingHerdrAction = received;
    if (DeepLink.herdrActionListeners.length > 0) {
      DeepLink.pendingHerdrAction = undefined;
      for (const listener of DeepLink.herdrActionListeners) {
        listener(received);
      }
    }
  }

  static takeHerdrNotificationAction(): HerdrNotificationAction | undefined {
    const action = DeepLink.pendingHerdrAction;
    DeepLink.pendingHerdrAction = undefined;
    return action;
  }

  static onHerdrNotificationAction(listener: (action: HerdrNotificationAction) => void): () => void {
    DeepLink.herdrActionListeners.push(listener);
    return () => {
      const at = DeepLink.herdrActionListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.herdrActionListeners.splice(at, 1);
      }
    };
  }

  /** Holds and delivers a chat approval action while the shell starts. */
  static acceptApprovalNotificationAction(pairingId: string, hostKey: string, requestId: string,
    decision: string, identity: string): void {
    const pairing = pairingId.trim();
    const request = requestId.trim();
    if (pairing.length === 0 || request.length === 0 || identity.length === 0 ||
      (decision !== 'allow_once' && decision !== 'deny')) {
      return;
    }
    const received = new ApprovalNotificationAction(pairing, hostKey, request, decision, identity);
    DeepLink.pendingApprovalAction = received;
    if (DeepLink.approvalActionListeners.length > 0) {
      DeepLink.pendingApprovalAction = undefined;
      for (const listener of DeepLink.approvalActionListeners) {
        listener(received);
      }
    }
  }

  static takeApprovalNotificationAction(): ApprovalNotificationAction | undefined {
    const action = DeepLink.pendingApprovalAction;
    DeepLink.pendingApprovalAction = undefined;
    return action;
  }

  static onApprovalNotificationAction(listener: (action: ApprovalNotificationAction) => void): () => void {
    DeepLink.approvalActionListeners.push(listener);
    return () => {
      const at = DeepLink.approvalActionListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.approvalActionListeners.splice(at, 1);
      }
    };
  }

  /** Called from the ability with `want.uri`. */
  static accept(uri: string | undefined): void {
    if (uri === undefined || uri.length === 0) {
      return;
    }
    // `alma://thread/new` is a compose route, so resolve compose semantics
    // before the general `alma://thread/<id>` route.
    const compose = parseComposeLink(uri);
    if (compose !== undefined) {
      Logger.info(`compose link accepted: ${compose.target}`);
      DeepLink.pendingComposeRoute = compose;
      if (DeepLink.composeRouteListeners.length > 0) {
        DeepLink.pendingComposeRoute = undefined;
        for (const listener of DeepLink.composeRouteListeners) {
          listener(compose);
        }
      }
      // Keep the old text-only callback working during the shell handoff.
      // The shell should replace this route with onComposeRoute so Here and
      // Thread targets are not reduced to opening a new chat.
      DeepLink.pendingCompose = compose.text;
      if (DeepLink.composeListeners.length > 0) {
        DeepLink.pendingCompose = undefined;
        for (const listener of DeepLink.composeListeners) {
          listener(compose.text);
        }
      }
      return;
    }
    // `alma://thread/<id>` is not a pairing link; deliver it to the shell
    // instead of warning about it.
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
    const widget = widgetShortcutAction(uri);
    if (widget !== undefined) {
      Logger.info(`widget shortcut accepted: ${widget}`);
      DeepLink.acceptShortcut(widget);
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

  /** Legacy text-only compose callback. Prefer onComposeRoute. */
  static onComposeLink(listener: (text: string) => void): () => void {
    DeepLink.composeListeners.push(listener);
    return () => {
      const at = DeepLink.composeListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.composeListeners.splice(at, 1);
      }
    };
  }

  /** Legacy text-only compose route, consumed once. */
  static takeCompose(): string | undefined {
    const text = DeepLink.pendingCompose;
    DeepLink.pendingCompose = undefined;
    return text;
  }

  /** Subscribes to complete compose routes arriving while the app is running. */
  static onComposeRoute(listener: (link: ComposeLink) => void): () => void {
    DeepLink.composeRouteListeners.push(listener);
    return () => {
      const at = DeepLink.composeRouteListeners.indexOf(listener);
      if (at >= 0) {
        DeepLink.composeRouteListeners.splice(at, 1);
      }
    };
  }

  /** Complete compose destination waiting for the shell, consumed once. */
  static takeComposeRoute(): ComposeLink | undefined {
    const link = DeepLink.pendingComposeRoute;
    DeepLink.pendingComposeRoute = undefined;
    return link;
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

/** A launcher or Home Screen card action ignored after the Android 30 s window. */
export class PendingShortcut {
  static readonly LIFETIME_MS: number = 30 * 1000;
  readonly action: string;
  readonly at: number;

  constructor(action: string, at: number) {
    this.action = action;
    this.at = at;
  }

  expired(now: number = Date.now()): boolean {
    return now - this.at > PendingShortcut.LIFETIME_MS;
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
 * Parses the mobile ComposeLink contract. Query `+` means a space, `thread`
 * chooses Here/New/Thread, and drafts longer than 4096 or thread ids longer
 * than 128 characters are rejected.
 */
export function parseComposeLink(uri: string | undefined): ComposeLink | undefined {
  if (uri === undefined || uri.length === 0) {
    return undefined;
  }
  const withoutScheme = uri.replace(/^alma:/i, '');
  if (withoutScheme === uri) {
    return undefined;
  }
  const head = withoutScheme.replace(/^\/\//, '').split('?')[0].split('#')[0].replace(/^\/+|\/+$/g, '');
  const lowerHead = head.toLowerCase();
  if (lowerHead === 'thread/new') {
    return new ComposeLink('new', '', '');
  }
  if (lowerHead !== 'compose') return undefined;
  const at = uri.indexOf('?');
  const query = at < 0 ? '' : uri.substring(at + 1).split('#')[0];
  let text = '';
  let thread = '';
  let sawText = false;
  let sawThread = false;
  for (const pair of query.split('&')) {
    const eq = pair.indexOf('=');
    const name = eq < 0 ? pair : pair.substring(0, eq);
    if (name !== 'text' && name !== 'thread') continue;
    const raw = eq < 0 ? '' : pair.substring(eq + 1);
    const value = raw.replace(/\+/g, ' ');
    let decoded = value;
    try {
      decoded = decodeURIComponent(value);
    } catch (e) {
      // Match the mobile clients: keep the spaced raw value if one escape is
      // malformed instead of rejecting an otherwise usable link.
    }
    if (name === 'text' && !sawText) {
      text = decoded;
      sawText = true;
    }
    if (name === 'thread' && !sawThread) {
      thread = decoded;
      sawThread = true;
    }
  }
  if (text.length > 4096 || thread.length > 128) {
    return undefined;
  }
  if (thread.length === 0) {
    return new ComposeLink('here', '', text);
  }
  if (thread === 'new') {
    return new ComposeLink('new', '', text);
  }
  return new ComposeLink('thread', thread, text);
}

/** Compatibility accessor for callers that only need the compose text. */
export function composeLinkText(uri: string | undefined): string | undefined {
  const compose = parseComposeLink(uri);
  if (compose === undefined) {
    return undefined;
  }
  return compose.text;
}

/**
 * A Home Screen widget route (`alma://widget/<action>`), ported from
 * Android `AlmaWidgetRoute.parse` in `app/Shortcuts.kt`.
 */
export function widgetShortcutAction(uri: string | undefined): string | undefined {
  if (uri === undefined || uri.length === 0) {
    return undefined;
  }
  const trimmed = uri.trim();
  const prefix = 'alma://widget/'.toLowerCase();
  if (trimmed.substring(0, prefix.length).toLowerCase() !== prefix) {
    return undefined;
  }
  const rest = trimmed.substring(prefix.length);
  const beforeQuery = rest.split('?')[0].split('#')[0];
  const withoutTrailing = beforeQuery.replace(/\/+$/, '');
  if (withoutTrailing.length === 0 || withoutTrailing.indexOf('/') >= 0) {
    return undefined;
  }
  const slug = withoutTrailing.toLowerCase();
  switch (slug) {
    case 'new-chat': return 'newChat';
    case 'personal': return 'personalChat';
    case 'voice': return 'voiceChat';
    case 'agents': return 'agents';
    default: return undefined;
  }
}
