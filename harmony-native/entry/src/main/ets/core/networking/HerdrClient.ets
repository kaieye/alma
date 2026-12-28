import { util } from '@kit.ArkTS';
import { HostTransport, SocketLike } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import { Logger } from '../../platform/Logger';
import {
  AgentStatus,
  HerdrChatAnswer,
  HerdrChatTurns,
  HerdrEnvelope,
  HerdrInfo,
  HerdrPane,
  HerdrRpcError,
  HerdrSnapshot,
  HerdrWorkspace,
  PromptReceipt,
  Wire
} from '../herdr/HerdrModels';
import { FeedKind, HerdrFeed } from '../herdr/HerdrModel';
import { HerdrSent } from '../herdr/AgentDockOutputs';
import { DeviceIdentity } from '../../features/pairing/DeviceIdentity';
import { WorkspaceFileContent, WorkspaceFileNode, WorkspaceFilePath, WorkspaceFileTree } from '../workspace/WorkspaceFiles';

/**
 * The herdr routes on the host: `/api/herdr/*` over `HostTransport` (both the
 * relay tunnel and a plaintext direct pairing), and the `/ws/herdr?delta=1`
 * socket that feeds the Agents home.
 *
 * Port of the herdr side of `android-native/.../agents/AgentsModel.kt` and
 * `ios-native/Alma/Agents/AgentsModel.swift`, cut down to the Agents home and
 * one pane's chat: info, mutes/pins/groups/later are loaded once; snapshot →
 * snapshot_delta → herdr online/offline arrives on the socket; prompt and stop
 * go through `/api/herdr/rpc`.
 *
 * The socket redials with the same schedule as `ThreadSocket` (1s → 2s → 4s
 * → 8s, reset after a healthy session), and an out-of-step delta closes the
 * socket so the next dial starts from a whole snapshot (Android behaviour).
 */
export class HerdrClient {
  private static readonly HEALTHY_SESSION_MS: number = 5000;
  private static readonly MAX_REDIAL_MS: number = 8000;
  /** A command's settle window while herdr says an agent is still starting. */
  private static readonly COMPOSER_SETTLE_MS: number = 8000;
  private static readonly PROMPT_RETRY_MS: number = 500;
  private static readonly IDEMPOTENCY_HEADER: string = 'x-alma-idempotency-key';

  private readonly client: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  private socket: SocketLike | undefined = undefined;
  private closedByUser: boolean = false;
  private readonly paneSockets: Set<() => void> = new Set<() => void>();
  private redialMs: number = 1000;
  private redialTimer: number = -1;
  private openedAt: number = 0;

  /** The held snapshot and seq for deltas (`HerdrFeed`). */
  private readonly feed: HerdrFeed = new HerdrFeed();

  /** Whether herdr runs on the Mac; null until `/api/herdr/info` answers. */
  available: boolean | undefined = undefined;
  herdrOnline: boolean = true;
  offlineReason: string = '';
  snapshot: HerdrSnapshot = HerdrSnapshot.empty();
  /** The snapshot came from the Mac, not from disk/last time. */
  live: boolean = false;
  /** The socket is open and has said hello — or was, less than a moment ago. */
  connected: boolean = false;
  /** The chats and workspaces pinned to the top (`GET /api/herdr/pins` and
   *  the `pins` socket message). */
  pins: HerdrPins = new HerdrPins();

  private listeners: Array<(event: HerdrEvent) => void> = [];
  private snapshotListeners: Array<(snapshot: HerdrSnapshot) => void> = [];

  constructor(client: HostTransport, device?: DeviceHeaders) {
    this.client = client;
    this.device = device;
  }

  /** Subscribe to topology changes and herdr online/offline. Returns an unsubscribe. */
  onEvent(listener: (event: HerdrEvent) => void): () => void {
    this.listeners.push(listener);
    return () => {
      const at = this.listeners.indexOf(listener);
      if (at >= 0) {
        this.listeners.splice(at, 1);
      }
    };
  }

  /** Subscribe to snapshot updates only. */
  onSnapshot(listener: (snapshot: HerdrSnapshot) => void): () => void {
    this.snapshotListeners.push(listener);
    return () => {
      const at = this.snapshotListeners.indexOf(listener);
      if (at >= 0) {
        this.snapshotListeners.splice(at, 1);
      }
    };
  }

  private emit(event: HerdrEvent): void {
    for (const listener of this.listeners.slice()) {
      listener(event);
    }
  }

  private emitSnapshot(): void {
    for (const listener of this.snapshotListeners) {
      listener(this.snapshot);
    }
  }

  private headers(extra?: Map<string, string>): Map<string, string> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    if (extra !== undefined) {
      extra.forEach((value: string, key: string) => {
        headers.set(key, value);
      });
    }
    this.device?.apply(headers);
    return headers;
  }

  private async request(method: string, path: string, jsonBody?: string, keyed: boolean = false): Promise<TunnelHttpResponse> {
    this.checkOpen();
    const headers = this.headers();
    let body: Uint8Array | undefined = undefined;
    if (jsonBody !== undefined) {
      headers.set('content-type', 'application/json');
      body = new util.TextEncoder().encodeInto(jsonBody);
    }
    if (keyed) {
      headers.set(HerdrClient.IDEMPOTENCY_HEADER, DeviceIdentity.freshId());
    }
    return this.client.fetch(method, path, headers, body);
  }

  private static textOf(response: TunnelHttpResponse): string {
    try {
      return new util.TextDecoder().decodeToString(response.body);
    } catch (e) {
      return '';
    }
  }

  /** `GET /api/herdr/info` — undefined on a non-2xx or non-JSON answer (an
   *  older Alma answers unknown routes with its web app). */
  async info(): Promise<HerdrInfo | undefined> {
    const response = await this.request('GET', '/api/herdr/info');
    if (response.status < 200 || response.status > 299) {
      return undefined;
    }
    return HerdrInfo.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /**
   * Checks whether the host has herdr and starts the live socket. Stores
   * `available` (null while asking, false when the host has no herdr, true
   * when it does) and resolves once the answer is known.
   */
  async start(): Promise<void> {
    let tries = 0;
    while (!this.closedByUser && this.available === undefined && tries < 40) {
      tries += 1;
      try {
        const response = await this.request('GET', '/api/herdr/info');
        if (this.closedByUser) {
          break;
        }
        const ok = response.status >= 200 && response.status <= 299;
        if (ok || response.status === 404) {
          const info = ok ? HerdrInfo.from(Wire.parseObject(HerdrClient.textOf(response))) : undefined;
          this.available = ok && info !== undefined;
          if (info !== undefined) {
            this.herdrOnline = info.online;
            this.offlineReason = info.offlineReason;
          }
        } else {
          await HerdrClient.sleep(3000);
        }
      } catch (e) {
        await HerdrClient.sleep(3000);
      }
    }
    this.checkOpen();
    if (this.available !== true) {
      return;
    }
    const pins = await this.fetchPins();
    this.checkOpen();
    this.pins = pins;
    this.connect();
  }

  /** Closes the socket and stops any pending redial. */
  close(): void {
    if (this.closedByUser) {
      return;
    }
    this.closedByUser = true;
    if (this.redialTimer !== -1) {
      clearTimeout(this.redialTimer);
      this.redialTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    this.connected = false;
    socket?.close(1000, 'client closed');
    for (const stop of this.paneSockets) {
      stop();
    }
    this.emit(new HerdrEvent('disposed'));
  }

  isClosed(): boolean {
    return this.closedByUser;
  }

  private checkOpen(): void {
    if (this.closedByUser) {
      throw new Error('The herdr host changed.');
    }
  }

  /** Whether the socket is open. */
  isOpen(): boolean {
    return this.socket !== undefined && this.socket.state() === 1;
  }

  private connect(): void {
    if (this.socket !== undefined || this.closedByUser) {
      return;
    }
    const socket = this.client.openWebSocket('/ws/herdr?delta=1');
    this.socket = socket;

    socket.onopen = (): void => {
      if (this.socket !== socket) {
        return;
      }
      this.openedAt = Date.now();
      this.connected = true;
      this.emit(new HerdrEvent('open'));
      Logger.info('herdr socket open');
    };
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (this.socket !== socket || typeof data !== 'string') {
        return;
      }
      const ok = this.handleText(data);
      if (!ok) {
        // Out of step: a new socket starts with a whole snapshot.
        try {
          socket.close(4000, 'delta mismatch');
        } catch (e) {
          // already closed
        }
      }
    };
    socket.onclose = (code: number, reason: string): void => {
      if (this.socket !== socket) {
        return;
      }
      this.socket = undefined;
      this.connected = false;
      Logger.info(`herdr socket closed: ${code} ${reason}`);
      this.emit(new HerdrEvent('close'));
      if (!this.closedByUser) {
        this.scheduleRedial();
      }
    };
    socket.onerror = (message: string): void => {
      Logger.warn(`herdr socket error: ${message}`);
      // A socket that never opened never fires onclose on every transport:
      // treat an error while the bridge is still connecting as a drop so the
      // redial schedule runs and the home leaves its spinner.
      if (this.socket === socket && socket.state() < 1) {
        this.socket = undefined;
        this.connected = false;
        this.emit(new HerdrEvent('close'));
        if (!this.closedByUser) {
          this.scheduleRedial();
        }
      }
    };
  }

  /** Applies one socket message. Returns false when a delta didn't fit the held
   *  snapshot (the caller closes the socket to redial for a whole one). */
  handleText(text: string): boolean {
    const envelope = HerdrEnvelope.fromText(text);
    if (envelope === undefined) {
      return true;
    }
    const result = this.feed.handle(envelope);
    if (result.kind === FeedKind.Mismatch) {
      return false;
    }
    if (result.kind === FeedKind.Snapshot || result.kind === FeedKind.Delta) {
      if (result.raw !== undefined) {
        this.take(HerdrSnapshot.from(result.raw));
      }
      return true;
    }
    if (result.kind === FeedKind.Other && envelope.type === 'pins') {
      const pins = new HerdrPins();
      pins.tabs = Wire.strings(envelope.raw, 'tabs') ?? [];
      pins.workspaces = Wire.strings(envelope.raw, 'workspaces') ?? [];
      this.pins = pins;
      this.emit(new HerdrEvent('pins'));
      return true;
    }
    if (result.kind === FeedKind.Herdr) {
      const online = Wire.bool(envelope.raw, 'online') ?? true;
      const wasOnline = this.herdrOnline;
      this.herdrOnline = online;
      this.offlineReason = online ? '' : (Wire.str(envelope.raw, 'reason') ?? '');
      if (!online) {
        this.snapshot = HerdrSnapshot.empty();
        this.live = true;
        this.emitSnapshot();
      } else if (!wasOnline && this.snapshot.panes.length === 0 && this.snapshot.workspaces.length === 0) {
        // Back from offline: the blank held is offline's, not this herdr's
        // (its snapshot comes next). Live on it read every chat as closed.
        this.live = false;
      }
      this.emit(new HerdrEvent('herdr'));
    }
    return true;
  }

  private take(snapshot: HerdrSnapshot): void {
    this.snapshot = snapshot;
    this.live = true;
    this.emit(new HerdrEvent('snapshot'));
    this.emitSnapshot();
  }

  /**
   * Redial after a drop: 1s, 2s, 4s, up to 8s, reset after a healthy session
   * (>= 5s). Same schedule as `ThreadSocket`.
   */
  private scheduleRedial(): void {
    if (this.redialTimer !== -1 || this.closedByUser) {
      return;
    }
    const lived = this.openedAt > 0 ? Date.now() - this.openedAt : 0;
    if (lived >= HerdrClient.HEALTHY_SESSION_MS) {
      this.redialMs = 1000;
    }
    const delay = this.redialMs;
    this.redialMs = Math.min(this.redialMs * 2, HerdrClient.MAX_REDIAL_MS);
    this.redialTimer = setTimeout(() => {
      this.redialTimer = -1;
      if (!this.closedByUser) {
        this.connect();
      }
    }, delay);
  }

  /** Follows one pane's transcript from the last byte offset confirmed by REST or WS. */
  followChat(paneID: string, from: number, onText: (text: string) => void, onDrop: () => void): (() => void) | undefined {
    return this.followPane(`/ws/herdr/chat?pane=${encodeURIComponent(paneID)}&from=${from}`, onText, onDrop);
  }

  /** Follows the full screen frames of the terminal currently on display. */
  followScreen(paneID: string, onText: (text: string) => void, onDrop: () => void): (() => void) | undefined {
    return this.followPane(`/ws/herdr/screen?pane=${encodeURIComponent(paneID)}`, onText, onDrop);
  }

  private followPane(path: string, onText: (text: string) => void, onDrop: () => void): (() => void) | undefined {
    if (this.closedByUser) {
      return undefined;
    }
    let socket: SocketLike;
    try {
      socket = this.client.openWebSocket(path);
    } catch (_) {
      return undefined;
    }
    const stop = (): void => {
      if (!this.paneSockets.delete(stop)) {
        return;
      }
      socket.onmessage = undefined;
      socket.onerror = undefined;
      socket.onclose = undefined;
      socket.close(1000, 'pane stream closed');
    };
    const drop = (): void => {
      if (this.paneSockets.has(stop)) {
        stop();
        onDrop();
      }
    };
    this.paneSockets.add(stop);
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (!this.closedByUser && this.paneSockets.has(stop) && typeof data === 'string') {
        onText(data);
      }
    };
    socket.onerror = drop;
    socket.onclose = drop;
    return stop;
  }

  /** `GET /api/herdr/chat?pane=&limit=[&before=]` — one page of a pane's chat. */
  async chat(paneID: string, limit: number = 60, before?: number): Promise<HerdrChatAnswer> {
    let path = `/api/herdr/chat?pane=${encodeURIComponent(paneID)}&limit=${limit}`;
    if (before !== undefined) {
      path += `&before=${before}`;
    }
    const response = await this.request('GET', path);
    if (response.status < 200 || response.status > 299) {
      return new HerdrChatAnswer();
    }
    return HerdrChatAnswer.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** `GET /api/herdr/chat?pane=&since=end` — what came after `end`, for live
   *  refresh without re-reading the whole page. */
  async chatSince(paneID: string, since: number, limit: number = 200): Promise<HerdrChatAnswer> {
    const path = `/api/herdr/chat?pane=${encodeURIComponent(paneID)}&limit=${limit}&since=${since}`;
    const response = await this.request('GET', path);
    if (response.status < 200 || response.status > 299) {
      return new HerdrChatAnswer();
    }
    return HerdrChatAnswer.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** `GET /api/herdr/chat/turns?pane=` — every user message of a session. */
  async chatTurns(paneID: string): Promise<HerdrChatTurns> {
    const path = `/api/herdr/chat/turns?pane=${encodeURIComponent(paneID)}`;
    const response = await this.request('GET', path);
    if (response.status < 200 || response.status > 299) {
      return new HerdrChatTurns();
    }
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (raw === undefined || Wire.obj(raw, 'error') !== undefined) {
      return new HerdrChatTurns();
    }
    return HerdrChatTurns.from(raw);
  }

  async files(paneID: string, directory: string, showHidden: boolean): Promise<WorkspaceFileNode[]> {
    if (directory.length > 0 && WorkspaceFilePath.encode(directory) === undefined) {
      throw new Error('Invalid folder path.');
    }
    const response = await this.paneFileResource(paneID, '/api/herdr/files',
      `&dir=${encodeURIComponent(directory)}&showHiddenFiles=${showHidden}`);
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (raw === undefined || !Array.isArray(raw['files'])) {
      throw new Error('The computer returned an invalid file list.');
    }
    // Hosts that predate the dir query return one recursive tree at its root.
    if (Wire.str(raw, 'dir') === undefined) {
      return WorkspaceFileTree.from(raw)?.childrenAt(directory) ?? [];
    }
    return WorkspaceFileNode.list(raw, 'files', directory);
  }

  async fileContent(paneID: string, path: string): Promise<WorkspaceFileContent> {
    this.checkFilePath(path);
    const response = await this.paneFileResource(paneID, '/api/herdr/files/content',
      `&path=${encodeURIComponent(path)}&maxBytes=400000`);
    const file = WorkspaceFileContent.from(Wire.parseObject(HerdrClient.textOf(response)));
    if (file === undefined) {
      throw new Error('The computer returned an invalid file preview.');
    }
    return file;
  }

  async fileBytes(paneID: string, path: string): Promise<Uint8Array> {
    this.checkFilePath(path);
    return (await this.paneFileResource(paneID, '/api/herdr/files/binary', `&path=${encodeURIComponent(path)}`)).body;
  }

  /**
   * Fetches a file the pane's agent sent with `alma send`
   * (`GET /api/herdr/sent?pane=&path=` — only a path from a finished,
   * successful send is served). Returns the bytes; throws with the wording
   * `HerdrSent.fetch` uses on iOS when the computer refuses it.
   */
  async sent(paneID: string, path: string): Promise<Uint8Array> {
    const response = await this.request('GET', HerdrSent.url(paneID, path));
    if (response.status >= 200 && response.status <= 299) {
      return response.body;
    }
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw === undefined ? '' : Wire.str(raw, 'error') ?? '';
    switch (response.status) {
      case 404:
        if (error === 'Route not found') {
          throw new Error('Update Alma on your computer to open files agents send.');
        }
        throw new Error('This file is no longer on your computer.');
      case 413:
        throw new Error('This file is too large to open on the phone.');
      default:
        throw new Error(`HTTP ${response.status}`);
    }
  }

  /**
   * `GET /api/herdr/subagent?pane=&tool=&limit=` — one `Agent`/`Task` call's
   * own transcript, read for the Outputs subagent picker. An answer with no
   * page carries the error code (`subagent_not_found`, `read_failed`, ...).
   */
  async subagent(paneID: string, toolID: string, limit: number = 400): Promise<HerdrChatAnswer> {
    const path = `/api/herdr/subagent?pane=${encodeURIComponent(paneID)}` +
      `&tool=${encodeURIComponent(toolID)}&limit=${limit}`;
    const response = await this.request('GET', path);
    if (response.status === 404) {
      const answer = new HerdrChatAnswer();
      answer.errorCode = 'outdated';
      return answer;
    }
    if (response.status < 200 || response.status > 299) {
      return new HerdrChatAnswer();
    }
    return HerdrChatAnswer.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  private checkFilePath(path: string): void {
    if (WorkspaceFilePath.encode(path) === undefined) {
      throw new Error('Invalid file path.');
    }
  }

  private async paneFileResource(paneID: string, endpoint: string, query: string): Promise<TunnelHttpResponse> {
    const response = await this.request('GET', `${endpoint}?pane=${encodeURIComponent(paneID)}${query}`);
    if (response.status < 200 || response.status > 299) {
      const raw = Wire.parseObject(HerdrClient.textOf(response));
      const error = raw === undefined ? '' : Wire.str(raw, 'error') ?? '';
      if (response.status === 404 && (!error || error === 'Route not found')) {
        throw new Error('Update Alma on your computer to browse an agent’s files.');
      }
      throw new Error(error || 'Could not read the agent’s files.');
    }
    return response;
  }

  /** `GET /api/herdr/workspaces` — workspaces and their chats (the web route,
   *  for a host that answers it instead of a snapshot). */
  async workspaces(): Promise<HerdrSnapshot> {
    const response = await this.request('GET', '/api/herdr/workspaces');
    if (response.status < 200 || response.status > 299) {
      return HerdrSnapshot.empty();
    }
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (raw === undefined) {
      return HerdrSnapshot.empty();
    }
    const snap = HerdrSnapshot.empty();
    for (const entry of Wire.list(raw, 'workspaces')) {
      const workspace = HerdrWorkspace.from(entry);
      if (workspace === undefined) {
        continue;
      }
      snap.workspaces.push(workspace);
      for (const chat of Wire.list(entry, 'chats')) {
        const pane = HerdrPane.fromChatRow(chat, workspace.id);
        if (pane !== undefined) {
          snap.panes.push(pane);
        }
      }
    }
    return snap;
  }

  /** Refreshes the pins from the host and tells the home. */
  async reloadPins(): Promise<void> {
    this.pins = await this.fetchPins();
    this.emit(new HerdrEvent('pins'));
  }

  /** `GET /api/herdr/pins` — `{tabs, workspaces}`; empty on an older host. */
  private async fetchPins(): Promise<HerdrPins> {
    const response = await this.request('GET', '/api/herdr/pins');
    const pins = new HerdrPins();
    if (response.status < 200 || response.status > 299) {
      return pins;
    }
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (raw === undefined) {
      return pins;
    }
    pins.tabs = Wire.strings(raw, 'tabs') ?? [];
    pins.workspaces = Wire.strings(raw, 'workspaces') ?? [];
    return pins;
  }

  /** `POST /api/herdr/rpc` — one herdr socket method (`agent.prompt`, …).
   *  Throws `HerdrRpcError` when herdr refused it. */
  async rpc(method: string, params: Record<string, Object>, keyed: boolean): Promise<Object | undefined> {
    const body: Record<string, Object> = {};
    body['method'] = method;
    body['params'] = params;
    const response = await this.request('POST', '/api/herdr/rpc', JSON.stringify(body), keyed);
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    if (error !== undefined) {
      throw new HerdrRpcError(Wire.str(error, 'code') ?? '', Wire.str(error, 'message') ?? 'herdr error');
    }
    if (response.status < 200 || response.status > 299) {
      throw new HerdrRpcError('', `The computer answered with HTTP ${response.status}.`);
    }
    return raw !== undefined ? raw['result'] : undefined;
  }

  /**
   * Sends a prompt to a pane: `agent.prompt` with `{target: paneID, text}`,
   * keyed with an idempotency key so a link drop can't run it twice. When
   * herdr says the agent is still starting, retries until the settle window,
   * then falls back to pasting the text and pressing Enter
   * (`pane.send_text` + `pane.send_keys`), as Android's `prompt` /
   * `pastePrompt` do.
   */
  async prompt(paneID: string, text: string): Promise<PromptReceipt> {
    const deadline = Date.now() + HerdrClient.COMPOSER_SETTLE_MS;
    while (true) {
      try {
        const params: Record<string, Object> = {};
        params['target'] = paneID;
        params['text'] = text;
        await this.rpc('agent.prompt', params, true);
        return new PromptReceipt(false);
      } catch (e) {
        const err = e as HerdrRpcError;
        const message = err.message ?? '';
        const code = err.code ?? '';
        const warming = HerdrErrors.starting(code, message);
        if (warming && Date.now() < deadline) {
          await HerdrClient.sleep(HerdrClient.PROMPT_RETRY_MS);
          continue;
        }
        if (!warming && !HerdrErrors.notReady(message)) {
          if (e instanceof Error) {
          throw e;
        }
        throw new Error(message);
        }
        return this.pastePrompt(paneID, text);
      }
    }
  }

  /** Pastes `text` into the agent's box and presses Enter. */
  private async pastePrompt(paneID: string, text: string): Promise<PromptReceipt> {
    const pastedParams: Record<string, Object> = {};
    pastedParams['pane_id'] = paneID;
    pastedParams['text'] = `\u001b[200~${text}\u001b[201~`;
    await this.rpc('pane.send_text', pastedParams, true);
    await HerdrClient.sleep(150);
    const keysParams: Record<string, Object> = {};
    keysParams['pane_id'] = paneID;
    keysParams['keys'] = ['enter'];
    await this.rpc('pane.send_keys', keysParams, true);
    return new PromptReceipt(true);
  }

  /** Sends raw keys to a pane (`pane.send_keys`). */
  async sendKeys(paneID: string, keys: string[]): Promise<void> {
    const params: Record<string, Object> = {};
    params['pane_id'] = paneID;
    params['keys'] = keys;
    await this.rpc('pane.send_keys', params, true);
  }

  /** Stops the agent's turn: Esc, and another Esc if its screen still shows it
   *  at work after 2s (`AgentsModel.stop`). Returns after the second Esc or
   *  once herdr says the turn ended. */
  async stop(paneID: string): Promise<void> {
    await this.sendKeys(paneID, ['esc']);
    const look: number[] = [2000, 2500];
    for (const wait of look) {
      await HerdrClient.sleep(wait);
      const pane = this.snapshot.pane(paneID);
      if (pane === undefined || pane.agentStatus !== AgentStatus.Working) {
        return;
      }
      try {
        await this.sendKeys(paneID, ['esc']);
      } catch (e) {
        return;
      }
    }
  }
  /** Types raw text into a pane (`pane.send_text`, Android's `sendText`). */
  async sendText(paneID: string, text: string): Promise<void> {
    const params: Record<string, Object> = {};
    params['pane_id'] = paneID;
    params['text'] = text;
    await this.rpc('pane.send_text', params, true);
  }

  /**
   * Reads one pane's visible screen (`pane.read`): plain text by default, or
   * the ANSI-coloured text when `ansi` is true (Android's `screen(pane, ansi)`).
   */
  async screen(paneID: string, ansi: boolean = false): Promise<string> {
    const params: Record<string, Object> = {};
    params['pane_id'] = paneID;
    params['source'] = 'visible';
    params['format'] = ansi ? 'ansi' : 'text';
    const result = await this.rpc('pane.read', params, false);
    if (result === undefined || result === null || typeof result !== 'object') {
      return '';
    }
    const read = Wire.obj(result as Record<string, Object>, 'read');
    return read !== undefined ? (Wire.str(read, 'text') ?? '') : '';
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}

/** `GET /api/herdr/pins`: the chats and workspaces pinned to the top. */
export class HerdrPins {
  tabs: string[] = [];
  workspaces: string[] = [];
}

/** What changed on the `/ws/herdr` socket. */
export class HerdrEvent {
  type: string = '';

  constructor(type: string) {
    this.type = type;
  }
}


/** Helpers that read herdr's refusal wording, as `AgentsModel.kt` does. */
export class HerdrErrors {
  /** herdr's answer to a prompt for an agent it started but never saw ready. */
  static notReady(message: string): boolean {
    return message.indexOf('is not an active named agent') >= 0 || message.indexOf('unknown variant') >= 0;
  }

  /** herdr holds the agent as still starting: its output has not settled. */
  static starting(code: string, message: string): boolean {
    if (code === 'agent_not_ready') {
      return true;
    }
    return (code === 'unavailable' || code.length === 0) && message.indexOf('still starting') >= 0;
  }
}
