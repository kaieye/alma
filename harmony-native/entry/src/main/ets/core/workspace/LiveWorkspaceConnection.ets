import { HostTransport, SocketLike } from '../networking/HostTransport';

/** A view-owned WebSocket that reconnects only while its workspace tab is visible. */
export class LiveWorkspaceConnection {
  private readonly transport: HostTransport;
  private readonly path: string;
  private readonly onOpen: () => void;
  private readonly onClosed: () => void;
  private readonly onPacket: (packet: string | ArrayBuffer) => void;
  private socket: SocketLike | undefined = undefined;
  private visible: boolean = false;
  private retryTimer: number = -1;
  private retryDelay: number = 1000;

  constructor(transport: HostTransport, path: string, onOpen: () => void, onClosed: () => void,
    onPacket: (packet: string | ArrayBuffer) => void) {
    this.transport = transport;
    this.path = path;
    this.onOpen = onOpen;
    this.onClosed = onClosed;
    this.onPacket = onPacket;
  }

  start(): void {
    this.visible = true;
    if (this.socket !== undefined || this.retryTimer !== -1) {
      return;
    }
    try {
      const socket = this.transport.openWebSocket(this.path);
      this.socket = socket;
      socket.onopen = () => {
        if (this.socket === socket) {
          this.retryDelay = 1000;
          this.onOpen();
        }
      };
      socket.onmessage = (data: string | ArrayBuffer) => {
        if (this.socket === socket) {
          this.onPacket(data);
        }
      };
      socket.onclose = () => {
        if (this.socket === socket) {
          this.socket = undefined;
          this.closed();
        }
      };
    } catch (_) {
      this.closed();
    }
  }

  stop(): void {
    this.visible = false;
    if (this.retryTimer !== -1) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
    }
    const socket = this.socket;
    this.socket = undefined;
    socket?.close(1000, 'workspace viewer closed');
  }

  send(type: string, command: Record<string, Object> = {}): boolean {
    const socket = this.socket;
    if (socket === undefined || socket.state() !== 1) {
      return false;
    }
    command['type'] = type;
    try {
      socket.send(JSON.stringify(command));
      return true;
    } catch (_) {
      return false;
    }
  }

  private closed(): void {
    if (!this.visible) {
      return;
    }
    const delay = this.retryDelay;
    this.retryDelay = Math.min(delay * 2, 8000);
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (this.visible) {
        this.start();
      }
    }, delay);
    this.onClosed();
  }
}
