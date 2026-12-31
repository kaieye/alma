import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { fileIo } from '@kit.CoreFileKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { util } from '@kit.ArkTS';
import { Logger } from './Logger';
import { SpeechRecognizeSession } from './Speech';

export class VoiceRecording {
  readonly path: string;
  readonly transcript: string;
  readonly durationMs: number;
  readonly waveform: number[];

  constructor(path: string, transcript: string, durationMs: number, waveform: number[]) {
    this.path = path;
    this.transcript = transcript;
    this.durationMs = durationMs;
    this.waveform = waveform;
  }
}

/** Captures the same PCM stream used for on-device speech recognition. */
export class VoiceNoteRecorder {
  private static readonly RATE: number = 16000;
  private static readonly WAVE_WINDOW: number = 800;
  private readonly context: common.UIAbilityContext | undefined;
  private readonly onTranscript: (text: string) => void;
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private capturer: audio.AudioCapturer | undefined = undefined;
  private file: fileIo.File | undefined = undefined;
  private filePath: string = '';
  private pcmPath: string = '';
  private sessionId: string = '';
  private active: boolean = false;
  private samples: number = 0;
  private waveformLevels: number[] = [];
  private waveformEnergy: number = 0;
  private waveformSamples: number = 0;
  private transcript: string = '';
  private recognitionError: string = '';
  private recognitionDone: Promise<string> | undefined = undefined;
  private resolveRecognition: ((text: string) => void) | undefined = undefined;
  private asrCarry: Uint8Array = new Uint8Array(0);
  private readonly readListener: (data: ArrayBuffer) => void = (data: ArrayBuffer): void => {
    this.onAudio(data);
  };

  constructor(context: common.UIAbilityContext | undefined, onTranscript: (text: string) => void) {
    this.context = context;
    this.onTranscript = onTranscript;
  }

  async start(): Promise<boolean> {
    if (!(await SpeechRecognizeSession.ensureMicrophone(this.context))) {
      this.recognitionError = 'Microphone access is off. Allow it in Settings to dictate.';
      return false;
    }
    if (this.context === undefined) {
      this.recognitionError = 'Voice recording is unavailable in this preview.';
      return false;
    }
    try {
      const directory = `${this.context.filesDir}/voice-notes`;
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory, true);
      }
      this.filePath = `${directory}/voice-${util.generateRandomUUID()}.wav`;
      this.pcmPath = `${this.filePath}.pcm`;
      this.file = fileIo.openSync(this.pcmPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);

      this.sessionId = `alma-voice-${Date.now()}`;
      const params: speechRecognizer.CreateEngineParams = {
        language: 'zh-CN',
        online: 1,
        extraParams: {}
      };
      this.engine = await speechRecognizer.createEngine(params);
      this.recognitionDone = new Promise<string>((resolve: (text: string) => void) => {
        this.resolveRecognition = resolve;
      });
      this.engine.setListener({
        onStart: (): void => {},
        onEvent: (): void => {},
        onResult: (_id: string, result: speechRecognizer.SpeechRecognitionResult): void => {
          this.transcript = result.result;
          this.onTranscript(this.transcript);
        },
        onComplete: (): void => { this.resolveRecognition?.(this.transcript); },
        onError: (_id: string, code: number, message: string): void => {
          this.recognitionError = message.length > 0 ? message : `Speech error ${code}`;
          this.resolveRecognition?.(this.transcript);
        }
      });
      this.engine.startListening({
        sessionId: this.sessionId,
        audioInfo: { audioType: 'pcm', sampleRate: VoiceNoteRecorder.RATE, soundChannel: 1, sampleBit: 16 },
        extraParams: { recognitionMode: 1, locate: 'CN', recognizerMode: 'short' }
      });

      this.capturer = await audio.createAudioCapturer({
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
      this.capturer.on('readData', this.readListener);
      this.active = true;
      await this.capturer.start();
      return true;
    } catch (e) {
      Logger.warn(`voice: recorder could not start ${JSON.stringify(e)}`);
      await this.releaseCapture();
      this.closeAndDelete();
      this.recognitionError = 'Speech recognition is unavailable on this device.';
      return false;
    }
  }

  async finish(): Promise<VoiceRecording | undefined> {
    if (this.file === undefined) {
      return undefined;
    }
    this.active = false;
    await this.releaseCapture();
    try {
      if (this.asrCarry.byteLength >= 640) {
        this.engine?.writeAudio(this.sessionId, this.asrCarry.slice(0, 640));
      }
      this.asrCarry = new Uint8Array(0);
      this.engine?.finish(this.sessionId);
    } catch (e) {
      Logger.warn('voice: recognition finish failed');
    }
    const transcript = await this.waitForRecognition();
    try {
      this.engine?.shutdown();
    } catch (e) {
      Logger.warn('voice: speech engine release failed');
    }
    this.engine = undefined;
    const recorded = this.samples * 2;
    this.closeFile();
    if (recorded <= 0 || !this.finalizeWav(recorded)) {
      this.closeAndDelete();
      return undefined;
    }
    this.removePcmFile();
    return new VoiceRecording(this.filePath, transcript.trim(),
      Math.floor(this.samples * 1000 / VoiceNoteRecorder.RATE), this.waveform());
  }

  async cancel(): Promise<void> {
    this.active = false;
    await this.releaseCapture();
    try {
      this.engine?.cancel(this.sessionId);
      this.engine?.shutdown();
    } catch (e) {
      Logger.warn('voice: cancel failed');
    }
    this.engine = undefined;
    this.closeAndDelete();
  }

  errorMessage(): string {
    return this.recognitionError;
  }

  private onAudio(data: ArrayBuffer): void {
    if (!this.active || this.file === undefined || data.byteLength === 0) {
      return;
    }
    try {
      const buffer = new Uint8Array(data);
      const written = fileIo.writeSync(this.file.fd, data);
      if (written !== data.byteLength) {
        throw new Error('Incomplete voice recording write');
      }
      this.samples += Math.floor(buffer.byteLength / 2);
      this.measure(buffer);
      this.recognize(buffer);
    } catch (e) {
      this.recognitionError = 'Voice recording stopped because audio could not be saved.';
      Logger.warn(`voice: capture write failed ${JSON.stringify(e)}`);
      this.active = false;
    }
  }

  private recognize(data: Uint8Array): void {
    const engine = this.engine;
    if (engine === undefined) {
      return;
    }
    const merged = new Uint8Array(this.asrCarry.byteLength + data.byteLength);
    merged.set(this.asrCarry);
    merged.set(data, this.asrCarry.byteLength);
    const chunkSize = 1280;
    const completeLength = Math.floor(merged.byteLength / chunkSize) * chunkSize;
    for (let offset = 0; offset < completeLength; offset += chunkSize) {
      engine.writeAudio(this.sessionId, merged.slice(offset, offset + chunkSize));
    }
    this.asrCarry = merged.slice(completeLength);
  }

  private measure(data: Uint8Array): void {
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    const completeLength = data.byteLength - (data.byteLength % 2);
    for (let offset = 0; offset < completeLength; offset += 2) {
      const sample = view.getInt16(offset, true) / 32768;
      this.waveformEnergy += sample * sample;
      this.waveformSamples += 1;
      if (this.waveformSamples === VoiceNoteRecorder.WAVE_WINDOW) {
        this.flushWaveform();
      }
    }
  }

  private flushWaveform(): void {
    const rms = Math.sqrt(this.waveformEnergy / Math.max(1, this.waveformSamples));
    const decibels = rms <= 0 ? -45 : 20 * Math.log10(rms);
    this.waveformLevels.push(Math.min(1, Math.max(0, (decibels + 45) / 35)));
    this.waveformEnergy = 0;
    this.waveformSamples = 0;
  }

  private waveform(): number[] {
    if (this.waveformSamples >= VoiceNoteRecorder.WAVE_WINDOW / 4) {
      this.flushWaveform();
    }
    if (this.waveformLevels.length <= 64) {
      return this.waveformLevels.slice();
    }
    const out: number[] = [];
    for (let index = 0; index < 64; index++) {
      const start = Math.floor(index * this.waveformLevels.length / 64);
      const end = Math.max(start + 1, Math.floor((index + 1) * this.waveformLevels.length / 64));
      let peak = 0;
      for (let i = start; i < Math.min(end, this.waveformLevels.length); i++) {
        peak = Math.max(peak, this.waveformLevels[i]);
      }
      out.push(peak);
    }
    const highest = Math.max(...out);
    return highest <= 0.02 ? out.map(() => 0) : out.map((level: number) => level / highest);
  }

  private async waitForRecognition(): Promise<string> {
    const result = this.recognitionDone;
    if (result === undefined) {
      return this.transcript;
    }
    let timer = -1;
    const fallback = new Promise<string>((resolve: (text: string) => void) => {
      timer = setTimeout(() => resolve(this.transcript), 2000);
    });
    const text = await Promise.race([result, fallback]);
    if (timer !== -1) {
      clearTimeout(timer);
    }
    return text;
  }

  private wavHeader(dataLength: number): ArrayBuffer {
    const header = new ArrayBuffer(44);
    const bytes = new Uint8Array(header);
    bytes.set([82, 73, 70, 70], 0);
    bytes.set([87, 65, 86, 69], 8);
    bytes.set([102, 109, 116, 32], 12);
    bytes.set([100, 97, 116, 97], 36);
    const view = new DataView(header);
    view.setUint32(4, dataLength + 36, true);
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, VoiceNoteRecorder.RATE, true);
    view.setUint32(28, VoiceNoteRecorder.RATE * 2, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    view.setUint32(40, dataLength, true);
    return header;
  }

  private finalizeWav(dataLength: number): boolean {
    let source: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(this.pcmPath, fileIo.OpenMode.READ_ONLY);
      target = fileIo.openSync(this.filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const header = this.wavHeader(dataLength);
      if (fileIo.writeSync(target.fd, header) !== header.byteLength) {
        throw new Error('Incomplete WAV header write');
      }
      let remaining = dataLength;
      while (remaining > 0) {
        const buffer = new ArrayBuffer(Math.min(64 * 1024, remaining));
        const read = fileIo.readSync(source.fd, buffer);
        if (read <= 0) {
          throw new Error('Incomplete PCM recording');
        }
        if (fileIo.writeSync(target.fd, read === buffer.byteLength ? buffer : buffer.slice(0, read)) !== read) {
          throw new Error('Incomplete WAV audio write');
        }
        remaining -= read;
      }
      fileIo.fsyncSync(target.fd);
      return true;
    } catch (e) {
      Logger.warn(`voice: WAV finalization failed ${JSON.stringify(e)}`);
      return false;
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (e) {
          Logger.warn('voice: PCM file close failed');
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (e) {
          Logger.warn('voice: WAV file close failed');
        }
      }
    }
  }

  private removePcmFile(): void {
    if (this.pcmPath.length === 0) {
      return;
    }
    try {
      if (fileIo.accessSync(this.pcmPath)) {
        fileIo.unlinkSync(this.pcmPath);
      }
    } catch (e) {
      Logger.warn('voice: PCM file cleanup failed');
    }
    this.pcmPath = '';
  }

  private async releaseCapture(): Promise<void> {
    const capturer = this.capturer;
    this.capturer = undefined;
    if (capturer === undefined) {
      return;
    }
    try {
      capturer.off('readData', this.readListener);
      if (capturer.state === audio.AudioState.STATE_RUNNING) {
        await capturer.stop();
      }
    } catch (e) {
      Logger.warn('voice: capture stop failed');
    }
    try {
      await capturer.release();
    } catch (e) {
      Logger.warn('voice: capture release failed');
    }
  }

  private closeFile(): void {
    const file = this.file;
    this.file = undefined;
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        Logger.warn('voice: file close failed');
      }
    }
  }

  private closeAndDelete(): void {
    this.closeFile();
    if (this.filePath.length > 0) {
      try {
        if (fileIo.accessSync(this.filePath)) {
          fileIo.unlinkSync(this.filePath);
        }
      } catch (e) {
        Logger.warn('voice: incomplete recording cleanup failed');
      }
      this.filePath = '';
    }
    this.removePcmFile();
  }
}
