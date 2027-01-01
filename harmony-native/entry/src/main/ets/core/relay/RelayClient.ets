import { webSocket } from '@kit.NetworkKit';
import { E2ESession, E2ESessionOptions, SessionState } from './E2ESession';
import { PairingReplaced } from './PairingReplaced';
import { RelayCrypto } from './RelayCrypto';
import { Frame } from './Frame';
import { Logger } from '../../platform/Logger';
import { HostTransport } from '../networking/HostTransport';

/** The relay tunnel's own lane in the connection log. */
const RELAY_LOG = Logger.lane('relay');

class ResumeRaceResult {
  kind: string;
  alive: boolean;
  constructor(kind: string, alive: boolean) {
    this.kind = kind;
    this.alive = alive;
  }
}

/** What a tunneled HTTP call needs to answer. */
export class TunnelHttpResponse {
  status: number = 200;
  headers: Map<string, string> = new Map<string, string>();
  body: Uint8Array = new Uint8Array(0);
}

/** A WebSocket-compatible bridge over the encrypted tunnel. */
export class TunnelSocket {
  readonly id: string;
  private readonly emit: (frame: Frame) => void;
  private readyState: number = 0; // 0 connecting, 1 open, 2 closing, 3 closed
  private sendQueue: Frame[] = [];
  onopen: (() => void) | undefined = undefined;
  onmessage: ((data: string | ArrayBuffer) => void) | undefined = undefined;
  onclose: ((code: number, reason: string) => void) | undefined = undefined;
  onerror: ((message: string) => void) | undefined = undefined;

  constructor(id: string, emit: (frame: Frame) => void) {
    this.id = id;
    this.emit = emit;
  }

  state(): number {
    return this.readyState;
  }

  send(data: string | ArrayBuffer): void {
    if (this.readyState >= 2) {
      return;
    }
    const frame = new Frame();
    frame.t = 'wmsg';
    frame.id = this.id;
    if (typeof data === 'string') {
      frame.s = data;
    } else {
      frame.b = new Uint8Array(data);
    }
    if (this.readyState === 1) {
      this.emit(frame);
    } else {
      this.sendQueue.push(frame);
    }
  }

  close(code: number, reason: string): void {
    if (this.readyState === 3) {
      return;
    }
    this.readyState = 2;
    const frame = new Frame();
    frame.t = 'wclose';
    frame.id = this.id;
    frame.code = code;
    frame.reason = reason;
    this.emit(frame);
    this.markClosed(code, reason);
  }

  /** Internal: the desktop opened the socket. */
  open(): void {
    if (this.readyState >= 2) {
      return;
    }
    this.readyState = 1;
    this.onopen?.();
    const queued = this.sendQueue;
    this.sendQueue = [];
    for (const frame of queued) {
      this.emit(frame);
    }
  }

  deliver(data: string | ArrayBuffer): void {
    this.onmessage?.(data);
  }

  fail(message: string): void {
    this.onerror?.(message);
    this.markClosed(1011, message);
  }

  markClosed(code: number, reason: string): void {
    if (this.readyState === 3) {
      return;
    }
    this.readyState = 3;
    this.onclose?.(code, reason);
  }
}

/**
 * One encrypted tunnel to an Alma desktop, over the relay or a direct address.
 *
 * Port of `shared/lib/relayE2E/client.ts` for the phone: opens one relay
 * WebSocket (`…/c/<routingToken>/__alma_e2e__`), runs the E2E handshake, then
 * multiplexes HTTP requests and WebSocket bridges over the encrypted channel.
 *
 * The inner protocol (both directions, JSON or binary frames):
 *
 *   hreq  {id, method, path, headers, b?}   request head + optional body
 *   hres  {id, status, headers}             response head
 *   hchunk{id, b}                           response body chunk
 *   hend  {id}                              response complete
 *   herr  {id, message}                     request failed
 *   hcancel {id}                            caller aborted
 *   wopen {id, path} / wopened {id}         open a tunneled WebSocket
 *   wmsg  {id, s|b}                         a WebSocket message
 *   wclose{id, code, reason}                either side closed it
 */
export class RelayClient implements HostTransport {
  private static readonly RESUME_HEAD_START_MS: number = 1500;
  private static readonly LONG_AWAY_MS: number = 30000;
  private static readonly RESUME_HEALTH_TIMEOUT_MS: number = 6000;
  private static readonly STILL_COMING_MS: number = 1000;
  private static readonly BULK_FRAME_BYTES: number = 64 * 1024;

  private readonly baseUrl: string;
  private readonly code: string;
  private readonly connectTimeoutMs: number;

  private socket: webSocket.WebSocket | undefined = undefined;
  private session: E2ESession | undefined = undefined;
  private state: string = 'closed'; // connecting | ready | closed | error
  private readyWaiters: Array<ReadyWaiter> = [];
  private counter: number = 0;
  private readonly httpCalls: Map<string, HttpCall> = new Map<string, HttpCall>();
  private readonly bridges: Map<string, TunnelSocket> = new Map<string, TunnelSocket>();
  private connectTimer: number = -1;
  /** The Mac proved this pairing's code was replaced (see PairingReplaced). */
  private replaced: boolean = false;
  /** A fresh link adopted after the foreground health-check race. */
  private replacement: RelayClient | undefined = undefined;
  /** A foreground dial that is still being checked or handed to the caller. */
  private resumeDial: RelayClient | undefined = undefined;
  private resumeTask: Promise<boolean> | undefined = undefined;
  private resumeEpoch: number = 0;
  private lastProgressAt: number = 0;
  private lastProgressCallStartedAt: number = 0;
  private activeBulkCalls: number = 0;

  constructor(baseUrl: string, code: string, connectTimeoutMs: number = 20000) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.code = code;
    this.connectTimeoutMs = connectTimeoutMs;
  }

  getState(): string {
    if (this.replacement !== undefined) return this.replacement.getState();
    return this.state;
  }

  /** True when the host proved the code this client dialled was replaced. */
  isPairingReplaced(): boolean {
    if (this.replacement !== undefined) return this.replacement.isPairingReplaced();
    return this.replaced;
  }

  /**
   * One handshake through the relay only to learn whether the Mac has replaced
   * this code (it answers a retired code with a signed `pairing-replaced`).
   *
   * Port of Android's `RelayTunnel.probeReplaced()`: anything but a verified
   * pairing-replaced proof is `false`, so a re-pair never retires a pairing on
   * the relay's word alone. The link is dropped either way.
   */
  static async probeReplaced(baseUrl: string, code: string, connectTimeoutMs: number = 20000): Promise<boolean> {
    const probe = new RelayClient(baseUrl, code, connectTimeoutMs);
    try {
      await probe.connect();
      // A working handshake is not a replaced code.
      return probe.isPairingReplaced();
    } catch (e) {
      return probe.isPairingReplaced();
    } finally {
      probe.close();
    }
  }

  /** Opens the tunnel and resolves when the handshake is done. */
  async connect(): Promise<void> {
    if (this.replacement !== undefined) return this.replacement.connect();
    if (this.state === 'connecting' || this.state === 'ready') {
      return this.ready();
    }
    this.setState('connecting');

    const token = await RelayCrypto.routingToken(this.code);
    if (token === undefined) {
      this.fail('Could not derive the relay routing token');
      return;
    }
    const scheme = this.baseUrl.startsWith('http://') ? 'ws' : 'wss';
    const origin = this.baseUrl.replace(/^https?:\/\//, '');
    const url = `${scheme}://${origin}/c/${token}/__alma_e2e__`;

    const ws = webSocket.createWebSocket();
    this.socket = ws;
    this.connectTimer = setTimeout(() => {
      this.fail('Encrypted relay connection timed out');
    }, this.connectTimeoutMs);

    const options = new E2ESessionOptions();
    options.code = this.code;
    options.send = (data: Uint8Array | string) => {
      // The ArkTS WebSocket sends text as string and binary as ArrayBuffer.
      if (typeof data === 'string') {
        ws.send(data);
      } else {
        ws.send(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
      }
    };
    options.onReady = () => {
      if (this.socket !== ws) {
        return;
      }
      this.setState('ready');
      RELAY_LOG.info('Tunnel ready (encrypted relay)');
      for (const waiter of this.readyWaiters) {
        waiter.resolve();
      }
      this.readyWaiters = [];
    };
    options.onFrame = (frame: Frame) => {
      this.onInnerFrame(frame);
    };
    options.onError = (message: string) => {
      if (message === PairingReplaced.ERROR_TEXT) {
        this.replaced = true;
      }
      this.fail(message);
    };
    const session = new E2ESession(options);
    this.session = session;

    ws.on('open', () => {
      if (this.socket !== ws) {
        return;
      }
      session.start();
    });
    ws.on('message', (_err: Object, data: string | ArrayBuffer) => {
      if (this.socket !== ws) {
        return;
      }
      if (typeof data === 'string') {
        session.onMessage(data);
      } else {
        session.onMessage(new Uint8Array(data));
      }
    });
    ws.on('close', () => {
      if (this.socket === ws) {
        this.handleClose('Relay tunnel closed');
      }
    });
    ws.on('error', () => {
      if (this.socket !== ws) {
        return;
      }
      if (this.state === 'connecting') {
        this.fail('Failed to open relay tunnel');
      }
    });

    try {
      await ws.connect(url);
    } catch (e) {
      this.fail('Failed to open relay tunnel');
      // The caller awaits connect(): returning here would resolve while the
      // state is 'error', so reject instead of leaving them to call ready().
      return Promise.reject(new Error('Failed to open relay tunnel'));
    }
    return this.ready();
  }

  ready(): Promise<void> {
    if (this.replacement !== undefined) return this.replacement.ready();
    if (this.state === 'ready') {
      return Promise.resolve();
    }
    if (this.state === 'error' || this.state === 'closed') {
      return Promise.reject(new Error('E2E tunnel not connected'));
    }
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      this.readyWaiters.push(new ReadyWaiter(resolve, reject));
    });
  }

  /**
   * Verify the active host after a foreground transition. The health request
   * travels through both the relay and the Mac, so a response proves both
   * ends of this tunneled route. If it stays silent, race a new E2E dial
   * against it and adopt the first healthy route.
   */
  async resumeAfterForeground(awayMs: number): Promise<boolean> {
    if (this.replacement !== undefined) return this.replacement.resumeAfterForeground(awayMs);
    if (this.resumeTask !== undefined) return this.resumeTask;
    if (this.state !== 'ready') return false;
    const epoch = this.resumeEpoch;
    const task = this.runResumeRace(awayMs, epoch);
    this.resumeTask = task;
    try {
      return await task;
    } finally {
      if (this.resumeTask === task) this.resumeTask = undefined;
    }
  }

  private async runResumeRace(awayMs: number, epoch: number): Promise<boolean> {
    const checkedAt = Date.now();
    const proof = this.macAnswers(RelayClient.RESUME_HEALTH_TIMEOUT_MS);
    const headStart = awayMs >= RelayClient.LONG_AWAY_MS ? 0 : RelayClient.RESUME_HEAD_START_MS;

    if (headStart > 0) {
      const first = await Promise.race([
        proof.then((alive: boolean) => new ResumeRaceResult('proof', alive)),
        new Promise<ResumeRaceResult>((resolve: (value: ResumeRaceResult) => void) => {
          setTimeout(() => resolve(new ResumeRaceResult('wait', false)), headStart);
        })
      ]);
      if (first.kind === 'proof') return first.alive;
    }

    if (epoch !== this.resumeEpoch || this.replacement !== undefined) {
      return this.replacement !== undefined;
    }

    const candidate = new RelayClient(this.baseUrl, this.code, this.connectTimeoutMs);
    this.resumeDial = candidate;
    const dial = candidate.connect().then(() => true).catch(() => false);
    const first = await Promise.race([
      proof.then((alive: boolean) => new ResumeRaceResult('proof', alive)),
      dial.then((ready: boolean) => new ResumeRaceResult('dial', ready))
    ]);

    if (epoch !== this.resumeEpoch || this.replacement !== undefined) {
      if (this.resumeDial === candidate) this.dropResumeDial();
      return this.replacement !== undefined;
    }

    if (first.kind === 'proof' && first.alive) {
      if (this.resumeDial === candidate) this.dropResumeDial();
      return true;
    }

    if (first.kind === 'dial' && first.alive) {
      if (this.stillBusy(checkedAt)) {
        if (this.resumeDial === candidate) this.dropResumeDial();
        return true;
      }
      return this.adoptResumeDial(candidate, epoch);
    }

    if (first.kind === 'proof') {
      // Match the mobile handoff: once the old route is proved dead, keep its
      // in-flight replacement dial and let that dial finish before redialing.
      const ready = await dial;
      if (!ready) {
        if (this.resumeDial === candidate) this.dropResumeDial();
        return false;
      }
      if (this.stillBusy(checkedAt)) {
        if (this.resumeDial === candidate) this.dropResumeDial();
        return true;
      }
      return this.adoptResumeDial(candidate, epoch);
    }

    // A failed fresh dial leaves the old route as the only possible path.
    const alive = await proof;
    if (this.resumeDial === candidate) this.dropResumeDial();
    return alive;
  }

  private async macAnswers(timeoutMs: number): Promise<boolean> {
    if (this.replacement !== undefined) return this.replacement.macAnswers(timeoutMs);
    try {
      const response = await this.fetch('GET', '/api/health', new Map<string, string>(), undefined, timeoutMs);
      return response.status > 0;
    } catch (_) {
      return false;
    }
  }

  /** Ignores frames for requests sent before resume; those may be sleep-buffered. */
  private stillBusy(checkedAt: number): boolean {
    if (this.activeBulkCalls > 0) return true;
    return this.lastProgressAt >= checkedAt && this.lastProgressCallStartedAt >= checkedAt &&
      Date.now() - this.lastProgressAt < RelayClient.STILL_COMING_MS;
  }

  private adoptResumeDial(candidate: RelayClient, epoch: number): boolean {
    if (epoch !== this.resumeEpoch || this.resumeDial !== candidate || candidate.getState() !== 'ready') {
      if (this.resumeDial === candidate) this.dropResumeDial();
      return this.replacement !== undefined;
    }
    this.resumeDial = undefined;
    this.replacement = candidate;
    const old = this.socket;
    this.socket = undefined;
    this.session = undefined;
    this.handleClose('Relay route replaced after foreground resume');
    if (old !== undefined) {
      try {
        old.close();
      } catch (_) {
        // The old socket may already have gone away.
      }
    }
    RELAY_LOG.info('Foreground resume adopted a fresh encrypted relay route');
    return true;
  }

  private dropResumeDial(): void {
    const candidate = this.resumeDial;
    this.resumeDial = undefined;
    if (candidate !== undefined && candidate !== this.replacement) candidate.close();
  }

  close(): void {
    this.resumeEpoch += 1;
    this.resumeTask = undefined;
    this.dropResumeDial();
    const replacement = this.replacement;
    this.replacement = undefined;
    replacement?.close();
    this.setState('closed');
    const ws = this.socket;
    this.socket = undefined;
    this.handleClose('Client disconnected');
    if (ws !== undefined) {
      try {
        ws.close();
      } catch (e) {
        // Already gone.
      }
    }
  }

  /**
   * One request over the tunnel. `path` is the desktop API path (`/api/...`).
   * The body is sent as bytes; the caller owns JSON encoding.
   */
  async fetch(method: string, path: string, headers: Map<string, string>, body?: Uint8Array,
    timeoutMs: number = 120000): Promise<TunnelHttpResponse> {
    if (this.replacement !== undefined) return this.replacement.fetch(method, path, headers, body, timeoutMs);
    await this.connect();
    const id = `h${++this.counter}`;
    const call = new HttpCall(id, Date.now());
    if (body !== undefined && body.length >= RelayClient.BULK_FRAME_BYTES) {
      call.bulk = true;
      this.activeBulkCalls += 1;
    }
    this.httpCalls.set(id, call);

    // A request the host never answers must not hang the caller forever: after
    // the timeout the call is rejected and a `hcancel` tells the host to stop.
    const timeout = setTimeout(() => {
      if (this.httpCalls.delete(id)) {
        this.releaseBulk(call);
        call.reject(new Error('The request timed out.'));
        const cancel = new Frame();
        cancel.t = 'hcancel';
        cancel.id = id;
        this.session?.sendFrame(cancel);
      }
    }, timeoutMs);

    const frame = new Frame();
    frame.t = 'hreq';
    frame.id = id;
    frame.method = method.toUpperCase();
    frame.path = path;
    headers.forEach((value: string, key: string) => {
      frame.headers.set(key, value);
    });
    if (body !== undefined) {
      frame.b = body;
    }
    await this.session?.sendFrame(frame);

    try {
      return await call.promise();
    } finally {
      clearTimeout(timeout);
    }
  }

  /** Opens a WebSocket through the tunnel (e.g. `/ws/threads`). */
  openWebSocket(path: string): TunnelSocket {
    if (this.replacement !== undefined) return this.replacement.openWebSocket(path);
    const id = `w${++this.counter}`;
    const bridge = new TunnelSocket(id, (frame: Frame) => {
      this.session?.sendFrame(frame);
    });
    this.bridges.set(id, bridge);
    this.connect()
      .then(() => {
        if (bridge.state() >= 2) {
          this.bridges.delete(id);
          return;
        }
        const open = new Frame();
        open.t = 'wopen';
        open.id = id;
        open.path = path;
        this.session?.sendFrame(open);
      })
      .catch((e: Error) => {
        bridge.fail(e.message);
      });
    return bridge;
  }

  private onInnerFrame(frame: Frame): void {
    const id = frame.id;
    const type = frame.t;
    if (type === 'hres') {
      const call = this.httpCalls.get(id);
      if (call === undefined) {
        return;
      }
      this.noteProgress(call);
      call.headSent = true;
      call.status = frame.status > 0 ? frame.status : 200;
      call.headers = frame.headers;
      return;
    }
    if (type === 'hchunk') {
      const call = this.httpCalls.get(id);
      if (call !== undefined && frame.b !== undefined) {
        this.noteProgress(call);
        call.chunks.push(frame.b);
      }
      return;
    }
    if (type === 'hend') {
      const call = this.httpCalls.get(id);
      if (call !== undefined) {
        this.httpCalls.delete(id);
        this.releaseBulk(call);
        this.noteProgress(call);
        call.finish();
      }
      return;
    }
    if (type === 'herr') {
      const call = this.httpCalls.get(id);
      if (call !== undefined) {
        this.httpCalls.delete(id);
        this.releaseBulk(call);
        this.noteProgress(call);
        call.reject(new Error(frame.message.length > 0 ? frame.message : 'Upstream error'));
      }
      return;
    }
    if (type === 'wopened') {
      this.bridges.get(id)?.open();
      return;
    }
    if (type === 'werr') {
      const bridge = this.bridges.get(id);
      if (bridge !== undefined) {
        bridge.fail(frame.message.length > 0 ? frame.message : 'Desktop could not open the socket');
      }
      this.bridges.delete(id);
      return;
    }
    if (type === 'wmsg') {
      const bridge = this.bridges.get(id);
      if (bridge === undefined) {
        return;
      }
      if (frame.s !== undefined) {
        bridge.deliver(frame.s);
      } else if (frame.b !== undefined) {
        bridge.deliver(frame.b.buffer.slice(frame.b.byteOffset, frame.b.byteOffset + frame.b.byteLength) as ArrayBuffer);
      }
      return;
    }
    if (type === 'wclose') {
      const bridge = this.bridges.get(id);
      if (bridge !== undefined) {
        bridge.markClosed(frame.code > 0 ? frame.code : 1000, frame.reason);
      }
      this.bridges.delete(id);
      return;
    }
  }

  private handleClose(reason: string): void {
    for (const waiter of this.readyWaiters) {
      waiter.reject(new Error(reason));
    }
    this.readyWaiters = [];
    for (const call of this.httpCalls.values()) {
      this.releaseBulk(call);
      call.reject(new Error(reason));
    }
    this.httpCalls.clear();
    for (const bridge of this.bridges.values()) {
      bridge.markClosed(1006, reason);
    }
    this.bridges.clear();
    if (this.state !== 'error') {
      if (this.state !== 'closed') {
        RELAY_LOG.info(`Tunnel closed: ${reason}`);
      }
      this.setState('closed');
    }
  }

  private fail(message: string): void {
    this.setState('error');
    RELAY_LOG.error(`Relay failed: ${message}`);
    for (const waiter of this.readyWaiters) {
      waiter.reject(new Error(message));
    }
    this.readyWaiters = [];
    this.handleClose(message);
  }

  private setState(state: string): void {
    if (state !== 'connecting' && this.connectTimer !== -1) {
      clearTimeout(this.connectTimer);
      this.connectTimer = -1;
    }
    this.state = state;
  }

  private noteProgress(call: HttpCall): void {
    this.lastProgressAt = Date.now();
    this.lastProgressCallStartedAt = call.startedAt;
  }

  private releaseBulk(call: HttpCall): void {
    if (!call.bulk) return;
    call.bulk = false;
    this.activeBulkCalls = Math.max(0, this.activeBulkCalls - 1);
  }
}

/** One pending HTTP request over the tunnel. */
class HttpCall {
  headSent: boolean = false;
  bulk: boolean = false;
  status: number = 200;
  headers: Map<string, string> = new Map<string, string>();
  readonly chunks: Uint8Array[] = [];
  private resolveFn: ((r: TunnelHttpResponse) => void) | undefined = undefined;
  private rejectFn: ((e: Error) => void) | undefined = undefined;
  private readonly result: Promise<TunnelHttpResponse>;

  readonly id: string;

  readonly startedAt: number;

  constructor(id: string, startedAt: number) {
    this.id = id;
    this.startedAt = startedAt;
    this.result = new Promise<TunnelHttpResponse>((resolve: (r: TunnelHttpResponse) => void, reject: (e: Error) => void) => {
      this.resolveFn = resolve;
      this.rejectFn = reject;
    });
  }

  promise(): Promise<TunnelHttpResponse> {
    return this.result;
  }

  finish(): void {
    const response = new TunnelHttpResponse();
    response.status = this.status;
    response.headers = this.headers;
    response.body = concatBytes(this.chunks);
    this.resolveFn?.(response);
  }

  reject(error: Error): void {
    this.rejectFn?.(error);
  }
}

class ReadyWaiter {
  readonly resolve: () => void;
  readonly reject: (e: Error) => void;

  constructor(resolve: () => void, reject: (e: Error) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

function concatBytes(chunks: Uint8Array[]): Uint8Array {
  let total = 0;
  for (const chunk of chunks) {
    total += chunk.length;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.length;
  }
  return out;
}
