import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { util } from '@kit.ArkTS';
import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { SpeechText } from '../core/speech/SpeechText';
import { Logger } from './Logger';

/**
 * HarmonyOS speech: on-device dictation into the composer and reading Alma's
 * replies out loud.
 *
 * Port of the intent of `android-native/.../chat/VoiceOut.kt` +
 * `VoiceRecorder.kt` and iOS's `VoiceOut.swift` / `VoiceNoteRecorder.swift`,
 * on HarmonyOS's own Core Speech Kit (`@kit.CoreSpeechKit`):
 *
 *   - dictation: `speechRecognizer` (`createEngine` -> `setListener` ->
 *     `startListening` with PCM microphone audio from AudioKit), partial and
 *     final text handed to the composer. The engine only exists on devices
 *     with the speech service; `available()` answers false elsewhere.
 *   - reading: host TTS clips play through `media.AVPlayer`, with local
 *     `textToSpeech` (`createEngine` -> `setListener` -> `speak`) as fallback.
 *     `SpeechText.chunks` keeps the first sound quick and a new reply cuts the
 *     old one.
 *
 * Reading prefers the host's voice (`POST /api/tts/generate`) so it matches
 * the desktop. If that request or clip playback fails, the device's
 * TextToSpeech engine reads the rest of the reply.
 *
 * Every platform call is guarded: a device without the speech service (the
 * host previewer, and some emulator images) reports unavailable instead of
 * throwing.
 */
export class SpeechPrefs {
  /** Settings → Voice: read Alma's replies aloud (off unless turned on). */
  static readReplies: boolean = false;
  /** Settings → Voice: use the device voice before the host voice. */
  static phoneFirst: boolean = false;
  /** Settings → Voice: dictate to the composer. */
  static dictationEnabled: boolean = true;
}

export class SpeechResult {
  readonly text: string;
  readonly isFinal: boolean;

  constructor(text: string, isFinal: boolean) {
    this.text = text;
    this.isFinal = isFinal;
  }
}

export class SpeechRecognizeSession {
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private readonly onPartial: (text: string) => void;
  private readonly onFinal: (text: string) => void;
  private readonly onError: (message: string) => void;
  private finished: boolean = false;

  constructor(onPartial: (text: string) => void, onFinal: (text: string) => void,
    onError: (message: string) => void) {
    this.onPartial = onPartial;
    this.onFinal = onFinal;
    this.onError = onError;
  }

  /**
   * Asks for the microphone permission the first time dictation is used (a
   * user_grant permission in module.json5). A denial is reported as `false`
   * so the composer says speech is unavailable instead of failing silently.
   */
  static async ensureMicrophone(context: Object | undefined): Promise<boolean> {
    if (context === undefined) {
      return true;
    }
    try {
      const at = abilityAccessCtrl.createAtManager();
      const result = await at.requestPermissionsFromUser(context as Object as never,
        ['ohos.permission.MICROPHONE'] as Array<Permissions>);
      if (result.authResults.length === 0) {
        return true;
      }
      return result.authResults[0] === 0;
    } catch (e) {
      // The host previewer has no ability access manager; let the engine try.
      return true;
    }
  }

  /**
   * Opens the engine and starts listening from the microphone.
   *
   * `language` is a BCP-47 tag (`zh-CN`, `en-US`, `ja-JP`); `online: 1`
   * (offline model) with `extraParams.locate` is what the HarmonyOS samples
   * use for on-device dictation.
   */
  async start(language: string = 'zh-CN'): Promise<boolean> {
    try {
      const params: speechRecognizer.CreateEngineParams = {
        language: language,
        online: 1,
        extraParams: {}
      };
      const engine = await speechRecognizer.createEngine(params);
      this.engine = engine;
      engine.setListener({
        onStart: (sessionId: string, eventMessage: string): void => {
          Logger.info('speech: start');
        },
        onEvent: (sessionId: string, eventCode: number, eventMessage: string): void => {
          // 1 audio starts, 3 audio ends; nothing to surface.
        },
        onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult): void => {
          if (result.isFinal) {
            this.finished = true;
            this.onFinal(result.result);
          } else {
            this.onPartial(result.result);
          }
        },
        onComplete: (sessionId: string, eventMessage: string): void => {
          Logger.info('speech: complete');
        },
        onError: (sessionId: string, errorCode: number, errorMessage: string): void => {
          Logger.warn(`speech: error ${errorCode} ${errorMessage}`);
          this.onError(errorMessage.length > 0 ? errorMessage : `Speech error ${errorCode}`);
        }
      });
      const start: speechRecognizer.StartParams = {
        sessionId: `alma-${Date.now()}`,
        audioInfo: {
          audioType: 'pcm',
          sampleRate: 16000,
          soundChannel: 1,
          sampleBit: 16
        },
        extraParams: {}
      };
      engine.startListening(start);
      return true;
    } catch (e) {
      Logger.warn(`speech: engine unavailable ${JSON.stringify(e)}`);
      return false;
    }
  }

  /** Ends dictation: the final result arrives through `onFinal`. */
  finish(): void {
    const engine = this.engine;
    if (engine === undefined) {
      return;
    }
    try {
      // The session id is the one `startListening` got; it is not needed for
      // the engine's own finish() path in the samples, which release after
      // the final callback. Shut down regardless.
      engine.shutdown();
    } catch (e) {
      // Already released.
    }
    this.engine = undefined;
  }

  /** Stops dictation without waiting for a final result. */
  cancel(): void {
    this.finish();
  }

  isFinished(): boolean {
    return this.finished;
  }
}

/** One message being read aloud, sentence by sentence. */
export class SpeechReader {
  private engine: textToSpeech.TextToSpeechEngine | undefined = undefined;
  private engineLanguage: string = '';
  private active: boolean = false;
  private generation: number = 0;
  private macQuietUntil: number = 0;
  private player: media.AVPlayer | undefined = undefined;
  private playerCancel: (() => void) | undefined = undefined;
  private readonly localWaiters: Map<string, (played: boolean) => void> = new Map<string, (played: boolean) => void>();

  private static readonly PIECE_TIMEOUT_MS: number = 12000;
  private static readonly PIECE_TIMEOUT_ALONE_MS: number = 60000;
  private static readonly LOOKAHEAD: number = 2;
  private static readonly MAC_COOLDOWN_MS: number = 120000;

  /** Whether the phone has a TTS engine at all (many China-market phones do). */
  async available(language: string = 'zh-CN'): Promise<boolean> {
    try {
      const engine = await this.engineOrCreate(language);
      return engine !== undefined;
    } catch (e) {
      return false;
    }
  }

  private async engineOrCreate(language: string = 'zh-CN'): Promise<textToSpeech.TextToSpeechEngine | undefined> {
    if (this.engine !== undefined && this.engineLanguage === language) {
      return this.engine;
    }
    if (this.engine !== undefined) {
      try {
        this.engine.shutdown();
      } catch (e) {
        // The previous voice may already have been released.
      }
      this.engine = undefined;
      this.engineLanguage = '';
    }
    try {
      const params: textToSpeech.CreateEngineParams = {
        language: language,
        person: 0,
        online: 1,
        extraParams: {}
      };
      const engine = await textToSpeech.createEngine(params);
      this.engine = engine;
      this.engineLanguage = language;
      engine.setListener({
        onStart: (requestId: string, response: textToSpeech.StartResponse): void => {
        },
        onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
          this.finishLocal(requestId, true);
        },
        onStop: (requestId: string, response: textToSpeech.StopResponse): void => {
          this.finishLocal(requestId, false);
        },
        onError: (requestId: string, errorCode: number, errorMessage: string): void => {
          Logger.warn(`speech: tts error ${errorCode} ${errorMessage}`);
          this.finishLocal(requestId, false);
        }
      });
      return engine;
    } catch (e) {
      Logger.warn(`speech: tts unavailable ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  /** Reads each sentence with the host's voice, then the device voice on failure. */
  async speak(markdown: string, remote?: (text: string) => Promise<Uint8Array | undefined>,
    context?: common.UIAbilityContext): Promise<boolean> {
    this.stop();
    const run = this.generation;
    const chunks = SpeechText.chunks(SpeechText.spoken(markdown));
    if (chunks.length === 0) {
      return true;
    }
    this.active = true;
    const engine = await this.engineOrCreate(SpeechText.language(chunks.join(' ')));
    if (run !== this.generation) {
      return true;
    }
    let source = Date.now() < this.macQuietUntil || (SpeechPrefs.phoneFirst && engine !== undefined)
      ? undefined : remote;
    const timeout = engine === undefined ? SpeechReader.PIECE_TIMEOUT_ALONE_MS : SpeechReader.PIECE_TIMEOUT_MS;
    const fetches: Map<number, Promise<Uint8Array | undefined>> = new Map<number, Promise<Uint8Array | undefined>>();
    try {
      for (let i = 0; i < chunks.length; i++) {
        if (!this.active || run !== this.generation) {
          return true;
        }
        if (source !== undefined) {
          for (let j = i; j <= Math.min(i + SpeechReader.LOOKAHEAD, chunks.length - 1); j++) {
            if (!fetches.has(j)) {
              fetches.set(j, this.fetchRemote(source, chunks[j], timeout));
            }
          }
          const audio = await fetches.get(i);
          if (run !== this.generation) {
            return true;
          }
          const played = audio !== undefined && context !== undefined
            ? await this.playAudio(audio, context, run)
            : false;
          if (run !== this.generation) {
            return true;
          }
          if (played) {
            continue;
          }
          source = undefined;
          this.macQuietUntil = Date.now() + SpeechReader.MAC_COOLDOWN_MS;
          fetches.clear();
        }
        const localEngine = await this.engineOrCreate(SpeechText.language(chunks[i]));
        if (localEngine === undefined || !await this.say(localEngine, chunks[i])) {
          return false;
        }
        if (run !== this.generation) {
          return true;
        }
      }
      return true;
    } finally {
      fetches.clear();
      if (run === this.generation) {
        this.active = false;
      }
    }
  }

  private async fetchRemote(source: (text: string) => Promise<Uint8Array | undefined>, text: string,
    timeout: number): Promise<Uint8Array | undefined> {
    return new Promise<Uint8Array | undefined>((resolve) => {
      let finished = false;
      const timer = setTimeout(() => {
        if (finished) {
          return;
        }
        finished = true;
        resolve(undefined);
      }, timeout);
      source(text).then((audio: Uint8Array | undefined) => {
        if (finished) {
          return;
        }
        finished = true;
        clearTimeout(timer);
        resolve(audio);
      }).catch(() => {
        if (finished) {
          return;
        }
        finished = true;
        clearTimeout(timer);
        resolve(undefined);
      });
    });
  }

  private async playAudio(audio: Uint8Array, context: common.UIAbilityContext, run: number): Promise<boolean> {
    let path = '';
    try {
      path = this.cacheAudio(audio, context);
      const player = await media.createAVPlayer();
      if (run !== this.generation) {
        await player.release();
        this.removeCachedAudio(path);
        return false;
      }
      return await new Promise<boolean>((resolve) => {
        let finished = false;
        const finish = (played: boolean): void => {
          if (finished) {
            return;
          }
          finished = true;
          if (this.player === player) {
            this.player = undefined;
          }
          if (this.playerCancel === cancel) {
            this.playerCancel = undefined;
          }
          if (!played) {
            try {
              player.stop();
            } catch (e) {
              // The player can already be stopped after an error callback.
            }
          }
          player.release().then(() => {
            this.removeCachedAudio(path);
          }).catch(() => {
            this.removeCachedAudio(path);
          });
          resolve(played);
        };
        const cancel = (): void => finish(false);
        this.player = player;
        this.playerCancel = cancel;
        player.on('stateChange', (state: media.AVPlayerState): void => {
          if (run !== this.generation) {
            finish(false);
          } else if (state === 'initialized') {
            player.prepare().catch(() => finish(false));
          } else if (state === 'prepared') {
            player.play().catch(() => finish(false));
          } else if (state === 'completed') {
            finish(true);
          }
        });
        player.on('error', (_error: Object): void => finish(false));
        try {
          player.url = `file://${path}`;
        } catch (e) {
          finish(false);
        }
      });
    } catch (e) {
      if (path.length > 0) {
        this.removeCachedAudio(path);
      }
      Logger.warn(`speech: host audio playback failed ${JSON.stringify(e)}`);
      return false;
    }
  }

  private cacheAudio(audio: Uint8Array, context: common.UIAbilityContext): string {
    const folder = `${context.cacheDir}/voice-replies`;
    if (!fileIo.accessSync(folder)) {
      fileIo.mkdirSync(folder, true);
    }
    const path = `${folder}/reply-${util.generateRandomUUID()}.wav`;
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      const copy = new Uint8Array(audio.byteLength);
      copy.set(audio);
      if (fileIo.writeSync(file.fd, copy.buffer) !== copy.byteLength) {
        throw new Error('Incomplete TTS cache write');
      }
      fileIo.fsyncSync(file.fd);
    } finally {
      fileIo.closeSync(file);
    }
    return path;
  }

  private removeCachedAudio(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (e) {
      Logger.warn('speech: could not remove a cached TTS clip');
    }
  }

  private say(engine: textToSpeech.TextToSpeechEngine, text: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      const requestId = `alma-${util.generateRandomUUID()}`;
      this.localWaiters.set(requestId, resolve);
      try {
        engine.speak(text, { requestId: requestId, extraParams: {} });
      } catch (e) {
        Logger.warn(`speech: speak failed ${JSON.stringify(e)}`);
        this.finishLocal(requestId, false);
      }
    });
  }

  private finishLocal(requestId: string, played: boolean): void {
    const resolve = this.localWaiters.get(requestId);
    if (resolve === undefined) {
      return;
    }
    this.localWaiters.delete(requestId);
    resolve(played);
  }

  /** Cuts off what is playing. */
  stop(): void {
    this.generation += 1;
    this.active = false;
    const cancel = this.playerCancel;
    this.playerCancel = undefined;
    cancel?.();
    try {
      this.engine?.stop();
    } catch (e) {
      // Nothing is speaking.
    }
    for (const requestId of Array.from(this.localWaiters.keys())) {
      this.finishLocal(requestId, false);
    }
  }

  /** Releases the engine (leaving the chat screen). */
  release(): void {
    this.stop();
    const engine = this.engine;
    if (engine === undefined) {
      return;
    }
    try {
      engine.shutdown();
    } catch (e) {
      // Already gone.
    }
    this.engine = undefined;
  }
}
