import { Logger } from '../platform/Logger';
import { ThreadLedger } from '../core/ledger/ThreadLedger';
import { HostTransport } from '../core/networking/HostTransport';
import { ThreadSocket } from '../core/networking/ThreadSocket';
import { HerdrClient } from '../core/networking/HerdrClient';
import { HandoffSocket } from '../core/networking/HandoffSocket';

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

  /** Drops the connection and the socket, keeping the ledger. */
  disconnect(): void {
    this.setHerdr(undefined);
    this.setQuestionSocket(undefined);
    this.setApprovalSocket(undefined);
    this.setSocket(undefined);
    this.setTransport(undefined);
  }
}
