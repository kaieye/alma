import { Logger } from '../platform/Logger';
import { ThreadLedger } from '../core/ledger/ThreadLedger';
import { HostTransport } from '../core/networking/HostTransport';
import { ThreadSocket } from '../core/networking/ThreadSocket';
import { HerdrClient } from '../core/networking/HerdrClient';
import { HerdrSnapshot } from '../core/herdr/HerdrModels';
import { HandoffSocket } from '../core/networking/HandoffSocket';
import { AlmaApi, ModelInfo } from '../core/networking/AlmaApi';
import { DirectClient } from '../core/networking/DirectClient';
import { RelayClient } from '../core/relay/RelayClient';
import { Pairing } from '../features/pairing/Pairing';
import { DeviceHeaders, DeviceIdentity } from '../features/pairing/DeviceIdentity';
import { WorkspaceClient } from '../core/networking/WorkspaceClient';
import { LegionClient } from '../core/networking/LegionClient';

/** A second paired host used by Side Chat without switching the app's host. */
export class SideChatHostConnection {
  readonly id: string;
  readonly transport: HostTransport;
  readonly api: AlmaApi;
  readonly socket: ThreadSocket;
  readonly ledger: ThreadLedger;
  private restTimer: number = -1;

  constructor(id: string, transport: HostTransport, api: AlmaApi, socket: ThreadSocket) {
    this.id = id;
    this.transport = transport;
    this.api = api;
    this.socket = socket;
    this.ledger = new ThreadLedger();
  }

  wake(): void {
    if (this.restTimer !== -1) {
      clearTimeout(this.restTimer);
      this.restTimer = -1;
    }
  }

  rest(expire: () => void): void {
    this.wake();
    this.restTimer = setTimeout(() => {
      this.restTimer = -1;
      expire();
    }, 30000);
  }

  close(): void {
    this.wake();
    this.socket.close();
    this.transport.close();
  }
}

/** A saved paired host kept live for the merged herdr Agents list and panes. */
export class PeerHerdrConnection {
  readonly id: string;
  readonly title: string;
  readonly transport: HostTransport;
  readonly api: AlmaApi;
  readonly workspaceClient: WorkspaceClient;
  readonly legionClient: LegionClient;
  readonly herdr: HerdrClient;
  readonly ready: Promise<void>;
  closed: boolean = false;

  constructor(id: string, title: string, transport: HostTransport, api: AlmaApi,
    workspaceClient: WorkspaceClient, legionClient: LegionClient, herdr: HerdrClient, ready: Promise<void>) {
    this.id = id;
    this.title = title;
    this.transport = transport;
    this.api = api;
    this.workspaceClient = workspaceClient;
    this.legionClient = legionClient;
    this.herdr = herdr;
    this.ready = ready;
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.herdr.close();
    this.transport.close();
  }
}

/**
 * App-scoped object graph: the one place that holds the long-lived
 * collaborators — the host transport, the thread socket and the ledger.
 *
 * The plan's rule is that a page never holds a long connection or mutates the
 * historical snapshot itself; it asks this graph for the service it needs.
 * The shell still passes these into the views (ArkTS components take props,
 * not injected services), but there is one owner of each object for the
 * process, not one per screen.
 */
export class Dependencies {
  private static instance: Dependencies | undefined = undefined;
  private started: boolean = false;

  /** The ledger for the open conversation (one process-wide instance). */
  readonly ledger: ThreadLedger = new ThreadLedger();

  private transport: HostTransport | undefined = undefined;
  private socket: ThreadSocket | undefined = undefined;
  private herdr: HerdrClient | undefined = undefined;
  private questionSocket: HandoffSocket | undefined = undefined;
  private approvalSocket: HandoffSocket | undefined = undefined;
  private sideChatHosts: Map<string, SideChatHostConnection> = new Map<string, SideChatHostConnection>();
  private peerHerdrHosts: Map<string, PeerHerdrConnection> = new Map<string, PeerHerdrConnection>();
  private peerHerdrPending: Map<string, Promise<PeerHerdrConnection>> = new Map<string, Promise<PeerHerdrConnection>>();
  private peerHerdrEpochs: Map<string, number> = new Map<string, number>();
  private peerHerdrGeneration: number = 0;

  static shared(): Dependencies {
    if (Dependencies.instance === undefined) {
      Dependencies.instance = new Dependencies();
    }
    return Dependencies.instance;
  }

  start(): void {
    if (this.started) {
      return;
    }
    this.started = true;
    Logger.info('Dependencies.start');
  }

  /** The transport for the current host, if one is connected. */
  getTransport(): HostTransport | undefined {
    return this.transport;
  }

  setTransport(transport: HostTransport | undefined): void {
    if (this.transport !== undefined && this.transport !== transport) {
      this.transport.close();
    }
    this.transport = transport;
  }

  /** The `/ws/threads` socket for the current host, if one is open. */
  getSocket(): ThreadSocket | undefined {
    return this.socket;
  }

  setSocket(socket: ThreadSocket | undefined): void {
    if (this.socket !== undefined && this.socket !== socket) {
      this.socket.close();
    }
    this.socket = socket;
  }

  /** The herdr client (`/ws/herdr` + `/api/herdr/*`) for the current host. */
  getHerdr(): HerdrClient | undefined {
    return this.herdr;
  }

  /** An already-open peer API, whether it came from Herdr or Side Chat. */
  peerApi(id: string): AlmaApi | undefined {
    return this.sideChatHosts.get(id)?.api ?? this.peerHerdrHosts.get(id)?.api;
  }

  /** Snapshots from saved peers whose Herdr connections are currently open. */
  peerHerdrSnapshots(): HerdrSnapshot[] {
    const snapshots: HerdrSnapshot[] = [];
    for (const host of this.peerHerdrHosts.values()) {
      if (!host.closed) snapshots.push(host.herdr.snapshot);
    }
    return snapshots;
  }

  setHerdr(herdr: HerdrClient | undefined): void {
    if (this.herdr !== undefined && this.herdr !== herdr) {
      this.herdr.close();
    }
    this.herdr = herdr;
  }

  /** The `/ws/handoff/user-questions` socket for the current host. */
  getQuestionSocket(): HandoffSocket | undefined {
    return this.questionSocket;
  }

  setQuestionSocket(socket: HandoffSocket | undefined): void {
    if (this.questionSocket !== undefined && this.questionSocket !== socket) {
      this.questionSocket.stop();
    }
    this.questionSocket = socket;
  }

  /** The `/ws/handoff/tool-approvals` socket for the current host. */
  getApprovalSocket(): HandoffSocket | undefined {
    return this.approvalSocket;
  }

  setApprovalSocket(socket: HandoffSocket | undefined): void {
    if (this.approvalSocket !== undefined && this.approvalSocket !== socket) {
      this.approvalSocket.stop();
    }
    this.approvalSocket = socket;
  }

  /** Connects to a saved paired host for a side chat, leaving the active host intact. */
  async sideChatHost(pairing: Pairing, onRevoked?: () => void): Promise<SideChatHostConnection> {
    const existing = this.sideChatHosts.get(pairing.id);
    if (existing !== undefined) {
      existing.wake();
      return existing;
    }
    const link = pairing.link;
    const transport: HostTransport = link.e2e
      ? new RelayClient(link.target, link.code)
      : new DirectClient(link.target);
    try {
      await transport.connect();
      const deviceId = await DeviceIdentity.id(link.target, link.code);
      const api = new AlmaApi(transport, new DeviceHeaders(deviceId, onRevoked));
      const socket = new ThreadSocket(transport);
      const host = new SideChatHostConnection(pairing.id, transport, api, socket);
      this.sideChatHosts.set(pairing.id, host);
      socket.connect();
      return host;
    } catch (error) {
      transport.close();
      throw error instanceof Error ? error : new Error('Could not connect to the paired host for Side Chat.');
    }
  }

  /** Lets the extra host listen briefly after the side chat closes, as on iOS and Android. */
  releaseSideChatHost(id: string): void {
    const host = this.sideChatHosts.get(id);
    if (host === undefined) return;
    host.rest(() => {
      if (this.sideChatHosts.get(id) !== host) return;
      this.sideChatHosts.delete(id);
      host.close();
    });
  }

  /**
   * Connects to a paired host for the merged herdr fleet, without replacing
   * the active host's transport. The peer's API, workspace and herdr clients
   * all carry that pairing's device identity.
   */
  async peerHerdr(pairing: Pairing, onRevoked?: () => void): Promise<PeerHerdrConnection> {
    const existing = this.peerHerdrHosts.get(pairing.id);
    if (existing !== undefined && !existing.closed) return existing;
    const waiting = this.peerHerdrPending.get(pairing.id);
    if (waiting !== undefined) return waiting;
    const generation = this.peerHerdrGeneration;
    const epoch = this.peerHerdrEpochs.get(pairing.id) ?? 0;
    const pending = this.createPeerHerdr(pairing, generation, epoch, onRevoked);
    this.peerHerdrPending.set(pairing.id, pending);
    try {
      return await pending;
    } finally {
      if (this.peerHerdrPending.get(pairing.id) === pending) this.peerHerdrPending.delete(pairing.id);
    }
  }

  private async createPeerHerdr(pairing: Pairing, generation: number, epoch: number,
    onRevoked?: () => void): Promise<PeerHerdrConnection> {
    const link = pairing.link;
    const transport: HostTransport = link.e2e
      ? new RelayClient(link.target, link.code)
      : new DirectClient(link.target);
    try {
      await transport.connect();
      if (generation !== this.peerHerdrGeneration || epoch !== (this.peerHerdrEpochs.get(pairing.id) ?? 0)) {
        throw new Error('The paired host changed.');
      }
      const deviceId = await DeviceIdentity.id(link.target, link.code);
      if (generation !== this.peerHerdrGeneration || epoch !== (this.peerHerdrEpochs.get(pairing.id) ?? 0)) {
        throw new Error('The paired host changed.');
      }
      const device = new DeviceHeaders(deviceId, onRevoked);
      const api = new AlmaApi(transport, device);
      const herdr = new HerdrClient(transport, device);
      const ready = herdr.start();
      const host = new PeerHerdrConnection(pairing.id, pairing.title(), transport,
        api, new WorkspaceClient(transport, device), new LegionClient(transport, device), herdr, ready);
      this.peerHerdrHosts.set(pairing.id, host);
      ready.catch(() => {
        if (!host.closed && this.peerHerdrHosts.get(pairing.id) === host) {
          Logger.warn(`could not start herdr for paired host ${pairing.id}`);
        }
      });
      return host;
    } catch (error) {
      transport.close();
      throw error instanceof Error ? error : new Error('Could not connect to the paired host for herdr.');
    }
  }

  /** Closes a peer connection after its pairing is removed. */
  releasePeerHerdr(id: string): void {
    this.peerHerdrEpochs.set(id, (this.peerHerdrEpochs.get(id) ?? 0) + 1);
    this.peerHerdrPending.delete(id);
    const host = this.peerHerdrHosts.get(id);
    if (host === undefined) return;
    this.peerHerdrHosts.delete(id);
    host.close();
  }

  /** Drops the connection and the socket, keeping the ledger. */
  disconnect(): void {
    this.peerHerdrGeneration += 1;
    this.peerHerdrPending.clear();
    this.setHerdr(undefined);
    this.setQuestionSocket(undefined);
    this.setApprovalSocket(undefined);
    this.setSocket(undefined);
    this.setTransport(undefined);
    for (const host of this.sideChatHosts.values()) host.close();
    this.sideChatHosts.clear();
    for (const host of this.peerHerdrHosts.values()) host.close();
    this.peerHerdrHosts.clear();
  }
}
