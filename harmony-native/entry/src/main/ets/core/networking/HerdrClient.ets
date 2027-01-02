import { AgentTerminalActions, TerminalSide } from '../herdr/AgentTerminals';
import { HostTransport, SocketLike } from './HostTransport';
import { AlmaApi } from './AlmaApi';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import { Logger } from '../../platform/Logger';
import { AgentLaunchCatalog, AgentLaunchCommand, HerdrAccount, HerdrInstalledAgents, HerdrLaunchResult, HerdrPromptDeliveryUnknown } from '../herdr/AgentLaunch';
import { PromptInfo } from '../settings/AppSettings';
import {
  AgentStatus,
  HerdrChatAnswer,
  HerdrChatTurns,
  HerdrArchive,
  HerdrArchiveHits,
  HerdrArchivedChat,
  HerdrEnvelope,
  HerdrInfo,
  HerdrFolderListing,
  HerdrLanded,
  HerdrPane,
  HerdrPR,
  HerdrRecapAnswer,
  HerdrRpcError,
  HerdrSnapshot,
  HerdrTabDates,
  HerdrTab,
  HerdrWorkspace,
  WorktreeSetting,
  PromptReceipt,
  Wire
} from '../herdr/HerdrModels';
import { FeedKind, HerdrFeed } from '../herdr/HerdrModel';
import { HerdrSent } from '../herdr/AgentDockOutputs';
import { DeviceIdentity } from '../../features/pairing/DeviceIdentity';
import { WorkspaceFileContent, WorkspaceFileNode, WorkspaceFilePath, WorkspaceFileTree } from '../workspace/WorkspaceFiles';
import { ScheduledSend } from '../chat/ScheduledSend';
import { HerdrGoalLoop } from '../herdr/GoalLoopModels';
import { AgentSwarmTeam, SwarmReply, SwarmSnapshot } from '../herdr/SwarmModels';
import {
  AgentActionError,
  AgentBranchResult,
  AgentQueueBack,
  AgentQueueEdit,
  AgentRewindChanges,
  AgentRewind,
  AgentRewindInfo,
  AgentRewindResult
} from '../herdr/AgentChatActions';
import { Utf8 } from '../markdown/Utf8';
import { ToolGroupSummaryBackend, ToolGroupSummaryResponse } from '../chat/ToolGroupSummaries';

export interface PaneScreenDimensions {
  cols: number;
  rows: number;
}

export interface PaneWheelState {
  agent: string | undefined;
  linesAbove: number | undefined;
}

class HerdrRequestedScreenSize {
  readonly cols: number;
  readonly rows: number;
  readonly typing: boolean;

  constructor(cols: number, rows: number, typing: boolean) {
    this.cols = cols;
    this.rows = rows;
    this.typing = typing;
  }
}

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
export class HerdrClient implements ToolGroupSummaryBackend {
  private static readonly HEALTHY_SESSION_MS: number = 5000;
  private static readonly MAX_REDIAL_MS: number = 8000;
  /** A command's settle window while herdr says an agent is still starting. */
  private static readonly COMPOSER_SETTLE_MS: number = 8000;
  private static readonly PROMPT_RETRY_MS: number = 500;
  private static readonly IDEMPOTENCY_HEADER: string = 'x-alma-idempotency-key';

  private readonly client: HostTransport;
  private readonly device: DeviceHeaders | undefined;
  private readonly translation: AlmaApi;

  private socket: SocketLike | undefined = undefined;
  private closedByUser: boolean = false;
  private readonly paneSockets: Set<() => void> = new Set<() => void>();
  private readonly screenSockets: Map<string, Set<SocketLike>> = new Map<string, Set<SocketLike>>();
  private readonly screenSizes: Map<string, HerdrRequestedScreenSize> =
    new Map<string, HerdrRequestedScreenSize>();
  /** Last wheel report per pane; later swipes wait for its host RPC to finish. */
  private readonly wheelSends: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private redialMs: number = 1000;
  private redialTimer: number = -1;
  private openedAt: number = 0;
  private landedTimer: number = -1;
  private laterSeq: number = 0;
  private doneSeq: number = 0;
  private landedSeq: number = 0;
  private landedSupported: boolean = true;
  private prTimer: number = -1;
  private prSeq: number = 0;
  private prSupported: boolean = true;
  private recapSupported: boolean = true;
  /** False once this host predates GET /api/herdr/swarms. */
  swarmTeamsSupported: boolean = true;
  /** `worktree_progress` callbacks, keyed by the id sent to tab.create. */
  private readonly worktreeSteps: Map<string, (step: string, detail: string) => void> = new Map<string, (step: string, detail: string) => void>();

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
  /** Notification mutes; undefined means an older host has no mute route. */
  mutedWorkspaces: string[] | undefined = undefined;
  mutedTabs: string[] | undefined = undefined;
  /** The host's Later section; undefined means this host has no route. */
  laterTabs: Map<string, number> | undefined = undefined;
  /** The host's Done section; undefined means this host has no route. */
  doneTabs: Map<string, number> | undefined = undefined;
  /** Git status by pane, when the host supports `/api/herdr/landed`. */
  landed: Map<string, HerdrLanded> = new Map<string, HerdrLanded>();
  /** The pull request a pane's folder is on, when the host supports `/api/herdr/prs`. */
  prs: Map<string, HerdrPR> = new Map<string, HerdrPR>();
  /** Agent-reported goals and loops, keyed by pane; the host is authoritative. */
  ongoing: Map<string, HerdrGoalLoop> = new Map<string, HerdrGoalLoop>();
  ongoingSupported: boolean = true;
  goalLoopSkew: number = 0;
  private ongoingSeq: number = 0;

  private listeners: Array<(event: HerdrEvent) => void> = [];
  private snapshotListeners: Array<(snapshot: HerdrSnapshot) => void> = [];

  constructor(client: HostTransport, device?: DeviceHeaders) {
    this.client = client;
    this.device = device;
    this.translation = new AlmaApi(client, device);
  }

  /** The shared live translator uses AlmaApi; keep the same paired headers. */
  translationApi(): AlmaApi {
    return this.translation;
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

  private async request(method: string, path: string, jsonBody?: string, keyed: boolean = false,
    idempotencyKey: string = ''): Promise<TunnelHttpResponse> {
    this.checkOpen();
    const headers = this.headers();
    let body: Uint8Array | undefined = undefined;
    if (jsonBody !== undefined) {
      headers.set('content-type', 'application/json');
      body = Utf8.encode(jsonBody);
    }
    if (keyed) {
      headers.set(HerdrClient.IDEMPOTENCY_HEADER,
        idempotencyKey.length > 0 ? idempotencyKey : DeviceIdentity.freshId());
    }
    return this.client.fetch(method, path, headers, body);
  }

  /** POST used by the phone clients' generated Herdr step summaries. */
  async post(path: string, body: Record<string, Object>): Promise<ToolGroupSummaryResponse> {
    const response = await this.request('POST', path, JSON.stringify(body));
    return new ToolGroupSummaryResponse(response.status, HerdrClient.textOf(response));
  }

  private static textOf(response: TunnelHttpResponse): string {
    try {
      return Utf8.decode(response.body);
    } catch (e) {
      return '';
    }
  }

  /** Loads the computer's own `/goal` and `/loop` notes. A pane read merges
   *  into the current map; the whole-home read replaces it. */
  async loadOngoing(paneID?: string): Promise<void> {
    if (!this.ongoingSupported) return;
    const seq = ++this.ongoingSeq;
    const path = paneID === undefined
      ? '/api/herdr/ongoing'
      : `/api/herdr/ongoing?pane=${encodeURIComponent(paneID)}`;
    let response: TunnelHttpResponse;
    try {
      response = await this.request('GET', path);
    } catch (e) {
      return;
    }
    if (seq !== this.ongoingSeq) return;
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const next = response.status >= 200 && response.status <= 299 ? HerdrGoalLoop.map(raw) : undefined;
    if (next === undefined) {
      if (response.status === 404 || (response.status >= 200 && response.status <= 299 &&
        (raw === undefined || Wire.obj(raw, 'ongoing') === undefined))) {
        this.ongoingSupported = false;
        if (this.ongoing.size > 0) {
          this.ongoing = new Map<string, HerdrGoalLoop>();
          this.emitSnapshot();
        }
      }
      return;
    }
    const remoteNow = raw !== undefined ? Wire.num(raw, 'now') : undefined;
    if (remoteNow !== undefined) {
      const skew = remoteNow - Date.now();
      this.goalLoopSkew = Math.abs(skew) > 5000 ? skew : 0;
    }
    if (paneID === undefined) {
      this.ongoing = next;
    } else {
      const merged = new Map<string, HerdrGoalLoop>(this.ongoing);
      const detail = next.get(paneID);
      if (detail === undefined) merged.delete(paneID);
      else merged.set(paneID, detail);
      this.ongoing = merged;
    }
    this.emitSnapshot();
  }

  /** The first agent pane's goal/loop, like both phone agents lists. */
  rowOngoing(tab: HerdrTab): HerdrGoalLoop | undefined {
    const panes = this.snapshot.panesOf(tab);
    for (const pane of panes) {
      if (pane.agentPresent) {
        const detail = this.ongoing.get(pane.id);
        if (detail !== undefined) return detail;
      }
    }
    for (const pane of panes) {
      const detail = this.ongoing.get(pane.id);
      if (detail !== undefined) return detail;
    }
    return undefined;
  }

  /** Reads one pane's swarm; the server decides which asks are still open. */
  async readSwarm(paneID: string, etag: string): Promise<SwarmReply> {
    const query = `pane=${encodeURIComponent(paneID)}${etag.length > 0 ? `&etag=${encodeURIComponent(etag)}` : ''}`;
    const response = await this.request('GET', `/api/herdr/swarm?${query}`);
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status < 200 || response.status > 299) {
      const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
      const reason = (raw !== undefined ? Wire.str(raw, 'error') : undefined) ??
        (error !== undefined ? Wire.str(error, 'message') : undefined) ?? `The computer answered with HTTP ${response.status}.`;
      throw new Error(reason);
    }
    const reply = new SwarmReply();
    if (raw !== undefined && Wire.bool(raw, 'unchanged') === true) {
      reply.state = 'unchanged';
      return reply;
    }
    const snapshot = raw !== undefined ? SwarmSnapshot.from(raw) : undefined;
    if (snapshot !== undefined) {
      reply.state = 'full';
      reply.snapshot = snapshot;
    }
    return reply;
  }

  /** The live member panes used to nest worker tabs on the Agents home. */
  async readSwarmTeams(): Promise<AgentSwarmTeam[] | undefined> {
    if (!this.swarmTeamsSupported) return undefined;
    const response = await this.request('GET', '/api/herdr/swarms');
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status === 404 || (response.status >= 200 && response.status <= 299 &&
      (raw === undefined || !Array.isArray(raw['swarms'])))) {
      this.swarmTeamsSupported = false;
      return undefined;
    }
    if (response.status < 200 || response.status > 299) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    const out: AgentSwarmTeam[] = [];
    if (raw !== undefined) {
      for (const entry of Wire.list(raw, 'swarms')) {
        const team = AgentSwarmTeam.from(entry);
        if (team !== undefined) out.push(team);
      }
    }
    return out;
  }

  async postSwarm(id: string, text: string, channel: string): Promise<void> {
    const body: Record<string, Object> = { 'as': 'you', 'id': id, 'text': text };
    if (channel.length > 0 && channel !== 'main') body['channel'] = channel;
    await this.swarmAction('/api/herdr/swarm/post', body);
  }

  async killSwarmMember(id: string, name: string): Promise<void> {
    await this.swarmAction('/api/herdr/swarm/kill', { 'as': 'you', 'id': id, 'name': name });
  }

  async endSwarm(id: string): Promise<void> {
    await this.swarmAction('/api/herdr/swarm/end', { 'id': id });
  }

  private async swarmAction(path: string, body: Record<string, Object>): Promise<void> {
    const response = await this.request('POST', path, JSON.stringify(body));
    if (response.status >= 200 && response.status <= 299) return;
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    const reason = (raw !== undefined ? Wire.str(raw, 'error') : undefined) ??
      (error !== undefined ? Wire.str(error, 'message') : undefined) ?? `The computer answered with HTTP ${response.status}.`;
    throw new Error(reason);
  }

  /**
   * `POST /api/herdr/upload?name=` — puts bytes on the computer and returns
   * the path there (iOS `AgentsModel.upload`, Android's `upload`). Without a
   * name the bytes are an image the older host also accepts; with a name the
   * request is `application/octet-stream` so a JSON body never wins over the
   * upload. A host that only takes images answers 415, which both phones
   * turn into "Update Alma on your computer to send files."
   */
  async uploadBytes(data: Uint8Array, mediaType: string, name?: string): Promise<string> {
    const query = name !== undefined && name.length > 0 ? `?name=${encodeURIComponent(name)}` : '';
    const headers = this.headers();
    headers.set('content-type', name !== undefined && name.length > 0 ? 'application/octet-stream' : mediaType);
    const response = await this.client.fetch('POST', `/api/herdr/upload${query}`, headers, data);
    const raw = HerdrClient.textOf(response);
    if (response.status >= 200 && response.status <= 299) {
      const parsed = Wire.parseObject(raw);
      const path = parsed !== undefined ? Wire.str(parsed, 'path') : undefined;
      if (path !== undefined && path.length > 0) {
        return path;
      }
    }
    if (response.status === 415 && name !== undefined && name.length > 0) {
      throw new Error('Update Alma on your computer to send files.');
    }
    const parsed = Wire.parseObject(raw);
    const reason = parsed !== undefined ? Wire.str(parsed, 'error') : undefined;
    throw new Error(reason !== undefined && reason.length > 0 ? reason : `Upload failed (HTTP ${response.status}).`);
  }

  /**
   * A file too big for one request through the relay (32 MiB a message) goes
   * up in 8 MiB parts, appended in order on the computer. An older host saves
   * each part as its own file; it answers without `received`, and both phones
   * stop with "Update Alma on your computer to send videos."
   */
  async uploadFile(data: Uint8Array, mediaType: string, name: string): Promise<string> {
    const part = 8 * 1024 * 1024;
    if (data.byteLength <= part) {
      return this.uploadBytes(data, mediaType, name);
    }
    const uploadId = DeviceIdentity.freshId();
    let offset = 0;
    while (offset < data.byteLength) {
      const end = Math.min(offset + part, data.byteLength);
      const done = end === data.byteLength;
      let path = `/api/herdr/upload?name=${encodeURIComponent(name)}&upload=${encodeURIComponent(uploadId)}&offset=${offset}`;
      if (done) {
        path += '&done=1';
      }
      const headers = this.headers();
      headers.set('content-type', 'application/octet-stream');
      const response = await this.client.fetch('POST', path, headers, data.subarray(offset, end));
      const raw = HerdrClient.textOf(response);
      const parsed = Wire.parseObject(raw);
      if (response.status < 200 || response.status > 299) {
        if (response.status === 415) {
          throw new Error('Update Alma on your computer to send files.');
        }
        const reason = parsed !== undefined ? Wire.str(parsed, 'error') : undefined;
        throw new Error(reason !== undefined && reason.length > 0 ? reason : `Upload failed (HTTP ${response.status}).`);
      }
      if (done) {
        const path2 = parsed !== undefined ? Wire.str(parsed, 'path') : undefined;
        if (path2 === undefined || path2.length === 0) {
          throw new Error('Upload failed.');
        }
        return path2;
      }
      if (parsed === undefined || parsed['received'] === undefined) {
        throw new Error('Update Alma on your computer to send videos.');
      }
      offset = end;
    }
    throw new Error('Upload failed.');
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
    await this.loadMutes();
    this.connect();
    this.loadLater();
    this.loadDone();
    this.refreshLanded();
    this.refreshPRs();
  }

  /**
   * Drops a stale foreground socket so the next connection supplies a new
   * whole snapshot. Mirrors `AgentsModel.kick()` on iOS and Android; a
   * reconnect must not rebuild the activity card from the held snapshot.
   */
  kick(): void {
    if (this.closedByUser || this.available !== true) {
      return;
    }
    if (this.redialTimer !== -1) {
      clearTimeout(this.redialTimer);
      this.redialTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    if (socket !== undefined) {
      this.connected = false;
      this.emit(new HerdrEvent('close'));
      socket.close(1000, 'foreground refresh');
    }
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
    if (this.landedTimer !== -1) {
      clearTimeout(this.landedTimer);
      this.landedTimer = -1;
    }
    if (this.prTimer !== -1) {
      clearTimeout(this.prTimer);
      this.prTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    this.connected = false;
    socket?.close(1000, 'client closed');
    for (const stop of this.paneSockets) {
      stop();
    }
    this.screenSockets.clear();
    this.screenSizes.clear();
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
    if (result.kind === FeedKind.Other) {
      if (envelope.type === 'pins') {
        const pins = new HerdrPins();
        pins.tabs = Wire.strings(envelope.raw, 'tabs') ?? [];
        pins.workspaces = Wire.strings(envelope.raw, 'workspaces') ?? [];
        this.pins = pins;
        this.emit(new HerdrEvent('pins'));
      } else if (envelope.type === 'later') {
        this.takeLater(envelope.raw);
      } else if (envelope.type === 'done') {
        this.takeDone(envelope.raw);
      } else if (envelope.type === 'moved') {
        this.carryMovedMutes(envelope.raw);
      } else if (envelope.type === 'archived') {
        this.emit(new HerdrEvent('archived'));
      } else if (envelope.type === 'worktree_progress') {
        const id = Wire.str(envelope.raw, 'id');
        if (id !== undefined) {
          this.worktreeSteps.get(id)?.(Wire.str(envelope.raw, 'step') ?? '', Wire.str(envelope.raw, 'detail') ?? '');
        }
      }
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
        this.resumePRs();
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

  /** Follows complete and row-patched frames of the terminal currently on display. */
  followScreen(paneID: string, onText: (text: string) => void, onDrop: () => void): (() => void) | undefined {
    return this.followPane(
      `/ws/herdr/screen?patch=1&pane=${encodeURIComponent(paneID)}`,
      onText,
      onDrop,
      (socket: SocketLike) => this.trackScreenSocket(paneID, socket),
      (socket: SocketLike, dropped: boolean) => this.untrackScreenSocket(paneID, socket, dropped)
    );
  }

  /** Reads `pane.layout` for the terminal grid, as both phone screens do. */
  async paneScreenDimensions(paneID: string): Promise<PaneScreenDimensions | undefined> {
    let result: Object | undefined = undefined;
    try {
      result = await this.rpc('pane.layout', { 'pane_id': paneID }, false);
    } catch (e) {
      return undefined;
    }
    if (result === undefined || result === null || typeof result !== 'object' || Array.isArray(result)) {
      return undefined;
    }
    const layout = Wire.obj(result as Record<string, Object>, 'layout');
    if (layout === undefined) {
      return undefined;
    }
    for (const pane of Wire.list(layout, 'panes')) {
      if (Wire.str(pane, 'pane_id') !== paneID) {
        continue;
      }
      const rect = Wire.obj(pane, 'rect');
      const width = rect !== undefined ? Wire.num(rect, 'width') : undefined;
      const height = rect !== undefined ? Wire.num(rect, 'height') : undefined;
      if (width === undefined || height === undefined || width < 2 || height < 2) {
        return undefined;
      }
      return { 'cols': Math.trunc(width), 'rows': Math.trunc(height) };
    }
    return undefined;
  }

  /** Reads the current app and herdr scrollback amount, as both phone screens do. */
  async paneWheelState(paneID: string): Promise<PaneWheelState | undefined> {
    let result: Object | undefined = undefined;
    try {
      result = await this.rpc('pane.get', { 'pane_id': paneID }, false);
    } catch (e) {
      return undefined;
    }
    if (result === undefined || result === null || typeof result !== 'object' || Array.isArray(result)) {
      return undefined;
    }
    const pane = Wire.obj(result as Record<string, Object>, 'pane');
    if (pane === undefined) {
      return undefined;
    }
    const scroll = Wire.obj(pane, 'scroll');
    return {
      'agent': Wire.str(pane, 'agent') ?? this.snapshot.pane(paneID)?.agent,
      'linesAbove': scroll !== undefined ? Wire.num(scroll, 'max_offset_from_bottom') : undefined
    };
  }

  /** Whether the swipe should reach a full-screen terminal as SGR wheel reports. */
  static wheelGoesToApp(agent: string | undefined, linesAbove: number | undefined, alt: boolean,
    sgrMouse: boolean): boolean {
    const above = linesAbove ?? (alt ? 0 : undefined);
    if (above !== 0) {
      return false;
    }
    return sgrMouse || agent === 'claude';
  }

  /** Xterm SGR reports for discrete wheel turns, at a terminal cell. */
  static wheelReport(up: boolean, turns: number, col: number, row: number): string {
    const report = `\u001b[<${up ? 64 : 65};${Math.max(1, Math.trunc(col))};${Math.max(1, Math.trunc(row))}M`;
    return report.repeat(Math.max(0, Math.trunc(turns)));
  }

  /** Sends wheel turns through `pane.send_text` in call order per pane. */
  async sendWheel(paneID: string, up: boolean, turns: number, cols: number | undefined,
    rows: number | undefined): Promise<void> {
    if (turns <= 0) {
      return;
    }
    const text = HerdrClient.wheelReport(up, turns, (cols ?? 80) / 2, (rows ?? 24) / 3);
    const before = this.wheelSends.get(paneID) ?? Promise.resolve();
    let queued: Promise<void>;
    queued = before.then(async (): Promise<void> => {
      try {
        await this.sendText(paneID, text);
      } catch (e) {
        // Both phone clients drop a wheel report when its host call fails.
      }
    });
    this.wheelSends.set(paneID, queued);
    try {
      await queued;
    } finally {
      if (this.wheelSends.get(paneID) === queued) this.wheelSends.delete(paneID);
    }
  }

  /** Asks a live screen socket to resize the terminal, and remembers the ask for a reconnect. */
  sendScreenSize(paneID: string, cols: number, rows: number, typing: boolean = true): boolean {
    if (!Number.isInteger(cols) || !Number.isInteger(rows) || cols < 2 || cols > 1000 || rows < 2 || rows > 1000) {
      return false;
    }
    const size = new HerdrRequestedScreenSize(cols, rows, typing);
    this.screenSizes.set(paneID, size);
    this.sendToScreenSockets(paneID, JSON.stringify({ 'type': 'size', 'cols': cols, 'rows': rows, 'typing': typing }));
    return true;
  }

  /** Releases a previously asked terminal size. Closing the socket also releases it server-side. */
  releaseScreenSize(paneID: string): void {
    this.screenSizes.delete(paneID);
    this.sendToScreenSockets(paneID, JSON.stringify({ 'type': 'release' }));
  }

  private trackScreenSocket(paneID: string, socket: SocketLike): void {
    let sockets = this.screenSockets.get(paneID);
    if (sockets === undefined) {
      sockets = new Set<SocketLike>();
      this.screenSockets.set(paneID, sockets);
    }
    if (sockets.has(socket)) {
      return;
    }
    sockets.add(socket);
    const size = this.screenSizes.get(paneID);
    if (size !== undefined) {
      this.sendScreenMessage(socket, JSON.stringify({ 'type': 'size', 'cols': size.cols, 'rows': size.rows, 'typing': size.typing }));
    }
  }

  private untrackScreenSocket(paneID: string, socket: SocketLike, dropped: boolean): void {
    const sockets = this.screenSockets.get(paneID);
    if (sockets !== undefined) {
      sockets.delete(socket);
      if (sockets.size === 0) {
        this.screenSockets.delete(paneID);
      }
    }
    if (!dropped && !this.screenSockets.has(paneID)) {
      this.screenSizes.delete(paneID);
    }
  }

  private sendToScreenSockets(paneID: string, text: string): void {
    const sockets = this.screenSockets.get(paneID);
    if (sockets === undefined) {
      return;
    }
    for (const socket of sockets) {
      this.sendScreenMessage(socket, text);
    }
  }

  private sendScreenMessage(socket: SocketLike, text: string): void {
    if (socket.state() !== 1) {
      return;
    }
    try {
      socket.send(text);
    } catch (e) {
      // Closing the socket releases the hold on the host.
    }
  }

  private followPane(path: string, onText: (text: string) => void, onDrop: () => void,
    onOpen?: (socket: SocketLike) => void, onStop?: (socket: SocketLike, dropped: boolean) => void): (() => void) | undefined {
    if (this.closedByUser) {
      return undefined;
    }
    let socket: SocketLike;
    try {
      socket = this.client.openWebSocket(path);
    } catch (_) {
      return undefined;
    }
    let dropped: boolean = false;
    const stop = (): void => {
      if (!this.paneSockets.delete(stop)) {
        return;
      }
      socket.onmessage = undefined;
      socket.onopen = undefined;
      socket.onerror = undefined;
      socket.onclose = undefined;
      onStop?.(socket, dropped);
      socket.close(1000, 'pane stream closed');
    };
    const drop = (): void => {
      if (this.paneSockets.has(stop)) {
        dropped = true;
        stop();
        onDrop();
      }
    };
    this.paneSockets.add(stop);
    socket.onopen = (): void => {
      if (!this.closedByUser && this.paneSockets.has(stop)) {
        onOpen?.(socket);
      }
    };
    socket.onmessage = (data: string | ArrayBuffer): void => {
      if (!this.closedByUser && this.paneSockets.has(stop) && typeof data === 'string') {
        onText(data);
      }
    };
    socket.onerror = drop;
    socket.onclose = drop;
    if (socket.state() === 1) {
      onOpen?.(socket);
    }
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

  /** `POST /api/herdr/queue/take`; retries use the caller's same key. */
  async takeQueue(paneID: string, idempotencyKey: string): Promise<AgentQueueBack> {
    const response = await this.request('POST', '/api/herdr/queue/take',
      JSON.stringify({ 'pane_id': paneID }), true, idempotencyKey);
    return AgentQueueEdit.parse(response.status, HerdrClient.textOf(response));
  }

  /** The mobile rewind picker and message actions read the server's supported points. */
  async rewindPoints(paneID: string): Promise<AgentRewindInfo> {
    const response = await this.request('GET', `/api/herdr/rewind/points?pane=${encodeURIComponent(paneID)}`);
    if (response.status === 404) throw new AgentActionError('', 'Update Alma on that computer to rewind its chats.');
    if (response.status < 200 || response.status > 299) {
      throw new AgentActionError('', `The computer answered with HTTP ${response.status}.`);
    }
    return AgentRewindInfo.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** Best-effort preview of the code restored to before a transcript message. */
  async rewindPreview(paneID: string, messageID: string): Promise<AgentRewindChanges | undefined> {
    const response = await this.request('GET',
      `/api/herdr/rewind/preview?pane=${encodeURIComponent(paneID)}&message=${encodeURIComponent(messageID)}`);
    if (response.status < 200 || response.status > 299) return undefined;
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    return AgentRewindChanges.from(Wire.obj(raw, 'changes'));
  }

  /** Conversation/code rewind, keyed across link retries like the phone clients. */
  async rewind(paneID: string, messageID: string, mode: string): Promise<AgentRewindResult> {
    const key = DeviceIdentity.freshId();
    const body: Record<string, Object> = { 'pane_id': paneID, 'message_id': messageID, 'mode': mode };
    const response = await this.keyedPost('/api/herdr/rewind', body, key, 150000);
    return AgentRewind.rewind(response.status, Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** Forks a chat at a sent message (`before` for user messages, `after` for replies). */
  async branch(paneID: string, messageID: string, mode: string): Promise<AgentBranchResult> {
    const key = DeviceIdentity.freshId();
    const body: Record<string, Object> = { 'pane_id': paneID, 'message_id': messageID, 'mode': mode };
    const response = await this.keyedPost('/api/herdr/branch', body, key, 150000);
    return AgentRewind.branch(response.status, Wire.parseObject(HerdrClient.textOf(response)));
  }

  private async keyedPost(path: string, body: Record<string, Object>, key: string,
    patienceMs: number): Promise<TunnelHttpResponse> {
    const deadline = Date.now() + patienceMs;
    while (true) {
      try {
        return await this.request('POST', path, JSON.stringify(body), true, key);
      } catch (error) {
        if (Date.now() + 1000 > deadline) {
          throw new AgentActionError('link_dropped', `Lost touch with the computer while calling ${path}.`);
        }
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, 1000));
      }
    }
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

  /** The herdr chat's server-held send (`scheduled_send` on each pane). */
  async setScheduledSend(paneID: string, text: string, at: number): Promise<ScheduledSend> {
    const before = this.snapshot.pane(paneID)?.scheduledSend;
    const normalized = text.trim();
    this.patchScheduledSend(paneID, new ScheduledSend(normalized, Math.max(at, Date.now())));
    try {
      const body: Record<string, Object> = {};
      body['pane_id'] = paneID;
      body['text'] = normalized;
      body['at'] = at;
      const response = await this.request('PUT', '/api/herdr/scheduled-send', JSON.stringify(body));
      const raw = Wire.parseObject(HerdrClient.textOf(response));
      if (response.status < 200 || response.status > 299) {
        throw HerdrClient.scheduledSendError(response.status, raw);
      }
      const send = ScheduledSend.from(raw !== undefined ? Wire.obj(raw, 'result') : undefined);
      if (send === undefined) {
        throw new Error('The computer returned an invalid scheduled send.');
      }
      this.patchScheduledSend(paneID, send);
      return send;
    } catch (error) {
      this.patchScheduledSend(paneID, before);
      if (error instanceof Error) throw error;
      throw new Error('Could not schedule the send.');
    }
  }

  /** Clears the herdr chat's server-held send. */
  async cancelScheduledSend(paneID: string): Promise<void> {
    const before = this.snapshot.pane(paneID)?.scheduledSend;
    this.patchScheduledSend(paneID, undefined);
    try {
      const path = `/api/herdr/scheduled-send?pane_id=${encodeURIComponent(paneID)}`;
      const response = await this.request('DELETE', path);
      const raw = Wire.parseObject(HerdrClient.textOf(response));
      if (response.status < 200 || response.status > 299) {
        throw HerdrClient.scheduledSendError(response.status, raw);
      }
    } catch (error) {
      this.patchScheduledSend(paneID, before);
      if (error instanceof Error) throw error;
      throw new Error('Could not cancel the scheduled send.');
    }
  }

  private patchScheduledSend(paneID: string, send: ScheduledSend | undefined): void {
    const pane = this.snapshot.pane(paneID);
    if (pane === undefined) {
      return;
    }
    pane.scheduledSend = send;
    this.emitSnapshot();
  }

  private static scheduledSendError(status: number, raw: Record<string, Object> | undefined): Error {
    if (status === 404) {
      return new Error('Update Alma on your computer to schedule sends from here.');
    }
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    const message = error !== undefined ? Wire.str(error, 'message') : undefined;
    if (message !== undefined && message.length > 0) {
      return new Error(message);
    }
    return new Error(`The computer answered with HTTP ${status}.`);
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
   * own transcript, read by the pane's subagent sheet and Outputs picker. An
   * answer with no page carries the error code (`subagent_not_found`,
   * `read_failed`, ...), while the nested agent object carries its live type
   * and finished state.
   */
  async subagent(paneID: string, toolID: string, limit: number = 400): Promise<HerdrChatAnswer> {
    const path = `/api/herdr/subagent?pane=${encodeURIComponent(paneID)}` +
      `&tool=${encodeURIComponent(toolID)}&limit=${limit}`;
    const response = await this.request('GET', path);
    if (response.status === 404) {
      const answer = new HerdrChatAnswer();
      answer.errorCode = 'outdated';
      answer.errorMessage = 'Update Alma on your computer to follow the subagent transcript.';
      answer.httpStatus = response.status;
      return answer;
    }
    if (response.status < 200 || response.status > 299) {
      const raw = Wire.parseObject(HerdrClient.textOf(response));
      const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
      const answer = new HerdrChatAnswer();
      answer.errorCode = (raw !== undefined ? Wire.str(raw, 'error') : undefined) ??
        (error !== undefined ? Wire.str(error, 'code') : undefined) ?? 'http_error';
      answer.errorMessage = (error !== undefined ? Wire.str(error, 'message') : undefined) ??
        (raw !== undefined ? Wire.str(raw, 'message') : undefined) ?? `The computer answered with HTTP ${response.status}.`;
      answer.httpStatus = response.status;
      return answer;
    }
    const answer = HerdrChatAnswer.from(Wire.parseObject(HerdrClient.textOf(response)));
    answer.httpStatus = response.status;
    return answer;
  }

  /** Reads a Herdr transcript image from the paired computer. */
  async imageData(src: string): Promise<Uint8Array | undefined> {
    if (src.length === 0 || this.isClosed()) return undefined;
    const path = src.startsWith('/api/') ? src : `/api/herdr/file?path=${encodeURIComponent(src)}`;
    try {
      const response = await this.request('GET', path);
      return response.status >= 200 && response.status <= 299 ? response.body : undefined;
    } catch (e) {
      return undefined;
    }
  }

  /** `GET /api/herdr/archive` — archived pane sessions, newest first. */
  async archivedChats(): Promise<HerdrArchive> {
    const response = await this.request('GET', '/api/herdr/archive');
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const archive = response.status >= 200 && response.status <= 299 ? HerdrArchive.from(raw) : undefined;
    if (archive === undefined) {
      throw new Error(response.status === 404
        ? 'Update Alma on your computer to archive chats.'
        : `The computer answered with HTTP ${response.status}.`);
    }
    return archive;
  }

  /** Opens a plain shell beside this pane. The pane stays focused on the computer. */
  async splitTerminal(beside: string, side: TerminalSide): Promise<string | undefined> {
    const pane = this.snapshot.pane(beside);
    const params = AgentTerminalActions.splitParams(beside, side, pane?.cwd);
    let result: Object | undefined;
    try {
      result = await this.rpc('pane.split', params, false);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (message.indexOf('unknown variant') >= 0 || message.indexOf('not available from the phone') >= 0) {
        throw new Error(AgentTerminalActions.needsUpdate);
      }
      throw error instanceof Error ? error : new Error(String(error));
    }
    const raw = result === undefined ? undefined : result as Record<string, Object>;
    const madeRaw = raw === undefined ? undefined : raw['pane_id'];
    const made = typeof madeRaw === 'string' ? madeRaw as string : '';
    if (made.length === 0) return undefined;
    for (let i = 0; i < 60 && this.snapshot.pane(made) === undefined; i++) {
      await HerdrClient.sleep(100);
    }
    return made;
  }

  /** Closes only this plain terminal pane, without recording an archived chat. */
  async closeTerminal(paneID: string): Promise<void> {
    const response = await this.request('POST', '/api/herdr/delete', JSON.stringify(AgentTerminalActions.closeBody(paneID)));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    if (error !== undefined) {
      const message = Wire.str(error, 'message') ?? Wire.str(error, 'code') ?? '';
      throw new Error(message.length > 0 ? message : AgentTerminalActions.needsUpdate);
    }
    if (response.status === 404) throw new Error(AgentTerminalActions.needsUpdate);
    if (response.status < 200 || response.status > 299) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
  }

  /** `POST /api/herdr/archive` — closes the tab and keeps the session to reopen. */
  async archivePane(paneID: string): Promise<void> {
    const body: Record<string, Object> = { 'pane': paneID };
    const response = await this.request('POST', '/api/herdr/archive', JSON.stringify(body));
    this.checkArchiveResponse(response, 'Could not archive this chat.');
  }

  /** `POST /api/herdr/archive/reopen` — returns after the pane reaches the
   *  live snapshot, so the caller can open it immediately. */
  async reopenArchived(chat: HerdrArchivedChat): Promise<string> {
    const body: Record<string, Object> = { 'id': chat.id };
    const response = await this.request('POST', '/api/herdr/archive/reopen', JSON.stringify(body));
    this.checkArchiveResponse(response, 'Could not reopen this chat.');
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const paneID = raw !== undefined ? Wire.str(raw, 'pane_id') : undefined;
    if (paneID === undefined || paneID.length === 0) {
      throw new Error('The computer did not return the reopened chat.');
    }
    for (let i = 0; i < 60 && this.snapshot.pane(paneID) === undefined; i++) {
      await HerdrClient.sleep(100);
    }
    if (this.snapshot.pane(paneID) === undefined) {
      throw new Error('The chat is taking too long to reopen.');
    }
    return paneID;
  }

  /** `DELETE /api/herdr/archive/:id` — removes the saved reopen entry. */
  async forgetArchived(chat: HerdrArchivedChat): Promise<void> {
    const response = await this.request('DELETE', `/api/herdr/archive/${encodeURIComponent(chat.id)}`);
    this.checkArchiveResponse(response, 'Could not forget this chat.');
  }

  /** `POST /api/herdr/archive/search` — searches cached archived transcripts. */
  async searchArchive(query: string, ids: string[]): Promise<HerdrArchiveHits> {
    const body: Record<string, Object> = { 'q': query, 'ids': ids };
    try {
      const response = await this.request('POST', '/api/herdr/archive/search', JSON.stringify(body));
      return HerdrArchiveHits.from(response.status, Wire.parseObject(HerdrClient.textOf(response)));
    } catch (e) {
      const hits = new HerdrArchiveHits();
      hits.note = 'The computer could not search archived chats.';
      return hits;
    }
  }

  private checkArchiveResponse(response: TunnelHttpResponse, fallback: string): void {
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    if (error !== undefined) {
      throw new Error(Wire.str(error, 'message') ?? Wire.str(error, 'code') ?? fallback);
    }
    if (response.status < 200 || response.status > 299) {
      throw new Error(response.status === 404
        ? 'Update Alma on your computer to archive chats.'
        : `The computer answered with HTTP ${response.status}.`);
    }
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

  /** Reads tab/workspace notification mutes. */
  async loadMutes(): Promise<void> {
    try {
      const response = await this.request('GET', '/api/herdr/mutes');
      if (response.status < 200 || response.status > 299) return;
      if (this.takeMutes(Wire.parseObject(HerdrClient.textOf(response)))) {
        this.emit(new HerdrEvent('mutes'));
      }
    } catch (e) {
      // Mutes are optional metadata; a transient read must not keep the
      // main herdr socket from coming up.
    }
  }

  /** Reads the host-kept Later section. Older hosts may not have this route. */
  async loadLater(): Promise<void> {
    const seq = ++this.laterSeq;
    try {
      const response = await this.request('GET', '/api/herdr/later');
      if (seq !== this.laterSeq || this.closedByUser) return;
      if (response.status < 200 || response.status > 299) {
        if (response.status === 404) this.laterTabs = undefined;
        return;
      }
      const tabs = HerdrTabDates.from(Wire.parseObject(HerdrClient.textOf(response)));
      this.laterTabs = tabs;
      if (tabs !== undefined) this.emit(new HerdrEvent('later'));
    } catch (e) {
      // A missing optional route or transient read must not stop the home.
    }
  }

  /** Reads the host-kept Done section. Only Go herdr hosts currently expose it. */
  async loadDone(): Promise<void> {
    const seq = ++this.doneSeq;
    try {
      const response = await this.request('GET', '/api/herdr/done');
      if (seq !== this.doneSeq || this.closedByUser) return;
      if (response.status < 200 || response.status > 299) {
        if (response.status === 404) this.doneTabs = undefined;
        return;
      }
      const tabs = HerdrTabDates.from(Wire.parseObject(HerdrClient.textOf(response)));
      this.doneTabs = tabs;
      if (tabs !== undefined) this.emit(new HerdrEvent('done'));
    } catch (e) {
      // A missing optional route or transient read must not stop the home.
    }
  }

  private takeLater(raw: Record<string, Object>): void {
    const tabs = HerdrTabDates.from(raw);
    if (tabs === undefined) return;
    this.laterTabs = tabs;
    this.emit(new HerdrEvent('later'));
  }

  private takeDone(raw: Record<string, Object>): void {
    const tabs = HerdrTabDates.from(raw);
    if (tabs === undefined) return;
    this.doneTabs = tabs;
    this.emit(new HerdrEvent('done'));
  }

  /** Puts a tab in Later, or returns it to the main list when `until` is absent. */
  async setLater(tabID: string, until?: number): Promise<void> {
    if (this.laterTabs === undefined) throw new Error('This computer does not support Later.');
    const body: Record<string, Object | null> = {};
    body['tab'] = tabID;
    body['until'] = until ?? null;
    const response = await this.request('PUT', '/api/herdr/later', JSON.stringify(body));
    const tabs = response.status >= 200 && response.status <= 299
      ? HerdrTabDates.from(Wire.parseObject(HerdrClient.textOf(response))) : undefined;
    if (tabs === undefined) {
      throw HerdrClient.writeError(response, 'Could not update Later.');
    }
    this.laterSeq += 1;
    this.laterTabs = tabs;
    this.emit(new HerdrEvent('later'));
    if (until !== undefined && this.doneTabs?.has(tabID) === true) {
      await this.loadDone();
    }
  }

  /** Marks a tab Done or restores it to the main list. */
  async setDone(tabID: string, done: boolean): Promise<void> {
    if (this.doneTabs === undefined) throw new Error('This computer does not support Done.');
    const body: Record<string, Object> = { 'tab': tabID, 'done': done };
    const response = await this.request('PUT', '/api/herdr/done', JSON.stringify(body));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const tabs = response.status >= 200 && response.status <= 299 ? HerdrTabDates.from(raw) : undefined;
    if (tabs === undefined) {
      throw HerdrClient.writeError(response, 'Could not update Done.');
    }
    this.doneSeq += 1;
    this.doneTabs = tabs;
    this.emit(new HerdrEvent('done'));
    if (done && this.laterTabs?.has(tabID) === true) {
      await this.loadLater();
    }
  }

  private static writeError(response: TunnelHttpResponse, fallback: string): Error {
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    const code = error !== undefined ? Wire.str(error, 'code') ?? '' : '';
    const message = error !== undefined ? Wire.str(error, 'message') ?? '' : '';
    if (code === 'busy') return new HerdrRpcError(code, message.length > 0 ? message : "This chat isn't finished yet.");
    return new Error(message.length > 0 ? message : fallback);
  }

  /** Stable local cache scope for data kept per paired computer. */
  localScopeKey(): string {
    return this.device?.deviceId ?? 'unpaired';
  }

  private async refreshLanded(): Promise<void> {
    if (this.closedByUser || !this.landedSupported) return;
    const seq = ++this.landedSeq;
    try {
      const response = await this.request('GET', '/api/herdr/landed');
      if (seq !== this.landedSeq || this.closedByUser) return;
      const raw = response.status >= 200 && response.status <= 299
        ? Wire.parseObject(HerdrClient.textOf(response)) : undefined;
      const rows = raw !== undefined ? Wire.obj(raw, 'landed') : undefined;
      if (response.status === 404 || (response.status >= 200 && response.status <= 299 && rows === undefined)) {
        this.landedSupported = false;
        this.landed = new Map<string, HerdrLanded>();
        this.emit(new HerdrEvent('landed'));
        return;
      }
      if (rows !== undefined) {
        const next = new Map<string, HerdrLanded>();
        for (const paneID of Object.keys(rows)) {
          const status = HerdrLanded.from(Wire.obj(rows, paneID));
          if (status !== undefined) next.set(paneID, status);
        }
        this.landed = next;
        this.emit(new HerdrEvent('landed'));
      }
    } catch (e) {
      // Network failures keep the capability enabled; another poll can recover.
    }
    if (!this.closedByUser && this.landedSupported && this.landedTimer === -1) {
      this.landedTimer = setTimeout(() => {
        this.landedTimer = -1;
        this.refreshLanded();
      }, 20000);
    }
  }

  /** Polls `GET /api/herdr/prs` beside the landed poll (Android/iOS one a minute). */
  private async refreshPRs(): Promise<void> {
    if (this.closedByUser || !this.prSupported) return;
    const seq = ++this.prSeq;
    try {
      const response = await this.request('GET', '/api/herdr/prs');
      if (seq !== this.prSeq || this.closedByUser) return;
      const raw = response.status >= 200 && response.status <= 299
        ? Wire.parseObject(HerdrClient.textOf(response)) : undefined;
      const rows = raw !== undefined ? Wire.obj(raw, 'prs') : undefined;
      if (response.status === 404 || (response.status >= 200 && response.status <= 299 && rows === undefined)) {
        this.prSupported = false;
        this.prs = new Map<string, HerdrPR>();
        this.emit(new HerdrEvent('prs'));
        return;
      }
      if (rows !== undefined) {
        const next = new Map<string, HerdrPR>();
        for (const paneID of Object.keys(rows)) {
          const pr = HerdrPR.from(Wire.obj(rows, paneID));
          if (pr !== undefined) next.set(paneID, pr);
        }
        this.prs = next;
        this.emit(new HerdrEvent('prs'));
      }
    } catch (e) {
      // Network failures keep the capability enabled; another poll can recover.
    }
    if (!this.closedByUser && this.prSupported && this.prTimer === -1) {
      this.prTimer = setTimeout(() => {
        this.prTimer = -1;
        this.refreshPRs();
      }, 60000);
    }
  }

  /** The PR on a tab's row: its agent pane's, else any of its panes'. */
  prForTab(tab: HerdrTab): HerdrPR | undefined {
    const panes = this.snapshot.panesOf(tab);
    for (const ofAgent of [true, false]) {
      for (const pane of panes) {
        if (pane.agentPresent !== ofAgent) continue;
        const pr = this.prs.get(pane.id);
        if (pr !== undefined) return pr;
      }
    }
    return undefined;
  }

  /** Asks the pane's agent to read the failed checks and fix them. */
  static fixCIPrompt(pr: HerdrPR): string {
    return `The CI checks are failing on PR #${pr.number}. Find the failed run with \`gh pr checks ${pr.number}\` and read its log with \`gh run view <run-id> --log-failed\`, fix what broke, then commit and push to this branch.`;
  }

  /** Merges the PR a pane's folder is on (`POST /api/herdr/pr/merge`). */
  async mergePR(pr: HerdrPR, paneID: string): Promise<void> {
    const response = await this.request('POST', '/api/herdr/pr/merge',
      JSON.stringify({ 'pane': paneID, 'number': pr.number }));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    let message = raw !== undefined ? Wire.str(raw, 'error') : undefined;
    if (message === undefined && raw !== undefined) {
      const nested = Wire.obj(raw, 'error');
      message = nested !== undefined ? Wire.str(nested, 'message') : undefined;
    }
    if (message !== undefined && message.length > 0) throw new Error(message);
    if (response.status < 200 || response.status > 299 || raw === undefined || Wire.bool(raw, 'ok') !== true) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    this.resumePRs();
  }

  private resumePRs(): void {
    if (this.prTimer !== -1) {
      clearTimeout(this.prTimer);
      this.prTimer = -1;
    }
    this.refreshPRs();
  }

  /** Asks for the pane PRs now (a chat opened or a row refreshed). */
  refreshPRNow(): void {
    this.resumePRs();
  }

  /** The chat's recaps, oldest first (`GET /api/herdr/recap?pane=`). */
  async recaps(paneID: string): Promise<HerdrRecapAnswer | undefined> {
    if (this.closedByUser || !this.recapSupported) return undefined;
    const response = await this.request('GET', `/api/herdr/recap?pane=${encodeURIComponent(paneID)}`);
    return this.takeRecaps(response);
  }

  /** Asks the host to recap an idle chat (`POST /api/herdr/recap`). */
  async makeRecap(paneID: string): Promise<HerdrRecapAnswer | undefined> {
    if (this.closedByUser || !this.recapSupported) return undefined;
    const response = await this.request('POST', '/api/herdr/recap', JSON.stringify({ 'pane_id': paneID }));
    return this.takeRecaps(response);
  }

  private takeRecaps(response: TunnelHttpResponse): HerdrRecapAnswer | undefined {
    if (response.status === 404) {
      this.recapSupported = false;
      return undefined;
    }
    if (response.status < 200 || response.status > 299) return undefined;
    return HerdrRecapAnswer.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** Carries a muted tab/workspace across the ids herdr assigns on move. */
  private carryMovedMutes(raw: Record<string, Object>): void {
    const moved = Wire.obj(raw, 'moved');
    if (moved === undefined) return;
    const fromTab = Wire.str(moved, 'from_tab') ?? '';
    const toTab = Wire.str(moved, 'to_tab') ?? '';
    const fromWorkspace = Wire.str(moved, 'from_workspace') ?? '';
    const toWorkspace = Wire.str(moved, 'to_workspace') ?? '';
    const tabs = this.mutedTabs;
    const workspaces = this.mutedWorkspaces;
    const moveTab = fromTab.length > 0 && toTab.length > 0 && tabs !== undefined &&
      tabs.indexOf(fromTab) >= 0 && tabs.indexOf(toTab) < 0;
    const moveWorkspace = fromWorkspace.length > 0 && toWorkspace.length > 0 && workspaces !== undefined &&
      workspaces.indexOf(fromWorkspace) >= 0 && workspaces.indexOf(toWorkspace) < 0;
    if (moveTab !== true && moveWorkspace !== true) return;
    this.copyMovedMutes(toTab, toWorkspace, moveTab === true, moveWorkspace === true);
  }

  private async copyMovedMutes(toTab: string, toWorkspace: string, moveTab: boolean, moveWorkspace: boolean): Promise<void> {
    try {
      if (moveTab) await this.putMute({ 'tab': toTab, 'muted': true });
      if (moveWorkspace) await this.putMute({ 'workspace': toWorkspace, 'muted': true });
    } catch (e) {
      // A move should still settle if its optional notification preference
      // cannot be copied; the host's returned list remains the source of truth.
    }
  }

  private takeMutes(raw: Record<string, Object> | undefined): boolean {
    if (raw === undefined) return false;
    const workspaces = Wire.strings(raw, 'workspaces');
    if (workspaces === undefined) return false;
    this.mutedWorkspaces = workspaces;
    this.mutedTabs = Wire.strings(raw, 'tabs');
    return true;
  }

  isMuted(workspace: HerdrWorkspace): boolean | undefined {
    const muted = this.mutedWorkspaces;
    if (muted === undefined) return undefined;
    return workspace.ids().some((id: string) => muted.indexOf(id) >= 0);
  }

  isMutedTab(tab: HerdrTab): boolean | undefined {
    return this.mutedTabs === undefined ? undefined : this.mutedTabs.indexOf(tab.id) >= 0;
  }

  /** Mute notifications from every herdr id folded into this workspace. */
  async setWorkspaceMuted(workspace: HerdrWorkspace, muted: boolean): Promise<void> {
    if (this.mutedWorkspaces === undefined) throw new Error('Update Alma on your computer to mute workspace notifications.');
    for (const id of workspace.ids()) {
      const already = this.mutedWorkspaces.indexOf(id) >= 0;
      if (already === muted) continue;
      const body: Record<string, Object> = { 'workspace': id, 'muted': muted };
      await this.putMute(body);
    }
  }

  /** Mute notifications from one tab, when the host supports tab mutes. */
  async setTabMuted(tab: HerdrTab, muted: boolean): Promise<void> {
    if (this.mutedTabs === undefined) throw new Error('Update Alma on your computer to mute tab notifications.');
    const body: Record<string, Object> = { 'tab': tab.id, 'muted': muted };
    await this.putMute(body);
    if (this.mutedTabs === undefined) throw new Error('The computer did not return tab mutes.');
  }

  private async putMute(body: Record<string, Object>): Promise<void> {
    const response = await this.request('PUT', '/api/herdr/mutes', JSON.stringify(body));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
    if (error !== undefined) {
      throw new Error(Wire.str(error, 'message') ?? Wire.str(error, 'code') ?? 'Could not change notifications.');
    }
    if (response.status < 200 || response.status > 299 || !this.takeMutes(raw)) {
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    this.emit(new HerdrEvent('mutes'));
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

  /** Opens a new shell tab in a workspace and returns its pane id. The pane
   *  is then usable by AgentChatView's Terminal surface. */
  async createTab(workspace: HerdrWorkspace, worktree?: boolean,
    onStep?: (step: string, detail: string) => void): Promise<string | undefined> {
    const params: Record<string, Object> = {};
    params['workspace_id'] = workspace.id;
    params['focus'] = false;
    const cwd = this.snapshot.workspaceFolder(workspace);
    if (cwd.length > 0) {
      params['cwd'] = cwd;
    }
    const useWorktree = worktree ?? workspace.worktreeOn();
    let progressID = '';
    if (useWorktree) {
      if (onStep !== undefined) {
        progressID = `wt-${DeviceIdentity.freshId().replace(/-/g, '').substring(0, 16).toLowerCase()}`;
        this.worktreeSteps.set(progressID, onStep);
        const worktree: Record<string, Object> = {};
        worktree['progress'] = progressID;
        params['worktree'] = worktree;
      } else {
        params['worktree'] = true;
      }
    }
    let result: Object | undefined = undefined;
    try {
      result = await this.rpc('tab.create', params, false);
    } finally {
      if (progressID.length > 0) this.worktreeSteps.delete(progressID);
    }
    if (result === undefined || result === null || typeof result !== 'object') {
      return undefined;
    }
    return Wire.str(result as Record<string, Object>, 'pane_id');
  }

  /** Opens a workspace on the computer; folder and extra paths are passed
   *  in the spelling the computer returned, as on iOS and Android. */
  async createWorkspace(label: string, cwd: string, extraDirs: string[]): Promise<string | undefined> {
    const params: Record<string, Object> = { 'focus': false };
    if (label.trim().length > 0) params['label'] = label.trim();
    if (cwd.length > 0) params['cwd'] = cwd;
    if (extraDirs.length > 0) params['extra_dirs'] = extraDirs;
    const result = await this.rpc('workspace.create', params, false);
    if (result === undefined || result === null || typeof result !== 'object') return undefined;
    return Wire.str(result as Record<string, Object>, 'pane_id');
  }

  /** Installed kinds and named accounts from `/api/herdr/agents`. */
  async installedAgentInfo(): Promise<HerdrInstalledAgents> {
    const out = new HerdrInstalledAgents();
    const response = await this.request('GET', '/api/herdr/agents');
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status < 200 || response.status > 299 || raw === undefined) return out;
    out.installed = Wire.strings(raw, 'installed') ?? [];
    for (const accountRaw of Wire.list(raw, 'accounts')) {
      const account = HerdrAccount.from(accountRaw);
      if (account !== undefined) out.accounts.push(account);
    }
    return out;
  }

  /** Installed agent kinds, in the order the computer reports them. */
  async installedAgents(): Promise<string[]> {
    return (await this.installedAgentInfo()).installed;
  }

  /** The host's launch catalog, including the flags needed to start on a
   *  picked model/effort and the no-flag default the mobile picker labels. */
  async launchCatalog(kind: string, cwd: string = '', fast: boolean = false): Promise<AgentLaunchCatalog | undefined> {
    const query: string[] = [`agent=${encodeURIComponent(kind)}`];
    if (cwd.trim().length > 0) query.push(`cwd=${encodeURIComponent(cwd)}`);
    if (fast) query.push('fast=1');
    const response = await this.request('GET', `/api/herdr/models?${query.join('&')}`);
    if (response.status < 200 || response.status > 299) return undefined;
    return AgentLaunchCatalog.from(Wire.parseObject(HerdrClient.textOf(response)));
  }

  /** Commands for a new, lazy chat have no pane id yet. Mentions share the
   *  route but request `kind=mentions` just like iOS and Android. */
  async agentCommands(kind: string, cwd: string = '', mentions: boolean = false): Promise<AgentLaunchCommand[]> {
    const query: string[] = [];
    if (mentions) query.push('kind=mentions');
    query.push(`agent=${encodeURIComponent(kind)}`, 'pane=');
    if (cwd.trim().length > 0) query.push(`cwd=${encodeURIComponent(cwd)}`);
    const response = await this.request('GET', `/api/herdr/commands?${query.join('&')}`);
    if (response.status < 200 || response.status > 299) return [];
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (raw === undefined) return [];
    const commands: AgentLaunchCommand[] = [];
    for (const commandRaw of Wire.list(raw, 'commands')) {
      const command = AgentLaunchCommand.from(commandRaw);
      if (command !== undefined) commands.push(command);
    }
    return commands;
  }

  /** Saved prompt templates for the slash picker. */
  async savedPrompts(): Promise<PromptInfo[]> {
    const response = await this.request('GET', '/api/prompts');
    if (response.status < 200 || response.status > 299) return [];
    const out: PromptInfo[] = [];
    try {
      const parsed = JSON.parse(HerdrClient.textOf(response)) as Object;
      if (!Array.isArray(parsed)) return out;
      for (const item of parsed as Record<string, Object>[]) {
        const prompt = PromptInfo.from(item);
        if (prompt !== undefined) out.push(prompt);
      }
    } catch (_e) {
      return out;
    }
    return out;
  }

  /** Starts an installed agent in a pane, preserving account and permission
   *  choices and waiting for a new shell to finish reading its rc files. */
  async startAgent(paneID: string, kind: string, args: string[] = [], permissionMode: string = '',
    account: string = '', fallbackOnTimeout: boolean = true): Promise<string | undefined> {
    const suffix = DeviceIdentity.freshId().replace(/-/g, '').substring(0, 8).toLowerCase();
    const name = `${kind}-${suffix}`;
    const startArgs = AgentLaunchCatalog.applyPermissionMode(permissionMode, args, kind);
    const params: Record<string, Object> = { 'pane_id': paneID, 'kind': kind, 'name': name };
    if (startArgs.length > 0) params['args'] = startArgs;
    if (permissionMode === 'ask' || permissionMode === 'bypass') params['permission_mode'] = permissionMode;
    if (account.length > 0) params['account'] = account;
    let lastError: HerdrRpcError | undefined = undefined;
    for (let attempt = 0; attempt < 60; attempt++) {
      try {
        await this.rpc('agent.start', params, false);
        return name;
      } catch (error) {
        const e = error as Error;
        if (e.message.indexOf('not an available shell') >= 0 && attempt < 59) {
          await HerdrClient.sleep(500);
          continue;
        }
        if (!(error instanceof HerdrRpcError)) throw error instanceof Error ? error : new Error(String(error));
        lastError = error;
        const lacksMethod = e.message.indexOf('unknown variant') >= 0 || e.message.indexOf('not available from the phone') >= 0;
        const shellNotReady = e.message.indexOf('not an available shell') >= 0;
        if (lacksMethod || (shellNotReady && e.message.indexOf('the shell asks') < 0)) break;
        throw e;
      }
    }
    const last = lastError;
    const lacks = last !== undefined && (last.message.indexOf('unknown variant') >= 0 || last.message.indexOf('not available from the phone') >= 0);
    if (last !== undefined && (account.length > 0 || (!fallbackOnTimeout && !lacks))) throw last;
    const command = [kind, ...startArgs].map((word: string) => HerdrClient.shellWord(word)).join(' ');
    await this.rpc('pane.send_text', { 'pane_id': paneID, 'text': command }, true);
    await this.rpc('pane.send_keys', { 'pane_id': paneID, 'keys': ['enter'] }, true);
    if (!fallbackOnTimeout && last !== undefined) throw last;
    return undefined;
  }

  /** The new chat is a single computer-side operation (`POST /api/herdr/launch`)
   *  when available. A 404 before it accepts the request means this is an old
   *  host; use tab.create, agent.start and agent.prompt as the mobile clients do. */
  async launchFirstMessage(workspace: HerdrWorkspace, cwd: string, kind: string, agentName: string,
    worktree: boolean, prompt: string, args: string[], permissionMode: string, account: string,
    onStep?: (step: string, detail: string) => void): Promise<HerdrLaunchResult | undefined> {
    const id = `launch-${DeviceIdentity.freshId().toLowerCase()}`;
    const body: Record<string, Object> = {
      'id': id, 'workspace_id': workspace.id, 'worktree': worktree, 'prompt': prompt,
      'agent': kind, 'agent_name': agentName
    };
    if (cwd.length > 0) body['cwd'] = cwd;
    if (args.length > 0) body['args'] = args;
    if (permissionMode.length > 0) body['permission_mode'] = permissionMode;
    if (account.length > 0) body['account'] = account;
    if (onStep !== undefined) this.worktreeSteps.set(id, onStep);
    let answered = false;
    let lostSince = 0;
    try {
      while (true) {
        let response: TunnelHttpResponse;
        try {
          response = await this.request('POST', '/api/herdr/launch', JSON.stringify(body));
        } catch (error) {
          if (lostSince === 0) lostSince = Date.now();
          if (Date.now() - lostSince > 300000) throw error instanceof Error ? error : new Error(String(error));
          await HerdrClient.sleep(1000);
          continue;
        }
        if (response.status === 404 && !answered) {
          return await this.launchFirstMessageFallback(workspace, cwd, kind, prompt, args, permissionMode, account, worktree, onStep);
        }
        if (response.status >= 500 || response.status === 408 || response.status === 429) {
          if (lostSince === 0) lostSince = Date.now();
          if (Date.now() - lostSince > 300000) throw new Error(`The computer answered with HTTP ${response.status}.`);
          await HerdrClient.sleep(1000);
          continue;
        }
        lostSince = 0;
        const raw = Wire.parseObject(HerdrClient.textOf(response));
        if (response.status < 200 || response.status > 299 || raw === undefined) {
          const nested = raw === undefined ? undefined : Wire.obj(raw, 'error');
          const reason = raw === undefined ? undefined : (Wire.str(raw, 'error') ?? (nested === undefined ? undefined : Wire.str(nested, 'message')));
          throw new Error(reason ?? `The computer answered with HTTP ${response.status}.`);
        }
        answered = true;
        const state = Wire.str(raw, 'state') ?? '';
        if (state === 'running') {
          if (onStep !== undefined) onStep(worktree ? 'branch' : 'open', '');
          await HerdrClient.sleep(1000);
          continue;
        }
        if (state === 'failed') {
          const failure = Wire.obj(raw, 'error');
          throw new Error(failure === undefined ? 'The agent could not be started.' : Wire.str(failure, 'message') ?? 'The agent could not be started.');
        }
        if (state !== 'done') throw new Error(`The computer answered with HTTP ${response.status}.`);
        const paneID = Wire.str(raw, 'pane_id') ?? '';
        if (paneID.length === 0) return undefined;
        return new HerdrLaunchResult(paneID, Wire.str(raw, 'prompt_error') ?? '', Wire.bool(raw, 'typed') === true);
      }
    } finally {
      this.worktreeSteps.delete(id);
    }
  }

  private async launchFirstMessageFallback(workspace: HerdrWorkspace, cwd: string, kind: string, prompt: string,
    args: string[], permissionMode: string, account: string, worktree: boolean,
    onStep?: (step: string, detail: string) => void): Promise<HerdrLaunchResult | undefined> {
    if (!worktree && onStep !== undefined) onStep('open', '');
    const paneID = await this.createTab(workspace, worktree, onStep);
    if (paneID === undefined || paneID.length === 0) return undefined;
    let promptError = '';
    let typed = false;
    try {
      if (onStep !== undefined) onStep('agent', kind);
      const target = await this.startAgent(paneID, kind, args, permissionMode, account, false);
      if (target === undefined) throw new Error('The agent command was typed; the first message is still here to send.');
      if (prompt.length > 0) {
        if (onStep !== undefined) onStep('send', '');
        await this.promptStarted(paneID, target, prompt);
      }
    } catch (error) {
      promptError = error instanceof Error ? error.message : String(error);
      typed = error instanceof HerdrPromptDeliveryUnknown;
    }
    return new HerdrLaunchResult(paneID, promptError, typed);
  }

  /** Delivers the initial message to the name returned by agent.start; a
   *  still-starting agent is retried before paste-and-enter fallback. */
  async promptStarted(paneID: string, target: string, text: string): Promise<void> {
    const deadline = Date.now() + HerdrClient.COMPOSER_SETTLE_MS;
    while (true) {
      try {
        await this.rpc('agent.prompt', { 'target': target, 'text': text }, true);
        return;
      } catch (error) {
        const e = error as HerdrRpcError;
        const message = e.message ?? '';
        const warming = e.code === 'agent_not_ready' || ((e.code === 'unavailable' || e.code.length === 0) && message.indexOf('still starting') >= 0);
        if (warming && Date.now() < deadline) {
          await HerdrClient.sleep(HerdrClient.PROMPT_RETRY_MS);
          continue;
        }
        const notReady = message.indexOf('is not an active named agent') >= 0 || message.indexOf('unknown variant') >= 0;
        if (!warming && !notReady) throw error instanceof Error ? error : new Error(message);
        await this.rpc('pane.send_text', { 'pane_id': paneID, 'text': `\u001b[200~${text}\u001b[201~` }, true);
        await HerdrClient.sleep(150);
        try {
          await this.rpc('pane.send_keys', { 'pane_id': paneID, 'keys': ['enter'] }, true);
        } catch (error) {
          throw new HerdrPromptDeliveryUnknown(error instanceof Error ? error.message : String(error));
        }
        return;
      }
    }
  }

  private static shellWord(word: string): string {
    if (/^[A-Za-z0-9\-_./=:,@+%]+$/.test(word) && word.length > 0) return word;
    return "'" + word.replace(/'/g, "'\\''") + "'";
  }

  /** The computer's folder picker (`GET /api/fs/browse`), used by New
   *  Workspace. Returned absolute paths stay in the computer's spelling. */
  async browseComputerFolders(dir?: string, showHidden: boolean = false): Promise<HerdrFolderListing> {
    const query: string[] = [];
    if (dir !== undefined) query.push(`path=${encodeURIComponent(dir)}`);
    if (showHidden) query.push('showHidden=true');
    const path = `/api/fs/browse${query.length > 0 ? `?${query.join('&')}` : ''}`;
    const response = await this.request('GET', path);
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status < 200 || response.status > 299) {
      const reason = raw !== undefined ? Wire.str(raw, 'error') : undefined;
      throw new Error(reason !== undefined && reason.length > 0 ? reason : `The computer answered with HTTP ${response.status}.`);
    }
    const listing = HerdrFolderListing.from(raw);
    if (listing === undefined) throw new Error('The computer returned an invalid folder list.');
    return listing;
  }

  /** Creates one directory on the computer and returns its path there. */
  async createComputerFolder(parent: string, name: string): Promise<string> {
    const body: Record<string, Object> = { 'parent': parent, 'name': name };
    const response = await this.request('POST', '/api/fs/mkdir', JSON.stringify(body));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status < 200 || response.status > 299) {
      const reason = raw !== undefined ? Wire.str(raw, 'error') : undefined;
      if (response.status === 404) throw new Error('Update Alma on your computer to make folders from here.');
      throw new Error(reason !== undefined && reason.length > 0 ? reason : `The computer answered with HTTP ${response.status}.`);
    }
    const path = raw !== undefined ? Wire.str(raw, 'path') : undefined;
    if (path === undefined || path.length === 0) throw new Error('The computer returned an invalid folder path.');
    return path;
  }

  /** Sets the additional folders an agent receives when it starts here. */
  async setWorkspaceDirs(workspace: HerdrWorkspace, dirs: string[]): Promise<string[]> {
    const body: Record<string, Object> = { 'workspace': workspace.id, 'dirs': dirs };
    const response = await this.request('PUT', '/api/herdr/workspace-dirs', JSON.stringify(body));
    const raw = Wire.parseObject(HerdrClient.textOf(response));
    if (response.status < 200 || response.status > 299) {
      const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
      const reason = (raw !== undefined ? Wire.str(raw, 'error') : undefined) ??
        (error !== undefined ? Wire.str(error, 'message') : undefined) ?? '';
      if (reason.length > 0) throw new Error(reason);
      if (response.status === 404) throw new Error('Update Alma on that computer to give a workspace more folders.');
      throw new Error(`The computer answered with HTTP ${response.status}.`);
    }
    const kept = raw !== undefined ? (Wire.strings(raw, 'dirs') ?? []) : [];
    for (const id of workspace.ids()) {
      const live = this.snapshot.workspace(id);
      if (live !== undefined) live.extraDirs = kept.slice();
    }
    this.emitSnapshot();
    return kept;
  }

  /** Saves the workspace's worktree switch and base branch, rolling back the
   *  optimistic choice when the computer refuses it. */
  async setWorktree(workspace: HerdrWorkspace, on?: boolean, base?: string): Promise<WorktreeSetting> {
    const live = this.snapshot.workspace(workspace.id) ?? workspace;
    const before = new WorktreeSetting();
    before.on = live.worktree.on;
    before.base = live.worktree.base;
    const next = new WorktreeSetting();
    next.on = on ?? before.on;
    next.base = base !== undefined ? base.trim() : before.base;
    live.worktree = next;
    this.emitSnapshot();
    const body: Record<string, Object> = { 'workspace': workspace.id };
    if (on !== undefined) body['on'] = on;
    if (base !== undefined) body['base'] = base.trim();
    try {
      const response = await this.request('PUT', '/api/herdr/worktree-settings', JSON.stringify(body));
      const raw = Wire.parseObject(HerdrClient.textOf(response));
      if (response.status < 200 || response.status > 299) {
        const error = raw !== undefined ? Wire.obj(raw, 'error') : undefined;
        const reason = (raw !== undefined ? Wire.str(raw, 'error') : undefined) ??
          (error !== undefined ? Wire.str(error, 'message') : undefined) ?? '';
        if (reason.length > 0) throw new Error(reason);
        if (response.status === 404) throw new Error('Update Alma on that computer to give chats a worktree.');
        throw new Error(`The computer answered with HTTP ${response.status}.`);
      }
      const kept = WorktreeSetting.from(raw);
      live.worktree = kept;
      this.emitSnapshot();
      return kept;
    } catch (error) {
      live.worktree = before;
      this.emitSnapshot();
      throw error instanceof Error ? error : new Error(String(error));
    }
  }

  /** Moves one tab within its workspace and asks herdr to keep that order. */
  async moveTab(tab: HerdrTab, insertIndex: number): Promise<void> {
    const group = this.snapshot.tabs.filter((row: HerdrTab) => row.workspaceID === tab.workspaceID);
    const from = group.findIndex((row: HerdrTab) => row.id === tab.id);
    if (from < 0 || insertIndex < 0 || insertIndex > group.length) return;
    const moved = group.splice(from, 1)[0];
    if (moved === undefined) return;
    const at = Math.max(0, Math.min(group.length, insertIndex > from ? insertIndex - 1 : insertIndex));
    group.splice(at, 0, moved);
    let cursor = 0;
    this.snapshot.tabs = this.snapshot.tabs.map((row: HerdrTab) => row.workspaceID === tab.workspaceID ? group[cursor++] : row);
    this.emitSnapshot();
    const params: Record<string, Object> = { 'tab_id': tab.id, 'insert_index': insertIndex };
    await this.rpc('tab.move', params, false);
  }

  /** Renames a tab, matching iOS / Android's `tab.rename`. */
  async renameTab(tab: HerdrTab, label: string): Promise<void> {
    const params: Record<string, Object> = {};
    params['tab_id'] = tab.id;
    params['label'] = label;
    await this.rpc('tab.rename', params, false);
  }

  /** Renames every workspace id folded into the visible workspace. */
  async renameWorkspace(workspace: HerdrWorkspace, label: string): Promise<void> {
    for (const id of workspace.ids()) {
      const params: Record<string, Object> = {};
      params['workspace_id'] = id;
      params['label'] = label;
      await this.rpc('workspace.rename', params, false);
    }
  }

  /** Closes every workspace id folded into the visible workspace. */
  async closeWorkspace(workspace: HerdrWorkspace): Promise<void> {
    for (const id of workspace.ids()) {
      const params: Record<string, Object> = {};
      params['workspace_id'] = id;
      await this.rpc('workspace.close', params, false);
    }
  }

  /** Closes one tab. Keep an otherwise-empty workspace alive, as the iOS and
   *  Android clients do; if its last tab runs an agent, create an unfocused
   *  shell tab in that folder before closing it. */
  async closeTab(tab: HerdrTab): Promise<void> {
    if (HerdrClient.tabRunsAgent(this.snapshot, tab.id)) {
      const keep = HerdrClient.keepWorkspaceParams(this.snapshot, tab);
      if (keep !== undefined) {
        try {
          await this.rpc('tab.create', keep, false);
        } catch (e) {
          // Closing the requested tab remains useful if the keep-alive shell
          // cannot be created; the next snapshot will show the actual result.
        }
      }
    }
    const params: Record<string, Object> = {};
    params['tab_id'] = tab.id;
    params['keep_workspace'] = true;
    await this.rpc('tab.close', params, false);
  }

  static tabRunsAgent(snapshot: HerdrSnapshot, tabID: string): boolean {
    return snapshot.panes.some((pane: HerdrPane) => pane.tabID === tabID && pane.agent.length > 0);
  }

  /** Parameters for a shell tab that keeps this workspace after its last
   *  chat closes; undefined when another tab already keeps it alive. */
  static keepWorkspaceParams(snapshot: HerdrSnapshot, tab: HerdrTab): Record<string, Object> | undefined {
    const workspaceID = tab.workspaceID;
    if (workspaceID.length === 0 || snapshot.tabs.some((row: HerdrTab) => row.workspaceID === workspaceID && row.id !== tab.id) ||
      snapshot.panes.some((pane: HerdrPane) => pane.workspaceID === workspaceID && pane.tabID !== tab.id)) {
      return undefined;
    }
    const params: Record<string, Object> = {};
    params['workspace_id'] = workspaceID;
    params['focus'] = false;
    const folder = snapshot.workspace(workspaceID)?.folder ?? '';
    const cwd = folder.length > 0 ? folder : (snapshot.panes.find((pane: HerdrPane) => pane.tabID === tab.id && pane.cwd.length > 0)?.cwd ?? '');
    if (cwd.length > 0) {
      params['cwd'] = cwd;
    }
    return params;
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

  /** Visible screen read with the terminal cursor, matching both phone clients. */
  async screenRead(paneID: string, ansi: boolean = false): Promise<Record<string, Object> | undefined> {
    const params: Record<string, Object> = {};
    params['pane_id'] = paneID;
    params['source'] = 'visible';
    params['format'] = ansi ? 'ansi' : 'text';
    params['cursor'] = true;
    const result = await this.rpc('pane.read', params, false);
    if (result === undefined || result === null || typeof result !== 'object') {
      return undefined;
    }
    return Wire.obj(result as Record<string, Object>, 'read');
  }

  /** Recent scrollback read used when a terminal screen is scrolled above its
   *  live frame. */
  async screenRecentRead(paneID: string, ansi: boolean, lines: number): Promise<Record<string, Object> | undefined> {
    const params: Record<string, Object> = {};
    params['pane_id'] = paneID;
    params['source'] = 'recent';
    params['format'] = ansi ? 'ansi' : 'text';
    params['lines'] = lines;
    const result = await this.rpc('pane.read', params, false);
    if (result === undefined || result === null || typeof result !== 'object') {
      return undefined;
    }
    return Wire.obj(result as Record<string, Object>, 'read');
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
