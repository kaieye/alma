import { asset } from '@kit.AssetStoreKit';
import { zlib } from '@kit.BasicServicesKit';
import { audio } from '@kit.AudioKit';
import { util } from '@kit.ArkTS';
import { webSocket } from '@kit.NetworkKit';
import { Logger } from './Logger';

/** The same Volcengine fields accepted by the iOS and Android clients. */
export class DoubaoCredentials {
  static readonly DEFAULT_RESOURCE: string = 'volc.bigasr.sauc.duration';
  static readonly KNOWN_RESOURCES: string[] = [
    'volc.bigasr.sauc.duration',
    'volc.seedasr.sauc.duration',
    'volc.bigasr.sauc.concurrent',
    'volc.seedasr.sauc.concurrent'
  ];

  apiKey: string = '';
  appId: string = '';
  accessToken: string = '';
  resourceId: string = '';

  usable(): boolean {
    return this.apiKey.trim().length > 0 ||
      (this.appId.trim().length > 0 && this.accessToken.trim().length > 0);
  }

  static readonly ALIAS: string = 'dictation.doubao.credentials';
  private static saveQueue: Promise<void> = Promise.resolve();

  /** Loads the credential bundle from Harmony's encrypted Asset Store. */
  static async load(): Promise<DoubaoCredentials | undefined> {
    await DoubaoCredentials.saveQueue;
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, DoubaoCredentials.bytes(DoubaoCredentials.ALIAS));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const found = await asset.query(query);
      if (found.length === 0) return undefined;
      const secret = found[0].get(asset.Tag.SECRET);
      if (secret === undefined) return undefined;
      const raw = new util.TextDecoder().decodeToString(secret as Uint8Array);
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const credentials = new DoubaoCredentials();
      credentials.apiKey = DoubaoCredentials.string(parsed['apiKey']);
      credentials.appId = DoubaoCredentials.string(parsed['appId']);
      credentials.accessToken = DoubaoCredentials.string(parsed['accessToken']);
      credentials.resourceId = DoubaoCredentials.string(parsed['resourceId']);
      return credentials.usable() ? credentials : undefined;
    } catch (e) {
      Logger.warn('could not read Doubao credentials');
      return undefined;
    }
  }

  /** Replaces the stored bundle without putting any credential in preferences. */
  static async save(credentials: DoubaoCredentials): Promise<boolean> {
    const snapshot = new DoubaoCredentials();
    snapshot.apiKey = credentials.apiKey.trim();
    snapshot.appId = credentials.appId.trim();
    snapshot.accessToken = credentials.accessToken.trim();
    snapshot.resourceId = credentials.resourceId.trim();
    const encoded = snapshot.usable() ? JSON.stringify({
      apiKey: snapshot.apiKey,
      appId: snapshot.appId,
      accessToken: snapshot.accessToken,
      resourceId: snapshot.resourceId
    }) : '';
    let saved = true;
    const write = async (): Promise<void> => {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, DoubaoCredentials.bytes(DoubaoCredentials.ALIAS));
      try { await asset.remove(query); } catch (_) {}
      if (encoded.length === 0) return;
      const value: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      value.set(asset.Tag.ALIAS, DoubaoCredentials.bytes(DoubaoCredentials.ALIAS));
      value.set(asset.Tag.SECRET, DoubaoCredentials.bytes(encoded));
      value.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      try {
        await asset.add(value);
      } catch (e) {
        saved = false;
        Logger.warn('could not save Doubao credentials');
      }
    };
    const next = DoubaoCredentials.saveQueue.then(write, write);
    DoubaoCredentials.saveQueue = next.catch(() => {});
    await next;
    return saved;
  }

  /** Tests the API key or App ID / Access Token with the same setup frame used by dictation. */
  static async test(credentials: DoubaoCredentials, resourceTyped: boolean): Promise<DoubaoTestResult> {
    let firstError: string = '';
    const resources = resourceTyped ? [credentials.resourceId.trim()] : DoubaoCredentials.KNOWN_RESOURCES;
    for (const resource of resources) {
      const result = await DoubaoCredentials.probe(credentials, resource);
      if (result.accepted) return new DoubaoTestResult(true, resource, '');
      if (firstError.length === 0) firstError = result.message;
    }
    return new DoubaoTestResult(false, '', firstError.length > 0 ? firstError : 'Doubao refused the connection.');
  }

  private static async probe(credentials: DoubaoCredentials, resource: string): Promise<DoubaoTestResult> {
    const socket = webSocket.createWebSocket();
    let done: boolean = false;
    let timer: number = -1;
    return new Promise<DoubaoTestResult>((resolve: (result: DoubaoTestResult) => void) => {
      const finish = (accepted: boolean, message: string): void => {
        if (done) return;
        done = true;
        if (timer >= 0) clearTimeout(timer);
        try { socket.close(); } catch (_) {}
        resolve(new DoubaoTestResult(accepted, accepted ? resource : '', message));
      };
      socket.on('open', (_error: Object, _value: Object) => {
        socket.send(DoubaoWire.frame(0b0001, 0, 1, DoubaoWire.setup())).then((sent: boolean) => {
          if (!sent) finish(false, 'Could not send the Doubao setup request.');
        }).catch(() => { finish(false, 'Could not send the Doubao setup request.'); });
      });
      socket.on('message', (error: Object, data: string | ArrayBuffer) => {
        if (error !== undefined && error !== null) {
          finish(false, DoubaoWire.connectionError(error));
          return;
        }
        if (!(data instanceof ArrayBuffer)) return;
        DoubaoWire.parse(new Uint8Array(data)).then((reply: DoubaoReply | undefined) => {
          if (reply === undefined) return;
          if (reply.kind === 'failure') finish(false, reply.message);
          else finish(true, '');
        }).catch(() => { finish(false, 'Could not read the Doubao response.'); });
      });
      socket.on('error', (error: Object) => { finish(false, DoubaoWire.connectionError(error)); });
      socket.on('close', (_error: Object, _value: Object) => {
        if (!done) finish(false, 'Doubao refused the connection.');
      });
      timer = setTimeout(() => { finish(false, 'Could not reach Doubao: no answer.'); }, 10000);
      const headers: Record<string, string> = DoubaoCredentials.headers(credentials, resource);
      const options: webSocket.WebSocketRequestOptions = { header: headers };
      socket.connect(DoubaoWire.ENDPOINT, options).then((started: boolean) => {
        if (!started) finish(false, 'Could not reach Doubao.');
      }).catch((error: Object) => { finish(false, DoubaoWire.connectionError(error)); });
    });
  }

  static headers(credentials: DoubaoCredentials, resource: string): Record<string, string> {
    const headers: Record<string, string> = {};
    if (credentials.apiKey.trim().length > 0) {
      headers['X-Api-Key'] = credentials.apiKey.trim();
    } else {
      headers['X-Api-App-Key'] = credentials.appId.trim();
      headers['X-Api-Access-Key'] = credentials.accessToken.trim();
    }
    headers['X-Api-Resource-Id'] = resource;
    headers['X-Api-Connect-Id'] = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    return headers;
  }

  private static bytes(value: string): Uint8Array {
    return new util.TextEncoder().encodeInto(value);
  }

  private static string(value: Object | undefined): string {
    return typeof value === 'string' ? value as string : '';
  }
}

export class DoubaoTestResult {
  readonly accepted: boolean;
  readonly resourceId: string;
  readonly message: string;

  constructor(accepted: boolean, resourceId: string, message: string) {
    this.accepted = accepted;
    this.resourceId = resourceId;
    this.message = message;
  }
}

class DoubaoReply {
  readonly kind: string;
  readonly text: string;
  readonly final: boolean;
  readonly message: string;

  constructor(kind: string, text: string = '', final: boolean = false, message: string = '') {
    this.kind = kind;
    this.text = text;
    this.final = final;
    this.message = message;
  }
}

/** The binary frame format shared by the iOS and Android Doubao pipes. */
class DoubaoWire {
  static readonly ENDPOINT: string = 'wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async';
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();
  private static readonly decoder: util.TextDecoder = new util.TextDecoder();

  static setup(): Uint8Array {
    const user: Record<string, Object> = {};
    user['uid'] = 'alma-harmony';
    const audio: Record<string, Object> = {};
    audio['format'] = 'pcm';
    audio['codec'] = 'raw';
    audio['rate'] = 16000;
    audio['bits'] = 16;
    audio['channel'] = 1;
    const request: Record<string, Object> = {};
    request['model_name'] = 'bigmodel';
    request['enable_itn'] = true;
    request['enable_punc'] = true;
    request['enable_ddc'] = true;
    request['result_type'] = 'full';
    const payload: Record<string, Object> = {};
    payload['user'] = user;
    payload['audio'] = audio;
    payload['request'] = request;
    return DoubaoWire.encoder.encodeInto(JSON.stringify(payload));
  }

  static frame(type: number, flags: number, serialization: number, payload: Uint8Array): ArrayBuffer {
    const out = new Uint8Array(8 + payload.length);
    out[0] = 0x11;
    out[1] = ((type << 4) | flags) & 0xff;
    out[2] = (serialization << 4) & 0xff;
    out[3] = 0;
    new DataView(out.buffer).setUint32(4, payload.length, false);
    out.set(payload, 8);
    return out.buffer;
  }

  static async parse(frame: Uint8Array, transcript: string = ''): Promise<DoubaoReply | undefined> {
    if (frame.length < 4) return undefined;
    const headerSize = (frame[0] & 0x0f) * 4;
    const type = frame[1] >>> 4;
    const flags = frame[1] & 0x0f;
    const compressed = (frame[2] & 0x0f) === 1;
    if (headerSize < 4 || frame.length < headerSize) return undefined;
    const view = new DataView(frame.buffer, frame.byteOffset, frame.byteLength);
    let offset = headerSize;
    const readU32 = (): number | undefined => {
      if (offset + 4 > frame.length) return undefined;
      const value = view.getUint32(offset, false);
      offset += 4;
      return value;
    };
    const readBody = async (size: number): Promise<Uint8Array | undefined> => {
      if (size < 0 || offset + size > frame.length) return undefined;
      const body = frame.slice(offset, offset + size);
      offset += size;
      return compressed ? await DoubaoWire.gunzip(body) : body;
    };
    if (type === 0b1111) {
      const code = readU32();
      const size = readU32();
      if (code === undefined || size === undefined) return new DoubaoReply('failure', '', false, 'Doubao error.');
      const body = await readBody(size);
      const message = body === undefined ? '' : DoubaoWire.decoder.decodeToString(body);
      return new DoubaoReply('failure', '', false, DoubaoWire.describe(code, message));
    }
    if (type !== 0b1001) return undefined;
    if ((flags & 1) !== 0 && readU32() === undefined) return undefined;
    const size = readU32();
    if (size === undefined) return undefined;
    const body = await readBody(size);
    if (body === undefined) return undefined;
    let text = transcript;
    try {
      const payload = JSON.parse(DoubaoWire.decoder.decodeToString(body)) as Record<string, Object>;
      const result = payload['result'] as Record<string, Object> | undefined;
      const found = result?.['text'];
      if (typeof found === 'string') text = found as string;
    } catch (_) {
      // A well-formed acknowledgement can contain no transcript yet.
    }
    return new DoubaoReply('text', text, (flags & 2) !== 0);
  }

  static connectionError(error: Object): string {
    const message = String((error as Error).message ?? error);
    if (message.indexOf('401') >= 0 || message.indexOf('403') >= 0) {
      return "Doubao didn't accept these keys. Check them in Settings → Voice Input.";
    }
    return message.length > 0 ? `Couldn't reach Doubao: ${message}` : "Couldn't reach Doubao.";
  }

  private static describe(code: number, message: string): string {
    if (code === 45000001) return `Doubao didn't accept the request: ${message}`;
    if (code === 45000002) return 'Doubao heard no speech.';
    if (code === 45000081) return 'Doubao timed out waiting for audio.';
    if (message.length > 0) return `Doubao: ${message}`;
    return `Doubao error ${code}.`;
  }

  private static async gunzip(source: Uint8Array): Promise<Uint8Array> {
    const input = source.buffer.slice(source.byteOffset, source.byteOffset + source.byteLength);
    const output = new ArrayBuffer(Math.max(65536, source.byteLength * 64));
    const stream: zlib.ZStream = {
      nextIn: input,
      availableIn: input.byteLength,
      nextOut: output,
      availableOut: output.byteLength
    };
    const zip = zlib.createZipSync();
    try {
      try {
        await zip.inflateInit2(stream, 31);
        await zip.inflate(stream, zlib.CompressFlushMode.FINISH);
      } catch (_) {
        throw new Error('Could not decompress the Doubao reply.');
      }
      const written = stream.totalOut ?? (output.byteLength - (stream.availableOut ?? 0));
      return new Uint8Array(output).slice(0, written);
    } finally {
      try { await zip.inflateEnd(stream); } catch (_) {}
    }
  }
}

/** One 16 kHz PCM stream sent in the Volcengine binary protocol. */
export class DoubaoDictationSession {
  private readonly onResult: (text: string, final: boolean) => void;
  private readonly onError: (message: string) => void;
  private socket: webSocket.WebSocket | undefined = undefined;
  private capturer: audio.AudioCapturer | undefined = undefined;
  private captureTask: Promise<void> | undefined = undefined;
  private captureChunks: ArrayBuffer[] = [];
  private captureWaiters: Array<((chunk: ArrayBuffer | undefined) => void)> = [];
  private captureEnded: boolean = false;
  private pending: number[] = [];
  private transcript: string = '';
  private stopped: boolean = false;
  private finishing: boolean = false;
  private failed: boolean = false;
  private opened: boolean = false;
  private readyResolve: ((ready: boolean) => void) | undefined = undefined;
  private readyPromise: Promise<boolean>;
  private settledResolve: (() => void) | undefined = undefined;
  private settledPromise: Promise<void>;
  private releaseTask: Promise<void> | undefined = undefined;
  private externalAudio: boolean = false;

  constructor(onResult: (text: string, final: boolean) => void, onError: (message: string) => void) {
    this.onResult = onResult;
    this.onError = onError;
    this.readyPromise = new Promise<boolean>((resolve: (ready: boolean) => void) => { this.readyResolve = resolve; });
    this.settledPromise = new Promise<void>((resolve: () => void) => { this.settledResolve = resolve; });
  }

  async start(externalAudio: boolean = false): Promise<boolean> {
    this.stopped = false;
    this.finishing = false;
    this.externalAudio = externalAudio;
    const credentials = await DoubaoCredentials.load();
    if (credentials === undefined) {
      this.fail('Add your Doubao keys in Settings → Voice Input.', false);
      return false;
    }
    const socket = webSocket.createWebSocket();
    this.socket = socket;
    socket.on('open', (_error: Object, _value: Object) => {
      if (this.stopped || this.socket !== socket) return;
      socket.send(DoubaoWire.frame(0b0001, 0, 1, DoubaoWire.setup())).then((sent: boolean) => {
        if (!sent) this.fail('Could not send the Doubao setup request.', true);
      }).catch(() => { this.fail('Could not send the Doubao setup request.', true); });
    });
    socket.on('message', (error: Object, data: string | ArrayBuffer) => {
      if (this.socket !== socket || this.stopped) return;
      if (error !== undefined && error !== null) {
        this.fail(DoubaoWire.connectionError(error), !this.opened);
        return;
      }
      if (data instanceof ArrayBuffer) {
        DoubaoWire.parse(new Uint8Array(data), this.transcript).then((reply: DoubaoReply | undefined) => {
          if (reply !== undefined) this.receive(reply);
        }).catch(() => { this.fail('Could not read the Doubao response.', !this.opened); });
      }
    });
    socket.on('error', (error: Object) => {
      if (this.socket === socket && !this.stopped) this.fail(DoubaoWire.connectionError(error), !this.opened);
    });
    socket.on('close', (_error: Object, _value: Object) => {
      if (this.socket === socket && !this.stopped && !this.finishing) {
        this.fail('Lost the connection to Doubao.', !this.opened);
      }
      this.settledResolve?.();
    });
    const options: webSocket.WebSocketRequestOptions = {
      header: DoubaoCredentials.headers(credentials, credentials.resourceId.trim() || DoubaoCredentials.DEFAULT_RESOURCE)
    };
    try {
      const started = await socket.connect(DoubaoWire.ENDPOINT, options);
      if (!started) this.fail('Could not reach Doubao.', true);
    } catch (e) {
      this.fail(DoubaoWire.connectionError(e as Object), true);
    }
    const accepted = await Promise.race([this.readyPromise, new Promise<boolean>((resolve: (ready: boolean) => void) => {
      setTimeout(() => { resolve(false); }, 10000);
    })]);
    if (!accepted || this.stopped) {
      if (!this.failed && !this.stopped) this.fail('Could not reach Doubao: no answer.', true);
      await this.release();
      return false;
    }
    if (this.externalAudio) return true;
    try {
      this.capturer = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: { source: audio.SourceType.SOURCE_TYPE_VOICE_MESSAGE, capturerFlags: 0 }
      });
      await this.capturer.start();
      this.captureTask = this.readLoop();
      return true;
    } catch (e) {
      this.fail('Could not start voice recording.', false);
      await this.release();
      return false;
    }
  }

  async finish(): Promise<string> {
    if (this.stopped) return this.transcript;
    this.finishing = true;
    await this.stopCapture();
    if (this.failed) {
      await this.release();
      return this.transcript;
    }
    const tail = new Uint8Array(this.pending);
    this.pending = [];
    await this.send(DoubaoWire.frame(0b0010, 0b0010, 0, tail));
    await Promise.race([this.settledPromise, new Promise<void>((resolve: () => void) => { setTimeout(resolve, 4000); })]);
    await this.release();
    return this.transcript;
  }

  async cancel(): Promise<void> {
    if (this.stopped) return;
    this.readyResolve?.(false);
    this.settledResolve?.();
    await this.release();
  }

  /** Feeds PCM from an existing AudioCapturer, such as a voice-note recorder. */
  async writeAudio(bytes: Uint8Array): Promise<boolean> {
    if (!this.externalAudio || this.stopped || this.finishing) return false;
    if (bytes.length === 0) return true;
    this.pending.push(...bytes);
    while (this.pending.length >= 6400) {
      const packet = new Uint8Array(this.pending.slice(0, 6400));
      this.pending.splice(0, 6400);
      if (!await this.send(DoubaoWire.frame(0b0010, 0, 0, packet))) {
        this.fail('Lost the connection to Doubao.', false);
        return false;
      }
    }
    return true;
  }

  private receive(reply: DoubaoReply): void {
    if (reply.kind === 'failure') {
      this.fail(reply.message, !this.opened);
      return;
    }
    this.opened = true;
    this.readyResolve?.(true);
    if (reply.text.length > 0) {
      this.transcript = reply.text;
      this.onResult(reply.text, reply.final);
    }
    if (reply.final) {
      this.finishing = true;
      this.settledResolve?.();
      try { this.socket?.close(); } catch (_) {}
    }
  }

  private fail(message: string, beforeOpen: boolean): void {
    if (this.failed || this.stopped) return;
    this.failed = true;
    if (beforeOpen) this.readyResolve?.(false);
    if (!this.finishing) this.onError(message);
    this.settledResolve?.();
    if (this.opened) void this.release();
  }

  private onCaptureData(chunk: ArrayBuffer): void {
    const waiter = this.captureWaiters.shift();
    if (waiter !== undefined) waiter(chunk);
    else this.captureChunks.push(chunk);
  }

  private async nextCaptureChunk(): Promise<ArrayBuffer | undefined> {
    const queued = this.captureChunks.shift();
    if (queued !== undefined) return queued;
    if (this.captureEnded) return undefined;
    return new Promise<ArrayBuffer | undefined>((resolve: (chunk: ArrayBuffer | undefined) => void) => {
      this.captureWaiters.push(resolve);
    });
  }

  private async readLoop(): Promise<void> {
    const capturer = this.capturer;
    if (capturer === undefined) return;
    try {
      capturer.on('readData', (chunk: ArrayBuffer): void => this.onCaptureData(chunk));
      while (!this.stopped && !this.finishing) {
        const buffer = await this.nextCaptureChunk();
        if (buffer === undefined) break;
        if (this.stopped || this.finishing || buffer.byteLength === 0) continue;
        if (!await this.writeAudio(new Uint8Array(buffer))) return;
      }
    } catch (e) {
      if (!this.stopped && !this.finishing) this.fail('Voice recording was interrupted.', false);
    } finally {
      this.captureEnded = true;
      while (this.captureWaiters.length > 0) this.captureWaiters.shift()?.(undefined);
    }
  }

  private async send(frame: ArrayBuffer): Promise<boolean> {
    const socket = this.socket;
    if (socket === undefined) return false;
    try { return await socket.send(frame); } catch (_) { return false; }
  }

  private async stopCapture(): Promise<void> {
    const capturer = this.capturer;
    if (capturer === undefined) return;
    try { await capturer.stop(); } catch (_) {}
    if (this.captureTask !== undefined) {
      try { await this.captureTask; } catch (_) {}
      this.captureTask = undefined;
    }
    try { await capturer.release(); } catch (_) {}
    this.capturer = undefined;
  }

  private release(): Promise<void> {
    if (this.releaseTask !== undefined) return this.releaseTask;
    this.stopped = true;
    this.releaseTask = this.releaseResources();
    return this.releaseTask;
  }

  private async releaseResources(): Promise<void> {
    await this.stopCapture();
    const socket = this.socket;
    this.socket = undefined;
    if (socket !== undefined) {
      try { socket.off('open'); } catch (_) {}
      try { socket.off('message'); } catch (_) {}
      try { socket.off('close'); } catch (_) {}
      try { socket.off('error'); } catch (_) {}
      try { socket.close(); } catch (_) {}
    }
  }
}
