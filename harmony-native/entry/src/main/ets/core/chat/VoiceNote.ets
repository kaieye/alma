/** Audio carried by `metadata.voice` on a chat message. */
export interface VoiceNotePayload {
  url: string;
  mediaType: string;
  durationMs: number;
  waveform: number[];
}

export class VoiceNote {
  url: string;
  mediaType: string;
  durationMs: number;
  waveform: number[];

  constructor(url: string, mediaType: string, durationMs: number, waveform: number[]) {
    this.url = url;
    this.mediaType = mediaType;
    this.durationMs = durationMs;
    this.waveform = waveform;
  }

  json(): VoiceNotePayload {
    const payload: VoiceNotePayload = {
      url: this.url,
      mediaType: this.mediaType,
      durationMs: this.durationMs,
      waveform: this.waveform
    };
    return payload;
  }

  static from(raw: Object | undefined): VoiceNote | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return undefined;
    }
    const value = raw as Record<string, Object>;
    const url = value['url'];
    if (typeof url !== 'string' || url.length === 0) {
      return undefined;
    }
    const mediaType = value['mediaType'];
    const duration = value['durationMs'];
    const waveformValue = value['waveform'];
    const waveform: number[] = [];
    if (Array.isArray(waveformValue)) {
      for (const level of waveformValue as Object[]) {
        if (typeof level === 'number' && Number.isFinite(level)) {
          waveform.push(Math.min(1, Math.max(0, level as number)));
        }
      }
    }
    return new VoiceNote(url, typeof mediaType === 'string' && mediaType.length > 0 ? mediaType : 'audio/mp4',
      typeof duration === 'number' && Number.isFinite(duration) ? Math.max(0, duration as number) : 0,
      waveform.slice(0, 64));
  }

  static localPath(url: string): string | undefined {
    return url.startsWith('file://') ? url.substring('file://'.length) : undefined;
  }

  static clock(durationMs: number): string {
    const seconds = Math.max(0, Math.floor(durationMs / 1000));
    return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
  }
}

/** The phone recording retained while its message is being delivered. */
export class VoiceSend {
  localPath: string;
  durationMs: number;
  waveform: number[];
  mediaType: string;
  url: string;

  constructor(localPath: string, durationMs: number, waveform: number[], mediaType: string = 'audio/wav', url: string = '') {
    this.localPath = localPath;
    this.durationMs = durationMs;
    this.waveform = waveform;
    this.mediaType = mediaType;
    this.url = url;
  }

  localNote(): VoiceNote {
    return new VoiceNote(`file://${this.localPath}`, this.mediaType, this.durationMs, this.waveform);
  }

  serverNote(): VoiceNote | undefined {
    return this.url.length > 0 ? new VoiceNote(this.url, this.mediaType, this.durationMs, this.waveform) : undefined;
  }

  static from(raw: Object | undefined): VoiceSend | undefined {
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return undefined;
    }
    const value = raw as Record<string, Object>;
    const path = value['localPath'];
    const duration = value['durationMs'];
    if (typeof path !== 'string' || path.length === 0 || typeof duration !== 'number' || !Number.isFinite(duration)) {
      return undefined;
    }
    const notePayload: VoiceNotePayload = {
      url: typeof value['url'] === 'string' && (value['url'] as string).length > 0
        ? value['url'] as string : `file://${path as string}`,
      mediaType: typeof value['mediaType'] === 'string' ? value['mediaType'] as string : 'audio/wav',
      durationMs: duration as number,
      waveform: Array.isArray(value['waveform']) ? value['waveform'] as number[] : []
    };
    const note = VoiceNote.from(notePayload);
    if (note === undefined) {
      return undefined;
    }
    return new VoiceSend(path, note.durationMs, note.waveform,
      typeof value['mediaType'] === 'string' ? value['mediaType'] as string : 'audio/wav',
      typeof value['url'] === 'string' ? value['url'] as string : '');
  }
}

/** Result of the host's `POST /api/voice-notes` endpoint. */
export class VoiceUploadResult {
  note: VoiceNote | undefined = undefined;
  unsupported: boolean = false;
  error: string = '';
}
