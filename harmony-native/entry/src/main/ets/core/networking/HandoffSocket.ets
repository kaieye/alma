import { JsonRead } from './JsonRead';
import { HostTransport, SocketLike } from './HostTransport';
import { Logger } from '../../platform/Logger';

/**
 * A frame of `/ws/handoff/user-questions` or `/ws/handoff/tool-approvals`:
 * `{type:"show", request}` or `{type:"resolved", decision:{requestId}}`.
 */
export enum HandoffEventKind {
  Connected,
  Show,
  Resolved
}

export class HandoffEvent {
  readonly kind: HandoffEventKind;
  /** For Show: the request object, as the server sent it. */
  readonly request: Record<string, Object> | undefined;
  /** For Resolved: the request id that went away. */
  readonly requestId: string;

  constructor(kind: HandoffEventKind, request: Record<string, Object> | undefined, requestId: string) {
    this.kind = kind;
    this.request = request;
    this.requestId = requestId;
  }

  static connected(): HandoffEvent {
    return new HandoffEvent(HandoffEventKind.Connected, undefined, '');
  }

  static show(request: Record<string, Object>): HandoffEvent {
    return new HandoffEvent(HandoffEventKind.Show, request, '');
  }

  static resolved(requestId: string): HandoffEvent {
    return new HandoffEvent(HandoffEventKind.Resolved, undefined, requestId);
  }
}

/**
 * What the handoff socket learns from one text frame. Pure: no socket, no
 * timers, so the parsing contract is unit-testable.
 *
 *   {type:"show", request:{...}}           -> Show(request)
 *   {type:"resolved", decision:{requestId}} -> Resolved(requestId)
 *   anything else / malformed JSON         -> undefined (ignored, as both clients do)
 */
export class HandoffFrame {
  static parse(text: string): HandoffEvent | undefined {
    const json = JsonRead.parseObject(text);
    if (json === undefined) {
      return undefined;
    }
    const type = JsonRead.string(json, 'type');
    if (type === 'show') {
      const request = JsonRead.object(json, 'request');
      if (request !== undefined) {
        return HandoffEvent.show(request);
      }
      return undefined;
    }
    if (type === 'resolved') {
      const decision = JsonRead.object(json, 'decision');
      const requestId = JsonRead.string(decision, 'requestId');
      if (requestId !== undefined) {
        return HandoffEvent.resolved(requestId);
      }
      return undefined;
    }
    return undefined;
  }
}

/**
 * Long-lived subscription to the host's pending questions (or tool approvals).
 *
 * Port of `HandoffSocket` in `android-native/.../networking/HandoffQuestions.kt`
 * and `ios-native/Alma/Networking/HandoffQuestions.swift`: dials the handoff
 * path over the host transport, publishes Connected / Show / Resolved, and
 * redials with backoff 1s -> 2s -> 4s -> 8s. Every (re)connect publishes
 * Connected, which the shell answers with a fresh GET so nothing raised while
 * the socket was down is missed.
 */
export class HandoffSocket {
  private static readonly MAX_REDIAL_MS: number = 8000;

  private readonly client: HostTransport;
  private readonly path: string;
  private socket: SocketLike | undefined = undefined;
  private listeners: Array<(event: HandoffEvent) => void> = [];
  private redialMs: number = 1000;
  private redialTimer: number = -1;
  private stopped: boolean = true;
  private dialedOpen: boolean = false;

  constructor(client: HostTransport, path: string) {
    this.client = client;
    this.path = path;
  }

  /** Subscribe to events. Returns a function that unsubscribes. */
  onEvent(listener: (event: HandoffEvent) => void): () => void {
    this.listeners.push(listener);
    return () => {
      const at = this.listeners.indexOf(listener);
      if (at >= 0) {
        this.listeners.splice(at, 1);
      }
    };
  }

  /** Opens the socket and keeps it open (redialling after a drop). */
  start(): void {
    if (!this.stopped) {
      return;
    }
    this.stopped = false;
    this.redialMs = 1000;
    this.connect();
  }

  /** Closes the socket and stops any pending redial. */
  stop(): void {
    this.stopped = true;
    if (this.redialTimer !== -1) {
      clearTimeout(this.redialTimer);
      this.redialTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    socket?.close(1000, 'client closed');
  }

  /** Skips the backoff wait: redials at once if a redial was pending. */
  redialNow(): void {
    if (this.stopped || this.redialTimer === -1) {
      return;
    }
    clearTimeout(this.redialTimer);
    this.redialTimer = -1;
    this.connect();
  }

  /** Drops the current socket so it redials at once. */
  kick(): void {
    const socket = this.socket;
    this.socket = undefined;
    socket?.close(1000, 'kick');
    if (!this.stopped && this.redialTimer === -1 && this.socket === undefined) {
      this.dial();
    }
  }

  isOpen(): boolean {
    return this.socket !== undefined && this.socket.state() === 1;
  }

  /** Feeds one received frame to the listeners (exported for tests). */
  deliver(text: string): void {
    if (this.stopped) {
      return;
    }
    this.onText(text);
  }

  private onText(text: string): void {
    const event = HandoffFrame.parse(text);
    if (event !== undefined) {
      this.publish(event);
    }
  }

  private publish(event: HandoffEvent): void {
    for (const listener of this.listeners) {
      listener(event);
    }
  }

  private connect(): void {
    if (this.stopped || this.socket !== undefined) {
      return;
    }
    this.dial();
  }

  private dial(): void {
    let socket: SocketLike;
    try {
      socket = this.client.openWebSocket(this.path);
    } catch (e) {
      Logger.warn(`handoff socket could not open ${this.path}`);
      this.scheduleRedial();
      return;
    }
    this.socket = socket;
    this.dialedOpen = false;
    socket.onopen = (): void => {
      if (this.socket !== socket) {
        return;
      }
      this.dialedOpen = true;
      // A live session starts the backoff schedule over (the next drop
      // waits 1s again).
      this.redialMs = 1000;
      Logger.info(`handoff socket open ${this.path}`);
      this.publish(HandoffEvent.connected());
    };
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (this.socket !== socket) {
        return;
      }
      if (typeof data === 'string') {
        this.onText(data);
      }
    };
    socket.onclose = (code: number, reason: string): void => {
      if (this.socket !== socket) {
        return;
      }
      this.socket = undefined;
      Logger.info(`handoff socket closed ${this.path}: ${code} ${reason}`);
      if (!this.stopped) {
        this.scheduleRedial();
      }
    };
    socket.onerror = (message: string): void => {
      if (this.socket !== socket) {
        return;
      }
      Logger.warn(`handoff socket error ${this.path}: ${message}`);
      // A socket that never opened may not get a close callback on every
      // transport; drop it and redial so the handoff never stalls.
      if (!this.dialedOpen) {
        this.socket = undefined;
        try {
          socket.close(1000, 'error');
        } catch (e) {
          // already closed
        }
        if (!this.stopped) {
          this.scheduleRedial();
        }
      }
    };
  }

  /** Redial after a drop: 1s, 2s, 4s, up to 8s. */
  private scheduleRedial(): void {
    if (this.stopped || this.redialTimer !== -1) {
      return;
    }
    const delay = this.redialMs;
    this.redialMs = Math.min(this.redialMs * 2, HandoffSocket.MAX_REDIAL_MS);
    this.redialTimer = setTimeout(() => {
      this.redialTimer = -1;
      if (!this.stopped && this.socket === undefined) {
        this.connect();
      }
    }, delay);
  }
}
