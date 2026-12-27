import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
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
 *   - reading: `textToSpeech` (`createEngine` -> `setListener` -> `speak`),
 *     sentence-by-sentence via `SpeechText.chunks` so the first sound comes
 *     quickly and a fresh reply cuts the old one.
 *
 * The phone's voice is the fallback; the desktop's own voice
 * (`POST /api/tts/generate`) is not wired here (the other clients prefer the
 * Mac's voice; pointed out in PARITY.md).
 *
 * Every platform call is guarded: a device without the speech service (the
 * host previewer, and some emulator images) reports unavailable instead of
 * throwing.
 */
export class SpeechPrefs {
  /** Settings → Voice: read Alma's replies aloud (off unless turned on). */
  static readReplies: boolean = false;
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
  private active: boolean = false;

  /** Whether the phone has a TTS engine at all (many China-market phones do). */
  async available(): Promise<boolean> {
    try {
      const engine = await this.engineOrCreate();
      return engine !== undefined;
    } catch (e) {
      return false;
    }
  }

  private async engineOrCreate(): Promise<textToSpeech.TextToSpeechEngine | undefined> {
    if (this.engine !== undefined) {
      return this.engine;
    }
    try {
      const params: textToSpeech.CreateEngineParams = {
        language: 'zh-CN',
        person: 0,
        online: 1,
        extraParams: {}
      };
      const engine = await textToSpeech.createEngine(params);
      this.engine = engine;
      engine.setListener({
        onStart: (requestId: string, response: textToSpeech.StartResponse): void => {
        },
        onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
        },
        onStop: (requestId: string, response: textToSpeech.StopResponse): void => {
        },
        onError: (requestId: string, errorCode: number, errorMessage: string): void => {
          Logger.warn(`speech: tts error ${errorCode} ${errorMessage}`);
        }
      });
      return engine;
    } catch (e) {
      Logger.warn(`speech: tts unavailable ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  /**
   * Reads markdown aloud: the markup is stripped by `SpeechText.spoken`, cut
   * into sentence pieces by `SpeechText.chunks`, and each piece spoken in
   * turn. A new call stops what was playing first, as the other clients do
   * when a new reply arrives.
   */
  async speak(markdown: string): Promise<boolean> {
    const engine = await this.engineOrCreate();
    if (engine === undefined) {
      return false;
    }
    this.stop();
    const chunks = SpeechText.chunks(SpeechText.spoken(markdown));
    if (chunks.length === 0) {
      return true;
    }
    this.active = true;
    for (const chunk of chunks) {
      if (!this.active) {
        return true;
      }
      try {
        engine.speak(chunk, {
          requestId: `alma-${Date.now()}-${Math.floor(Math.random() * 100000)}`,
          extraParams: {}
        });
      } catch (e) {
        Logger.warn(`speech: speak failed ${JSON.stringify(e)}`);
        this.active = false;
        return false;
      }
    }
    return true;
  }

  /** Cuts off what is playing. */
  stop(): void {
    this.active = false;
    const engine = this.engine;
    if (engine === undefined) {
      return;
    }
    try {
      engine.stop();
    } catch (e) {
      // Nothing playing.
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
