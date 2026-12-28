import { HostTransport, SocketLike } from '../networking/HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Utf8 } from '../markdown/Utf8';
import { Wire } from '../herdr/HerdrModels';

/**
 * The computer's terminals for one chat: the REST calls behind the Terminal
 * tab, and the `/ws/terminal/<id>` socket that mirrors one PTY.
 *
 * Port of iOS `Artifacts/ArtifactAPI.swift` (`terminalSessions` /
 * `createTerminal` / `killTerminal`) and `TerminalView.swift`'s
 * `TerminalHost.Coordinator`, and Android `Artifacts/ArtifactAPI.kt` with
 * `TerminalView.kt`'s `TerminalCoordinator`:
 *
 *   GET    /api/terminal/sessions?threadId=…   the thread's shells
 *   POST   /api/terminal/create                {workspaceId, threadId, name}
 *   DELETE /api/terminal/:id                   kill one
 *   WS     /ws/terminal/:id                    terminal_resize (first, so the
 *                                              replay lands on the grid),
 *                                              terminal_output (the scrollback
 *                                              replay, then live chunks),
 *                                              terminal_exit / terminal_killed /
 *                                              error
 *
 * Sizing is tmux's: the phone reports the grid that fits its screen (`resize`),
 * the server runs the PTY at the smallest grid any attached client asked for
 * and tells everyone (`terminal_resize`), so lines wrap to the phone while it
 * is looking and the computer's own size comes back when it leaves.
 *
 * Keystrokes leave in the order they were typed, one message at a time: a
 * message per key, each waiting for the last, paced typing at one key per
 * round trip, and on a slow link five seconds of typing came out a character
 * at a time long after (Discord: ylorn). Keys typed while a send is in
 * flight go together in the next message, still in order.
 */
export class TerminalSessionInfo {
  id: string = '';
  name: string = '';
  createdAt: string = '';
  /** The computer's grid; the phone lays its emulator out to the same size. */
  cols: number = 80;
  rows: number = 24;
  /** What the close button asks about: a program other than the shell holds
   *  the PTY. */
  busy: boolean = false;
  process: string = '';

  static from(raw: Record<string, Object> | undefined): TerminalSessionInfo | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = Wire.str(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const session = new TerminalSessionInfo();
    session.id = id;
    const name = Wire.str(raw, 'name');
    session.name = name !== undefined && name.length > 0 ? name : 'Terminal';
    session.createdAt = Wire.str(raw, 'createdAt') ?? '';
    const cols = Wire.num(raw, 'cols');
    const rows = Wire.num(raw, 'rows');
    session.cols = cols !== undefined ? Math.max(2, Math.floor(cols)) : 80;
    session.rows = rows !== undefined ? Math.max(1, Math.floor(rows)) : 24;
    session.busy = Wire.bool(raw, 'busy') ?? false;
    session.process = Wire.str(raw, 'process') ?? '';
    return session;
  }
}

/** The terminal REST surface, over the same paired `HostTransport`. */
export class TerminalClient {
  private readonly transport: HostTransport;

  constructor(transport: HostTransport) {
    this.transport = transport;
  }

  private async request(method: string, path: string, body?: Record<string, Object>): Promise<Record<string, Object> | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let encoded: Uint8Array | undefined = undefined;
    if (body !== undefined) {
      headers.set('content-type', 'application/json');
      encoded = Utf8.encode(JSON.stringify(body));
    }
    const response: TunnelHttpResponse = await this.transport.fetch(method, path, headers, encoded);
    if (response.status < 200 || response.status > 299) {
      return undefined;
    }
    return Wire.parseObject(Utf8.decode(response.body));
  }

  /** `GET /api/terminal/sessions?threadId=…` — the thread's shells, as the
   *  computer lists them. A failed read answers an empty list; the tab says so
   *  rather than claiming the chat has no project. */
  async sessions(threadId: string): Promise<TerminalSessionInfo[]> {
    const text = `/api/terminal/sessions?threadId=${encodeURIComponent(threadId)}`;
    const raw = await this.request('GET', text);
    const out: TerminalSessionInfo[] = [];
    if (raw === undefined) {
      return out;
    }
    const rows = raw['sessions'];
    if (!Array.isArray(rows)) {
      return out;
    }
    for (const entry of rows as Object[]) {
      if (entry !== null && entry !== undefined && typeof entry === 'object' && !Array.isArray(entry)) {
        const session = TerminalSessionInfo.from(entry as Record<string, Object>);
        if (session !== undefined) {
          out.push(session);
        }
      }
    }
    return out;
  }

  /** `POST /api/terminal/create` — returns the new session's id, or
   *  undefined when the computer refused. */
  async create(workspaceId: string, threadId: string, name: string, cwd: string = ''): Promise<string | undefined> {
    const fields: Record<string, Object> = {};
    fields['workspaceId'] = workspaceId;
    fields['threadId'] = threadId;
    fields['name'] = name;
    if (cwd.length > 0) {
      fields['cwd'] = cwd;
    }
    const raw = await this.request('POST', '/api/terminal/create', fields);
    const id = raw !== undefined ? Wire.str(raw, 'sessionId') : undefined;
    return id !== undefined && id.length > 0 ? id : undefined;
  }

  /** `DELETE /api/terminal/:id` — kills the computer's PTY (the
   *  `terminal_closed` broadcast drops it everywhere). */
  async kill(id: string): Promise<boolean> {
    const response = await this.transport.fetch('DELETE', `/api/terminal/${encodeURIComponent(id)}`,
      TerminalClient.jsonHeaders());
    return response.status >= 200 && response.status <= 299;
  }

  private static jsonHeaders(): Map<string, string> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    return headers;
  }
}

/** What the socket reported, as the view consumes it. */
export enum TerminalFrameKind {
  Output,
  Resize,
  Ended,
  Error
}

export class TerminalFrame {
  readonly kind: TerminalFrameKind;
  readonly data: string;
  readonly cols: number;
  readonly rows: number;
  readonly note: string;

  constructor(kind: TerminalFrameKind, data: string, cols: number, rows: number, note: string) {
    this.kind = kind;
    this.data = data;
    this.cols = cols;
    this.rows = rows;
    this.note = note;
  }

  /** One `/ws/terminal/<id>` text frame, or undefined for anything else. */
  static parse(text: string): TerminalFrame | undefined {
    const json = Wire.parseObject(text);
    if (json === undefined) {
      return undefined;
    }
    const type = Wire.str(json, 'type') ?? '';
    if (type === 'terminal_output') {
      const data = Wire.str(json, 'data') ?? '';
      return data.length > 0 ? new TerminalFrame(TerminalFrameKind.Output, data, 0, 0, '') : undefined;
    }
    if (type === 'terminal_resize') {
      const cols = Wire.num(json, 'cols');
      const rows = Wire.num(json, 'rows');
      if (cols === undefined || rows === undefined) {
        return undefined;
      }
      const c = Math.floor(cols);
      const r = Math.floor(rows);
      // node-pty refuses a grid under 2 cols or 1 row; the server never sends one.
      return c >= 2 && r >= 1 ? new TerminalFrame(TerminalFrameKind.Resize, '', c, r, '') : undefined;
    }
    if (type === 'terminal_exit') {
      const code = Wire.num(json, 'exitCode');
      const note = code !== undefined ? `Session ended (exit ${Math.floor(code)})` : 'Session ended';
      return new TerminalFrame(TerminalFrameKind.Ended, '', 0, 0, note);
    }
    if (type === 'terminal_killed') {
      return new TerminalFrame(TerminalFrameKind.Ended, '', 0, 0, 'Session ended');
    }
    if (type === 'error') {
      const detail = Wire.str(json, 'error') ?? 'Terminal unavailable';
      return new TerminalFrame(TerminalFrameKind.Error, '', 0, 0, detail);
    }
    return undefined;
  }
}

/**
 * One PTY's socket: the redial loop, the ordered input queue and the
 * fit report.
 *
 * The loop redials on a drop (300ms, then 1s, 2s, 4s, capped at 8s) and stays
 * quiet for the first two, because the relay drops the phone's sockets each
 * time the computer's own link to it blips and they are back in seconds; only
 * from the third try does it say "Reconnecting…" (both clients' behaviour).
 */
export class TerminalConnection {
  static readonly MAX_REDIAL_MS: number = 8000;
  private static readonly QUIET_REDIALS: number = 2;

  private readonly socketPath: string;
  private readonly transport: HostTransport;
  private readonly onFrame: (frame: TerminalFrame) => void;
  private readonly onState: (note: string, ended: boolean) => void;

  private socket: SocketLike | undefined = undefined;
  private closedByUser: boolean = false;
  /** The shell is gone (exit, killed, or the session was not found): no more
   *  dials, and no more input. */
  private ended: boolean = false;
  private attempt: number = 0;
  private redialTimer: number = -1;
  private openedAt: number = 0;

  /** The grid the phone fits, last reported (and re-sent on reconnect). */
  private fit: TerminalGridInfo | undefined = undefined;
  private fitTimer: number = -1;

  /** Keys typed and not yet sent, the grid waiting behind them, and whether
   *  a drain is already scheduled (so keys in the same frame leave together,
   *  as both clients' queues do). */
  private pendingInput: string = '';
  private pendingResize: TerminalGridInfo | undefined = undefined;
  private drainTimer: number = -1;

  constructor(transport: HostTransport, sessionId: string,
              onFrame: (frame: TerminalFrame) => void,
              onState: (note: string, ended: boolean) => void) {
    this.transport = transport;
    this.socketPath = `/ws/terminal/${encodeURIComponent(sessionId)}`;
    this.onFrame = onFrame;
    this.onState = onState;
  }

  /** Opens the socket (idempotent). */
  connect(): void {
    if (this.socket !== undefined || this.closedByUser || this.ended) {
      return;
    }
    let socket: SocketLike;
    try {
      socket = this.transport.openWebSocket(this.socketPath);
    } catch (e) {
      this.scheduleRedial();
      return;
    }
    this.socket = socket;
    socket.onopen = (): void => {
      if (this.socket !== socket) {
        return;
      }
      this.openedAt = Date.now();
      this.attempt = 0;
      const fit = this.fit;
      if (fit !== undefined) {
        this.sendMessage(TerminalConnection.resizeMessage(fit.cols, fit.rows));
      }
      this.onState('', false);
    };
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (this.socket !== socket || typeof data !== 'string') {
        return;
      }
      const frame = TerminalFrame.parse(data);
      if (frame === undefined) {
        return;
      }
      if (frame.kind === TerminalFrameKind.Ended || frame.kind === TerminalFrameKind.Error) {
        this.ended = true;
      }
      this.onFrame(frame);
      if (this.ended) {
        this.stop();
      }
    };
    socket.onclose = (): void => {
      if (this.socket !== socket) {
        return;
      }
      this.socket = undefined;
      if (!this.closedByUser && !this.ended) {
        this.scheduleRedial();
      }
    };
    socket.onerror = (): void => {
      // A socket that never opened never fires onclose on every transport:
      // treat an error while still connecting as the drop it is.
      if (this.socket === socket && socket.state() < 1) {
        this.socket = undefined;
        if (!this.closedByUser && !this.ended) {
          this.scheduleRedial();
        }
      }
    };
  }

  /** Is there a live socket to take a keystroke? */
  isOpen(): boolean {
    return this.socket !== undefined && this.socket.state() === 1 && !this.ended;
  }

  didEnd(): boolean {
    return this.ended;
  }

  /**
   * One keystroke (or several pasted at once): queued in order, and one
   * message carries whatever piled up while the previous one was going out.
   * False when there is no socket to take it.
   */
  sendInput(text: string): boolean {
    if (!this.isOpen() || text.length === 0) {
      return false;
    }
    this.pendingInput += text;
    this.drain();
    return true;
  }

  /**
   * The grid the phone fits settled (rotation, keyboard, font): reported
   * once the layout passes stop, 150ms later, not at every step.
   */
  reportFit(cols: number, rows: number): void {
    const current = this.fit;
    if (current !== undefined && current.cols === cols && current.rows === rows) {
      return;
    }
    this.fit = new TerminalGridInfo(cols, rows);
    if (this.fitTimer !== -1) {
      clearTimeout(this.fitTimer);
    }
    this.fitTimer = setTimeout(() => {
      this.fitTimer = -1;
      const fit = this.fit;
      if (fit !== undefined) {
        this.sendResize(fit.cols, fit.rows);
      }
    }, 150);
  }

  /** Leaves the session (the view closed): stops the redial and the socket.
   *  The PTY keeps running on the computer, as both clients' does. */
  stop(): void {
    this.closedByUser = true;
    if (this.redialTimer !== -1) {
      clearTimeout(this.redialTimer);
      this.redialTimer = -1;
    }
    if (this.fitTimer !== -1) {
      clearTimeout(this.fitTimer);
      this.fitTimer = -1;
    }
    if (this.drainTimer !== -1) {
      clearTimeout(this.drainTimer);
      this.drainTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    this.pendingInput = '';
    socket?.close(1000, 'client closed');
  }

  private static resizeMessage(cols: number, rows: number): string {
    const body: Record<string, Object> = {};
    body['type'] = 'resize';
    body['cols'] = cols;
    body['rows'] = rows;
    return JSON.stringify(body);
  }

  private static inputMessage(data: string): string {
    const body: Record<string, Object> = {};
    body['type'] = 'input';
    body['data'] = data;
    return JSON.stringify(body);
  }

  private sendResize(cols: number, rows: number): void {
    if (!this.isOpen()) {
      return;
    }
    this.pendingResize = new TerminalGridInfo(cols, rows);
    this.drain();
  }

  /** Schedules one flush for whatever is queued now. */
  private drain(): void {
    if (this.drainTimer !== -1 || !this.isOpen()) {
      return;
    }
    this.drainTimer = setTimeout(() => {
      this.drainTimer = -1;
      this.flush();
    }, 0);
  }

  /** Empties the queue in order: the grid first when it was waiting, then
   *  everything typed since the last message, as one `input`. */
  private flush(): void {
    const socket = this.socket;
    if (socket === undefined || !this.isOpen()) {
      return;
    }
    try {
      const resize = this.pendingResize;
      if (resize !== undefined) {
        this.pendingResize = undefined;
        socket.send(TerminalConnection.resizeMessage(resize.cols, resize.rows));
      }
      if (this.pendingInput.length > 0) {
        const batch = this.pendingInput;
        this.pendingInput = '';
        socket.send(TerminalConnection.inputMessage(batch));
      }
    } catch (e) {
      // A send that failed means the socket is going: the redial takes over.
    }
  }

  private sendMessage(text: string): void {
    try {
      this.socket?.send(text);
    } catch (e) {
      // Same as above.
    }
  }

  private scheduleRedial(): void {
    if (this.redialTimer !== -1 || this.closedByUser || this.ended) {
      return;
    }
    this.attempt += 1;
    if (this.attempt > TerminalConnection.QUIET_REDIALS) {
      this.onState('Reconnecting…', false);
    }
    const delay = this.attempt === 1 ? 300 : Math.min(TerminalConnection.MAX_REDIAL_MS, 1000 * Math.pow(2, this.attempt - 2));
    this.redialTimer = setTimeout(() => {
      this.redialTimer = -1;
      if (!this.closedByUser && !this.ended) {
        this.connect();
      }
    }, delay);
  }
}

/**
 * One `terminal_created` / `terminal_closed` broadcast for a chat, as the
 * shell's thread socket saw it. iOS routes these through
 * `WorkspaceModel.handleTerminalEvent`; HarmonyOS passes the notice down as a
 * prop because the shell does not own the tab's component.
 */
export class TerminalNotice {
  /** 'terminal_created' or 'terminal_closed'. */
  readonly type: string;
  readonly sessionId: string;
  readonly threadId: string;
  /** Rising so a second notice of the same kind still reaches the tab. */
  readonly seq: number;

  constructor(type: string, sessionId: string, seq: number, threadId: string = '') {
    this.type = type;
    this.sessionId = sessionId;
    this.seq = seq;
    this.threadId = threadId;
  }

  static none(): TerminalNotice {
    return new TerminalNotice('', '', 0);
  }

  static fromEvent(event: Record<string, Object>, seq: number, eventType?: string): TerminalNotice | undefined {
    const type = eventType ?? Wire.str(event, 'type');
    if (type !== 'terminal_created' && type !== 'terminal_closed') {
      return undefined;
    }
    const sessionId = Wire.str(event, 'sessionId') ?? '';
    return new TerminalNotice(type, sessionId, seq, Wire.str(event, 'threadId') ?? '');
  }
}

/** One grid: columns and rows, as `terminal_resize` reports it. */
export class TerminalGridInfo {
  readonly cols: number;
  readonly rows: number;

  constructor(cols: number, rows: number) {
    this.cols = cols;
    this.rows = rows;
  }
}
