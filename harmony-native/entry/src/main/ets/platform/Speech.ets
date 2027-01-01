import { AbilityLifecycleCallback, common, UIAbility } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import hidebug from '@ohos.hidebug';
import { SpeechText } from '../core/speech/SpeechText';
import { ASRDownloads, ASRModels, LocalASREngine, LocalASRSession } from '../core/speech/LocalASR';
import { ChatMessageDto } from '../core/networking/AlmaApi';
import { VoiceAudioCoordinator } from '../core/chat/VoiceNote';
import { resourceText } from '../design/SafeText';
import { SettingsStore } from '../features/settings/SettingsStore';
import { DoubaoDictationSession } from './DoubaoDictation';
import { Logger } from './Logger';

class SpeechAwaitingReply {
  readonly known: Set<string>;
  readonly since: number;

  constructor(known: Set<string>, since: number) {
    this.known = known;
    this.since = since;
  }
}

/** Stops speech reading when its owning ability leaves the foreground. */
class SpeechBackgroundCallback extends AbilityLifecycleCallback {
  private readonly onBackground: () => void;

  constructor(onBackground: () => void) {
    super();
    this.onBackground = onBackground;
  }

  override onAbilityBackground(_ability: UIAbility): void {
    this.onBackground();
  }
}

export class SpeechReply {
  readonly id: string;
  readonly text: string;

  constructor(id: string, text: string) {
    this.id = id;
    this.text = text;
  }
}

/**
 * Tracks the assistant rows that existed when a composer sent a message.
 * This mirrors `VoiceOut.expectReply` / `turnEnded` on iOS and Android, so a
 * stale reply already on screen is never mistaken for the answer to a new
 * send. An unanswered turn may arrive after the completion event, so the
 * expectation stays live for the same 15 minute window as the phone clients.
 */
export class SpeechReplyTracker {
  static readonly shared: SpeechReplyTracker = new SpeechReplyTracker();
  private static readonly REPLY_WINDOW_MS: number = 15 * 60 * 1000;
  private readonly awaiting: Map<string, SpeechAwaitingReply> = new Map<string, SpeechAwaitingReply>();

  expectReply(thread: string, messages: ChatMessageDto[], now: number = Date.now()): void {
    const known = new Set<string>();
    for (const message of messages) {
      if (message.role === 'assistant') known.add(message.id);
    }
    this.awaiting.set(thread, new SpeechAwaitingReply(known, now));
  }

  forgetReply(thread: string): void {
    this.awaiting.delete(thread);
  }

  isAwaitingReply(thread: string): boolean {
    return this.awaiting.has(thread);
  }

  /** Returns newly written assistant text after a turn ends, or undefined. */
  turnEnded(thread: string, messages: ChatMessageDto[], now: number = Date.now()): SpeechReply | undefined {
    const wait = this.awaiting.get(thread);
    if (wait === undefined) return undefined;
    if (now - wait.since >= SpeechReplyTracker.REPLY_WINDOW_MS) {
      this.awaiting.delete(thread);
      return undefined;
    }
    const replies: ChatMessageDto[] = [];
    for (const message of messages) {
      if (message.role !== 'assistant' || wait.known.has(message.id) || message.id.startsWith('optimistic-') ||
        message.isCompactionSummary || message.isHiddenRepeat || message.hasTool || message.attachments.length > 0 ||
        SpeechReplyTracker.isSilentReply(message) || !SpeechText.hasContent(SpeechText.spoken(message.text))) {
        continue;
      }
      replies.push(message);
    }
    // The server can report completion before it delivers the final row. Keep
    // waiting in that case; a later message event calls this again.
    if (replies.length === 0) return undefined;
    this.awaiting.delete(thread);
    const last = replies[replies.length - 1];
    const text = replies.map((message: ChatMessageDto) => message.text).join('\n');
    return new SpeechReply(last.sendKey(), text);
  }

  private static isSilentReply(message: ChatMessageDto): boolean {
    if (message.hasEndResources || message.hasTool || message.attachments.length > 0) return false;
    const text = message.text.trim();
    if (text.length === 0) return false;
    const words = '(?:no output|nothing to report|无输出|無輸出|没有输出|沒有輸出|无内容|出力なし)';
    const bare = new RegExp(`^[\\s"'\\x60*_“”「」『』]*${words}[\\s"'\\x60*_“”「」『』。.]*$`, 'iu');
    const stray = new RegExp(`^[\\s"'\\x60*_“”「」『』]*[(（]\\s*${words}[^()（）\\n]{0,16}[)）][\\s"'\\x60*_“”「」『』。.]*$`, 'iu');
    return bare.test(text) || stray.test(text);
  }
}

/**
 * HarmonyOS speech: on-device dictation into the composer and reading Alma's
 * replies out loud.
 *
 * Port of the intent of `android-native/.../chat/VoiceOut.kt` +
 * `VoiceRecorder.kt` and iOS's `VoiceOut.swift` / `VoiceNoteRecorder.swift`,
 * on HarmonyOS's own Core Speech Kit (`@kit.CoreSpeechKit`):
 *
 *   - dictation: one 16 kHz AudioKit PCM source feeds the selected System,
 *     Alma, local sherpa-onnx, or Doubao recognizer. Alma shows the system
 *     transcript and lets SenseVoice revise it when the model is installed
 *     and the device has enough memory.
 *   - reading: the computer's `/api/tts/generate` audio first, then
 *     `textToSpeech` when the computer voice is unavailable or the user asks
 *     for the phone's voice. Each sentence waits for its clip to finish.
 *
 * Every platform call is guarded: a device without the speech service (the
 * host previewer, and some emulator images) reports unavailable instead of
 * throwing.
 */
export class SpeechPrefs {
  /** Settings → Voice: read Alma's replies aloud (off unless turned on). */
  static readReplies(): boolean {
    return SettingsStore.voiceReadRepliesEnabled();
  }

  /** Settings → Voice: dictate to the composer. */
  static dictationEnabled(): boolean {
    // iOS and Android have no separate dictation enable switch.
    return true;
  }

  /** Settings → Voice Input: Alma, System, Paraformer, SenseVoice, FireRedASR, or Doubao. */
  static dictationEngine(): string {
    return SettingsStore.voiceDictationEngine();
  }

  /** Settings → Voice: use this phone's voice before asking the computer. */
  static phoneFirst(): boolean {
    return SettingsStore.voicePhoneFirstEnabled();
  }
}

export class SpeechResult {
  readonly text: string;
  readonly isFinal: boolean;

  constructor(text: string, isFinal: boolean) {
    this.text = text;
    this.isFinal = isFinal;
  }
}

/** One 16 kHz PCM source can feed the built-in recognizer and local ASR. */
class SpeechPCMInput {
  private readonly capturer: audio.AudioCapturer;
  private readonly onError: () => void;
  private readonly chunks: ArrayBuffer[] = [];
  private readonly waiters: Array<(chunk: ArrayBuffer | undefined) => void> = [];
  private captureEnded: boolean = false;
  private onPCM: ((bytes: Uint8Array) => void) | undefined = undefined;
  private captureTask: Promise<void> | undefined = undefined;
  private closeTask: Promise<void> | undefined = undefined;

  private constructor(capturer: audio.AudioCapturer, onError: () => void) {
    this.capturer = capturer;
    this.onError = onError;
  }

  static async open(onError: () => void): Promise<SpeechPCMInput> {
    const capturer = await audio.createAudioCapturer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      }
    });
    const input = new SpeechPCMInput(capturer, onError);
    try {
      capturer.on('readData', (chunk: ArrayBuffer): void => input.capture(chunk));
      await capturer.start();
      return input;
    } catch (e) {
      try { await capturer.stop(); } catch (_) {}
      try { await capturer.release(); } catch (_) {}
      const error: Error = e instanceof Error ? e : new Error(String(e));
      throw error;
    }
  }

  start(onPCM: (bytes: Uint8Array) => void): void {
    this.onPCM = onPCM;
    if (this.captureTask === undefined) this.captureTask = this.readLoop();
  }

  stop(discard: boolean): Promise<void> {
    if (this.closeTask !== undefined) return this.closeTask;
    this.closeTask = this.close(discard);
    return this.closeTask;
  }

  private async close(discard: boolean): Promise<void> {
    try { await this.capturer.stop(); } catch (_) {}
    if (discard) this.chunks.splice(0, this.chunks.length);
    this.captureEnded = true;
    const waiters = this.waiters.splice(0);
    for (const waiter of waiters) waiter(undefined);
    if (this.captureTask !== undefined) {
      try { await this.captureTask; } catch (_) {}
    }
    try { await this.capturer.release(); } catch (_) {}
  }

  private capture(chunk: ArrayBuffer): void {
    const waiter = this.waiters.shift();
    if (waiter !== undefined) waiter(chunk);
    else this.chunks.push(chunk);
  }

  private nextChunk(): Promise<ArrayBuffer | undefined> {
    const queued = this.chunks.shift();
    if (queued !== undefined) return Promise.resolve(queued);
    if (this.captureEnded) return Promise.resolve(undefined);
    return new Promise<ArrayBuffer | undefined>((resolve: (chunk: ArrayBuffer | undefined) => void) => {
      this.waiters.push(resolve);
    });
  }

  private async readLoop(): Promise<void> {
    try {
      while (true) {
        const chunk = await this.nextChunk();
        if (chunk === undefined) return;
        const bytes = new Uint8Array(chunk);
        const evenLength = bytes.length & ~1;
        if (evenLength > 0) this.onPCM?.(bytes.subarray(0, evenLength));
      }
    } catch (e) {
      if (!this.captureEnded) this.onError();
    }
  }
}

export class SpeechRecognizeSession {
  private static readonly SETTLE_TIMEOUT_MS: number = 3000;
  private static readonly START_TIMEOUT_MS: number = 12000;
  private static readonly ALMA_MIN_MEMORY_KB: number = 5 * 1024 * 1024;
  private static rescoreMemoryGate: number = -1;
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private doubao: DoubaoDictationSession | undefined = undefined;
  private localASR: LocalASRSession | undefined = undefined;
  private pcmInput: SpeechPCMInput | undefined = undefined;
  private sessionId: string = '';
  private selectedEngine: string = 'alma';
  private context: common.Context | undefined = undefined;
  private readonly onPartial: (text: string) => void;
  private readonly onFinal: (text: string) => void;
  private readonly onError: (message: string) => void;
  private latestText: string = '';
  private finished: boolean = false;
  private cancelled: boolean = false;
  private almaRescore: boolean = false;
  private systemFinalText: string = '';
  private localFinalText: string = '';
  private pendingPCM: number[] = [];
  private finalResolve: (() => void) | undefined = undefined;
  private finalReady: Promise<void>;
  private localFinalResolve: (() => void) | undefined = undefined;
  private localFinalReady: Promise<void>;
  private pcmSendQueue: Promise<void> = Promise.resolve();
  private startTask: Promise<boolean> | undefined = undefined;
  private finishTask: Promise<string> | undefined = undefined;
  private errorReported: boolean = false;
  private finishing: boolean = false;
  private inputToken: number | undefined = undefined;

  constructor(onPartial: (text: string) => void, onFinal: (text: string) => void,
    onError: (message: string) => void) {
    this.onPartial = onPartial;
    this.onFinal = onFinal;
    this.onError = onError;
    this.finalReady = new Promise<void>((resolve: () => void) => { this.finalResolve = resolve; });
    this.localFinalReady = new Promise<void>((resolve: () => void) => { this.localFinalResolve = resolve; });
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
  async start(language: string = 'zh-CN', context: Object | undefined = undefined): Promise<boolean> {
    if (this.startTask !== undefined) return this.startTask;
    this.startTask = this.startCore(language, context);
    return this.startTask;
  }

  private async startCore(language: string, context: Object | undefined): Promise<boolean> {
    this.latestText = '';
    this.systemFinalText = '';
    this.localFinalText = '';
    this.finished = false;
    this.cancelled = false;
    this.errorReported = false;
    this.context = context as common.Context | undefined;
    this.selectedEngine = SpeechPrefs.dictationEngine();
    this.inputToken = VoiceAudioCoordinator.startInput((): void => { this.cancel(); });
    let almaLocalReady: Promise<boolean> | undefined = undefined;
    try {
      if (this.selectedEngine === 'doubao') {
        const cloud = new DoubaoDictationSession((text: string, final: boolean): void => {
          this.receiveCloud(text, final);
        }, (message: string): void => { this.reportError(message); });
        this.doubao = cloud;
        const connected = await cloud.start(true);
        if (this.cancelled || !connected) return true;
      } else {
        const localEngine: LocalASREngine | undefined = this.selectedEngine === 'streaming' ? 'paraformer'
          : this.selectedEngine === 'senseVoice' ? 'senseVoice'
          : this.selectedEngine === 'fireRed' ? 'fireRed' : undefined;
        const requiredModels = this.selectedEngine === 'streaming' ? [ASRModels.paraformer, ASRModels.punctuation]
          : this.selectedEngine === 'senseVoice' ? [ASRModels.senseVoice]
          : this.selectedEngine === 'fireRed' ? [ASRModels.fireRed, ASRModels.punctuation] : [];
        const root = this.context?.filesDir ?? '';
        if (localEngine !== undefined) {
          if (root.length === 0) {
            this.reportError(this.unavailableMessage());
            return true;
          }
          const missing = requiredModels.find((model) => !ASRDownloads.isInstalled(root, model));
          if (missing !== undefined) {
            this.reportError(this.modelMissingMessage(missing.title));
            return true;
          }
          if (!await this.startLocal(localEngine, root, false)) return true;
        } else if (this.selectedEngine === 'alma' && root.length > 0) {
          if (ASRDownloads.isInstalled(root, ASRModels.senseVoice) && SpeechRecognizeSession.canRescore()) {
            // Both phone clients open the live microphone while the optional
            // SenseVoice model loads behind it. The PCM source below is the
            // tee: system ASR gets live words, then SenseVoice can revise them.
            almaLocalReady = this.startLocal('senseVoice', root, true);
          } else if (!ASRDownloads.isInstalled(root, ASRModels.senseVoice)) {
            // Alma keeps the phone's live words while SenseVoice downloads,
            // matching both phone clients' first-run behavior.
            ASRDownloads.start(root, ASRModels.senseVoice, true);
          }
          if (this.cancelled) return true;
        }

        const shouldUseSystem = this.selectedEngine === 'system' || this.selectedEngine === 'alma';
        if (shouldUseSystem) {
          try {
            const engine = await this.createSystemEngine(language);
            if (this.cancelled) {
              try { engine.shutdown(); } catch (_) {}
              return true;
            }
            this.engine = engine;
            this.almaRescore = this.selectedEngine === 'alma' && this.localASR !== undefined;
            this.installSystemListener(engine);
            this.sessionId = `alma-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
            engine.startListening({
              sessionId: this.sessionId,
              audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 },
              extraParams: {}
            });
          } catch (e) {
            const failedEngine = this.engine;
            this.engine = undefined;
            this.sessionId = '';
            if (failedEngine !== undefined) {
              try { failedEngine.shutdown(); } catch (_) {}
            }
            if (this.selectedEngine === 'alma' && almaLocalReady !== undefined) {
              Logger.warn(`speech: Alma is using SenseVoice without the system recognizer ${JSON.stringify(e)}`);
              // When the system recognizer is absent, Alma uses SenseVoice
              // alone. Wait for the in-flight load before opening its input.
              const localReady = await almaLocalReady;
              if (!localReady || this.localASR === undefined) {
                if (!this.cancelled) this.reportError(this.unavailableMessage());
                return true;
              }
              this.almaRescore = false;
            } else if (this.selectedEngine === 'alma' && root.length > 0 &&
              ASRDownloads.isInstalled(root, ASRModels.senseVoice)) {
              // If the system recognizer is absent, Alma falls back to the
              // installed local model even when the dual-engine rescore
              // memory threshold was not met.
              const fallbackReady = await this.startLocal('senseVoice', root, true);
              if (!fallbackReady && !this.cancelled) {
                this.reportError(this.unavailableMessage());
                return true;
              }
            } else if (this.selectedEngine === 'alma' && root.length > 0) {
              this.reportError(this.noSystemRecognizerMessage());
              return true;
            } else {
              this.reportError(this.unavailableMessage());
              return true;
            }
          }
        }
        if (this.engine === undefined && this.localASR === undefined) {
          this.reportError(this.unavailableMessage());
          return true;
        }
      }
      if (this.cancelled) return true;
      const input = await SpeechPCMInput.open((): void => { this.reportError(this.unavailableMessage()); });
      if (this.cancelled) {
        void input.stop(true);
        return true;
      }
      this.pcmInput = input;
      input.start((bytes: Uint8Array): void => { this.acceptPCM(bytes); });
      return true;
    } catch (e) {
      Logger.warn(`speech: engine unavailable ${JSON.stringify(e)}`);
      this.reportError(this.unavailableMessage());
      return true;
    }
  }

  private async createSystemEngine(language: string): Promise<speechRecognizer.SpeechRecognitionEngine> {
    // The system recognizer follows the phone language on both mobile clients.
    let recognitionLanguage = language;
    try {
      const systemLocale = i18n.System.getSystemLocaleInstance().toString().replace(/_/g, '-').trim();
      if (systemLocale.length > 0) recognitionLanguage = systemLocale;
    } catch (e) {
      // The caller's language remains the fallback if localization is absent.
    }
    const params: speechRecognizer.CreateEngineParams = {
      language: recognitionLanguage,
      online: 1,
      extraParams: {}
    };
    try {
      return await speechRecognizer.createEngine(params);
    } catch (error) {
      throw error instanceof Error ? error : new Error(String(error));
    }
  }

  private installSystemListener(engine: speechRecognizer.SpeechRecognitionEngine): void {
    engine.setListener({
      onStart: (sessionId: string, eventMessage: string): void => { Logger.info('speech: start'); },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string): void => {},
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        this.receiveSystem(result.result, result.isFinal);
      },
      onComplete: (sessionId: string, eventMessage: string): void => {
        Logger.info('speech: complete');
        this.finalResolve?.();
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string): void => {
        Logger.warn(`speech: error ${errorCode} ${errorMessage}`);
        if (this.cancelled) return;
        if (this.selectedEngine === 'alma' && this.localASR !== undefined) {
          this.almaRescore = false;
          this.systemFinalText = this.latestText;
          const failed = this.engine;
          this.engine = undefined;
          if (failed !== undefined) {
            try { failed.shutdown(); } catch (_) {}
          }
          this.finalResolve?.();
          return;
        }
        this.reportError(errorMessage.length > 0 ? errorMessage : `Speech error ${errorCode}`);
      }
    });
  }

  private async startLocal(engine: LocalASREngine, root: string, optional: boolean): Promise<boolean> {
    let local: LocalASRSession;
    try {
      local = new LocalASRSession(engine, root, (text: string, final: boolean): void => {
        if (this.cancelled) return;
        if (final) {
          this.localFinalText = text;
          this.localFinalResolve?.();
        }
        if (!this.almaRescore) this.updateText(text);
      }, (message: string): void => {
        if (this.cancelled) return;
        if (optional || this.selectedEngine === 'alma') {
          Logger.warn(`speech: optional local ASR unavailable ${message}`);
          if (this.localASR === local) this.localASR = undefined;
          this.almaRescore = false;
          this.localFinalResolve?.();
        } else {
          this.reportError(message);
        }
      });
    } catch (e) {
      if (optional || this.selectedEngine === 'alma') {
        Logger.warn(`speech: optional local ASR could not start ${JSON.stringify(e)}`);
      } else {
        this.reportError(this.unavailableMessage());
      }
      return false;
    }
    this.localASR = local;
    const ready = await SpeechRecognizeSession.withTimeout(
      local.ready().then((): boolean => true).catch((): boolean => false), false,
      SpeechRecognizeSession.START_TIMEOUT_MS);
    if (!ready || this.cancelled) {
      if (this.localASR === local) this.localASR = undefined;
      local.cancel();
      if (optional || this.selectedEngine === 'alma') this.almaRescore = false;
      if (!optional && this.selectedEngine !== 'alma') this.reportError(this.unavailableMessage());
      return false;
    }
    return true;
  }

  private acceptPCM(bytes: Uint8Array): void {
    if (this.cancelled || bytes.length === 0) return;
    const engine = this.engine;
    if (engine !== undefined && this.sessionId.length > 0) {
      for (let index = 0; index < bytes.length; index++) {
        this.pendingPCM.push(bytes[index]);
      }
      while (this.pendingPCM.length >= 1280) {
        try {
          engine.writeAudio(this.sessionId, new Uint8Array(this.pendingPCM.slice(0, 1280)));
        } catch (e) {
          this.reportError(this.unavailableMessage());
          return;
        }
        this.pendingPCM.splice(0, 1280);
      }
    }
    try { this.localASR?.sendPCM(bytes); } catch (e) {
      if (this.selectedEngine === 'alma') {
        Logger.warn(`speech: Alma rescore audio failed ${JSON.stringify(e)}`);
        this.localASR?.cancel();
        this.localASR = undefined;
        this.almaRescore = false;
      } else {
        this.reportError(this.unavailableMessage());
        return;
      }
    }
    const cloud = this.doubao;
    if (cloud !== undefined) {
      const copy = bytes.slice();
      this.pcmSendQueue = this.pcmSendQueue.then(async (): Promise<void> => {
        if (this.cancelled || this.doubao !== cloud) return;
        const sent = await cloud.writeAudio(copy);
        if (!sent && !this.finishing && !this.cancelled) this.reportError(this.unavailableMessage());
      }).catch((e: Object): void => {
        if (!this.cancelled) {
          Logger.warn(`speech: could not send audio to Doubao ${JSON.stringify(e)}`);
          this.reportError(this.unavailableMessage());
        }
      });
    }
  }

  private receiveSystem(text: string, final: boolean): void {
    if (this.cancelled || this.finished) return;
    if (final) this.systemFinalText = text;
    if (this.almaRescore) {
      this.updateText(text);
      if (final) this.finalResolve?.();
      return;
    }
    this.receive(text, final);
  }

  private receiveCloud(text: string, final: boolean): void {
    if (this.cancelled || this.finished) return;
    this.receive(text, final);
  }

  /** Stops microphone input and waits briefly for both recognizers to settle. */
  async finish(): Promise<string> {
    if (this.finishTask !== undefined) return this.finishTask;
    this.finishTask = this.finishCore();
    return this.finishTask;
  }

  private async finishCore(): Promise<string> {
    if (this.startTask !== undefined) await this.startTask;
    if (this.cancelled) return '';
    this.finishing = true;
    const input = this.pcmInput;
    this.pcmInput = undefined;
    if (input !== undefined) await input.stop(false);
    await this.pcmSendQueue;
    const cloud = this.doubao;
    if (cloud !== undefined) {
      try {
        const text = await cloud.finish();
        if (text.length > 0) this.latestText = text;
        this.commitFinal(this.latestText);
        return this.latestText;
      } finally {
        this.doubao = undefined;
        this.releaseInput();
      }
    }
    const engine = this.engine;
    const local = this.localASR;
    const localFinish = local === undefined ? undefined : local.finish();
    if (engine !== undefined) {
      if (this.pendingPCM.length >= 640) {
        const tailLength = this.pendingPCM.length >= 1280 ? 1280 : 640;
        try { engine.writeAudio(this.sessionId, new Uint8Array(this.pendingPCM.slice(0, tailLength))); } catch (_) {}
      }
      this.pendingPCM = [];
    }
    try {
      if (engine !== undefined) {
        try { if (this.sessionId.length > 0) engine.finish(this.sessionId); } catch (_) {}
      }
      const systemWait = engine === undefined ? Promise.resolve()
        : SpeechRecognizeSession.withTimeout(this.finalReady, undefined, SpeechRecognizeSession.SETTLE_TIMEOUT_MS);
      const localWait = localFinish === undefined ? Promise.resolve('')
        : SpeechRecognizeSession.withTimeout(
          Promise.race([localFinish, this.localFinalReady.then((): string => this.localFinalText)]), '',
          SpeechRecognizeSession.SETTLE_TIMEOUT_MS);
      const settled = await Promise.all([systemWait, localWait]);
      const localText = settled[1].trim().length > 0 ? settled[1] : this.localFinalText;
      let finalText = this.latestText;
      if (this.selectedEngine === 'alma' && this.almaRescore) {
        finalText = localText.trim().length > 0 ? localText : (this.systemFinalText.length > 0 ? this.systemFinalText : this.latestText);
      } else if (local !== undefined) {
        finalText = localText.trim().length > 0 ? localText : this.latestText;
      } else if (this.systemFinalText.length > 0) {
        finalText = this.systemFinalText;
      }
      if (local !== undefined && localText.length === 0) local.cancel();
      this.commitFinal(finalText);
      return this.latestText;
    } finally {
      if (engine !== undefined) {
        try { engine.shutdown(); } catch (_) {}
      }
      if (this.engine === engine) this.engine = undefined;
      if (this.localASR === local) this.localASR = undefined;
      this.sessionId = '';
      this.releaseInput();
    }
  }

  /** Stops dictation without waiting for a final result. */
  cancel(): void {
    if (this.cancelled) return;
    this.cancelled = true;
    this.finishing = false;
    const input = this.pcmInput;
    this.pcmInput = undefined;
    if (input !== undefined) void input.stop(true);
    const cloud = this.doubao;
    this.doubao = undefined;
    if (cloud !== undefined) void cloud.cancel();
    const local = this.localASR;
    this.localASR = undefined;
    if (local !== undefined) local.cancel();
    const engine = this.engine;
    this.engine = undefined;
    if (engine !== undefined) {
      try { if (this.sessionId.length > 0) engine.cancel(this.sessionId); } catch (_) {}
      try { engine.shutdown(); } catch (_) {}
    }
    this.sessionId = '';
    this.finalResolve?.();
    this.localFinalResolve?.();
    this.releaseInput();
  }

  isFinished(): boolean {
    return this.finished;
  }

  private receive(text: string, final: boolean): void {
    if (this.cancelled) return;
    if (final) this.finalResolve?.();
    this.updateText(text);
  }

  private updateText(text: string): void {
    if (this.cancelled || this.finished) return;
    this.latestText = text;
    this.onPartial(text);
  }

  private commitFinal(text: string): void {
    if (this.cancelled || this.finished) return;
    this.finished = true;
    this.latestText = text;
    this.onFinal(text);
    this.finalResolve?.();
    this.localFinalResolve?.();
  }

  private reportError(message: string): void {
    if (this.cancelled || this.errorReported) return;
    this.errorReported = true;
    this.onError(message);
    this.cancel();
  }

  private unavailableMessage(): string {
    return resourceText(this.context?.resourceManager, $r('app.string.screen_dictation_unavailable'),
      'Speech recognition is unavailable on this device.');
  }

  private noSystemRecognizerMessage(): string {
    return resourceText(this.context?.resourceManager, $r('app.string.screen_dictation_no_system'),
      "No speech recognizer on this phone. SenseVoice is downloading for Alma's engine.");
  }

  private modelMissingMessage(title: string): string {
    const template = resourceText(this.context?.resourceManager, $r('app.string.screen_dictation_model_missing'),
      'Download the %s model in Settings → Voice Input.');
    return template.replace('%s', title);
  }

  private static canRescore(): boolean {
    if (SpeechRecognizeSession.rescoreMemoryGate >= 0) {
      return SpeechRecognizeSession.rescoreMemoryGate === 1;
    }
    try {
      SpeechRecognizeSession.rescoreMemoryGate = Number(hidebug.getSystemMemInfo().totalMem) >=
        SpeechRecognizeSession.ALMA_MIN_MEMORY_KB ? 1 : 2;
    } catch (_) {
      SpeechRecognizeSession.rescoreMemoryGate = 2;
    }
    return SpeechRecognizeSession.rescoreMemoryGate === 1;
  }

  private static async withTimeout<T>(promise: Promise<T>, fallback: T, milliseconds: number): Promise<T> {
    let timer = 0;
    const timeout = new Promise<T>((resolve: (value: T) => void) => {
      timer = setTimeout((): void => resolve(fallback), milliseconds);
    });
    try {
      return await Promise.race([promise, timeout]);
    } finally {
      clearTimeout(timer);
    }
  }

  private releaseInput(): void {
    const token = this.inputToken;
    this.inputToken = undefined;
    VoiceAudioCoordinator.endInput(token);
  }
}

/** One message being read aloud, sentence by sentence. */
export class SpeechReader {
  private static readonly MAC_COOLDOWN_MS: number = 120000;
  private static macQuietUntil: number = 0;
  private engine: textToSpeech.TextToSpeechEngine | undefined = undefined;
  private engineLanguage: string = '';
  private active: boolean = false;
  private generation: number = 0;
  private player: media.AVPlayer | undefined = undefined;
  private clipDone: ((ok: boolean) => void) | undefined = undefined;
  private ttsRequestId: string = '';
  private ttsDone: ((ok: boolean) => void) | undefined = undefined;
  private readingToken: number | undefined = undefined;
  private lifecycleContext: common.ApplicationContext | undefined = undefined;
  private lifecycleCallback: SpeechBackgroundCallback | undefined = undefined;
  private lifecycleCallbackId: number | undefined = undefined;

  /** Whether the phone has a TTS engine at all (many China-market phones do). */
  async available(): Promise<boolean> {
    try {
      const engine = await this.engineOrCreate();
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
      try { this.engine.shutdown(); } catch (_) {}
      this.engine = undefined;
      this.engineLanguage = '';
    }
    const languages: string[] = [language];
    const genericLanguage = language.split(/[-_]/)[0];
    if (genericLanguage.length > 0 && genericLanguage !== language) languages.push(genericLanguage);
    let lastError: Object | undefined = undefined;
    for (const requestedLanguage of languages) {
      try {
        const params: textToSpeech.CreateEngineParams = {
          language: requestedLanguage,
          person: 0,
          online: 1,
          extraParams: {}
        };
        const engine = await textToSpeech.createEngine(params);
        this.engine = engine;
        this.engineLanguage = requestedLanguage;
        engine.setListener({
          onStart: (requestId: string, response: textToSpeech.StartResponse): void => {
          },
          onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
            if (requestId === this.ttsRequestId) this.finishTts(true);
          },
          onStop: (requestId: string, response: textToSpeech.StopResponse): void => {
            if (requestId === this.ttsRequestId) this.finishTts(false);
          },
          onError: (requestId: string, errorCode: number, errorMessage: string): void => {
            Logger.warn(`speech: tts error ${errorCode} ${errorMessage}`);
            if (requestId === this.ttsRequestId) this.finishTts(false);
          }
        });
        return engine;
      } catch (e) {
        lastError = e as Object;
      }
    }
    if (lastError !== undefined) Logger.warn(`speech: tts unavailable for ${language} ${JSON.stringify(lastError)}`);
    return undefined;
  }

  /**
   * Reads markdown aloud: the markup is stripped by `SpeechText.spoken`, cut
   * into sentence pieces by `SpeechText.chunks`, and each piece spoken in
   * turn. A new call stops what was playing first, as the other clients do
   * when a new reply arrives.
   */
  async speak(markdown: string, context: common.Context | undefined,
    voiceAudio?: (text: string) => Promise<Uint8Array | undefined>, phoneFirst: boolean = false): Promise<boolean> {
    if (context !== undefined) this.watchApplicationLifecycle(context);
    this.stop();
    const chunks = SpeechText.chunks(SpeechText.spoken(markdown));
    if (chunks.length === 0) {
      return true;
    }
    const readingToken = VoiceAudioCoordinator.startReading((): void => { this.stop(); });
    if (readingToken === undefined) return false;
    this.readingToken = readingToken;
    const mine = ++this.generation;
    this.active = true;
    let remoteAvailable = false;
    const remote: Map<number, Promise<Uint8Array | undefined>> = new Map<number, Promise<Uint8Array | undefined>>();
    try {
      // Android checks the phone voice before choosing the computer timeout
      // and falls back to the computer when phone-first was selected but no
      // local voice exists. Creating the engine here is lazy: a successful
      // computer clip still doesn't synthesize any phone speech.
      const phoneAvailable = await this.engineOrCreate(SpeechText.language(chunks.join(' '))) !== undefined;
      if (!this.isCurrent(mine)) return true;
      if (phoneFirst) SpeechReader.forgetMacFailure();
      remoteAvailable = voiceAudio !== undefined && context !== undefined && (!phoneFirst || !phoneAvailable)
        && (!phoneAvailable || Date.now() >= SpeechReader.macQuietUntil);
      const timeoutMs = phoneAvailable ? 12000 : 60000;
      for (let i = 0; i < chunks.length; i++) {
        if (!this.isCurrent(mine)) return true;
        if (remoteAvailable && voiceAudio !== undefined) {
          for (let j = i; j <= Math.min(i + 2, chunks.length - 1); j++) {
            if (!remote.has(j)) remote.set(j, SpeechReader.fetch(voiceAudio, chunks[j], timeoutMs));
          }
        }
        let played = false;
        if (remoteAvailable && context !== undefined) {
          const bytes = await (remote.get(i) ?? Promise.resolve(undefined));
          if (!this.isCurrent(mine)) return true;
          if (bytes !== undefined && bytes.length > 0) {
            played = await this.playClip(bytes, context, mine);
            if (!this.isCurrent(mine)) return true;
          }
          if (!played) {
            SpeechReader.macQuietUntil = Date.now() + SpeechReader.MAC_COOLDOWN_MS;
            remoteAvailable = false;
            remote.clear();
          }
        }
        if (!played && !await this.sayPhone(chunks[i], mine)) {
          if (!this.isCurrent(mine)) return true;
          return false;
        }
      }
      return true;
    } finally {
      if (this.generation === mine) {
        this.active = false;
        this.releaseReading(readingToken);
      }
    }
  }

  static forgetMacFailure(): void {
    SpeechReader.macQuietUntil = 0;
  }

  private static async fetch(source: (text: string) => Promise<Uint8Array | undefined>, text: string,
    timeoutMs: number): Promise<Uint8Array | undefined> {
    try {
      return await Promise.race([
        source(text),
        new Promise<Uint8Array | undefined>((resolve: (value: Uint8Array | undefined) => void) => {
          setTimeout(() => resolve(undefined), timeoutMs);
        })
      ]);
    } catch (e) {
      Logger.warn(`speech: computer voice unavailable ${JSON.stringify(e)}`);
      return undefined;
    }
  }

  private isCurrent(mine: number): boolean {
    return this.active && mine === this.generation;
  }

  private async sayPhone(text: string, mine: number): Promise<boolean> {
    const engine = await this.engineOrCreate(SpeechText.language(text));
    if (engine === undefined || !this.isCurrent(mine)) return false;
    const requestId = `alma-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    this.ttsRequestId = requestId;
    return new Promise<boolean>((resolve: (ok: boolean) => void) => {
      this.ttsDone = resolve;
      try {
        engine.speak(text, { requestId: requestId, extraParams: {} });
      } catch (e) {
        Logger.warn(`speech: speak failed ${JSON.stringify(e)}`);
        this.finishTts(false);
      }
    });
  }

  private finishTts(ok: boolean): void {
    const resolve = this.ttsDone;
    this.ttsDone = undefined;
    this.ttsRequestId = '';
    resolve?.(ok);
  }

  private async playClip(bytes: Uint8Array, context: common.Context, mine: number): Promise<boolean> {
    const folder = `${context.cacheDir}/speech`;
    const path = `${folder}/reply-${Date.now()}-${Math.floor(Math.random() * 100000)}.wav`;
    let file: fileIo.File | undefined = undefined;
    let player: media.AVPlayer | undefined = undefined;
    try {
      if (!fileIo.accessSync(folder)) fileIo.mkdirSync(folder, true);
      file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const body = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      if (fileIo.writeSync(file.fd, body) !== bytes.length) return false;
      fileIo.closeSync(file);
      file = undefined;
      player = await media.createAVPlayer();
      if (!this.isCurrent(mine)) {
        await player.release();
        return false;
      }
      this.player = player;
      const currentPlayer = player;
      const played = await new Promise<boolean>((resolve: (ok: boolean) => void) => {
        let settled = false;
        const finish = (ok: boolean): void => {
          if (settled) return;
          settled = true;
          if (this.clipDone === finish) this.clipDone = undefined;
          resolve(ok);
        };
        this.clipDone = finish;
        currentPlayer.on('stateChange', (state: media.AVPlayerState): void => {
          if (state === 'completed') finish(true);
        });
        currentPlayer.on('audioInterrupt', (event: audio.InterruptEvent): void => {
          if (event.eventType === audio.InterruptType.INTERRUPT_TYPE_BEGIN) this.stop();
        });
        currentPlayer.on('error', (error: Object): void => {
          Logger.warn(`speech: computer voice playback failed ${JSON.stringify(error)}`);
          finish(false);
        });
        currentPlayer.url = `file://${path}`;
        currentPlayer.prepare().then(() => {
          if (!this.isCurrent(mine)) {
            finish(false);
            return;
          }
          currentPlayer.play().catch(() => finish(false));
        }).catch(() => finish(false));
      });
      if (this.player === player) {
        this.player = undefined;
        try { await player.release(); } catch (_) {}
      }
      return played && this.isCurrent(mine);
    } catch (e) {
      Logger.warn(`speech: computer voice playback failed ${JSON.stringify(e)}`);
      if (player !== undefined && this.player === player) {
        this.player = undefined;
        try { await player.release(); } catch (_) {}
      }
      return false;
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_) {}
      }
      try { fileIo.unlinkSync(path); } catch (_) {}
    }
  }

  /** Cuts off what is playing. */
  stop(): void {
    this.generation += 1;
    this.active = false;
    this.releaseReading(this.readingToken);
    const player = this.player;
    this.player = undefined;
    const done = this.clipDone;
    this.clipDone = undefined;
    done?.(false);
    if (player !== undefined) {
      const stoppingPlayer = player;
      stoppingPlayer.stop().then(() => stoppingPlayer.release()).catch(() => {});
    }
    this.finishTts(false);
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

  private releaseReading(token: number | undefined): void {
    if (this.readingToken === token) this.readingToken = undefined;
    VoiceAudioCoordinator.endReading(token);
  }

  /** Releases the engine (leaving the chat screen). */
  release(): void {
    this.stop();
    this.unwatchApplicationLifecycle();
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
    this.engineLanguage = '';
  }

  private watchApplicationLifecycle(context: common.Context): void {
    let applicationContext: common.ApplicationContext;
    try {
      applicationContext = context.getApplicationContext();
    } catch (e) {
      Logger.warn(`speech lifecycle unavailable: ${JSON.stringify(e)}`);
      return;
    }
    if (this.lifecycleContext === applicationContext && this.lifecycleCallbackId !== undefined) return;
    this.unwatchApplicationLifecycle();
    try {
      const callback = new SpeechBackgroundCallback((): void => { this.stop(); });
      this.lifecycleCallbackId = applicationContext.on('abilityLifecycle', callback);
      this.lifecycleContext = applicationContext;
      this.lifecycleCallback = callback;
    } catch (e) {
      Logger.warn(`speech lifecycle registration failed: ${JSON.stringify(e)}`);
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
}
