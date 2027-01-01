import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { fileIo } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { VoiceAudioCoordinator, VoiceAudioLimits, VoiceSend, VoiceWaveform } from '../core/chat/VoiceNote';
import { ASRDownloads, ASRModels, LocalASREngine, LocalASRSession } from '../core/speech/LocalASR';
import { SettingsStore } from '../features/settings/SettingsStore';
import { DoubaoDictationSession } from './DoubaoDictation';
import { Logger } from './Logger';
import voiceNoteEncoder from 'libvoice_note_encoder.so';

/** One captured voice note and its transcript, ready for the chat outbox. */
export class VoiceRecording {
  readonly send: VoiceSend;
  readonly text: string;

  constructor(send: VoiceSend, text: string) {
    this.send = send;
    this.text = text;
  }
}

class VoiceTranscriptBox {
  value: string = '';
}

/**
 * Captures one 16 kHz mono PCM source and feeds the same PCM frames to the
 * selected recognizer. After capture, a background NAPI worker encodes the
 * temporary PCM file as AAC-LC/M4A, matching Android's voice-note format.
 * Keeping one capture source preserves the audio/recognition match; the
 * recording duration remains capped to the prior 25 MiB PCM upload limit.
 */
export class VoiceNoteRecorder {
  private static readonly SAMPLE_RATE: number = VoiceAudioLimits.PCM_SAMPLE_RATE;
  private static readonly BYTES_PER_SAMPLE: number = VoiceAudioLimits.PCM_BYTES_PER_SAMPLE;
  private static readonly CHUNK_BYTES: number = 1280;

  private readonly capturer: audio.AudioCapturer;
  private readonly engine: speechRecognizer.SpeechRecognitionEngine | undefined;
  private readonly doubao: DoubaoDictationSession | undefined;
  private readonly localASR: LocalASRSession | undefined;
  private readonly selectedEngine: string;
  private readonly sessionId: string;
  private readonly file: fileIo.File;
  private readonly pcmPath: string;
  private readonly outputPath: string;
  private readonly onPartial: (text: string) => void;
  private readonly onFinal: (text: string) => void;
  private readonly onError: (message: string) => void;
  private readonly finalText: VoiceTranscriptBox;
  private finalResolver: (() => void) | undefined = undefined;
  private readonly finalReady: Promise<void>;
  private readonly startedAt: number;
  private inputToken: number | undefined = undefined;
  private captureTask: Promise<void> | undefined = undefined;
  private captureChunks: ArrayBuffer[] = [];
  private captureWaiters: Array<((chunk: ArrayBuffer | undefined) => void)> = [];
  private captureEnded: boolean = false;
  private waveSum: number = 0;
  private waveCount: number = 0;
  private levels: number[] = [];
  private pending: number[] = [];
  private pcmBytes: number = 0;
  private transcript: string = '';
  private almaFinalText: string = '';
  private stopped: boolean = false;
  private closing: boolean = false;
  private captureFailed: boolean = false;

  private constructor(capturer: audio.AudioCapturer, engine: speechRecognizer.SpeechRecognitionEngine | undefined,
    doubao: DoubaoDictationSession | undefined, localASR: LocalASRSession | undefined, selectedEngine: string,
    sessionId: string, file: fileIo.File, pcmPath: string, outputPath: string, startedAt: number,
    onPartial: (text: string) => void, onFinal: (text: string) => void, onError: (message: string) => void,
    finalText: VoiceTranscriptBox) {
    this.capturer = capturer;
    this.engine = engine;
    this.doubao = doubao;
    this.localASR = localASR;
    this.selectedEngine = selectedEngine;
    this.sessionId = sessionId;
    this.file = file;
    this.pcmPath = pcmPath;
    this.outputPath = outputPath;
    this.startedAt = startedAt;
    this.onPartial = onPartial;
    this.onFinal = onFinal;
    this.onError = onError;
    this.finalText = finalText;
    this.finalReady = new Promise<void>((resolve: () => void) => { this.finalResolver = resolve; });
  }

  static async start(context: common.Context, onPartial: (text: string) => void,
    onFinal: (text: string) => void, onError: (message: string) => void, language: string = 'zh-CN'):
    Promise<VoiceNoteRecorder | undefined> {
    let capturer: audio.AudioCapturer | undefined = undefined;
    let engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
    let doubao: DoubaoDictationSession | undefined = undefined;
    let localASR: LocalASRSession | undefined = undefined;
    let recording: VoiceNoteRecorder | undefined = undefined;
    let file: fileIo.File | undefined = undefined;
    let pcmPath: string = '';
    let outputPath: string = '';
    try {
      const selectedEngine = SettingsStore.voiceDictationEngine();
      const localEngine: LocalASREngine | undefined = selectedEngine === 'streaming' ? 'paraformer'
        : selectedEngine === 'senseVoice' ? 'senseVoice'
        : selectedEngine === 'fireRed' ? 'fireRed' : undefined;
      const localModels = selectedEngine === 'streaming' ? [ASRModels.paraformer, ASRModels.punctuation]
        : selectedEngine === 'senseVoice' ? [ASRModels.senseVoice]
        : selectedEngine === 'fireRed' ? [ASRModels.fireRed, ASRModels.punctuation] : [];
      if (localEngine !== undefined && !localModels.every((model) => ASRDownloads.isInstalled(context.filesDir, model))) {
        onError('Could not start voice recording.');
        return undefined;
      }
      const access = abilityAccessCtrl.createAtManager();
      const permission = await access.requestPermissionsFromUser(context,
        ['ohos.permission.MICROPHONE'] as Array<Permissions>);
      if (permission.authResults.length > 0 && permission.authResults[0] !== 0) {
        onError('Microphone access is off. Allow it in Settings to record a voice message.');
        return undefined;
      }

      const folder = `${context.filesDir}/voice-notes`;
      if (!fileIo.accessSync(folder)) {
        fileIo.mkdirSync(folder, true);
      }
      const basename = `${folder}/voice-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
      pcmPath = `${basename}.pcm`;
      outputPath = `${basename}.m4a`;
      file = fileIo.openSync(pcmPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);

      capturer = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: {
          source: audio.SourceType.SOURCE_TYPE_VOICE_MESSAGE,
          capturerFlags: 0
        }
      });
      if (selectedEngine === 'doubao') {
        doubao = new DoubaoDictationSession((text: string, isFinal: boolean): void => {
          if (recording === undefined) return;
          recording.finalText.value = text;
          if (isFinal) {
            recording.onFinal(text);
            recording.finalResolver?.();
          } else {
            recording.onPartial(text);
          }
        }, (message: string): void => {
          if (recording === undefined) return;
          recording.onError(message);
          recording.finalResolver?.();
        });
      } else if (selectedEngine === 'system' || selectedEngine === 'alma' || selectedEngine === 'streaming'
        || selectedEngine === 'senseVoice' || selectedEngine === 'fireRed') {
        // The built-in recognizer follows the phone's language on iOS and
        // Android. Keep the UI language only as a fallback if Harmony's
        // localization service is unavailable, as in SpeechRecognizeSession.
        if (selectedEngine === 'system' || selectedEngine === 'alma') {
          let recognitionLanguage = language;
          try {
            const systemLocale = i18n.System.getSystemLocaleInstance().toString().replace(/_/g, '-').trim();
            if (systemLocale.length > 0) recognitionLanguage = systemLocale;
          } catch (e) {
            // Some preview/runtime images have no localization service.
          }
          engine = await speechRecognizer.createEngine({ language: recognitionLanguage, online: 1, extraParams: {} });
        }
        let localSelected: LocalASREngine | undefined = localEngine;
        if (selectedEngine === 'alma' && ASRDownloads.isInstalled(context.filesDir, ASRModels.senseVoice)) {
          localSelected = 'senseVoice';
        } else if (selectedEngine === 'alma') {
          // Alma keeps the system recognizer live while SenseVoice is absent.
          // Prefetch it only on an unmetered connection; a failed quiet fetch
          // stays missing so the next dictation can try again.
          ASRDownloads.start(context.filesDir, ASRModels.senseVoice, true);
        }
        if (localSelected !== undefined) {
          try {
            localASR = new LocalASRSession(localSelected, context.filesDir,
              (text: string, isFinal: boolean): void => {
                const active = recording;
                if (active === undefined) return;
                if (selectedEngine === 'alma') {
                  if (isFinal) active.almaFinalText = text;
                  return;
                }
                active.finalText.value = text;
                if (isFinal) {
                  active.onFinal(text);
                  active.finalResolver?.();
                } else {
                  active.onPartial(text);
                }
              }, (message: string): void => {
                const active = recording;
                if (selectedEngine === 'alma') {
                  Logger.warn(`voice note SenseVoice failed: ${message}`);
                  return;
                }
                if (active !== undefined) {
                  active.onError('Could not start voice recording.');
                  active.finalResolver?.();
                }
              });
            await localASR.ready();
          } catch (e) {
            if (selectedEngine === 'alma') {
              Logger.warn(`voice note Alma SenseVoice unavailable: ${JSON.stringify(e)}`);
              localASR = undefined;
            } else {
              const error: Error = e instanceof Error ? e : new Error(String(e));
              throw error;
            }
          }
        }
      } else {
        engine = await speechRecognizer.createEngine({ language: language, online: 1, extraParams: {} });
      }
      const sessionId = `alma-voice-${Date.now()}`;
      const transcript = new VoiceTranscriptBox();
      recording = new VoiceNoteRecorder(capturer, engine, doubao, localASR, selectedEngine, sessionId, file, pcmPath,
        outputPath, Date.now(), onPartial, onFinal, onError, transcript);
      recording.inputToken = VoiceAudioCoordinator.startInput((): void => {
        const active = recording;
        if (active !== undefined) void active.cancel();
      });
      if (engine !== undefined) {
        engine.setListener({
          onStart: (id: string, message: string): void => { Logger.info('voice note: recognition started'); },
          onEvent: (id: string, code: number, message: string): void => {},
          onResult: (id: string, result: speechRecognizer.SpeechRecognitionResult): void => {
            const active = recording;
            if (active === undefined) return;
            if (result.isFinal) {
              active.finalText.value = result.result;
              active.onFinal(result.result);
              active.finalResolver?.();
            } else {
              active.finalText.value = result.result;
              active.onPartial(result.result);
            }
          },
          onComplete: (id: string, message: string): void => { recording?.finalResolver?.(); },
          onError: (id: string, code: number, message: string): void => {
            Logger.warn(`voice note recognition failed: ${code} ${message}`);
            recording?.onError(message.length > 0 ? message : `Speech error ${code}`);
            recording?.finalResolver?.();
          }
        });
        engine.startListening({
          sessionId: sessionId,
          audioInfo: { audioType: 'pcm', sampleRate: VoiceNoteRecorder.SAMPLE_RATE, soundChannel: 1, sampleBit: 16 },
          extraParams: {}
        });
      } else if (doubao !== undefined) {
        const connected = await doubao.start(true);
        if (!connected) {
          try { await capturer.release(); } catch (_) {}
          try { fileIo.closeSync(file); } catch (_) {}
          try { fileIo.unlinkSync(pcmPath); } catch (_) {}
          recording.releaseInput();
          return undefined;
        }
      }
      if (recording.closing) return undefined;
      await capturer.start();
      if (recording.closing) return undefined;
      recording.captureTask = recording.readLoop();
      return recording;
    } catch (e) {
      Logger.warn(`voice note could not start: ${JSON.stringify(e)}`);
      try { if (capturer !== undefined) await capturer.release(); } catch (_) {}
      try { if (engine !== undefined) engine.shutdown(); } catch (_) {}
      try { if (doubao !== undefined) await doubao.cancel(); } catch (_) {}
      try { if (localASR !== undefined) localASR.cancel(); } catch (_) {}
      try { if (file !== undefined) fileIo.closeSync(file); } catch (_) {}
      VoiceAudioCoordinator.endInput(recording?.inputToken);
      if (pcmPath.length > 0) {
        try { fileIo.unlinkSync(pcmPath); } catch (_) {}
      }
      if (outputPath.length > 0) {
        try { fileIo.unlinkSync(outputPath); } catch (_) {}
      }
      onError('Could not start voice recording.');
      return undefined;
    }
  }

  elapsedMs(): number {
    return this.stopped ? this.pcmBytes / (VoiceNoteRecorder.SAMPLE_RATE * VoiceNoteRecorder.BYTES_PER_SAMPLE) * 1000
      : Date.now() - this.startedAt;
  }

  waveform(): number[] {
    const current = this.levels.slice();
    if (this.waveCount >= 400) {
      current.push(VoiceWaveform.level(Math.sqrt(this.waveSum / this.waveCount)));
    }
    return VoiceWaveform.normalized(VoiceWaveform.downsample(current, 64));
  }

  async finish(): Promise<VoiceRecording | undefined> {
    if (this.closing) {
      return undefined;
    }
    this.closing = true;
    this.stopped = true;
    try { await this.capturer.stop(); } catch (_) {}
    if (this.captureTask !== undefined) {
      try { await this.captureTask; } catch (_) {}
    }
    // Feed the final full recognition chunk before ending the engine session.
    if (this.pending.length >= 640) {
      const length = this.pending.length >= 1280 ? 1280 : 640;
      try {
        this.engine?.writeAudio(this.sessionId, new Uint8Array(this.pending.slice(0, length)));
      } catch (_) {
      }
    }
    const localFinished = this.localASR?.finish();
    if (this.engine !== undefined) {
      try { this.engine.finish(this.sessionId); } catch (_) {}
      await Promise.race([this.finalReady, new Promise<void>((resolve: () => void) => { setTimeout(resolve, 900); })]);
      try { this.engine.shutdown(); } catch (_) {}
    } else if (this.doubao !== undefined) {
      this.finalText.value = await this.doubao.finish();
    }
    if (localFinished !== undefined) {
      let timeoutId: number | undefined = undefined;
      let timedOut = false;
      const timed = new Promise<string>((resolve: (text: string) => void) => {
        timeoutId = setTimeout((): void => {
          timedOut = true;
          resolve('');
        }, 3000);
      });
      let localText = '';
      try { localText = await Promise.race([localFinished, timed]); } catch (_) {}
      if (timeoutId !== undefined) clearTimeout(timeoutId);
      if (timedOut) this.localASR?.cancel();
      if (this.selectedEngine === 'alma') {
        const rescored = localText.trim().length > 0 ? localText : this.almaFinalText;
        if (rescored.trim().length > 0 && rescored !== this.finalText.value) {
          this.finalText.value = rescored;
          this.onFinal(rescored);
        }
      }
    }
    const wave = this.waveform();
    const dataBytes = this.pcmBytes;
    let pcmClosed = false;
    try {
      fileIo.fsyncSync(this.file.fd);
      fileIo.closeSync(this.file);
      pcmClosed = true;
    } catch (e) {
      Logger.warn(`voice note PCM close failed: ${JSON.stringify(e)}`);
    } finally {
      try { fileIo.closeSync(this.file); } catch (_) {}
      try { await this.capturer.release(); } catch (_) {}
    }
    this.releaseInput();
    if (this.captureFailed || !pcmClosed || dataBytes <= 0) {
      try { fileIo.unlinkSync(this.pcmPath); } catch (_) {}
      return undefined;
    }
    const durationMs = Math.min(VoiceAudioLimits.MAX_PCM_WAV_DURATION_MS, Math.floor(dataBytes * 1000 /
      (VoiceNoteRecorder.SAMPLE_RATE * VoiceNoteRecorder.BYTES_PER_SAMPLE)));
    if (dataBytes > VoiceAudioLimits.MAX_PCM_WAV_DATA_BYTES) {
      try { fileIo.unlinkSync(this.pcmPath); } catch (_) {}
      return undefined;
    }
    let finalPath = this.outputPath;
    let mediaType = 'audio/mp4';
    let encoded = false;
    try {
      encoded = await voiceNoteEncoder.encodePcmFile(this.pcmPath, this.outputPath, VoiceAudioLimits.AAC_TARGET_BIT_RATE);
    } catch (e) {
      Logger.warn(`voice note AAC encoding failed: ${JSON.stringify(e)}`);
    }
    if (!encoded) {
      // Keep the pre-migration WAV path on API levels without the synchronous
      // AVCodec buffer API and when no AAC encoder is available.
      try { fileIo.unlinkSync(this.outputPath); } catch (_) {}
      finalPath = `${this.pcmPath.substring(0, this.pcmPath.length - 4)}.wav`;
      if (!VoiceNoteRecorder.writePcmAsWav(this.pcmPath, finalPath, dataBytes)) {
        try { fileIo.unlinkSync(this.pcmPath); } catch (_) {}
        try { fileIo.unlinkSync(finalPath); } catch (_) {}
        return undefined;
      }
      mediaType = 'audio/wav';
    }
    try {
      fileIo.unlinkSync(this.pcmPath);
    } catch (_) {
    }
    try {
      const encodedBytes = fileIo.statSync(finalPath).size;
      if (encodedBytes <= 0 || encodedBytes > VoiceAudioLimits.MAX_UPLOAD_BYTES) {
        fileIo.unlinkSync(finalPath);
        return undefined;
      }
    } catch (e) {
      Logger.warn(`voice note output unavailable: ${JSON.stringify(e)}`);
      try { fileIo.unlinkSync(finalPath); } catch (_) {}
      return undefined;
    }
    return new VoiceRecording(new VoiceSend(finalPath, durationMs, wave, undefined, mediaType), this.finalText.value);
  }

  private static writePcmAsWav(pcmPath: string, wavPath: string, dataBytes: number): boolean {
    let input: fileIo.File | undefined = undefined;
    let output: fileIo.File | undefined = undefined;
    try {
      input = fileIo.openSync(pcmPath, fileIo.OpenMode.READ_ONLY);
      output = fileIo.openSync(wavPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const header = VoiceNoteRecorder.wavHeader(dataBytes);
      if (fileIo.writeSync(output.fd, header.buffer) !== header.length) {
        throw new Error('Incomplete WAV header write');
      }
      let remaining = dataBytes;
      const chunkSize = 64 * 1024;
      while (remaining > 0) {
        const capacity = Math.min(chunkSize, remaining);
        const buffer = new ArrayBuffer(capacity);
        const read = fileIo.readSync(input.fd, buffer);
        if (read <= 0 || fileIo.writeSync(output.fd, buffer.slice(0, read)) !== read) {
          throw new Error('Incomplete WAV audio write');
        }
        remaining -= read;
      }
      fileIo.fsyncSync(output.fd);
      return true;
    } catch (e) {
      Logger.warn(`voice note WAV fallback failed: ${JSON.stringify(e)}`);
      return false;
    } finally {
      if (input !== undefined) {
        try { fileIo.closeSync(input); } catch (_) {}
      }
      if (output !== undefined) {
        try { fileIo.closeSync(output); } catch (_) {}
      }
    }
  }

  private static wavHeader(dataBytes: number): Uint8Array {
    const header = new ArrayBuffer(44);
    const view = new DataView(header);
    const writeText = (offset: number, text: string): void => {
      for (let i = 0; i < text.length; i++) view.setUint8(offset + i, text.charCodeAt(i));
    };
    writeText(0, 'RIFF');
    view.setUint32(4, 36 + dataBytes, true);
    writeText(8, 'WAVE');
    writeText(12, 'fmt ');
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, VoiceNoteRecorder.SAMPLE_RATE, true);
    view.setUint32(28, VoiceNoteRecorder.SAMPLE_RATE * VoiceNoteRecorder.BYTES_PER_SAMPLE, true);
    view.setUint16(32, VoiceNoteRecorder.BYTES_PER_SAMPLE, true);
    view.setUint16(34, 16, true);
    writeText(36, 'data');
    view.setUint32(40, dataBytes, true);
    return new Uint8Array(header);
  }

  async cancel(): Promise<void> {
    if (this.closing) {
      return;
    }
    this.closing = true;
    this.stopped = true;
    try { await this.capturer.stop(); } catch (_) {}
    if (this.captureTask !== undefined) {
      try { await this.captureTask; } catch (_) {}
    }
    if (this.engine !== undefined) {
      try { this.engine.cancel(this.sessionId); } catch (_) {}
      try { this.engine.shutdown(); } catch (_) {}
    }
    if (this.localASR !== undefined) {
      try { this.localASR.cancel(); } catch (_) {}
    }
    if (this.doubao !== undefined) {
      try { await this.doubao.cancel(); } catch (_) {}
    }
    try { fileIo.closeSync(this.file); } catch (_) {}
    try { await this.capturer.release(); } catch (_) {}
    try { fileIo.unlinkSync(this.pcmPath); } catch (_) {}
    try { fileIo.unlinkSync(this.outputPath); } catch (_) {}
    this.releaseInput();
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
    try {
      try {
        this.capturer.on('readData', (chunk: ArrayBuffer): void => this.onCaptureData(chunk));
      } catch (e) {
        throw new Error('Could not listen to the microphone.');
      }
      while (!this.stopped) {
        const buffer = await this.nextCaptureChunk();
        if (buffer === undefined) break;
        if (this.stopped || buffer.byteLength === 0) {
          continue;
        }
        const bytes = new Uint8Array(buffer);
        const remaining = VoiceAudioLimits.MAX_PCM_WAV_DATA_BYTES - this.pcmBytes;
        if (remaining <= 0) {
          this.stopped = true;
          try { await this.capturer.stop(); } catch (_) {}
          return;
        }
        const acceptedLength = Math.min(bytes.length, remaining) & ~1;
        if (acceptedLength <= 0) {
          this.stopped = true;
          try { await this.capturer.stop(); } catch (_) {}
          return;
        }
        const captured = bytes.subarray(0, acceptedLength);
        const capturedBody = captured.buffer.slice(captured.byteOffset, captured.byteOffset + captured.byteLength);
        try {
          if (fileIo.writeSync(this.file.fd, capturedBody) !== captured.length) {
            throw new Error('Incomplete voice note audio write');
          }
        } catch (e) {
          throw new Error('Could not save the voice note audio.');
        }
        this.pcmBytes += captured.length;
        this.measure(captured);
        if (this.engine !== undefined) {
          this.pending.push(...captured);
          while (this.pending.length >= 1280) {
            try {
              this.engine.writeAudio(this.sessionId, new Uint8Array(this.pending.slice(0, 1280)));
            } catch (e) {
              throw new Error('Could not send audio to speech recognition.');
            }
            this.pending.splice(0, 1280);
          }
        }
        if (this.localASR !== undefined) {
          try {
            this.localASR.sendPCM(captured);
          } catch (e) {
            throw new Error('Could not send audio to speech recognition.');
          }
        }
        if (this.doubao !== undefined && !await this.doubao.writeAudio(captured)) {
          this.stopped = true;
          try { await this.capturer.stop(); } catch (_) {}
          return;
        }
        if (acceptedLength < bytes.length || this.pcmBytes >= VoiceAudioLimits.MAX_PCM_WAV_DATA_BYTES) {
          this.stopped = true;
          try { await this.capturer.stop(); } catch (_) {}
          return;
        }
      }
    } catch (e) {
        this.captureFailed = true;
        if (!this.stopped) {
          Logger.warn(`voice note capture stopped: ${JSON.stringify(e)}`);
          this.onError('Voice recording was interrupted.');
        }
    } finally {
      this.captureEnded = true;
      while (this.captureWaiters.length > 0) this.captureWaiters.shift()?.(undefined);
    }
  }

  private releaseInput(): void {
    const token = this.inputToken;
    this.inputToken = undefined;
    VoiceAudioCoordinator.endInput(token);
  }

  private measure(bytes: Uint8Array): void {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const samples = Math.floor(bytes.length / 2);
    for (let i = 0; i < samples; i++) {
      const sample = view.getInt16(i * 2, true) / 32768;
      this.waveSum += sample * sample;
      this.waveCount += 1;
      if (this.waveCount >= 800) {
        this.levels.push(VoiceWaveform.level(Math.sqrt(this.waveSum / this.waveCount)));
        this.waveSum = 0;
        this.waveCount = 0;
      }
    }
  }

}
