import { AbilityLifecycleCallback, common, UIAbility } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { media } from '@kit.MediaKit';
import { fileIo } from '@kit.CoreFileKit';
import { VoiceAudioCoordinator, VoiceAudioLimits, VoiceNote, VoiceSend } from '../core/chat/VoiceNote';
import { VoiceNoteUploadResult } from '../core/networking/AlmaApi';
import { Sha256 } from '../core/relay/Sha256';
import { Logger } from './Logger';

/** Host-facing operations used by voice recording, upload, and playback. */
export interface VoiceNoteHost {
  uploadVoiceNote(data: Uint8Array, mediaType: string, filename: string): Promise<VoiceNoteUploadResult>;
  voiceNoteData(url: string): Promise<Uint8Array | undefined>;
  /** The computer's TTS audio for one reply chunk, when the host supports it. */
  voiceAudio?(text: string): Promise<Uint8Array | undefined>;
  /** Cleans up a held dictation transcript when the host supports it. */
  polishDictation?(text: string): Promise<string | undefined>;
}

/** Stops voice-note playback when the owning ability leaves the foreground. */
class VoiceNoteBackgroundCallback extends AbilityLifecycleCallback {
  private readonly onBackground: () => void;

  constructor(onBackground: () => void) {
    super();
    this.onBackground = onBackground;
  }

  override onAbilityBackground(_ability: UIAbility): void {
    this.onBackground();
  }
}

/** Reads the private recording for upload; files remain private to the app. */
export class VoiceNoteFiles {
  static read(path: string): Uint8Array | undefined {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      const minimumBytes = path.toLowerCase().endsWith('.wav') ? VoiceAudioLimits.WAV_HEADER_BYTES : 0;
      if (size <= minimumBytes || size > VoiceAudioLimits.MAX_UPLOAD_BYTES) {
        return undefined;
      }
      const buffer = new ArrayBuffer(size);
      const count = fileIo.readSync(file.fd, buffer);
      return count > 0 ? new Uint8Array(buffer, 0, count) : undefined;
    } catch (e) {
      Logger.warn(`voice note read failed: ${JSON.stringify(e)}`);
      return undefined;
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_) {}
      }
    }
  }

  static discard(path: string): void {
    try { fileIo.unlinkSync(path); } catch (_) {}
  }

  static extension(path: string): string {
    return path.toLowerCase().endsWith('.wav') ? 'wav' : 'm4a';
  }

  /** Copies a just-uploaded recording into the same persistent URL cache used by playback. */
  static seed(url: string, path: string): string {
    const marker = '/voice-notes/';
    const at = path.lastIndexOf(marker);
    if (at < 0 || url.length === 0) return path;
    const folder = `${path.substring(0, at)}/voice-cache`;
    const cached = `${folder}/${Sha256.hexOf(url).substring(0, 24)}.${VoiceNoteFiles.extension(path)}`;
    try {
      if (!fileIo.accessSync(folder)) fileIo.mkdirSync(folder, true);
      if (!fileIo.accessSync(cached) && fileIo.accessSync(path)) fileIo.copyFileSync(path, cached);
      return fileIo.accessSync(cached) ? cached : path;
    } catch (e) {
      Logger.warn(`voice cache seed failed: ${JSON.stringify(e)}`);
      return path;
    }
  }
}

/**
 * The app-wide player for voice capsules. It caches host audio in the app's
 * private files directory because paired hosts and relay URLs are not player
 * URLs on the phone. At most one clip plays at a time.
 */
export class VoiceNotePlayback {
  static readonly shared: VoiceNotePlayback = new VoiceNotePlayback();
  private static readonly seededPaths: Map<string, string> = new Map();
  private activeUrl: string = '';
  private current: media.AVPlayer | undefined = undefined;
  private generation: number = 0;
  private listeners: Array<(snapshot: VoicePlaybackSnapshot) => void> = [];
  private _phase: string = 'idle';
  private _positionMs: number = 0;
  private _durationMs: number = 0;
  private _error: string = '';
  private playbackToken: number | undefined = undefined;
  private pendingPauseGeneration: number | undefined = undefined;
  private lifecycleContext: common.ApplicationContext | undefined = undefined;
  private lifecycleCallback: VoiceNoteBackgroundCallback | undefined = undefined;
  private lifecycleCallbackId: number | undefined = undefined;

  get phase(): string { return this._phase; }
  get positionMs(): number { return this._positionMs; }
  get durationMs(): number { return this._durationMs; }
  get error(): string { return this._error; }
  get url(): string { return this.activeUrl; }

  subscribe(listener: (snapshot: VoicePlaybackSnapshot) => void): () => void {
    this.listeners.push(listener);
    listener(this.snapshot());
    return () => {
      const at = this.listeners.indexOf(listener);
      if (at >= 0) this.listeners.splice(at, 1);
    };
  }

  snapshot(): VoicePlaybackSnapshot {
    return new VoicePlaybackSnapshot(this.activeUrl, this._phase, this._positionMs, this._durationMs, this._error);
  }

  /** Reuses the just-recorded local file when its uploaded URL is played. */
  seed(url: string, path: string): void {
    if (url.length > 0 && path.length > 0) {
      VoiceNotePlayback.seededPaths.set(url, VoiceNoteFiles.seed(url, path));
    }
  }

  async toggle(note: VoiceNote, context: common.Context, host?: VoiceNoteHost): Promise<void> {
    if (this.activeUrl !== note.url || this._phase === 'idle') {
      await this.start(note, context, host, 0);
      return;
    }
    const player = this.current;
    if (this._phase === 'playing') {
      if (player !== undefined) {
        try { await player.pause(); } catch (_) {}
      }
      this._phase = 'paused';
      this.emit();
      return;
    }
    if (this._phase === 'paused' && player !== undefined) {
      try {
        await player.play();
        this._phase = 'playing';
        this.emit();
      } catch (e) {
        this._error = 'Could not play this voice message.';
        await this.stop();
      }
      return;
    }
    if (this._phase === 'loading') {
      await this.stop();
    }
  }

  async seek(note: VoiceNote, fraction: number, context: common.Context, host?: VoiceNoteHost): Promise<void> {
    const value = Math.max(0, Math.min(1, fraction));
    if (this.activeUrl !== note.url || this.current === undefined || this._phase === 'idle') {
      await this.start(note, context, host, value);
      return;
    }
    const duration = this.current.duration > 0 ? this.current.duration : note.durationMs;
    if (duration <= 0) return;
    const target = Math.floor(duration * value);
    try {
      this.current.seek(target);
      this._positionMs = target;
      this.emit();
    } catch (e) {
      Logger.warn(`voice seek failed: ${JSON.stringify(e)}`);
    }
  }

  async stop(): Promise<void> {
    this.generation += 1;
    this.pendingPauseGeneration = undefined;
    const playbackToken = this.playbackToken;
    this.playbackToken = undefined;
    VoiceAudioCoordinator.endPlayback(playbackToken);
    const player = this.current;
    this.current = undefined;
    this.activeUrl = '';
    this._phase = 'idle';
    this._positionMs = 0;
    this._durationMs = 0;
    this._error = '';
    this.emit();
    if (player !== undefined) {
      try { await player.stop(); } catch (_) {}
      try { await player.release(); } catch (_) {}
    }
  }

  private async start(note: VoiceNote, context: common.Context, host: VoiceNoteHost | undefined, fraction: number): Promise<void> {
    this.watchApplicationLifecycle(context);
    await this.stop();
    const playbackToken = VoiceAudioCoordinator.startPlayback((): void => {
      this.stop().catch(() => {});
    });
    if (playbackToken === undefined) return;
    this.playbackToken = playbackToken;
    const mine = ++this.generation;
    this.activeUrl = note.url;
    this._phase = 'loading';
    this._error = '';
    this._positionMs = Math.floor(note.durationMs * fraction);
    this._durationMs = note.durationMs;
    this.emit();

    const path = await this.localFile(note, context, host);
    if (mine !== this.generation) return;
    if (path === undefined) {
      this._error = 'Could not load this voice message.';
      await this.stop();
      return;
    }
    let player: media.AVPlayer | undefined = undefined;
    try {
      player = await media.createAVPlayer();
      if (mine !== this.generation) {
        try { await player.release(); } catch (_) {}
        return;
      }
      this.current = player;
      player.on('timeUpdate', (timeMs: number): void => {
        if (mine !== this.generation || this.current !== player) return;
        this._positionMs = Math.max(0, timeMs);
        this.emit();
      });
      player.on('stateChange', (state: media.AVPlayerState): void => {
        if (mine !== this.generation || this.current !== player) return;
        if (state === 'completed') {
          this.stop().catch(() => {});
        } else if (state === 'playing') {
          this._phase = 'playing';
          this.emit();
        } else if (state === 'paused') {
          this._phase = 'paused';
          this.emit();
        }
      });
      player.on('error', (error: Object): void => {
        if (mine !== this.generation || this.current !== player) return;
        Logger.warn(`voice playback failed: ${JSON.stringify(error)}`);
        this._error = 'Could not play this voice message.';
        this.stop().catch(() => {});
      });
      player.on('audioInterrupt', (event: audio.InterruptEvent): void => {
        if (mine !== this.generation || this.current !== player ||
          event.eventType !== audio.InterruptType.INTERRUPT_TYPE_BEGIN) return;
        if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE) {
          if (this._phase === 'loading') {
            this.pendingPauseGeneration = mine;
            return;
          }
          if (this._phase !== 'playing') return;
          const active = this.current;
          if (active === undefined) return;
          active.pause().then(() => {
            if (mine !== this.generation || this.current !== active) return;
            this._phase = 'paused';
            this.emit();
          }).catch((e: Object) => {
            if (mine === this.generation && this.current === active) {
              Logger.warn(`voice interruption pause failed: ${JSON.stringify(e)}`);
            }
          });
        } else if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP ||
          event.hintType === audio.InterruptHint.INTERRUPT_HINT_MUTE) {
          this.stop().catch(() => {});
        }
      });
      player.url = `file://${path}`;
      await player.prepare();
      if (mine !== this.generation) return;
      const total = player.duration > 0 ? player.duration : note.durationMs;
      this._durationMs = total;
      if (fraction > 0 && total > 0) {
        player.seek(Math.floor(total * fraction));
      }
      if (this.pendingPauseGeneration === mine) {
        this.pendingPauseGeneration = undefined;
        this._phase = 'paused';
        this.emit();
        return;
      }
      await player.play();
      this._phase = 'playing';
      this.emit();
    } catch (e) {
      Logger.warn(`voice playback start failed: ${JSON.stringify(e)}`);
      if (mine === this.generation) {
        this._error = 'Could not play this voice message.';
        await this.stop();
      }
      if (player !== undefined && this.current !== player) {
        try { await player.release(); } catch (_) {}
      }
    }
  }

  private async localFile(note: VoiceNote, context: common.Context, host?: VoiceNoteHost): Promise<string | undefined> {
    const local = note.localPath();
    if (local !== undefined) {
      try {
        if (fileIo.accessSync(local)) return local;
      } catch (_) {
      }
    }
    const seeded = VoiceNotePlayback.seededPaths.get(note.url);
    if (seeded !== undefined) {
      try {
        if (fileIo.accessSync(seeded)) return seeded;
      } catch (_) {
      }
    }
    const folder = `${context.filesDir}/voice-cache`;
    // A sender's upload may be M4A or an older WAV. Find the media-type
    // cache first, then the old fixed WAV seed written before M4A support.
    const extension = VoiceNotePlayback.extension(note.mediaType);
    const cachedPath = `${folder}/${VoiceNotePlayback.hash(note.url)}.${extension}`;
    try {
      if (fileIo.accessSync(cachedPath) && fileIo.statSync(cachedPath).size > 0) return cachedPath;
    } catch (_) {
    }
    const seededWav = `${folder}/${VoiceNotePlayback.hash(note.url)}.wav`;
    try {
      if (fileIo.accessSync(seededWav) && fileIo.statSync(seededWav).size > VoiceAudioLimits.WAV_HEADER_BYTES) {
        return seededWav;
      }
    } catch (_) {
    }
    if (host === undefined) {
      return undefined;
    }
    let temporary: string = '';
    try {
      if (!fileIo.accessSync(folder)) fileIo.mkdirSync(folder, true);
      const path = cachedPath;
      if (fileIo.accessSync(path) && fileIo.statSync(path).size > 0) return path;
      const bytes = await host.voiceNoteData(note.url);
      if (bytes === undefined || bytes.length === 0) return undefined;
      temporary = `${path}.part-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
      const file = fileIo.openSync(temporary, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        const written = fileIo.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        if (written !== bytes.length) throw new Error('Incomplete cached voice write');
        fileIo.fsyncSync(file.fd);
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(temporary, path);
      temporary = '';
      return path;
    } catch (e) {
      if (temporary.length > 0) {
        try { fileIo.unlinkSync(temporary); } catch (_) {}
      }
      Logger.warn(`voice cache failed: ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  private emit(): void {
    const value = this.snapshot();
    for (const listener of this.listeners) listener(value);
  }

  private watchApplicationLifecycle(context: common.Context): void {
    let applicationContext: common.ApplicationContext;
    try {
      applicationContext = context.getApplicationContext();
    } catch (e) {
      Logger.warn(`voice lifecycle unavailable: ${JSON.stringify(e)}`);
      return;
    }
    if (this.lifecycleContext === applicationContext && this.lifecycleCallbackId !== undefined) return;
    this.unwatchApplicationLifecycle();
    try {
      const callback = new VoiceNoteBackgroundCallback((): void => {
        this.stop().catch(() => {});
      });
      this.lifecycleCallbackId = applicationContext.on('abilityLifecycle', callback);
      this.lifecycleContext = applicationContext;
      this.lifecycleCallback = callback;
    } catch (e) {
      Logger.warn(`voice lifecycle registration failed: ${JSON.stringify(e)}`);
    }
  }

  private unwatchApplicationLifecycle(): void {
    const applicationContext = this.lifecycleContext;
    const callbackId = this.lifecycleCallbackId;
    this.lifecycleContext = undefined;
    this.lifecycleCallback = undefined;
    this.lifecycleCallbackId = undefined;
    if (applicationContext !== undefined && callbackId !== undefined) {
      applicationContext.off('abilityLifecycle', callbackId).catch(() => {});
    }
  }

  private static hash(value: string): string {
    // Match iOS's URL-keyed 12-byte SHA-256 prefix without risking the
    // collisions a short 32-bit hash can produce across different clips.
    return Sha256.hexOf(value).substring(0, 24);
  }

  private static extension(mediaType: string): string {
    if (mediaType.includes('wav')) return 'wav';
    if (mediaType.includes('mpeg') || mediaType.includes('mp3')) return 'mp3';
    if (mediaType.includes('ogg')) return 'ogg';
    return 'm4a';
  }
}

export class VoicePlaybackSnapshot {
  readonly url: string;
  readonly phase: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly error: string;

  constructor(url: string, phase: string, positionMs: number, durationMs: number, error: string) {
    this.url = url;
    this.phase = phase;
    this.positionMs = positionMs;
    this.durationMs = durationMs;
    this.error = error;
  }
}
