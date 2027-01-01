import { HostTransport, SocketLike } from './HostTransport';
import { MessageAttachment } from './AlmaApi';
import { ReplyTo } from '../chat/MessageReply';
import { VoiceNote } from '../chat/VoiceNote';
import { SideTurn } from '../chat/SideChat';
import { Logger } from '../../platform/Logger';

/** The thread socket's own lane in the connection log. */
const SOCKET_LOG = Logger.lane('socket');

/**
 * The `/ws/threads` socket over the encrypted tunnel: every thread event, plus
 * the send calls (`generate_response`).
 *
 * Port of `ios-native/Alma/Networking/ThreadSocket.swift` and
 * `android-native/.../networking/ThreadSocket.kt`, reduced to the events the
 * thread list and chat need:
 *
 *   message_added / message_updated / message_streaming   a message changed
 *   message_delta                                          streamed text grew
 *   thread_generating                                      a turn started/ended
 *   generation_completed / generation_error                a turn finished
 *   message_deleted / message_rollback                     a message went away
 *   thread_updated / title_generated                       thread metadata
 */
export class ThreadSocket {
  /** A session that lasted this long was healthy: the redial delay resets. */
  private static readonly HEALTHY_SESSION_MS: number = 5000;
  private static readonly MAX_REDIAL_MS: number = 8000;

  private readonly client: HostTransport;
  private socket: SocketLike | undefined = undefined;
  private listeners: Array<(event: ThreadEvent) => void> = [];
  private connectedListeners: Array<() => void> = [];
  private disconnectedListeners: Array<() => void> = [];
  private sessionId: number = 0;
  private state: string = 'closed';
  private redialMs: number = 1000;
  private redialTimer: number = -1;
  private openedAt: number = 0;
  private closedByUser: boolean = false;

  constructor(client: HostTransport) {
    this.client = client;
  }

  /** Subscribe to thread events. Returns a function that unsubscribes. */
  onEvent(listener: (event: ThreadEvent) => void): () => void {
    this.listeners.push(listener);
    return () => {
      const at = this.listeners.indexOf(listener);
      if (at >= 0) {
        this.listeners.splice(at, 1);
      }
    };
  }

  getState(): string {
    return this.state;
  }

  onConnected(listener: () => void): () => void {
    this.connectedListeners.push(listener);
    return () => {
      this.connectedListeners = this.connectedListeners.filter((value: () => void) => value !== listener);
    };
  }

  /** Subscribe to a lost socket; a reconnect snapshot becomes a new baseline. */
  onDisconnected(listener: () => void): () => void {
    this.disconnectedListeners.push(listener);
    return () => {
      this.disconnectedListeners = this.disconnectedListeners.filter((value: () => void) => value !== listener);
    };
  }

  currentSession(): number {
    return this.state === 'open' ? this.sessionId : 0;
  }

  /** Opens `/ws/threads` through the tunnel. */
  connect(): void {
    if (this.socket !== undefined) {
      return;
    }
    this.closedByUser = false;
    this.state = 'connecting';
    const socket = this.client.openWebSocket('/ws/threads');
    this.socket = socket;

    socket.onopen = (): void => {
      if (this.socket !== socket) {
        return;
      }
      this.state = 'open';
      this.sessionId += 1;
      this.openedAt = Date.now();
      SOCKET_LOG.info('Threads socket open');
      for (const listener of this.connectedListeners) {
        listener();
      }
    };
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (this.socket !== socket || typeof data !== 'string') {
        return;
      }
      const event = ThreadEvent.fromJson(data);
      if (event !== undefined) {
        for (const listener of this.listeners) {
          listener(event);
        }
      }
    };
    socket.onclose = (code: number, reason: string): void => {
      if (this.socket !== socket) {
        return;
      }
      this.state = 'closed';
      this.socket = undefined;
      SOCKET_LOG.info(`Threads socket closed: ${code} ${reason}`);
      for (const listener of this.disconnectedListeners) {
        listener();
      }
      if (!this.closedByUser) {
        this.scheduleRedial();
      }
    };
    socket.onerror = (message: string): void => {
      SOCKET_LOG.error(`Threads socket error: ${message}`);
    };
  }

  /** Closes the socket and stops any pending redial. */
  close(): void {
    this.closedByUser = true;
    if (this.redialTimer !== -1) {
      clearTimeout(this.redialTimer);
      this.redialTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    this.state = 'closed';
    socket?.close(1000, 'client closed');
  }

  /**
   * Redial after a drop: 1s, 2s, 4s, up to 8s, reset after a healthy session
   * (>= 5s). Same schedule as `ThreadSocket.kt:109-147`.
   */
  private scheduleRedial(): void {
    if (this.redialTimer !== -1 || this.closedByUser) {
      return;
    }
    const lived = this.openedAt > 0 ? Date.now() - this.openedAt : 0;
    if (lived >= ThreadSocket.HEALTHY_SESSION_MS) {
      this.redialMs = 1000;
    }
    const delay = this.redialMs;
    this.redialMs = Math.min(this.redialMs * 2, ThreadSocket.MAX_REDIAL_MS);
    SOCKET_LOG.info(`Redialling threads socket in ${delay} ms`);
    this.redialTimer = setTimeout(() => {
      this.redialTimer = -1;
      if (!this.closedByUser) {
        this.connect();
      }
    }, delay);
  }

  isOpen(): boolean {
    return this.state === 'open';
  }

  /**
   * Sends a user message: the `generate_response` call both existing clients
   * make. `optimisticId` is the placeholder the client already inserted, which
   * the server echoes in the persisted row's metadata (postmortem/364). It is
   * `undefined` for an edit: the server's `message_added` replaces the old row
   * through the ledger's slot, and a placeholder would double up the slot
   * (iOS `ThreadModel.send` sends none when `replaceMessageId` is set).
   *
   * `replaceMessageId` makes this an edit of that message (iOS
   * `generate_response.data.replaceMessageId`, `ThreadSocket.swift:229`).
   * `replyTo` rides along as `userMessageMetadata.replyTo` and its `cite` as
   * `userMessageMetadata.cite`, exactly as both phone clients build them.
   *
   * `attachments` become `file` parts ahead of the text part, exactly as
   * Android's `ThreadSocket.kt:204` and iOS's `ThreadSocket.swift:229` send
   * them: `{type:'file', mediaType, url, filename}`.
   */
  sendMessage(threadId: string, text: string, optimisticId: string | undefined, model?: string,
    attachments?: MessageAttachment[], reasoningEffort?: string,
    replaceMessageId?: string, replyTo?: ReplyTo, voice?: VoiceNote, side?: SideTurn): boolean {
    const socket = this.socket;
    if (socket === undefined || socket.state() !== 1) {
      SOCKET_LOG.error('Send failed: no open thread socket');
      return false;
    }
    const parts: Record<string, Object>[] = [];
    const files = attachments ?? [];
    for (const attachment of files) {
      const filePart: Record<string, Object> = {};
      filePart['type'] = 'file';
      filePart['mediaType'] = attachment.mediaType;
      filePart['url'] = attachment.url;
      filePart['filename'] = attachment.filename;
      parts.push(filePart);
    }
    if (text.length > 0) {
      const textPart: Record<string, Object> = {};
      textPart['type'] = 'text';
      textPart['text'] = text;
      parts.push(textPart);
    }

    const userMessage: Record<string, Object> = {};
    userMessage['role'] = 'user';
    userMessage['parts'] = parts;

    const metadata: Record<string, Object> = {};
    if (optimisticId !== undefined && optimisticId.length > 0) {
      metadata['optimisticId'] = optimisticId;
    }
    if (replyTo !== undefined && replyTo.canReply()) {
      metadata['replyTo'] = replyTo.json();
      const cite = replyTo.cite;
      if (cite !== undefined) {
        metadata['cite'] = cite.json();
      }
    }
    if (voice !== undefined && voice.url.length > 0 && (replaceMessageId === undefined || replaceMessageId.length === 0)) {
      metadata['voice'] = voice.json();
    }

    const data: Record<string, Object> = {};
    data['threadId'] = threadId;
    data['tools'] = ['__auto__'];
    data['enabledMCPServerIds'] = [];
    data['userMessage'] = userMessage;
    data['userMessageMetadata'] = metadata;
    data['fromQuickChat'] = false;
    if (replaceMessageId !== undefined && replaceMessageId.length > 0) {
      data['replaceMessageId'] = replaceMessageId;
    }
    if (model !== undefined && model.length > 0) {
      data['model'] = model;
    }
    if (reasoningEffort !== undefined && reasoningEffort.length > 0) {
      data['reasoningEffort'] = reasoningEffort;
    }
    side?.apply(data);

    const envelope: Record<string, Object> = {};
    envelope['type'] = 'generate_response';
    envelope['data'] = data;
    try {
      socket.send(JSON.stringify(envelope));
    } catch (_) {
      SOCKET_LOG.error('Could not write generate_response');
      return false;
    }
    SOCKET_LOG.info(`Sent generate_response to ${threadId}`);
    return true;
  }
  /**
   * Regenerates the reply to the thread's last user message:
   * `generate_response` with `regenerate: true` and no user message, which is
   * what the desktop's "retry from the conversation end" sends.
   */
  regenerate(threadId: string, model?: string, side?: SideTurn): boolean {
    const socket = this.socket;
    if (socket === undefined || socket.state() !== 1) {
      return false;
    }
    const data: Record<string, Object> = {};
    data['threadId'] = threadId;
    data['tools'] = ['__auto__'];
    data['enabledMCPServerIds'] = [];
    // The regenerate call carries no user message at all (not a null one):
    // the host treats a missing field as "reuse the last turn".
    data['regenerate'] = true;
    data['fromQuickChat'] = false;
    if (model !== undefined && model.length > 0) {
      data['model'] = model;
    }
    side?.apply(data);
    const envelope: Record<string, Object> = {};
    envelope['type'] = 'generate_response';
    envelope['data'] = data;
    socket.send(JSON.stringify(envelope));
    return true;
  }

  /** Stops the turn: `stop_generation` with the thread id (Android's `stopGeneration`). */
  stopGeneration(threadId: string): boolean {
    const socket = this.socket;
    if (socket === undefined || socket.state() !== 1) {
      return false;
    }
    const data: Record<string, Object> = {};
    data['threadId'] = threadId;
    const envelope: Record<string, Object> = {};
    envelope['type'] = 'stop_generation';
    envelope['data'] = data;
    socket.send(JSON.stringify(envelope));
    return true;
  }

  /** Mid-turn steering: `steer_generation`, same body shape. */
  steer(threadId: string, text: string, optimisticId: string): boolean {
    const socket = this.socket;
    if (socket === undefined || socket.state() !== 1) {
      return false;
    }
    const textPart: Record<string, Object> = {};
    textPart['type'] = 'text';
    textPart['text'] = text;
    const userMessage: Record<string, Object> = {};
    userMessage['role'] = 'user';
    userMessage['parts'] = [textPart];
    const metadata: Record<string, Object> = {};
    metadata['optimisticId'] = optimisticId;
    const data: Record<string, Object> = {};
    data['threadId'] = threadId;
    data['tools'] = ['__auto__'];
    data['enabledMCPServerIds'] = [];
    data['userMessage'] = userMessage;
    data['userMessageMetadata'] = metadata;
    data['fromQuickChat'] = false;
    const envelope: Record<string, Object> = {};
    envelope['type'] = 'steer_generation';
    envelope['data'] = data;
    socket.send(JSON.stringify(envelope));
    return true;
  }
}

/** One event off `/ws/threads`. */
export class ThreadEvent {
  type: string = '';
  /** The `data` object, kept as a JSON string for the fields the screens read. */
  raw: Record<string, Object> = {};

  static fromJson(text: string): ThreadEvent | undefined {
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const type = parsed['type'];
      if (typeof type !== 'string') {
        return undefined;
      }
      const event = new ThreadEvent();
      event.type = type as string;
      const data = parsed['data'];
      if (data !== undefined && typeof data === 'object') {
        event.raw = data as Record<string, Object>;
      }
      return event;
    } catch (e) {
      return undefined;
    }
  }

  threadId(): string | undefined {
    const v = this.raw['threadId'] ?? this.raw['id'];
    return typeof v === 'string' ? v as string : undefined;
  }

  messageId(): string | undefined {
    const v = this.raw['messageId'] ?? this.raw['id'];
    return typeof v === 'string' ? v as string : undefined;
  }

  isGenerating(): boolean | undefined {
    const v = this.raw['isGenerating'];
    return typeof v === 'boolean' ? v as boolean : undefined;
  }
}
