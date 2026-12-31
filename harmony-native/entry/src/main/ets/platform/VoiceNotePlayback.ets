import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { util } from '@kit.ArkTS';
import { VoiceNote } from '../core/chat/VoiceNote';
import { Logger } from './Logger';

export class VoicePlaybackState {
  loading: boolean = false;
  playing: boolean = false;
  error: string = '';
  positionMs: number = 0;
  durationMs: number = 0;

  progress(): number {
    return this.durationMs <= 0 ? 0 : Math.min(1, Math.max(0, this.positionMs / this.durationMs));
  }
}

/** One clip plays at a time, matching the iOS and Android voice capsules. */
export class VoiceNotePlayback {
  private static player: media.AVPlayer | undefined = undefined;
  private static activeUrl: string = '';
  private static loading: boolean = false;
  private static playing: boolean = false;
  private static error: string = '';
  private static positionMs: number = 0;
  private static durationMs: number = 0;
  private static pendingSeekMs: number = -1;
  private static readonly listeners: Set<() => void> = new Set<() => void>();

  static subscribe(listener: () => void): () => void {
    VoiceNotePlayback.listeners.add(listener);
    return () => { VoiceNotePlayback.listeners.delete(listener); };
  }

  static state(url: string, durationMs: number = 0): VoicePlaybackState {
    const state = new VoicePlaybackState();
    state.durationMs = durationMs;
    if (VoiceNotePlayback.activeUrl === url) {
      state.loading = VoiceNotePlayback.loading;
      state.playing = VoiceNotePlayback.playing;
      state.error = VoiceNotePlayback.error;
      state.positionMs = VoiceNotePlayback.positionMs;
      state.durationMs = VoiceNotePlayback.durationMs > 0 ? VoiceNotePlayback.durationMs : durationMs;
    }
    return state;
  }

  static async toggle(note: VoiceNote, load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined): Promise<void> {
    if (VoiceNotePlayback.activeUrl === note.url && VoiceNotePlayback.error.length === 0) {
      if (VoiceNotePlayback.loading) {
        VoiceNotePlayback.stop();
      } else if (VoiceNotePlayback.playing) {
        try {
          VoiceNotePlayback.player?.pause();
          VoiceNotePlayback.playing = false;
          VoiceNotePlayback.changed();
        } catch (e) {
          VoiceNotePlayback.stop();
        }
      } else if (VoiceNotePlayback.player !== undefined) {
        try {
          if (VoiceNotePlayback.durationMs > 0 && VoiceNotePlayback.positionMs >= VoiceNotePlayback.durationMs) {
            VoiceNotePlayback.player.seek(0);
            VoiceNotePlayback.positionMs = 0;
          }
          await VoiceNotePlayback.player.play();
          VoiceNotePlayback.playing = true;
          VoiceNotePlayback.changed();
        } catch (e) {
          VoiceNotePlayback.stop();
        }
      }
      return;
    }

    await VoiceNotePlayback.start(note, load, context, 0);
  }

  static async seek(note: VoiceNote, load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined, fraction: number): Promise<void> {
    const duration = note.durationMs > 0 ? note.durationMs : VoiceNotePlayback.durationMs;
    if (duration <= 0) {
      return;
    }
    const target = Math.round(Math.min(1, Math.max(0, fraction)) * duration);
    if (VoiceNotePlayback.activeUrl === note.url && VoiceNotePlayback.error.length === 0) {
      if (VoiceNotePlayback.loading) {
        VoiceNotePlayback.pendingSeekMs = target;
        return;
      }
      const player = VoiceNotePlayback.player;
      if (player === undefined) {
        return;
      }
      try {
        player.seek(target);
        VoiceNotePlayback.positionMs = target;
        if (!VoiceNotePlayback.playing) {
          await player.play();
          VoiceNotePlayback.playing = true;
        }
        VoiceNotePlayback.changed();
      } catch (e) {
        Logger.warn('voice: seek failed');
      }
      return;
    }
    await VoiceNotePlayback.start(note, load, context, target);
  }

  static stop(): void {
    const player = VoiceNotePlayback.player;
    VoiceNotePlayback.player = undefined;
    VoiceNotePlayback.activeUrl = '';
    VoiceNotePlayback.loading = false;
    VoiceNotePlayback.playing = false;
    VoiceNotePlayback.error = '';
    VoiceNotePlayback.positionMs = 0;
    VoiceNotePlayback.durationMs = 0;
    VoiceNotePlayback.pendingSeekMs = -1;
    if (player !== undefined) {
      try {
        player.stop();
      } catch (e) {
        Logger.warn('voice: player stop failed');
      }
      player.release().catch(() => {});
    }
    VoiceNotePlayback.changed();
  }

  private static onPlayerState(player: media.AVPlayer, state: media.AVPlayerState): void {
    if (player !== VoiceNotePlayback.player) {
      return;
    }
    if (state === 'initialized') {
      player.prepare().catch(() => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.changed();
      });
    } else if (state === 'prepared') {
      if (VoiceNotePlayback.pendingSeekMs >= 0) {
        try {
          player.seek(VoiceNotePlayback.pendingSeekMs);
          VoiceNotePlayback.positionMs = VoiceNotePlayback.pendingSeekMs;
        } catch (e) {
          Logger.warn('voice: initial seek failed');
        }
        VoiceNotePlayback.pendingSeekMs = -1;
      }
      player.play().catch(() => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.changed();
      });
    } else if (state === 'playing') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = true;
      VoiceNotePlayback.changed();
    } else if (state === 'paused') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = false;
      VoiceNotePlayback.changed();
    } else if (state === 'completed') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = false;
      VoiceNotePlayback.positionMs = VoiceNotePlayback.durationMs;
      VoiceNotePlayback.changed();
    }
  }

  private static async start(note: VoiceNote,
    load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined, positionMs: number): Promise<void> {
    VoiceNotePlayback.stop();
    VoiceNotePlayback.activeUrl = note.url;
    VoiceNotePlayback.durationMs = note.durationMs;
    VoiceNotePlayback.pendingSeekMs = positionMs;
    VoiceNotePlayback.loading = true;
    VoiceNotePlayback.changed();
    try {
      const path = await VoiceNotePlayback.pathFor(note, load, context);
      if (VoiceNotePlayback.activeUrl !== note.url) {
        return;
      }
      const player = await media.createAVPlayer();
      if (VoiceNotePlayback.activeUrl !== note.url) {
        await player.release();
        return;
      }
      VoiceNotePlayback.player = player;
      player.on('stateChange', (state: media.AVPlayerState): void => {
        VoiceNotePlayback.onPlayerState(player, state);
      });
      player.on('timeUpdate', (timeMs: number): void => {
        if (player !== VoiceNotePlayback.player) {
          return;
        }
        VoiceNotePlayback.positionMs = Math.max(0, timeMs);
        VoiceNotePlayback.changed();
      });
      player.on('error', (_error: Object): void => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.playing = false;
        VoiceNotePlayback.changed();
      });
      player.url = `file://${path}`;
    } catch (e) {
      Logger.warn(`voice: playback could not start ${JSON.stringify(e)}`);
      if (VoiceNotePlayback.activeUrl === note.url) {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.playing = false;
        VoiceNotePlayback.changed();
      }
    }
  }

  private static async pathFor(note: VoiceNote,
    load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined): Promise<string> {
    const local = VoiceNote.localPath(note.url);
    if (local !== undefined) {
      return local;
    }
    if (load === undefined || context === undefined) {
      throw new Error('Voice data is unavailable');
    }
    const data = await load(note.url);
    if (data === undefined || data.byteLength === 0) {
      throw new Error('Voice data is unavailable');
    }
    const folder = `${context.cacheDir}/voice-notes`;
    if (!fileIo.accessSync(folder)) {
      fileIo.mkdirSync(folder, true);
    }
    const extension = note.mediaType.includes('wav') ? 'wav' : 'm4a';
    const path = `${folder}/voice-${util.generateRandomUUID()}.${extension}`;
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      const copy = new Uint8Array(data.byteLength);
      copy.set(data);
      if (fileIo.writeSync(file.fd, copy.buffer) !== copy.byteLength) {
        throw new Error('Incomplete voice cache write');
      }
      fileIo.fsyncSync(file.fd);
    } finally {
      fileIo.closeSync(file);
    }
    return path;
  }

  private static changed(): void {
    for (const listener of VoiceNotePlayback.listeners) {
      listener();
    }
  }
}
