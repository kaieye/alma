import { fileIo } from '@kit.CoreFileKit';
import { connection, http } from '@kit.NetworkKit';
import worker, { MessageEvents } from '@ohos.worker';

/** A model file kept in the app's private files directory. */
export class ASRModelFile {
  readonly name: string;
  readonly size: number;

  constructor(name: string, size: number) {
    this.name = name;
    this.size = size;
  }
}

/** A sherpa-onnx model set, matching the mobile clients' int8 exports. */
export class ASRModel {
  readonly id: string;
  readonly title: string;
  readonly repo: string;
  readonly folder: string;
  readonly files: ASRModelFile[];

  constructor(id: string, title: string, repo: string, folder: string, files: ASRModelFile[]) {
    this.id = id;
    this.title = title;
    this.repo = repo;
    this.folder = folder;
    this.files = files;
  }

  directory(root: string): string {
    return `${root}/speech-models/${this.folder}`;
  }

  path(root: string, name: string): string {
    return `${this.directory(root)}/${name}`;
  }

  totalBytes(): number {
    let total = 0;
    for (const file of this.files) total += file.size;
    return total;
  }
}

export class ASRModels {
  static readonly senseVoice: ASRModel = new ASRModel('senseVoice', 'SenseVoice-Small',
    'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17', 'SenseVoice/int8-2024-07-17', [
      new ASRModelFile('tokens.txt', 315894), new ASRModelFile('model.int8.onnx', 239233841)
    ]);
  static readonly paraformer: ASRModel = new ASRModel('paraformer', 'Streaming Paraformer',
    'csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en', 'Paraformer/streaming-bilingual-zh-en-int8', [
      new ASRModelFile('tokens.txt', 75756), new ASRModelFile('decoder.int8.onnx', 71664561),
      new ASRModelFile('encoder.int8.onnx', 165462184)
    ]);
  static readonly fireRed: ASRModel = new ASRModel('fireRed', 'FireRedASR-AED-L',
    'csukuangfj/sherpa-onnx-fire-red-asr-large-zh_en-2025-02-16', 'FireRedASR/large-zh_en-int8-2025-02-16', [
      new ASRModelFile('tokens.txt', 71448), new ASRModelFile('decoder.int8.onnx', 445469383),
      new ASRModelFile('encoder.int8.onnx', 1293430814)
    ]);
  static readonly punctuation: ASRModel = new ASRModel('punctuation', 'CT-Transformer Punctuation',
    'csukuangfj/sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12',
    'Punctuation/ct-transformer-zh-en-2024-04-12', [new ASRModelFile('model.onnx', 294372519)]);
  static readonly all: ASRModel[] = [ASRModels.senseVoice, ASRModels.paraformer, ASRModels.fireRed,
    ASRModels.punctuation];
}

export type ASRDownloadStatus = 'missing' | 'ready' | 'downloading' | 'failed';

export class ASRDownloadState {
  readonly status: ASRDownloadStatus;
  readonly progress: number;
  readonly error: string;

  constructor(status: ASRDownloadStatus, progress: number = 0, error: string = '') {
    this.status = status;
    this.progress = progress;
    this.error = error;
  }
}

class ASRDownloadJob {
  cancelled: boolean = false;
  request: http.HttpRequest | undefined = undefined;
}

/** Downloads and removes the same on-demand model files as iOS and Android. */
export class ASRDownloads {
  private static readonly hosts: string[] = ['https://huggingface.co', 'https://hf-mirror.com'];
  private static readonly states: Map<string, ASRDownloadState> = new Map<string, ASRDownloadState>();
  private static readonly jobs: Map<string, ASRDownloadJob> = new Map<string, ASRDownloadJob>();
  private static readonly listeners: Array<(modelId: string, state: ASRDownloadState) => void> = [];

  static path(root: string, model: ASRModel, fileName: string): string {
    return model.path(root, fileName);
  }

  static isInstalled(root: string, model: ASRModel): boolean {
    for (const file of model.files) {
      try {
        if (!fileIo.accessSync(model.path(root, file.name))) return false;
      } catch (_) {
        return false;
      }
    }
    return model.files.length > 0;
  }

  static status(root: string, model: ASRModel): ASRDownloadState {
    const state = ASRDownloads.states.get(model.id);
    if (state !== undefined) return state;
    return new ASRDownloadState(ASRDownloads.isInstalled(root, model) ? 'ready' : 'missing');
  }

  static onChange(listener: (modelId: string, state: ASRDownloadState) => void): () => void {
    ASRDownloads.listeners.push(listener);
    return (): void => {
      const index = ASRDownloads.listeners.indexOf(listener);
      if (index >= 0) ASRDownloads.listeners.splice(index, 1);
    };
  }

  static start(root: string, model: ASRModel, quietly: boolean = false): void {
    if (ASRDownloads.jobs.has(model.id)) return;
    if (ASRDownloads.isInstalled(root, model)) {
      ASRDownloads.publish(model.id, new ASRDownloadState('ready'));
      return;
    }
    if (quietly && !ASRDownloads.unmetered()) return;
    const job = new ASRDownloadJob();
    ASRDownloads.jobs.set(model.id, job);
    ASRDownloads.publish(model.id, new ASRDownloadState('downloading'));
    void ASRDownloads.download(root, model, job, quietly);
  }

  static cancel(root: string, model: ASRModel): void {
    const job = ASRDownloads.jobs.get(model.id);
    if (job === undefined) return;
    job.cancelled = true;
    try { job.request?.destroy(); } catch (_) {}
    ASRDownloads.publish(model.id, new ASRDownloadState(
      ASRDownloads.isInstalled(root, model) ? 'ready' : 'missing'));
  }

  static remove(root: string, model: ASRModel): void {
    ASRDownloads.cancel(root, model);
    for (const file of model.files) {
      const path = model.path(root, file.name);
      try { fileIo.unlinkSync(path); } catch (_) {}
      try { fileIo.unlinkSync(`${path}.part`); } catch (_) {}
    }
    ASRDownloads.publish(model.id, new ASRDownloadState('missing'));
  }

  private static openFile(path: string, mode: number): fileIo.File | undefined {
    try { return fileIo.openSync(path, mode); } catch (_) { return undefined; }
  }

  private static closeFile(file: fileIo.File): void {
    try { fileIo.closeSync(file); } catch (_) {}
  }

  private static renameFile(from: string, to: string): boolean {
    try { fileIo.renameSync(from, to); return true; } catch (_) { return false; }
  }

  private static async requestStream(request: http.HttpRequest, url: string,
    options: http.HttpRequestOptions): Promise<number | undefined> {
    try { return await request.requestInStream(url, options); } catch (_) { return undefined; }
  }

  private static async download(root: string, model: ASRModel, job: ASRDownloadJob, quietly: boolean): Promise<void> {
    let completed = 0;
    const total = Math.max(model.totalBytes(), 1);
    try {
      fileIo.mkdirSync(model.directory(root), true);
      for (const file of model.files) {
        if (job.cancelled) throw new Error('cancelled');
        const destination = model.path(root, file.name);
        let exists = false;
        try { exists = fileIo.accessSync(destination); } catch (_) {}
        if (!exists) {
          let lastError: Error | undefined = undefined;
          let saved = false;
          for (const host of ASRDownloads.hosts) {
            if (job.cancelled) throw new Error('cancelled');
            try {
              await ASRDownloads.fetch(`${host}/${model.repo}/resolve/main/${file.name}`, destination,
                file.size, job, (fraction: number): void => {
                  const progress = Math.min(1, (completed + fraction * file.size) / total);
                  ASRDownloads.publish(model.id, new ASRDownloadState('downloading', progress));
                });
              saved = true;
              break;
            } catch (e) {
              if (job.cancelled) throw new Error('cancelled');
              lastError = e instanceof Error ? e : new Error('Model download failed.');
            }
          }
          if (!saved) throw lastError ?? new Error('Model download failed.');
        }
        completed += file.size;
      }
      ASRDownloads.publish(model.id, new ASRDownloadState('ready'));
    } catch (e) {
      const cancelled = job.cancelled;
      ASRDownloads.publish(model.id, cancelled || quietly
        ? new ASRDownloadState(ASRDownloads.isInstalled(root, model) ? 'ready' : 'missing')
        : new ASRDownloadState('failed', 0, e instanceof Error ? e.message : 'Model download failed.'));
    } finally {
      if (ASRDownloads.jobs.get(model.id) === job) ASRDownloads.jobs.delete(model.id);
    }
  }

  private static async fetch(url: string, destination: string, expectedBytes: number, job: ASRDownloadJob,
    onProgress: (fraction: number) => void): Promise<void> {
    const partial = `${destination}.part`;
    const request = http.createHttp();
    job.request = request;
    let output: fileIo.File | undefined = undefined;
    let received = 0;
    let streamError: Error | undefined = undefined;
    let endResolve: (() => void) | undefined = undefined;
    let endReject: ((error: Error) => void) | undefined = undefined;
    const ended = new Promise<void>((resolve: () => void, reject: (error: Error) => void) => {
      endResolve = resolve;
      endReject = reject;
    });
    void ended.catch(() => {});
    try {
      output = ASRDownloads.openFile(partial,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      if (output === undefined) throw new Error('The model file could not be opened.');
      request.on('dataReceive', (chunk: ArrayBuffer): void => {
        if (job.cancelled || streamError !== undefined || output === undefined) return;
        try {
          const bytes = new Uint8Array(chunk);
          const written = fileIo.writeSync(output.fd, bytes.buffer.slice(
            bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
          if (written !== bytes.byteLength) throw new Error('The model file could not be written completely.');
          received += bytes.byteLength;
          onProgress(Math.min(1, received / Math.max(expectedBytes, 1)));
        } catch (e) {
          streamError = e instanceof Error ? e : new Error('The model file could not be written.');
          try { request.destroy(); } catch (_) {}
          endReject?.(streamError);
        }
      });
      request.on('dataEnd', (): void => {
        if (streamError !== undefined) endReject?.(streamError);
        else endResolve?.();
      });
      const requestOptions: http.HttpRequestOptions = { method: http.RequestMethod.GET };
      const responseCode = await ASRDownloads.requestStream(request, url, requestOptions);
      if (responseCode === undefined) throw new Error('The model server could not be reached.');
      if (responseCode !== 200) throw new Error(`The model server answered ${responseCode}.`);
      await ended;
      if (job.cancelled) throw new Error('cancelled');
      if (received < expectedBytes) throw new Error('The model download ended before the file was complete.');
      if (output === undefined) throw new Error('The model file was not opened.');
      ASRDownloads.closeFile(output);
      output = undefined;
      if (!ASRDownloads.renameFile(partial, destination)) throw new Error('The model file could not be moved.');
    } finally {
      if (output !== undefined) {
        try { fileIo.closeSync(output.fd); } catch (_) {}
      }
      if (job.request === request) job.request = undefined;
      try { request.destroy(); } catch (_) {}
      if (job.cancelled || streamError !== undefined) {
        try { fileIo.unlinkSync(partial); } catch (_) {}
      }
    }
  }

  private static publish(modelId: string, state: ASRDownloadState): void {
    ASRDownloads.states.set(modelId, state);
    for (const listener of ASRDownloads.listeners.slice()) listener(modelId, state);
  }

  /** Silent model prefetches follow the phone clients: never start them on a metered network. */
  private static unmetered(): boolean {
    try {
      return !connection.isDefaultNetMeteredSync();
    } catch (_) {
      return false;
    }
  }
}

export type LocalASREngine = 'senseVoice' | 'paraformer' | 'fireRed';

/**
 * Harmony runs each dictation in its own worker and does not keep a shared
 * sherpa-onnx recognizer cache. Active sessions own their native handles
 * until finish/cancel; closing their worker drops those handles. There are
 * therefore no idle recognizers to evict on a memory warning.
 */
export class LocalASRMemory {
  static releaseIdle(): void {
    // Worker-scoped recognizers are released as soon as their session ends.
  }
}

/** A per-dictation worker; terminating it releases the native model handles. */
export class LocalASRSession {
  private readonly instance: worker.ThreadWorker;
  private readonly onText: (text: string, isFinal: boolean) => void;
  private readonly onError: (message: string) => void;
  private startResolve: (() => void) | undefined = undefined;
  private startReject: ((error: Error) => void) | undefined = undefined;
  private finishResolve: ((text: string) => void) | undefined = undefined;
  private startReady: Promise<void>;
  private finishReady: Promise<string> | undefined = undefined;
  private cancelTimer: number | undefined = undefined;
  private closed: boolean = false;

  constructor(engine: LocalASREngine, root: string, onText: (text: string, isFinal: boolean) => void,
    onError: (message: string) => void) {
    this.onText = onText;
    this.onError = onError;
    this.startReady = new Promise<void>((resolve: () => void, reject: (error: Error) => void) => {
      this.startResolve = resolve;
      this.startReject = reject;
    });
    this.instance = new worker.ThreadWorker('entry/ets/workers/LocalASRWorker.ets', { name: `alma-asr-${engine}` });
    this.instance.onmessage = (event: MessageEvents): void => this.receive(event);
    this.instance.onerror = (): void => this.fail('The local speech model could not be started.');
    try {
      this.instance.postMessage({ type: 'start', engine: engine, root: root });
    } catch (_) {
      this.fail('The local speech model could not be started.');
    }
  }

  ready(): Promise<void> {
    return this.startReady;
  }

  sendPCM(data: Uint8Array): void {
    if (this.closed) return;
    const copy = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
    try {
      this.instance.postMessage({ type: 'audio', pcm: copy });
    } catch (_) {
      this.fail('The local speech model is unavailable.');
    }
  }

  finish(): Promise<string> {
    if (this.finishReady !== undefined) return this.finishReady;
    if (this.closed) return Promise.resolve('');
    this.finishReady = new Promise<string>((resolve: (text: string) => void) => {
      this.finishResolve = resolve;
    });
    void this.startReady.then(() => {
      if (!this.closed) {
        try {
          this.instance.postMessage({ type: 'finish' });
        } catch (_) {
          this.fail('The local speech model is unavailable.');
        }
      }
    }).catch(() => {
      this.finishResolve?.('');
      this.finishResolve = undefined;
      this.close();
    });
    return this.finishReady;
  }

  cancel(): void {
    if (this.closed) return;
    this.startReject?.(new Error('Local speech recognition was cancelled.'));
    this.startReject = undefined;
    try {
      this.instance.postMessage({ type: 'cancel' });
      // Let the worker clear its recognizer references first. If native
      // inference is blocking its event loop, terminate still bounds cleanup.
      this.cancelTimer = setTimeout((): void => this.close(), 250);
    } catch (_) {
      this.close();
    }
  }

  private receive(event: MessageEvents): void {
    const message = event.data as Record<string, Object>;
    const type = String(message['type'] ?? '');
    if (type === 'ready') {
      this.startResolve?.();
      this.startResolve = undefined;
      this.startReject = undefined;
      return;
    }
    if (type === 'text') {
      this.onText(String(message['text'] ?? ''), false);
      return;
    }
    if (type === 'error') {
      this.fail(String(message['message'] ?? 'Local speech recognition failed.'));
      return;
    }
    if (type === 'cancelled') {
      this.finishResolve?.('');
      this.finishResolve = undefined;
      this.close();
      return;
    }
    if (type === 'final') {
      const text = String(message['text'] ?? '');
      this.onText(text, true);
      this.finishResolve?.(text);
      this.finishResolve = undefined;
      this.close();
    }
  }

  private fail(message: string): void {
    this.onError(message);
    this.startReject?.(new Error(message));
    this.startReject = undefined;
    this.finishResolve?.('');
    this.finishResolve = undefined;
    this.close();
  }

  private close(): void {
    if (this.closed) return;
    this.closed = true;
    if (this.cancelTimer !== undefined) {
      clearTimeout(this.cancelTimer);
      this.cancelTimer = undefined;
    }
    this.finishResolve?.('');
    this.finishResolve = undefined;
    try { this.instance.terminate(); } catch (_) {}
  }
}
