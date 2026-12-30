import { http } from '@kit.NetworkKit';
import { webSocket } from '@kit.NetworkKit';
import { Logger } from '../../platform/Logger';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Utf8 } from '../markdown/Utf8';
import { HostTransport } from './HostTransport';

/** The direct transport's own lane in the connection log. */
const DIRECT_LOG = Logger.lane('relay');

/**
 * A plaintext (non-E2E) pairing's transport: HTTP and WebSocket straight to the
 * host, no encryption, no relay tunnel.
 *
 * A pairing link with no `e2e=1` is `alma://connect?u=<connect URL>` — the URL
 * is the host's own address (LAN or a plain relay connect URL), and the
 * existing clients dial it directly (`DirectBackend` on Android,
 * `DirectBackend` in `ios-native/Alma/Networking/Backend.swift`). There is no
 * encryption because there was no code to encrypt with.
 *
 * This implements the same `fetch` / `openWebSocket` surface `RelayClient`
 * has, so `AlmaApi` and `ThreadSocket` work against either transport.
 */
export class DirectClient implements HostTransport {
  private readonly baseUrl: string;
  private state: string = 'closed';

  constructor(baseUrl: string) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
  }

  getState(): string {
    return this.state;
  }

  /** Nothing to hand-shake: a direct link is ready as soon as it is built. */
  async connect(): Promise<void> {
    if (this.state !== 'ready') {
      DIRECT_LOG.info('Direct connection ready (no encryption)');
    }
    this.state = 'ready';
  }

  ready(): Promise<void> {
    this.state = 'ready';
    return Promise.resolve();
  }

  /** A direct host answers this request from the computer itself. */
  async resumeAfterForeground(_awayMs: number): Promise<boolean> {
    const response = await this.fetch('GET', '/api/health', new Map<string, string>(), undefined, 1500);
    return response.status > 0;
  }

  close(): void {
    this.state = 'closed';
  }

  /**
   * One HTTP request straight to the host.
   *
   * `path` is the desktop API path (`/api/...`). The base URL may carry a path
   * prefix (a plain relay's `/c/<code>`), which is kept: the host's API is
   * under that prefix on a relay connect URL.
   */
  async fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array,
    timeoutMs: number = 60000): Promise<TunnelHttpResponse> {
    const url = `${this.baseUrl}${path}`;
    const request = http.createHttp();
    try {
      const header: Record<string, string> = {};
      headers.forEach((value: string, key: string) => {
        header[key] = value;
      });
      const response = await request.request(url, {
        method: DirectClient.methodOf(method),
        header: header,
        extraData: body !== undefined ? body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength) : undefined,
        connectTimeout: Math.min(30000, timeoutMs),
        readTimeout: timeoutMs,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      const result = new TunnelHttpResponse();
      result.status = response.responseCode;
      const raw = response.result;
      if (raw instanceof ArrayBuffer) {
        result.body = new Uint8Array(raw);
      } else if (typeof raw === 'string') {
        result.body = Utf8.encode(raw);
      }
      return result;
    } catch (e) {
      DIRECT_LOG.error(`Direct ${method} ${path} failed: ${JSON.stringify(e)}`);
      const failed = new TunnelHttpResponse();
      failed.status = 0;
      return failed;
    } finally {
      request.destroy();
    }
  }

  /** Opens a plain WebSocket straight to the host. */
  openWebSocket(path: string): DirectTunnelSocket {
    const scheme = this.baseUrl.startsWith('https://') ? 'wss' : 'ws';
    const origin = this.baseUrl.replace(/^https?:\/\//, '');
    const url = `${scheme}://${origin}${path}`;
    return new DirectTunnelSocket(url);
  }

  private static methodOf(method: string): http.RequestMethod {
    switch (method.toUpperCase()) {
      case 'POST':
        return http.RequestMethod.POST;
      case 'PUT':
        return http.RequestMethod.PUT;
      case 'DELETE':
        return http.RequestMethod.DELETE;
      default:
        return http.RequestMethod.GET;
    }
  }
}

/**
 * The plain WebSocket bridge: same callbacks `TunnelSocket` has, so
 * `ThreadSocket` does not care which transport it is on.
 */
export class DirectTunnelSocket {
  readonly id: string = '';
  private readonly url: string;
  private socket: webSocket.WebSocket | undefined = undefined;
  private readyState: number = 0;
  onopen: (() => void) | undefined = undefined;
  onmessage: ((data: string | ArrayBuffer) => void) | undefined = undefined;
  onclose: ((code: number, reason: string) => void) | undefined = undefined;
  onerror: ((message: string) => void) | undefined = undefined;

  constructor(url: string) {
    this.url = url;
    this.open();
  }

  state(): number {
    return this.readyState;
  }

  private open(): void {
    const ws = webSocket.createWebSocket();
    this.socket = ws;
    ws.on('open', () => {
      if (this.socket !== ws) {
        return;
      }
      this.readyState = 1;
      this.onopen?.();
    });
    ws.on('message', (_err: Object, data: string | ArrayBuffer) => {
      if (this.socket === ws && this.readyState === 1) {
        this.onmessage?.(data);
      }
    });
    ws.on('close', () => {
      this.finish(ws, 1000, '');
    });
    ws.on('error', () => {
      this.fail(ws, 'socket error');
    });
    ws.connect(this.url).then((ok: boolean) => {
      if (!ok) {
        this.fail(ws, 'could not open thread socket');
      }
    }).catch(() => { this.fail(ws, 'could not open thread socket'); });
  }

  send(data: string | ArrayBuffer): void {
    const ws = this.socket;
    if (ws === undefined || this.readyState !== 1) {
      return;
    }
    try {
      ws.send(data).then((ok: boolean) => {
        if (!ok) {
          this.fail(ws, 'send failed');
        }
      }).catch(() => { this.fail(ws, 'send failed'); });
    } catch (_) {
      this.fail(ws, 'send failed');
    }
  }

  close(code: number, reason: string): void {
    const ws = this.socket;
    if (ws === undefined) {
      return;
    }
    this.finish(ws, code, reason);
    try {
      ws.close().catch(() => {});
    } catch (_) {
      // The connection failed before the platform created a live socket.
    }
  }

  private fail(ws: webSocket.WebSocket, reason: string): void {
    if (this.socket !== ws) {
      return;
    }
    this.onerror?.(reason);
    this.close(1006, reason);
  }

  private finish(ws: webSocket.WebSocket, code: number, reason: string): void {
    if (this.socket !== ws) {
      return;
    }
    this.socket = undefined;
    this.readyState = 3;
    this.onclose?.(code, reason);
  }
}
