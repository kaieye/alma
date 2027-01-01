/** A voice capsule stored in a message's `metadata.voice`. */
export class VoiceAudioLimits {
  /** The host's POST /api/voice-notes raw-body limit. */
  static readonly MAX_UPLOAD_BYTES: number = 25 * 1024 * 1024;
  static readonly WAV_HEADER_BYTES: number = 44;
  static readonly PCM_SAMPLE_RATE: number = 16000;
  static readonly PCM_BYTES_PER_SAMPLE: number = 2;
  /** Target rate for the AAC-LC encoder, matching Android VoiceRecorder. */
  static readonly AAC_TARGET_BIT_RATE: number = 32000;
  static readonly MAX_PCM_WAV_DATA_BYTES: number = VoiceAudioLimits.MAX_UPLOAD_BYTES - VoiceAudioLimits.WAV_HEADER_BYTES;
  static readonly MAX_PCM_WAV_DURATION_MS: number = Math.floor(
    VoiceAudioLimits.MAX_PCM_WAV_DATA_BYTES * 1000 /
    (VoiceAudioLimits.PCM_SAMPLE_RATE * VoiceAudioLimits.PCM_BYTES_PER_SAMPLE));
}

/**
 * Keeps microphone input, reply reading, and voice-capsule playback mutually
 * exclusive across chat surfaces, matching the phone clients' audio policy.
 */
export class VoiceAudioCoordinator {
  private static nextToken: number = 1;
  private static readonly inputs: Map<number, () => void> = new Map<number, () => void>();
  private static readonly readers: Map<number, () => void> = new Map<number, () => void>();
  private static readonly playbacks: Map<number, () => void> = new Map<number, () => void>();

  /** A new microphone session stops any audio that is being played. */
  static startInput(stop: () => void): number {
    VoiceAudioCoordinator.stopReaders();
    VoiceAudioCoordinator.stopPlaybacks();
    return VoiceAudioCoordinator.add(VoiceAudioCoordinator.inputs, stop);
  }

  /** Read-aloud stops a voice capsule, then refuses to take an active mic. */
  static startReading(stop: () => void): number | undefined {
    VoiceAudioCoordinator.stopPlaybacks();
    if (VoiceAudioCoordinator.inputs.size > 0) return undefined;
    VoiceAudioCoordinator.stopReaders();
    return VoiceAudioCoordinator.add(VoiceAudioCoordinator.readers, stop);
  }

  /** Voice-note playback refuses an active mic and stops reply reading. */
  static startPlayback(stop: () => void): number | undefined {
    if (VoiceAudioCoordinator.inputs.size > 0) return undefined;
    VoiceAudioCoordinator.stopReaders();
    VoiceAudioCoordinator.stopPlaybacks();
    return VoiceAudioCoordinator.add(VoiceAudioCoordinator.playbacks, stop);
  }

  static endInput(token: number | undefined): void {
    if (token !== undefined) VoiceAudioCoordinator.inputs.delete(token);
  }

  static endReading(token: number | undefined): void {
    if (token !== undefined) VoiceAudioCoordinator.readers.delete(token);
  }

  static endPlayback(token: number | undefined): void {
    if (token !== undefined) VoiceAudioCoordinator.playbacks.delete(token);
  }

  private static add(registry: Map<number, () => void>, stop: () => void): number {
    const token = VoiceAudioCoordinator.nextToken++;
    registry.set(token, stop);
    return token;
  }

  private static stopReaders(): void {
    const stops: Array<() => void> = [];
    for (const stop of VoiceAudioCoordinator.readers.values()) stops.push(stop);
    for (const stop of stops) stop();
  }

  private static stopPlaybacks(): void {
    const stops: Array<() => void> = [];
    for (const stop of VoiceAudioCoordinator.playbacks.values()) stops.push(stop);
    for (const stop of stops) stop();
  }
}

export class VoiceNote {
  static readonly MAX_BARS: number = 64;

  readonly url: string;
  readonly mediaType: string;
  readonly durationMs: number;
  readonly waveform: number[];

  constructor(url: string, mediaType: string = 'audio/mp4', durationMs: number = 0, waveform: number[] = []) {
    this.url = url;
    this.mediaType = mediaType;
    this.durationMs = Math.max(0, Math.floor(durationMs));
    this.waveform = VoiceWaveform.downsample(waveform, VoiceNote.MAX_BARS);
  }

  json(): Record<string, Object> {
    const value: Record<string, Object> = {};
    value['url'] = this.url;
    value['mediaType'] = this.mediaType;
    value['durationMs'] = this.durationMs;
    value['waveform'] = this.waveform;
    return value;
  }

  static from(raw: Object | undefined): VoiceNote | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object') {
      return undefined;
    }
    const row = raw as Record<string, Object>;
    const url = row['url'];
    if (typeof url !== 'string' || url.length === 0 || url.length > 512) {
      return undefined;
    }
    const mediaTypeValue = row['mediaType'];
    const mediaType = typeof mediaTypeValue === 'string' && mediaTypeValue.startsWith('audio/')
      ? mediaTypeValue.toLowerCase().split(';')[0].trim() : 'audio/mp4';
    const duration = row['durationMs'];
    const durationMs = typeof duration === 'number' && Number.isFinite(duration) ? duration : 0;
    const values: number[] = [];
    const waveform = row['waveform'];
    if (Array.isArray(waveform)) {
      const rawValues = waveform as Object[];
      const limit = Math.min(rawValues.length, 4096);
      for (let i = 0; i < limit; i++) {
        const value = rawValues[i];
        if (typeof value === 'number' && Number.isFinite(value)) {
          values.push(Math.max(0, Math.min(1, value)));
        }
      }
    }
    return new VoiceNote(url, mediaType, durationMs, values);
  }

  /** File path for a local pending recording, or undefined for server URLs. */
  localPath(): string | undefined {
    if (this.url.startsWith('file://')) {
      const path = this.url.substring('file://'.length);
      return path.startsWith('/') ? path : undefined;
    }
    return this.url.startsWith('/') && !this.url.startsWith('/api/') ? this.url : undefined;
  }

  static clock(ms: number): string {
    const seconds = Math.max(0, Math.floor(ms / 1000));
    const minute = Math.floor(seconds / 60);
    const second = seconds % 60;
    return `${minute}:${second < 10 ? '0' : ''}${second}`;
  }
}

/** Recording retained with the outbox until the host acknowledges the send. */
export class VoiceSend {
  readonly localPath: string;
  readonly durationMs: number;
  readonly waveform: number[];
  readonly url: string | undefined;
  readonly mediaType: string;

  constructor(localPath: string, durationMs: number, waveform: number[], url?: string, mediaType: string = 'audio/wav') {
    this.localPath = localPath;
    this.durationMs = Math.max(0, Math.floor(durationMs));
    this.waveform = VoiceWaveform.downsample(waveform, VoiceNote.MAX_BARS);
    this.url = url;
    this.mediaType = mediaType;
  }

  get local(): VoiceNote {
    return new VoiceNote(`file://${this.localPath}`, this.mediaType, this.durationMs, this.waveform);
  }

  get server(): VoiceNote | undefined {
    return this.url === undefined || this.url.length === 0
      ? undefined : new VoiceNote(this.url, this.mediaType, this.durationMs, this.waveform);
  }

  withUpload(url: string, mediaType: string): VoiceSend {
    return new VoiceSend(this.localPath, this.durationMs, this.waveform, url, mediaType);
  }

  static from(raw: Object | undefined): VoiceSend | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object') {
      return undefined;
    }
    const row = raw as Record<string, Object>;
    const path = row['localPath'];
    if (typeof path !== 'string' || path.length === 0 || !path.startsWith('/')) {
      return undefined;
    }
    const fields: Record<string, Object> = {};
    fields['url'] = `file://${path}`;
    const mediaType = row['mediaType'];
    fields['mediaType'] = typeof mediaType === 'string' ? mediaType
      : (path.toLowerCase().endsWith('.wav') ? 'audio/wav' : 'audio/mp4');
    fields['durationMs'] = row['durationMs'];
    fields['waveform'] = row['waveform'];
    const note = VoiceNote.from(fields);
    if (note === undefined) {
      return undefined;
    }
    const urlValue = row['url'];
    return new VoiceSend(path, note.durationMs, note.waveform,
      typeof urlValue === 'string' && urlValue.length > 0 ? urlValue : undefined, note.mediaType);
  }
}

/** Shared sampling and drawing math for the recording meter and capsule. */
export class VoiceWaveform {
  static downsample(values: number[], bars: number = VoiceNote.MAX_BARS): number[] {
    if (bars <= 0 || values.length === 0) {
      return [];
    }
    const count = Math.min(bars, values.length);
    const out: number[] = [];
    for (let i = 0; i < count; i++) {
      const from = Math.floor(i * values.length / count);
      const to = Math.max(from + 1, Math.floor((i + 1) * values.length / count));
      let peak = 0;
      for (let k = from; k < Math.min(to, values.length); k++) {
        peak = Math.max(peak, Math.max(0, Math.min(1, values[k])));
      }
      out.push(peak);
    }
    return out;
  }

  /** The Android recorder lifts quiet speech so the recorded capsule stays readable. */
  static normalized(values: number[]): number[] {
    const out = VoiceWaveform.downsample(values);
    const loudest = Math.max(...out);
    if (loudest <= 0.02) return out.map(() => 0);
    return out.map((value: number) => Math.max(0, Math.min(1, value / loudest)));
  }

  static resample(values: number[], bars: number): number[] {
    if (bars <= 0) {
      return [];
    }
    const out: number[] = [];
    if (values.length === 0) {
      for (let i = 0; i < bars; i++) out.push(0);
      return out;
    }
    if (values.length >= bars) {
      return VoiceWaveform.downsample(values, bars);
    }
    for (let index = 0; index < bars; index++) {
      out.push(values[Math.min(values.length - 1, Math.floor(index * values.length / bars))]);
    }
    return out;
  }

  /** RMS 0…1 to a readable amplitude: -45 dB is silence, -10 dB is full. */
  static level(rms: number): number {
    if (rms <= 0) {
      return 0;
    }
    const db = 20 * Math.log10(rms);
    return Math.max(0, Math.min(1, (db + 45) / 35));
  }

  static progress(note: VoiceNote, positionMs: number, durationMs: number): number {
    const total = durationMs > 0 ? durationMs : note.durationMs;
    return total <= 0 ? 0 : Math.max(0, Math.min(1, positionMs / total));
  }
}
