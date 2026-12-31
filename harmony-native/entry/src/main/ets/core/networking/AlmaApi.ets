import { TunnelHttpResponse } from '../relay/RelayClient';
import { HostTransport } from './HostTransport';
import { PendingQuestion, QuestionAnswer } from './HandoffQuestions';
import { PendingApproval } from './HandoffApprovals';
import { ReplyTo } from '../chat/MessageReply';
import { StreamTextPart } from '../chat/ChatTextStream';
import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { Base64 } from '../images/Base64';
import { Logger } from '../../platform/Logger';
import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import {
  AppSettings,
  BackgroundModelInfo,
  BackgroundModelKind,
  CodingAgent,
  DesktopUpdate,
  PluginCommandInfo,
  PromptInfo,
  ReferenceKindInfo,
  SettingsPatch,
  stringField
} from '../settings/AppSettings';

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

/**
 * The Alma host's HTTP API, over the encrypted relay tunnel.
 *
 * Port of the routes `ios-native/Alma/Networking/AlmaAPI.swift` and
 * `android-native/.../networking/AlmaApi.kt` call. Only the endpoints the
 * thread list and chat need are here; the rest land with their screens.
 *
 * Every call is a tunneled request (`RelayClient.fetch`), so the relay only
 * ever sees ciphertext.
 *
 * When the host paired this phone with a device identity, every request
 * carries `x-alma-device` and a `403 {"error":"device_revoked"}` calls
 * `onRevoked` so the shell can forget the pairing (iOS behaviour,
 * `PARITY.md` §"Divergence that changes behaviour").
 */
export class AlmaApi {
  private readonly client: HostTransport;
  private readonly device: DeviceHeaders | undefined;
  private revoked: boolean = false;

  constructor(client: HostTransport, device?: DeviceHeaders) {
    this.client = client;
    this.device = device;
  }

  /**
   * Checks a response for `403 device_revoked` and tells the owner once; the
   * device identity is spent after that (the shell forgets the pairing and
   * the id, so scanning the code again pairs as a fresh phone).
   */
  private inspect(response: TunnelHttpResponse): void {
    if (this.device === undefined || this.revoked) {
      return;
    }
    let body = '';
    try {
      body = decodeUtf8(response.body);
    } catch (e) {
      return;
    }
    if (DeviceHeaders.isRevoked(response.status, body)) {
      this.revoked = true;
      Logger.warn('the host says this phone was removed');
      this.device.onRevoked?.();
    }
  }

  /** `GET /api/health` — the host's own name and id. */
  async health(): Promise<HealthInfo | undefined> {
    const body = await this.getText('/api/health');
    if (body === undefined) {
      return undefined;
    }
    try {
      const response = JSON.parse(body) as Record<string, Object>;
      const info = new HealthInfo();
      info.name = AlmaApi.stringField(response, 'name');
      info.deviceId = AlmaApi.stringField(response, 'deviceId');
      info.display = AlmaApi.boolField(response, 'display');
      return info;
    } catch (e) {
      return undefined;
    }
  }

  /**
   * `GET /api/threads?fields=list` — the thread list, without each chat's
   * active path (the same trim the desktop sidebar and Android ask for).
   */
  async threads(): Promise<ThreadSummary[]> {
    const body = await this.getText('/api/threads?fields=list');
    if (body === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(body) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const out: ThreadSummary[] = [];
      for (const raw of parsed as Record<string, Object>[]) {
        const thread = ThreadSummary.from(raw);
        if (thread !== undefined) {
          out.push(thread);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `GET /api/threads/:id` — one thread with its messages. */
  async thread(id: string): Promise<ThreadWithMessages | undefined> {
    const body = await this.getText(`/api/threads/${encodeURIComponent(id)}`);
    if (body === undefined) {
      return undefined;
    }
    try {
      const response = JSON.parse(body) as Record<string, Object>;
      const result = new ThreadWithMessages();
      result.thread = ThreadSummary.from(response);
      const metadata = response['metadata'];
      if (metadata !== undefined && typeof metadata === 'object') {
        const path = AlmaApi.arrayField(metadata as Record<string, Object>, 'activePath');
        if (path !== undefined) {
          const ids: string[] = [];
          for (const entry of path) {
            if (typeof entry === 'string') {
              ids.push(entry as string);
            }
          }
          result.activePath = ids;
        }
      }
      const messages = AlmaApi.arrayField(response, 'messages');
      if (messages !== undefined) {
        for (const raw of messages) {
          const message = ChatMessageDto.from(raw);
          if (message !== undefined) {
            result.messages.push(message);
          }
        }
      }
      return result;
    } catch (e) {
      return undefined;
    }
  }

  /** The page before `before` on the active path (`GET /api/threads/:id?before=…&limit=…`). */
  async threadPage(id: string, before: string, limit: number = 200): Promise<ThreadPage | undefined> {
    const body = await this.getText(`/api/threads/${encodeURIComponent(id)}?before=${encodeURIComponent(before)}&limit=${limit}`);
    if (body === undefined) { return undefined; }
    try {
      const response = JSON.parse(body) as Record<string, Object>;
      const page = new ThreadPage();
      page.offset = AlmaApi.numberField(response, 'messagesOffset');
      const messages = AlmaApi.arrayField(response, 'messages');
      if (messages !== undefined) {
        for (const raw of messages) {
          const message = ChatMessageDto.from(raw);
          if (message !== undefined) { page.messages.push(message); }
        }
      }
      return page;
    } catch (e) {
      return undefined;
    }
  }

  /** `POST /api/threads` — a new empty conversation. */
  async createThread(title: string, model?: string, workspaceId?: string): Promise<ThreadSummary | undefined> {
    const body: Record<string, Object> = {};
    body['title'] = title;
    if (model !== undefined && model.length > 0) {
      body['model'] = model;
    }
    if (workspaceId !== undefined && workspaceId.length > 0) {
      body['workspaceId'] = workspaceId;
    }
    const text = await this.request('POST', '/api/threads', JSON.stringify(body));
    if (text === undefined) {
      return undefined;
    }
    try {
      return ThreadSummary.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /**
   * `GET /api/search/threads?q=…` — search the host's conversations.
   * Returns the matching threads (each may carry its `matchCount`).
   */
  async searchThreads(query: string): Promise<ThreadSummary[]> {
    const text = await this.request('GET', `/api/search/threads?q=${encodeURIComponent(query)}`, undefined);
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const out: ThreadSummary[] = [];
      for (const raw of parsed as Record<string, Object>[]) {
        const thread = ThreadSummary.from(raw);
        if (thread !== undefined) {
          out.push(thread);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `GET /api/thread-labels` — the sidebar's thread labels. */
  async threadLabels(): Promise<ThreadLabel[]> {
    const text = await this.request('GET', '/api/thread-labels', undefined);
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const out: ThreadLabel[] = [];
      for (const raw of parsed as Record<string, Object>[]) {
        const id = AlmaApi.stringField(raw, 'id');
        if (id !== undefined) {
          const label = new ThreadLabel();
          label.id = id;
          label.name = AlmaApi.stringField(raw, 'name') ?? '';
          label.color = AlmaApi.stringField(raw, 'color') ?? '';
          label.sortOrder = AlmaApi.numberField(raw, 'sortOrder') ?? 0;
          out.push(label);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `GET /api/providers` — the AI providers configured on the host. */
  async providers(): Promise<ProviderConfig[]> {
    const out: ProviderConfig[] = [];
    const text = await this.request('GET', '/api/providers', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      for (const raw of parsed as Record<string, Object>[]) {
        const id = AlmaApi.stringField(raw, 'id');
        if (id === undefined) {
          continue;
        }
        const provider = new ProviderConfig();
        provider.id = id;
        provider.name = AlmaApi.stringField(raw, 'name') ?? id;
        provider.type = AlmaApi.stringField(raw, 'type') ?? '';
        provider.baseURL = AlmaApi.stringField(raw, 'baseURL') ?? '';
        provider.enabled = AlmaApi.boolField(raw, 'enabled') ?? true;
        const models = AlmaApi.arrayField(raw, 'models');
        provider.modelCount = models !== undefined ? models.length : 0;
        const apiKey = AlmaApi.stringField(raw, 'apiKey');
        provider.hasKey = apiKey !== undefined && apiKey.length > 0;
        out.push(provider);
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /**
   * `GET /api/threads/:id/context-usage?model=…` — how full the context is.
   * Undefined when the host is too old to answer (404).
   */
  async contextUsage(threadId: string, model: string): Promise<ContextUsage | undefined> {
    const query = model.length > 0 ? `?model=${encodeURIComponent(model)}` : '';
    const text = await this.request('GET', `/api/threads/${encodeURIComponent(threadId)}/context-usage${query}`, undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const percent = parsed['usagePercent'];
      if (typeof percent !== 'number') {
        return undefined;
      }
      const usage = new ContextUsage();
      usage.percent = percent as number;
      usage.totalTokens = AlmaApi.numberField(parsed, 'totalTokens') ?? 0;
      usage.contextWindow = AlmaApi.numberField(parsed, 'contextWindow') ?? 0;
      return usage;
    } catch (e) {
      return undefined;
    }
  }

  /**
   * `POST /api/attachments/image` — upload raw image bytes to the host's
   * gallery cache. Returns the HTTP URL the message's `file` part carries
   * (`uploadAttachmentImage` in `electron/server.ts:37808`, Android
   * `AlmaApi.kt:661`, iOS `AlmaAPI.swift:713`).
   */
  async uploadImage(data: Uint8Array, mediaType: string): Promise<UploadedImage | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    headers.set('content-type', mediaType);
    const response = await this.client.fetch('POST', '/api/attachments/image', headers, data);
    if (response.status < 200 || response.status > 299) {
      Logger.warn(`upload image -> ${response.status}`);
      return undefined;
    }
    try {
      const text = decodeUtf8(response.body);
      const parsed = JSON.parse(text) as Record<string, Object>;
      const url = AlmaApi.stringField(parsed, 'url');
      if (url === undefined || url.length === 0) {
        return undefined;
      }
      const uploaded = new UploadedImage();
      uploaded.url = url;
      uploaded.filename = AlmaApi.stringField(parsed, 'filename') ?? '';
      uploaded.mediaType = AlmaApi.stringField(parsed, 'mediaType') ?? mediaType;
      uploaded.filePath = AlmaApi.stringField(parsed, 'filePath');
      return uploaded;
    } catch (e) {
      return undefined;
    }
  }

  /** Uploads a voice recording. A 404 means the host predates voice notes. */
  async uploadVoiceNote(data: Uint8Array, mediaType: string): Promise<VoiceUploadResult> {
    const result = new VoiceUploadResult();
    if (data.byteLength === 0) {
      result.error = 'The recording is empty.';
      return result;
    }
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    headers.set('content-type', mediaType);
    headers.set('x-alma-filename', mediaType.includes('wav') ? 'voice.wav' : 'voice.m4a');
    try {
      const response = await this.client.fetch('POST', '/api/voice-notes', headers, data);
      this.inspect(response);
      if (response.status === 404) {
        result.unsupported = true;
        return result;
      }
      if (response.status < 200 || response.status > 299) {
        result.error = `Voice upload failed (HTTP ${response.status}).`;
        return result;
      }
      const parsed = JSON.parse(decodeUtf8(response.body)) as Record<string, Object>;
      const url = AlmaApi.stringField(parsed, 'url');
      if (url === undefined || url.length === 0) {
        result.error = 'The host returned no voice URL.';
        return result;
      }
      result.note = new VoiceNote(url, AlmaApi.stringField(parsed, 'mediaType') ?? mediaType, 0, []);
      return result;
    } catch (e) {
      result.error = 'Could not upload the voice message.';
      return result;
    }
  }

  /** Cleans up a hold-to-talk transcript through the paired host. */
  async polishDictation(text: string): Promise<string | undefined> {
    const body = await this.request('POST', '/api/dictation/polish', JSON.stringify({ text: text }));
    if (body === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(body) as Record<string, Object>;
      const polished = AlmaApi.stringField(parsed, 'text');
      return polished === undefined || polished.trim().length === 0 ? undefined : polished;
    } catch (e) {
      return undefined;
    }
  }

  /** `POST /api/tts/generate` — the host's voice as playable audio bytes. */
  async ttsAudio(text: string): Promise<Uint8Array | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'audio/*');
    headers.set('content-type', 'application/json');
    this.device?.apply(headers);
    const body = new util.TextEncoder().encodeInto(JSON.stringify({ text: text }));
    try {
      const response = await this.client.fetch('POST', '/api/tts/generate', headers, body);
      this.inspect(response);
      if (response.status < 200 || response.status > 299 || response.body.byteLength === 0) {
        return undefined;
      }
      let contentType = '';
      response.headers.forEach((value: string, key: string) => {
        if (key.toLowerCase() === 'content-type') {
          contentType = value.toLowerCase();
        }
      });
      if (contentType.length > 0 && !contentType.startsWith('audio/')) {
        return undefined;
      }
      return response.body;
    } catch (e) {
      Logger.warn('host TTS request failed');
      return undefined;
    }
  }

  /**
   * Fetches the bytes an image src names (`imageData` on Android/iOS): a
   * `data:` base64 URL, a host-local URL (`http://localhost:23001/api/…`) or
   * `/api/…` path fetched over the paired transport, a file on the host
   * (`/api/files-abs-binary?path=…`), or a remote http(s) URL fetched
   * directly.
   */
  async imageData(src: string): Promise<Uint8Array | undefined> {
    if (src.length === 0) {
      return undefined;
    }
    if (src.startsWith('data:')) {
      return Base64.fromDataUrl(src);
    }
    const local = AlmaApi.localImagePath(src);
    if (local !== undefined) {
      if (local.startsWith('/api/files-abs-binary')) {
        const response = await this.client.fetch('GET', local, new Map<string, string>());
        return response.status >= 200 && response.status <= 299 ? response.body : undefined;
      }
      if (local.startsWith('/api/')) {
        const response = await this.client.fetch('GET', local, new Map<string, string>());
        return response.status >= 200 && response.status <= 299 ? response.body : undefined;
      }
    }
    // A file on the computer: /api/files-abs-binary?path=…
    const macPath = AlmaApi.macFilePath(src);
    if (macPath !== undefined) {
      const response = await this.client.fetch('GET',
        `/api/files-abs-binary?path=${encodeURIComponent(macPath)}`, new Map<string, string>());
      return response.status >= 200 && response.status <= 299 ? response.body : undefined;
    }
    // A remote URL: straight HTTP, as Android reads URL(url).readBytes().
    if (src.startsWith('http://') || src.startsWith('https://')) {
      return AlmaApi.remoteBytes(src);
    }
    return undefined;
  }

  /** A host-local or backend path (`/api/…`), else undefined. */
  static localImagePath(src: string): string | undefined {
    if (src.startsWith('/api/') || src.startsWith('/ws/')) {
      return src;
    }
    if (!src.startsWith('http://') && !src.startsWith('https://')) {
      return undefined;
    }
    const match = /^https?:\/\/([^/]+)(\/.*)$/.exec(src);
    if (match === null) {
      return undefined;
    }
    const host = match[1];
    const hostOnly = host.split(':')[0];
    if (hostOnly === 'localhost' || hostOnly === '127.0.0.1' || hostOnly === '[::1]' || hostOnly === '::1') {
      return match[2];
    }
    return undefined;
  }

  /** A file path on the computer from an image src, else undefined. */
  static macFilePath(src: string): string | undefined {
    if (src.startsWith('file:')) {
      let path = src;
      if (path.startsWith('file://')) {
        const rest = path.substring(7);
        const at = rest.indexOf('/');
        path = at >= 0 ? rest.substring(at) : '';
        if (path.length === 0) {
          return undefined;
        }
      } else if (path.startsWith('file:')) {
        path = path.substring(5);
      }
      try {
        return decodeURIComponent(path);
      } catch (e) {
        return path;
      }
    }
    if (src.startsWith('//')) {
      return undefined;
    }
    if (src.startsWith('/api/') || src.startsWith('/ws/')) {
      return undefined;
    }
    if (src.startsWith('/')) {
      try {
        return decodeURIComponent(src);
      } catch (e) {
        return src;
      }
    }
    return undefined;
  }

  private static async remoteBytes(url: string): Promise<Uint8Array | undefined> {
    const request = http.createHttp();
    try {
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 15000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (response.responseCode < 200 || response.responseCode > 299) {
        return undefined;
      }
      const raw = response.result;
      if (raw instanceof ArrayBuffer) {
        return new Uint8Array(raw);
      }
      return undefined;
    } catch (e) {
      return undefined;
    } finally {
      request.destroy();
    }
  }

  /** `DELETE /api/messages/:messageId` — remove one message. */
  async deleteMessage(messageId: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    const response = await this.client.fetch('DELETE', `/api/messages/${encodeURIComponent(messageId)}`, headers);
    this.inspect(response);
    return response.status >= 200 && response.status <= 299;
  }

  /** `GET /api/skills` — the skills the host has loaded. */
  async skills(): Promise<SkillInfo[]> {
    const out: SkillInfo[] = [];
    const text = await this.request('GET', '/api/skills', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const rows = AlmaApi.arrayField(parsed, 'skills');
      if (rows === undefined) {
        return out;
      }
      for (const raw of rows) {
        const id = AlmaApi.stringField(raw, 'id');
        if (id === undefined) {
          continue;
        }
        const skill = new SkillInfo();
        skill.id = id;
        skill.name = AlmaApi.stringField(raw, 'name') ?? id;
        skill.description = AlmaApi.stringField(raw, 'description') ?? '';
        skill.enabled = AlmaApi.boolField(raw, 'enabled') ?? true;
        const source = raw['source'];
        if (typeof source === 'string') {
          skill.source = source as string;
        }
        out.push(skill);
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /** `PUT /api/skills/:id` — enable or disable one skill. */
  async setSkillEnabled(id: string, enabled: boolean): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['enabled'] = enabled;
    const text = await this.request('PUT', `/api/skills/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /**
   * `POST /api/providers` — add one provider.
   *
   * `name` and `type` are the only required fields (`electron/server.ts:11319`);
   * `apiKey`/`baseURL` are optional.
   */
  async addProvider(name: string, type: string, apiKey?: string, baseURL?: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['name'] = name;
    body['type'] = type;
    if (apiKey !== undefined && apiKey.length > 0) {
      body['apiKey'] = apiKey;
    }
    if (baseURL !== undefined && baseURL.length > 0) {
      body['baseURL'] = baseURL;
    }
    const text = await this.request('POST', '/api/providers', JSON.stringify(body));
    return text !== undefined;
  }

  /** `DELETE /api/providers/:id` — remove one provider. */
  async deleteProvider(id: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    const response = await this.client.fetch('DELETE', `/api/providers/${encodeURIComponent(id)}`, headers);
    this.inspect(response);
    return response.status >= 200 && response.status <= 299;
  }

  /** `POST /api/agents/tasks/:taskId/resume` — resume a stopped/failed task. */
  async resumeAgentTask(taskId: string): Promise<boolean> {
    const text = await this.request('POST', `/api/agents/tasks/${encodeURIComponent(taskId)}/resume`, '{}');
    return text !== undefined;
  }

  /**
   * `POST /api/messages/:messageId/reactions` — add or remove one emoji
   * reaction (`op: 'add' | 'remove'`).
   */
  async setMessageReaction(messageId: string, emoji: string, add: boolean): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['emoji'] = emoji;
    body['op'] = add ? 'add' : 'remove';
    const text = await this.request('POST', `/api/messages/${encodeURIComponent(messageId)}/reactions`, JSON.stringify(body));
    return text !== undefined;
  }

  /**
   * `POST /api/threads/:id/branch` — a new conversation holding this one's
   * messages up to and including `messageId`, in its project, with its model.
   */
  async branchThread(id: string, messageId: string): Promise<ThreadSummary | undefined> {
    const body: Record<string, Object> = {};
    body['targetMessageId'] = messageId;
    const text = await this.request('POST', `/api/threads/${encodeURIComponent(id)}/branch`, JSON.stringify(body));
    if (text === undefined) {
      return undefined;
    }
    try {
      return ThreadSummary.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /**
   * `GET /api/providers/:id/models` — every model the provider offers, with
   * `enabled` set for the ids in `enabledIds` (the provider record's `models`).
   * Enabled ids the host no longer lists are appended so nothing disappears.
   */
  async providerModels(id: string, enabledIds: string[]): Promise<ProviderModelRow[]> {
    const out: ProviderModelRow[] = [];
    const seen: string[] = [];
    const text = await this.request('GET', `/api/providers/${encodeURIComponent(id)}/models`, undefined);
    if (text !== undefined) {
      try {
        const parsed = JSON.parse(text) as Record<string, Object>;
        const rows = AlmaApi.arrayField(parsed, 'models');
        if (rows !== undefined) {
          for (const raw of rows) {
            const row = ProviderModelRow.from(raw);
            if (row === undefined || seen.indexOf(row.id) >= 0) {
              continue;
            }
            seen.push(row.id);
            row.enabled = enabledIds.indexOf(row.id) >= 0;
            out.push(row);
          }
        }
      } catch (e) {
        // Fall through: enabled ids still show.
      }
    }
    for (const enabledId of enabledIds) {
      if (seen.indexOf(enabledId) >= 0) {
        continue;
      }
      const row = new ProviderModelRow();
      row.id = enabledId;
      row.name = enabledId;
      row.isManual = false;
      row.enabled = true;
      out.push(row);
    }
    return out;
  }

  /** `PUT /api/providers/:id/models` — replace the provider's model list. */
  async setProviderModels(id: string, modelIds: string[]): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['models'] = modelIds;
    const text = await this.request('PUT', `/api/providers/${encodeURIComponent(id)}/models`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/providers/:id` — enable or disable one provider. */
  async setProviderEnabled(id: string, enabled: boolean): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['enabled'] = enabled;
    const text = await this.request('PUT', `/api/providers/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/providers/:id` — set one provider's API key. */
  async setProviderKey(id: string, apiKey: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['apiKey'] = apiKey;
    const text = await this.request('PUT', `/api/providers/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `GET /api/agents` — the CLI agents the host discovered and its tasks. */
  async agents(): Promise<AgentsInfo> {
    const info = new AgentsInfo();
    const text = await this.request('GET', '/api/agents', undefined);
    if (text === undefined) {
      return info;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const discovered = AlmaApi.arrayField(parsed, 'discovered');
      if (discovered !== undefined) {
        for (const raw of discovered) {
          const agent = new DiscoveredAgent();
          agent.name = AlmaApi.stringField(raw, 'name') ?? '';
          agent.type = AlmaApi.stringField(raw, 'type') ?? '';
          agent.icon = AlmaApi.stringField(raw, 'icon') ?? '';
          agent.installed = AlmaApi.boolField(raw, 'installed') ?? false;
          agent.version = AlmaApi.stringField(raw, 'version');
          info.discovered.push(agent);
        }
      }
      info.running = AlmaApi.agentTasks(parsed, 'running');
      info.recent = AlmaApi.agentTasks(parsed, 'recent');
      return info;
    } catch (e) {
      return info;
    }
  }

  /** `GET /api/agents/tasks/:taskId` — one task with its transcript. */
  async agentTaskDetail(taskId: string): Promise<AgentTaskDetail | undefined> {
    const text = await this.request('GET', `/api/agents/tasks/${encodeURIComponent(taskId)}`, undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const detail = new AgentTaskDetail();
      const task = parsed['task'];
      if (task !== undefined && typeof task === 'object') {
        const t = task as Record<string, Object>;
        detail.id = AlmaApi.stringField(t, 'id') ?? taskId;
        detail.description = AlmaApi.stringField(t, 'description') ?? '';
        detail.prompt = AlmaApi.stringField(t, 'prompt') ?? '';
        detail.type = AlmaApi.stringField(t, 'type') ?? '';
        detail.model = AlmaApi.stringField(t, 'model') ?? '';
        detail.status = AlmaApi.stringField(t, 'status') ?? '';
        detail.result = AlmaApi.stringField(t, 'result') ?? '';
        detail.updatedAt = AlmaApi.stringField(t, 'updatedAt') ?? '';
      }
      const messages = AlmaApi.arrayField(parsed, 'messages');
      if (messages !== undefined) {
        for (const raw of messages) {
          const m = new AgentTaskMessage();
          m.role = AlmaApi.stringField(raw, 'role') ?? '';
          m.content = AlmaApi.stringField(raw, 'content') ?? '';
          m.createdAt = AlmaApi.stringField(raw, 'createdAt') ?? '';
          detail.messages.push(m);
        }
      }
      return detail;
    } catch (e) {
      return undefined;
    }
  }

  private static agentTasks(parsed: Record<string, Object>, key: string): AgentTask[] {
    const out: AgentTask[] = [];
    const rows = AlmaApi.arrayField(parsed, key);
    if (rows === undefined) {
      return out;
    }
    for (const raw of rows) {
      const id = AlmaApi.stringField(raw, 'id');
      if (id === undefined) {
        continue;
      }
      const task = new AgentTask();
      task.id = id;
      task.description = AlmaApi.stringField(raw, 'description') ?? '';
      task.type = AlmaApi.stringField(raw, 'type') ?? '';
      task.status = AlmaApi.stringField(raw, 'status') ?? '';
      task.updatedAt = AlmaApi.stringField(raw, 'updatedAt') ?? '';
      out.push(task);
    }
    return out;
  }

  // Handoff questions (`HandoffQuestions.ets`)

  /** `GET /api/handoff/user-questions` — questions waiting on the reader. */
  async pendingQuestions(): Promise<PendingQuestion[]> {
    const out: PendingQuestion[] = [];
    const text = await this.request('GET', '/api/handoff/user-questions', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      for (const raw of parsed as Object[]) {
        if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
          continue;
        }
        const pending = PendingQuestion.from(raw as Record<string, Object>);
        if (pending !== undefined) {
          out.push(pending);
        }
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /**
   * `POST /api/handoff/user-questions` — answer or skip a pending question.
   * `action` is "accept" with `answers` index-aligned with the request's
   * questions, or "decline"/"cancel" without them; the body shape matches
   * `AlmaApi.kt:703-708` / `HandoffQuestions.swift:respond`.
   */
  async respondQuestion(requestId: string, action: string, answers: QuestionAnswer[] | undefined): Promise<boolean> {
    const response: Record<string, Object> = {};
    response['action'] = action;
    if (answers !== undefined) {
      const rows: Record<string, Object>[] = [];
      for (const a of answers) {
        rows.push(a.toJson());
      }
      response['answers'] = rows;
    }
    const body: Record<string, Object> = {};
    body['requestId'] = requestId;
    body['response'] = response;
    const text = await this.request('POST', '/api/handoff/user-questions', JSON.stringify(body));
    return text !== undefined;
  }

  // Handoff tool approvals (`HandoffApprovals.ets`)

  /** `GET /api/handoff/tool-approvals` — tools waiting on the reader's OK. */
  async pendingApprovals(): Promise<PendingApproval[]> {
    const out: PendingApproval[] = [];
    const text = await this.request('GET', '/api/handoff/tool-approvals', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      for (const raw of parsed as Object[]) {
        if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
          continue;
        }
        const approval = PendingApproval.from(raw as Record<string, Object>);
        if (approval !== undefined) {
          out.push(approval);
        }
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /**
   * `POST /api/handoff/tool-approvals` — `action`: `allow_once`,
   * `allow_always` or `deny`. False when the host no longer has the request.
   */
  async respondApproval(requestId: string, action: string): Promise<boolean> {
    const response: Record<string, Object> = {};
    response['action'] = action;
    const body: Record<string, Object> = {};
    body['requestId'] = requestId;
    body['response'] = response;
    const text = await this.request('POST', '/api/handoff/tool-approvals', JSON.stringify(body));
    return text !== undefined;
  }

  /**
   * `PUT /api/settings` `{security:{autoApproveToolRequests}}` — Settings ›
   * General › "Auto-approve all tool requests" on the host: every later tool
   * runs without a card (`HandoffApprovals.swift:setAutoApproveToolRequests`).
   */
  async setAutoApproveToolRequests(on: boolean): Promise<boolean> {
    const security: Record<string, Object> = {};
    security['autoApproveToolRequests'] = on;
    const body: Record<string, Object> = {};
    body['security'] = security;
    const text = await this.request('PUT', '/api/settings', JSON.stringify(body));
    return text !== undefined;
  }

  /** Reads `security.autoApproveToolRequests` from `GET /api/settings`. */
  async autoApproveToolRequests(): Promise<boolean> {
    const text = await this.request('GET', '/api/settings', undefined);
    if (text === undefined) {
      return false;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const security = parsed['security'];
      if (security !== undefined && security !== null && typeof security === 'object') {
        return AlmaApi.boolField(security as Record<string, Object>, 'autoApproveToolRequests') ?? false;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  /** `GET /api/workspaces?includeWorktrees=true` — the host's projects. */
  async workspaces(): Promise<Workspace[]> {
    const text = await this.request('GET', '/api/workspaces?includeWorktrees=true', undefined);
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const out: Workspace[] = [];
      for (const raw of parsed as Record<string, Object>[]) {
        const id = AlmaApi.stringField(raw, 'id');
        if (id !== undefined) {
          const workspace = new Workspace();
          workspace.id = id;
          workspace.name = AlmaApi.stringField(raw, 'name') ?? '';
          workspace.path = AlmaApi.stringField(raw, 'path') ?? '';
          workspace.isTemporary = AlmaApi.boolField(raw, 'isTemporary') ?? false;
          workspace.isWorktree = AlmaApi.boolField(raw, 'isWorktree') ?? false;
          workspace.parentWorkspaceId = AlmaApi.stringField(raw, 'parentWorkspaceId');
          workspace.threadCount = AlmaApi.numberField(raw, 'threadCount') ?? 0;
          out.push(workspace);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `GET /api/models` — the models this host can run. */
  async models(): Promise<ModelInfo[]> {
    const text = await this.request('GET', '/api/models', undefined);
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const data = AlmaApi.arrayField(parsed, 'data');
      if (data === undefined) {
        return [];
      }
      const out: ModelInfo[] = [];
      for (const raw of data) {
        const id = AlmaApi.stringField(raw, 'id');
        if (id !== undefined) {
          const model = new ModelInfo();
          model.id = id;
          model.name = AlmaApi.stringField(raw, 'name') ?? id;
          model.providerId = AlmaApi.stringField(raw, 'providerId') ?? '';
          model.providerName = AlmaApi.stringField(raw, 'providerName') ?? '';
          const caps = raw['capabilities'];
          if (caps !== undefined && typeof caps === 'object') {
            const capabilities = caps as Record<string, Object>;
            model.reasoning = capabilities['reasoning'] === true;
            const levels = capabilities['reasoningLevels'];
            if (Array.isArray(levels)) {
              for (const level of levels as Object[]) {
                if (typeof level === 'string' && level.length > 0) {
                  model.reasoningLevels.push(level);
                }
              }
            }
          }
          out.push(model);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `PUT /api/threads/:id` — archive or unarchive a conversation. */
  async setThreadArchived(id: string, archived: boolean): Promise<boolean> {
    const metadata: Record<string, Object> = {};
    metadata['gtdStatus'] = archived ? 'archived' : 'inbox';
    const body: Record<string, Object> = {};
    body['metadata'] = metadata;
    const text = await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/threads/:id` — rename a conversation. */
  async renameThread(id: string, title: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['title'] = title;
    const text = await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/threads/:id` — pin/unpin a conversation. */
  async setThreadFavorited(id: string, favorited: boolean): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['isFavorited'] = favorited;
    const text = await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `DELETE /api/threads/:id` — move the conversation to Recently Deleted. */
  async deleteThread(id: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    const response = await this.client.fetch('DELETE', `/api/threads/${encodeURIComponent(id)}`, headers);
    this.inspect(response);
    return response.status >= 200 && response.status <= 299;
  }

  /** `PUT /api/threads/:id` — set the GTD status (`metadata.gtdStatus`). */
  async setThreadGtdStatus(id: string, status: string): Promise<boolean> {
    const metadata: Record<string, Object> = {};
    metadata['gtdStatus'] = status;
    const body: Record<string, Object> = {};
    body['metadata'] = metadata;
    const text = await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/threads/:id` — set a chat's labels (`metadata.labelIds`). */
  async setThreadLabels(id: string, labelIds: string[]): Promise<boolean> {
    const metadata: Record<string, Object> = {};
    metadata['labelIds'] = labelIds;
    const body: Record<string, Object> = {};
    body['metadata'] = metadata;
    const text = await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `GET /api/trash/threads` — Recently Deleted, newest deleted first. */
  async trashedThreads(): Promise<TrashedThread[]> {
    const text = await this.request('GET', '/api/trash/threads', undefined);
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const rows = AlmaApi.arrayField(parsed, 'threads');
      if (rows === undefined) {
        return [];
      }
      const out: TrashedThread[] = [];
      for (const raw of rows) {
        const row = TrashedThread.from(raw);
        if (row !== undefined) {
          out.push(row);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** `POST /api/trash/threads/:id/restore` — back on the list. */
  async restoreThread(id: string): Promise<ThreadSummary | undefined> {
    const text = await this.request('POST', `/api/trash/threads/${encodeURIComponent(id)}/restore`, '{}');
    if (text === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const thread = parsed['thread'];
      if (thread !== undefined && typeof thread === 'object') {
        return ThreadSummary.from(thread as Record<string, Object>);
      }
      return undefined;
    } catch (e) {
      return undefined;
    }
  }

  /** `DELETE /api/trash/threads/:id` — out of Recently Deleted for good. */
  async purgeThread(id: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    const response = await this.client.fetch('DELETE', `/api/trash/threads/${encodeURIComponent(id)}`, headers);
    return response.status >= 200 && response.status <= 299;
  }

  /** `GET /api/settings` — the host's settings (ui.projectThreadSort / Order etc.). */
  async listSettings(): Promise<HostSettings | undefined> {
    const text = await this.request('GET', '/api/settings', undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      return HostSettings.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `PUT /api/settings` — how chats inside each project sort (`ui.projectThreadSort`). */
  async setProjectThreadSort(mode: string): Promise<boolean> {
    const ui: Record<string, Object> = {};
    ui['projectThreadSort'] = mode;
    const body: Record<string, Object> = {};
    body['ui'] = ui;
    const text = await this.request('PUT', '/api/settings', JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/providers/:id` — patch fields (enabled, apiKey, baseURL, apiFormat...). */
  async updateProvider(id: string, patch: Record<string, Object>): Promise<boolean> {
    const text = await this.request('PUT', `/api/providers/${encodeURIComponent(id)}`, JSON.stringify(patch));
    return text !== undefined;
  }

  /** `PUT /api/providers/:id` — update fields (base URL, API format, ...). */
  async setProviderBaseURL(id: string, baseURL: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['baseURL'] = baseURL;
    return this.updateProvider(id, body);
  }

  /** `POST /api/providers/:id/models` is not a route; adding a model by hand is
   *  done by saving the enabled ids plus the full available list. This wraps
   *  `PUT /api/providers/:id/models` with both arrays. */
  async saveProviderModelsWithAvailable(id: string, enabledIds: string[], available: Record<string, Object>[]): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['models'] = enabledIds;
    body['availableModels'] = available;
    const text = await this.request('PUT', `/api/providers/${encodeURIComponent(id)}/models`, JSON.stringify(body));
    return text !== undefined;
  }

  /** `POST /api/providers/:id/models/fetch` — asks the provider for its models
   *  now; returns the host's warning, if it gave one. */
  async fetchProviderModels(id: string): Promise<string | undefined> {
    const text = await this.request('POST', `/api/providers/${encodeURIComponent(id)}/models/fetch`, '{}');
    if (text === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      return stringField(parsed, 'warning');
    } catch (e) {
      return undefined;
    }
  }

  /** `POST /api/providers/:id/test` — checks that the provider answers. */
  async testProvider(id: string, modelId?: string): Promise<ProviderTestResult> {
    const body: Record<string, Object> = {};
    if (modelId !== undefined && modelId.length > 0) {
      body['modelId'] = modelId;
    }
    const result = new ProviderTestResult();
    const text = await this.request('POST', `/api/providers/${encodeURIComponent(id)}/test`, JSON.stringify(body));
    if (text === undefined) {
      result.error = 'Request failed';
      return result;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      result.success = parsed['success'] === true;
      const latency = parsed['latencyMs'];
      result.latencyMs = typeof latency === 'number' ? latency as number : undefined;
      result.error = stringField(parsed, 'error');
      if (!result.success && (result.error === undefined || result.error.length === 0)) {
        result.error = 'Request failed';
      }
    } catch (e) {
      result.error = 'Unexpected response';
    }
    return result;
  }

  /** `GET /api/providers/:id` — one provider's full record, including the
   *  model list it was created with. The list route omits some fields. */
  async provider(id: string): Promise<ProviderConfig | undefined> {
    const text = await this.request('GET', `/api/providers/${encodeURIComponent(id)}`, undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      return ProviderConfig.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `GET /api/settings` — the host's settings document, reduced to what the
   *  phone's Settings pages read (`AppSettings` on Android/iOS). */
  async settings(): Promise<AppSettings | undefined> {
    const text = await this.request('GET', '/api/settings', undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      return AppSettings.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `PUT /api/settings` — deep-merges the patch on the host and returns the
   *  updated settings (the host's answer is the whole document). */
  async putSettings(patch: Record<string, Object>): Promise<AppSettings | undefined> {
    const text = await this.request('PUT', '/api/settings', JSON.stringify(patch));
    if (text === undefined) {
      return undefined;
    }
    try {
      return AppSettings.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `PUT /api/settings` `general.theme` — the host's own theme choice
   *  (`system` | `light` | `dark`). */
  async setGeneralTheme(theme: string): Promise<AppSettings | undefined> {
    return this.putSettings(SettingsPatch.generalTheme(theme));
  }

  /** `PUT /api/settings` `general.hiddenFeatures` — Features to Show. */
  async setHiddenFeatures(ids: string[]): Promise<AppSettings | undefined> {
    return this.putSettings(SettingsPatch.hiddenFeatures(ids));
  }

  /** `PUT /api/settings` `ui.<key>` — one boolean settings.ui switch. */
  async setUISwitch(key: string, on: boolean): Promise<AppSettings | undefined> {
    return this.putSettings(SettingsPatch.uiSwitch(key, on));
  }

  /** `PUT /api/settings` `toolModel.model` / `liveTranslation.model`. `id`
   *  undefined or empty clears the choice. */
  async setBackgroundModel(kind: BackgroundModelKind, id: string | undefined): Promise<AppSettings | undefined> {
    return this.putSettings(BackgroundModelInfo.body(kind, id));
  }

  /** `PUT /api/settings` `skillExtraction.<key>` — the Skills page's two
   *  switches. */
  async setSkillExtraction(key: string, on: boolean): Promise<boolean> {
    const text = await this.request('PUT', '/api/settings', JSON.stringify(SettingsPatch.skillExtraction(key, on)));
    return text !== undefined;
  }

  /** `GET /api/update/status` — the computer's own Alma update (DesktopUpdate
   *  on both clients). Undefined when the host is unreachable. */
  async desktopUpdate(): Promise<DesktopUpdate | undefined> {
    const text = await this.request('GET', '/api/update/status', undefined);
    if (text === undefined) {
      return undefined;
    }
    try {
      return DesktopUpdate.from(JSON.parse(text) as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `POST /api/update/check` — has the host check for a new version now.
   *  The status, and why it failed if it did. */
  async checkDesktopUpdate(): Promise<UpdateCheckResult> {
    const text = await this.request('POST', '/api/update/check', '{}');
    const result = new UpdateCheckResult();
    if (text === undefined) {
      result.status = 'error';
      return result;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      result.status = stringField(parsed, 'status') ?? 'error';
      result.message = stringField(parsed, 'message');
    } catch (e) {
      result.status = 'error';
    }
    return result;
  }

  /** `POST /api/update/download` — starts the host's update download. */
  async downloadDesktopUpdate(): Promise<boolean> {
    const text = await this.request('POST', '/api/update/download', '{}');
    return text !== undefined;
  }

  /** `POST /api/update/install` — restarts the host into the downloaded
   *  update. The host's status word: "installing", "not-ready"... */
  async installDesktopUpdate(): Promise<string> {
    const text = await this.request('POST', '/api/update/install', '{}');
    if (text === undefined) {
      return 'error';
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      return stringField(parsed, 'status') ?? 'error';
    } catch (e) {
      return 'error';
    }
  }

  /** `GET /api/prompts` — the saved prompts the composer's `/` offers. */
  async prompts(): Promise<PromptInfo[]> {
    const out: PromptInfo[] = [];
    const text = await this.request('GET', '/api/prompts', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      for (const raw of parsed as Record<string, Object>[]) {
        const prompt = PromptInfo.from(raw);
        if (prompt !== undefined) {
          out.push(prompt);
        }
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /** `GET /api/plugins/commands` — the commands the host's plugins registered. */
  async pluginCommands(): Promise<PluginCommandInfo[]> {
    const out: PluginCommandInfo[] = [];
    const text = await this.request('GET', '/api/plugins/commands', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Object;
      if (!Array.isArray(parsed)) {
        return out;
      }
      for (const raw of parsed as Record<string, Object>[]) {
        const command = PluginCommandInfo.from(raw);
        if (command !== undefined) {
          out.push(command);
        }
      }
      return out;
    } catch (e) {
      return out;
    }
  }

  /** `GET /api/refs/kinds` — the kinds of object a message can point at. */
  async referenceKinds(): Promise<ReferenceKindInfo[]> {
    const out: ReferenceKindInfo[] = [];
    const text = await this.request('GET', '/api/refs/kinds', undefined);
    if (text === undefined) {
      return out;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const rows = AlmaApi.arrayField(parsed, 'kinds');
      if (rows !== undefined) {
        for (const raw of rows) {
          const kind = ReferenceKindInfo.from(raw);
          if (kind !== undefined) {
            out.push(kind);
          }
        }
      }
      out.sort((a: ReferenceKindInfo, b: ReferenceKindInfo) => a.order - b.order);
      return out;
    } catch (e) {
      return out;
    }
  }

  /** `POST /api/prompt/optimize` — rewrites a composer draft prompt. */
  async optimizePrompt(prompt: string, model?: string, threadId?: string, mode: string = 'chat'): Promise<PromptOptimizeResult> {
    const body: Record<string, Object> = {};
    body['prompt'] = prompt;
    body['mode'] = mode;
    if (model !== undefined && model.length > 0) {
      body['model'] = model;
    }
    if (threadId !== undefined && threadId.length > 0) {
      body['threadId'] = threadId;
    }
    const result = new PromptOptimizeResult();
    const text = await this.request('POST', '/api/prompt/optimize', JSON.stringify(body));
    if (text === undefined) {
      return result;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      result.prompt = stringField(parsed, 'prompt') ?? '';
      result.model = stringField(parsed, 'model');
    } catch (e) {
      // Leave the empty result; the caller keeps its draft.
    }
    return result;
  }

  /** `GET /api/herdr/agents/versions` — the computer's coding agents: which
   *  are installed, their versions, and which can be updated. Undefined on an
   *  Alma from before this page (404/400). */
  async codingAgents(): Promise<CodingAgent[] | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let response: TunnelHttpResponse;
    try {
      response = await this.client.fetch('GET', '/api/herdr/agents/versions', headers);
    } catch (e) {
      return undefined;
    }
    if (response.status < 200 || response.status > 299) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(decodeUtf8(response.body)) as Record<string, Object>;
      const rows = AlmaApi.arrayField(parsed, 'agents');
      const parsedRows: CodingAgent[] = [];
      if (rows !== undefined) {
        for (const raw of rows) {
          const agent = CodingAgent.from(raw);
          if (agent !== undefined) {
            parsedRows.push(agent);
          }
        }
      }
      return CodingAgent.sorted(parsedRows);
    } catch (e) {
      return undefined;
    }
  }

  /** `POST /api/herdr/agents/update` — installs or updates the given kinds on
   *  the host; answers at once with the list as it starts. */
  async updateCodingAgents(kinds: string[]): Promise<CodingAgent[]> {
    const body: Record<string, Object> = {};
    body['kinds'] = kinds;
    const text = await this.request('POST', '/api/herdr/agents/update', JSON.stringify(body));
    if (text === undefined) {
      return [];
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const rows = AlmaApi.arrayField(parsed, 'agents');
      const out: CodingAgent[] = [];
      if (rows !== undefined) {
        for (const raw of rows) {
          const agent = CodingAgent.from(raw);
          if (agent !== undefined) {
            out.push(agent);
          }
        }
      }
      return CodingAgent.sorted(out);
    } catch (e) {
      return [];
    }
  }

  /** A GET returning the response body as text, or undefined on a non-2xx. */
  private async getText(path: string): Promise<string | undefined> {
    return this.request('GET', path, undefined);
  }

  /** A request returning the response body as text, or undefined on a non-2xx. */
  private async request(method: string, path: string, jsonBody: string | undefined): Promise<string | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    this.device?.apply(headers);
    let body: Uint8Array | undefined = undefined;
    if (jsonBody !== undefined) {
      headers.set('content-type', 'application/json');
      body = new util.TextEncoder().encodeInto(jsonBody);
    }
    const response: TunnelHttpResponse = await this.client.fetch(method, path, headers, body);
    this.inspect(response);
    if (response.status < 200 || response.status > 299) {
      Logger.warn(`api ${method} ${path} -> ${response.status}`);
      return undefined;
    }
    try {
      return decodeUtf8(response.body);
    } catch (e) {
      return undefined;
    }
  }

  static stringField(obj: Record<string, Object>, key: string): string | undefined {
    const v = obj[key];
    return typeof v === 'string' ? v as string : undefined;
  }

  static boolField(obj: Record<string, Object>, key: string): boolean | undefined {
    const v = obj[key];
    return typeof v === 'boolean' ? v as boolean : undefined;
  }

  static numberField(obj: Record<string, Object>, key: string): number | undefined {
    const v = obj[key];
    return typeof v === 'number' ? v as number : undefined;
  }

  static arrayField(obj: Record<string, Object>, key: string): Record<string, Object>[] | undefined {
    const v = obj[key];
    return Array.isArray(v) ? v as Record<string, Object>[] : undefined;
  }
}

/** One skill on the host (`GET /api/skills`). */
export class SkillInfo {
  id: string = '';
  name: string = '';
  description: string = '';
  enabled: boolean = true;
  /** Where it came from: bundled, user, workspace... */
  source: string = '';

  static from(raw: Record<string, Object>): SkillInfo | undefined {
    const id = AlmaApi.stringField(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const skill = new SkillInfo();
    skill.id = id;
    skill.name = AlmaApi.stringField(raw, 'name') ?? id;
    skill.description = AlmaApi.stringField(raw, 'description') ?? '';
    skill.enabled = AlmaApi.boolField(raw, 'enabled') ?? true;
    const source = raw['source'];
    if (typeof source === 'string') {
      skill.source = source as string;
    }
    return skill;
  }
}

/** One model row of a provider (`GET /api/providers/:id/models`). */
export class ProviderModelRow {
  id: string = '';
  name: string = '';
  /** Added by hand rather than fetched from the provider. */
  isManual: boolean = false;
  /** Whether the model is enabled for chats. */
  enabled: boolean = true;

  static from(raw: Record<string, Object>): ProviderModelRow | undefined {
    const mid = AlmaApi.stringField(raw, 'id');
    if (mid === undefined || mid.length === 0) {
      return undefined;
    }
    const row = new ProviderModelRow();
    row.id = mid;
    row.name = AlmaApi.stringField(raw, 'name') ?? mid;
    row.isManual = AlmaApi.boolField(raw, 'isManual') ?? false;
    return row;
  }
}

/** One AI provider configured on the host (`GET /api/providers`). */
export class ProviderConfig {
  id: string = '';
  name: string = '';
  type: string = '';
  baseURL: string = '';
  /** An OpenAI-compatible endpoint of the user's own: its API format is theirs to pick. */
  apiFormat: string = '';
  enabled: boolean = true;
  /** How many models are enabled for it. */
  modelCount: number = 0;
  /** Enabled model ids (`models` on the wire). */
  models: string[] = [];
  /** Whether an API key is stored (the key itself never leaves the host). */
  hasKey: boolean = false;
  /** The last four characters of the stored key, when long enough to show one. */
  keyHint: string = '';

  isPlugin(): boolean {
    return this.type === 'plugin';
  }

  isAcp(): boolean {
    return this.type === 'acp';
  }

  isCustom(): boolean {
    return this.type === 'custom';
  }

  static from(raw: Record<string, Object>): ProviderConfig | undefined {
    const id = AlmaApi.stringField(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const provider = new ProviderConfig();
    provider.id = id;
    provider.name = AlmaApi.stringField(raw, 'name') ?? id;
    provider.type = AlmaApi.stringField(raw, 'type') ?? '';
    provider.baseURL = AlmaApi.stringField(raw, 'baseURL') ?? '';
    provider.apiFormat = AlmaApi.stringField(raw, 'apiFormat') ?? '';
    provider.enabled = AlmaApi.boolField(raw, 'enabled') ?? true;
    const models = PricingRaw.strings(raw['models']);
    provider.models = models;
    provider.modelCount = models.length;
    const apiKey = AlmaApi.stringField(raw, 'apiKey') ?? '';
    provider.hasKey = apiKey.length > 0;
    provider.keyHint = apiKey.length > 8 ? apiKey.substring(apiKey.length - 4) : '';
    return provider;
  }
}

/** One agent discovered on the host (`GET /api/agents`). */
/** The `POST /api/providers/:id/test` answer. */
/** Small helpers decoding loosely-shaped JSON values (provider models can be
 *  strings or `{id}` objects). */
class PricingRaw {
  static strings(value: Object | undefined): string[] {
    const out: string[] = [];
    if (!Array.isArray(value)) {
      return out;
    }
    for (const item of value as Object[]) {
      if (typeof item === 'string') {
        out.push(item as string);
      } else if (item !== undefined && typeof item === 'object') {
        const id = AlmaApi.stringField(item as Record<string, Object>, 'id');
        if (id !== undefined && id.length > 0) {
          out.push(id);
        }
      }
    }
    return out;
  }
}

export class ProviderTestResult {
  success: boolean = false;
  latencyMs: number | undefined = undefined;
  error: string | undefined = undefined;
}

/** The `POST /api/prompt/optimize` answer. */
export class PromptOptimizeResult {
  prompt: string = '';
  model: string | undefined = undefined;
}

/** The `POST /api/update/check` answer: its status word and any message. */
export class UpdateCheckResult {
  status: string = 'error';
  message: string | undefined = undefined;
}

export class DiscoveredAgent {
  name: string = '';
  type: string = '';
  icon: string = '';
  installed: boolean = false;
  version: string | undefined = undefined;
}

/** One message in an agent task's transcript. */
export class AgentTaskMessage {
  role: string = '';
  content: string = '';
  createdAt: string = '';
}

/** The `GET /api/agents/tasks/:taskId` answer: the task and its messages. */
export class AgentTaskDetail {
  id: string = '';
  description: string = '';
  prompt: string = '';
  type: string = '';
  model: string = '';
  status: string = '';
  result: string = '';
  updatedAt: string = '';
  messages: AgentTaskMessage[] = [];
}

/** One subagent task the host reports. */
export class AgentTask {
  id: string = '';
  description: string = '';
  type: string = '';
  status: string = '';
  updatedAt: string = '';
}

/** The `GET /api/agents` answer: installed CLIs, running tasks, recent ones. */
export class AgentsInfo {
  discovered: DiscoveredAgent[] = [];
  running: AgentTask[] = [];
  recent: AgentTask[] = [];
}

/** One sidebar thread label (`GET /api/thread-labels`). */
export class ThreadLabel {
  id: string = '';
  name: string = '';
  color: string = '';
  sortOrder: number = 0;
}

/** One project on the host (`GET /api/workspaces`). */
export class Workspace {
  id: string = '';
  name: string = '';
  path: string = '';
  isTemporary: boolean = false;
  isWorktree: boolean = false;
  parentWorkspaceId: string | undefined = undefined;
  threadCount: number = 0;

  /** The project's display name: the folder's base name, else `name`. */
  displayName(): string {
    if (this.path.length > 0) {
      const parts = this.path.split('/');
      for (let i = parts.length - 1; i >= 0; i--) {
        if (parts[i].length > 0) {
          return parts[i];
        }
      }
    }
    return this.name;
  }
}

/** One model the host offers (`GET /api/models`). */
export class ModelInfo {
  id: string = '';
  name: string = '';
  providerId: string = '';
  providerName: string = '';
  /** Whether the model supports reasoning effort levels. */
  reasoning: boolean = false;
  reasoningLevels: string[] = [];
}

/** The fields of `/api/health` this client reads. */
export class HealthInfo {
  name: string | undefined = undefined;
  deviceId: string | undefined = undefined;
  display: boolean | undefined = undefined;
}

/** One row of `GET /api/threads`. */
export class ThreadSummary {
  id: string = '';
  title: string = '';
  isGenerating: boolean = false;
  /** A dispatched or herdr follow-up conversation (`metadata.personalRun`). */
  isBackgroundRun: boolean = false;
  isFavorited: boolean = false;
  workspaceId: string | undefined = undefined;
  updatedAt: string = '';
  createdAt: string = '';
  model: string | undefined = undefined;
  /** The GTD status: "archived" keeps a chat off the list (metadata.gtdStatus). */
  gtdStatus: string = '';
  /** Labels the chat carries (`metadata.labelIds`). */
  labelIds: string[] = [];
  /** Pinned among the favorites (`isFavoritePinned` / `favoritePinnedOrder`). */
  isFavoritePinned: boolean = false;
  favoritePinnedOrder: number = 0;
  /** Persisted Lead parent (`metadata.leadParentId`), for nesting. */
  leadParentId: string | undefined = undefined;
  /** Desktop sidebar pin slot (1..3). */
  sidebarPinSlot: number | undefined = undefined;

  /** True when the chat is archived on the host. */
  isArchived(): boolean {
    return this.gtdStatus === 'archived';
  }

  /** A copy of this row with `changes` applied, for in-place updates. */
  copy(): ThreadSummary {
    const copy = new ThreadSummary();
    copy.id = this.id;
    copy.title = this.title;
    copy.isGenerating = this.isGenerating;
    copy.isBackgroundRun = this.isBackgroundRun;
    copy.isFavorited = this.isFavorited;
    copy.workspaceId = this.workspaceId;
    copy.updatedAt = this.updatedAt;
    copy.createdAt = this.createdAt;
    copy.model = this.model;
    copy.gtdStatus = this.gtdStatus;
    copy.isFavoritePinned = this.isFavoritePinned;
    copy.favoritePinnedOrder = this.favoritePinnedOrder;
    copy.leadParentId = this.leadParentId;
    copy.sidebarPinSlot = this.sidebarPinSlot;
    copy.labelIds = this.labelIds.slice();
    return copy;
  }

  static from(raw: Record<string, Object> | undefined): ThreadSummary | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = AlmaApi.stringField(raw, 'id');
    if (id === undefined) {
      return undefined;
    }
    const thread = new ThreadSummary();
    thread.id = id;
    thread.title = AlmaApi.stringField(raw, 'title') ?? '';
    thread.isGenerating = AlmaApi.boolField(raw, 'isGenerating') ?? false;
    thread.isFavorited = AlmaApi.boolField(raw, 'isFavorited') ?? false;
    thread.workspaceId = AlmaApi.stringField(raw, 'workspaceId');
    thread.updatedAt = AlmaApi.stringField(raw, 'updatedAt') ?? '';
    thread.createdAt = AlmaApi.stringField(raw, 'createdAt') ?? '';
    thread.model = AlmaApi.stringField(raw, 'model');
    thread.isFavoritePinned = AlmaApi.boolField(raw, 'isFavoritePinned') ?? false;
    thread.favoritePinnedOrder = AlmaApi.numberField(raw, 'favoritePinnedOrder') ?? 0;
    const pinSlot = AlmaApi.numberField(raw, 'sidebarPinSlot');
    thread.sidebarPinSlot = pinSlot !== undefined ? pinSlot : undefined;
    const metadata = raw['metadata'];
    if (metadata !== undefined && typeof metadata === 'object') {
      const meta = metadata as Record<string, Object>;
      const personalRun = meta['personalRun'];
      thread.isBackgroundRun = personalRun !== undefined && personalRun !== null;
      thread.gtdStatus = AlmaApi.stringField(meta, 'gtdStatus') ?? '';
      const labels = AlmaApi.arrayField(meta, 'labelIds');
      if (labels !== undefined) {
        for (const entry of labels) {
          if (typeof entry === 'string') {
            thread.labelIds.push(entry as string);
          }
        }
      }
      const lead = AlmaApi.stringField(meta, 'leadParentId');
      if (lead !== undefined && lead.length > 0 && lead !== id) {
        thread.leadParentId = lead;
      }
    }
    return thread;
  }
}

/** One chat in Recently Deleted (`GET /api/trash/threads`). */
export class TrashedThread {
  /** How long a deleted chat waits on the host before it goes for good. */
  static readonly RETENTION_DAYS: number = 30;

  id: string = '';
  title: string = '';
  deletedAt: string = '';
  expiresAt: string = '';
  messageCount: number = 0;

  displayTitle(): string {
    const t = this.title.trim();
    return t.length === 0 || t === 'New Chat' ? 'New chat' : t;
  }

  /** Whole days until it goes for good, rounded up: never under one. */
  daysLeft(now: number = Date.now()): number {
    const end = this.expiresAt.length > 0
      ? Date.parse(this.expiresAt)
      : (this.deletedAt.length > 0 ? Date.parse(this.deletedAt) + TrashedThread.RETENTION_DAYS * 86400000 : NaN);
    if (Number.isNaN(end)) {
      return TrashedThread.RETENTION_DAYS;
    }
    const day = 86400000;
    const days = Math.ceil((end - now) / day);
    return days < 1 ? 1 : days;
  }

  static daysLeftLabel(days: number): string {
    return days === 1 ? '1 day left' : `${days} days left`;
  }

  static from(raw: Record<string, Object>): TrashedThread | undefined {
    const id = AlmaApi.stringField(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const row = new TrashedThread();
    row.id = id;
    row.title = AlmaApi.stringField(raw, 'title') ?? '';
    row.deletedAt = AlmaApi.stringField(raw, 'deletedAt') ?? '';
    row.expiresAt = AlmaApi.stringField(raw, 'expiresAt') ?? '';
    row.messageCount = AlmaApi.numberField(raw, 'messageCount') ?? 0;
    return row;
  }
}

/** The host's settings fields the thread list reads (`GET /api/settings`). */
export class HostSettings {
  /** `ui.projectThreadSort`: "recent" or "manual". */
  projectThreadSort: string = 'recent';
  /** `ui.projectThreadOrder`: per-project dragged chat order. */
  projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  /** `ui.projectSidebarOrder`: project ids in the sidebar's order. */
  projectOrder: string[] = [];

  static from(parsed: Record<string, Object>): HostSettings {
    const settings = new HostSettings();
    const ui = parsed['ui'];
    if (ui === undefined || typeof ui !== 'object') {
      return settings;
    }
    const obj = ui as Record<string, Object>;
    const sort = AlmaApi.stringField(obj, 'projectThreadSort');
    if (sort === 'manual') {
      settings.projectThreadSort = 'manual';
    }
    const order = obj['projectThreadOrder'];
    if (order !== undefined && typeof order === 'object') {
      const map = order as Record<string, Object>;
      for (const projectId of Object.keys(map)) {
        const value = map[projectId];
        if (Array.isArray(value)) {
          const ids: string[] = [];
          for (const entry of value as Object[]) {
            if (typeof entry === 'string') {
              ids.push(entry as string);
            }
          }
          if (ids.length > 0) {
            settings.projectThreadOrder.put(projectId, ids);
          }
        }
      }
    }
    const sidebar = AlmaApi.arrayField(obj, 'projectSidebarOrder');
    if (sidebar !== undefined) {
      for (const entry of sidebar) {
        if (typeof entry === 'string') {
          settings.projectOrder.push(entry as string);
        }
      }
    }
    return settings;
  }
}

/**
 * Per-project chat order dragged on the computer
 * (`settings.ui.projectThreadOrder`, `{projectId: [threadId, ...]}`).
 */
export class ProjectThreadOrder {
  private readonly map: Map<string, string[]> = new Map<string, string[]>();

  put(projectId: string, ids: string[]): void {
    this.map.set(projectId, ids.slice());
  }

  idsFor(projectId: string): string[] {
    return this.map.get(projectId) ?? [];
  }

  /** The project id the order knows, if any. */
  known(projectId: string): boolean {
    return this.map.has(projectId);
  }

  projectIds(): string[] {
    return Array.from(this.map.keys());
  }

  clone(): ProjectThreadOrder {
    const copy = new ProjectThreadOrder();
    for (const key of this.map.keys()) {
      const ids = this.map.get(key);
      if (ids !== undefined) {
        copy.put(key, ids);
      }
    }
    return copy;
  }
}

export class ThreadWithMessages {
  thread: ThreadSummary | undefined = undefined;
  messages: ChatMessageDto[] = [];
  /**
   * The server's active path (message ids in order), from
   * `metadata.activePath`. The ledger orders by it; empty on an older host.
   */
  activePath: string[] = [];
}

export class ThreadPage {
  messages: ChatMessageDto[] = [];
  offset: number | undefined = undefined;
}

/**
 * The wire shape of one message as the host sends it.
 *
 * Only the fields the ledger and the list need: `id`, `role`, and the metadata
 * the reconciliation rules read (`slotId`, `optimisticId`, `depth`). The text
 * lives in `message.parts`; `ChatMessageDto.text()` reads it.
 */
/** How full the model's context window is (`GET /api/threads/:id/context-usage`). */
export class ContextUsage {
  /** 0..100, as the composer's ring shows it. */
  percent: number = 0;
  totalTokens: number = 0;
  contextWindow: number = 0;

  /** The percentage rounded half up, as the desktop's gauge rounds it. */
  shown(): number {
    return Math.floor(this.percent + 0.5);
  }

  /** A compact token count: "48K", "1.2M". */
  static brief(n: number): string {
    if (n >= 999500) {
      return `${(n / 1000000).toFixed(1)}M`;
    }
    if (n >= 1000) {
      return `${Math.floor(n / 1000 + 0.5)}K`;
    }
    return `${n}`;
  }
}

/** The answer of `POST /api/attachments/image`. */
export class UploadedImage {
  url: string = '';
  filename: string = '';
  mediaType: string = '';
  /** The file's on-disk gallery-cache path on the host, when it sent one. */
  filePath: string | undefined = undefined;
}

/** One file/attachment part of a message. */
export class MessageAttachment {
  mediaType: string = '';
  url: string = '';
  filename: string = '';
}

/** One tool-call part of a message: its name, state and the text of its input/output. */
export class ToolCallPart {
  toolName: string = '';
  /** 'input-streaming' | 'input-available' | 'output-available' | 'output-error' ... */
  state: string = '';
  /** The input, formatted as text (pretty-printed JSON when it is an object). */
  inputText: string = '';
  /** The output, formatted as text (pretty-printed JSON when it is an object). */
  outputText: string = '';
  /** The error message when the call failed. */
  errorText: string = '';
}

/** Formats an arbitrary JSON value (parsed or raw) for a tool input/output panel. */
export function formatToolPayload(value: Object | undefined): string {
  if (value === undefined || value === null) {
    return '';
  }
  if (typeof value === 'string') {
    return value as string;
  }
  if (typeof value === 'number') {
    return `${value as number}`;
  }
  if (typeof value === 'boolean') {
    return (value as boolean) ? 'true' : 'false';
  }
  try {
    return JSON.stringify(value, undefined, 2);
  } catch (e) {
    return '';
  }
}

export class ChatMessageDto {
  id: string = '';
  threadId: string = '';
  role: string = '';
  slotId: string | undefined = undefined;
  optimisticId: string | undefined = undefined;
  depth: number | undefined = undefined;
  /** Concatenated visible text (text parts), for the list and previews. */
  text: string = '';
  /** The model's thinking, when the host sent a reasoning part. */
  reasoning: string = '';
  textParts: StreamTextPart[] = [];
  streamEpoch: string = '';
  streamSeq: number | undefined = undefined;
  /** A tool call's name, when the last part is a tool call. */
  toolName: string = '';
  /** Whether the message has any tool part. */
  hasTool: boolean = false;
  /** The host marked the message as a repeat, so readers leave it hidden. */
  isHiddenRepeat: boolean = false;
  /** A context-only summary row created by conversation compaction. */
  isCompactionSummary: boolean = false;
  /** A completed assistant reply containing only the no-output sentinel. */
  isSilentReply: boolean = false;
  /** The message carries a handoff resource alongside its text. */
  hasEndResources: boolean = false;
  /** The tool call's state: 'input-streaming' | 'output-available' | 'error'... */
  toolState: string = '';
  /** Every tool part the message carries, for the expandable call cards. */
  tools: ToolCallPart[] = [];
  /** File/image parts the message carries. */
  attachments: MessageAttachment[] = [];
  /** The message this one answers (`metadata.replyTo`), for the quote strip. */
  replyTo: ReplyTo | undefined = undefined;
  /** A recorded user message in `metadata.voice`. */
  voice: VoiceNote | undefined = undefined;
  createdAt: string = '';

  /**
   * The row's identity across the optimistic -> server swap: the send
   * identity, never the raw id (postmortem/364). The chat list keys rows by
   * this so the sent bubble is not composed again when the server's row takes
   * its place.
   */
  sendKey(): string {
    return this.optimisticId !== undefined && this.optimisticId.length > 0 ? this.optimisticId : this.id;
  }

  static from(raw: Record<string, Object> | undefined): ChatMessageDto | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = AlmaApi.stringField(raw, 'id');
    if (id === undefined) {
      return undefined;
    }
    const dto = new ChatMessageDto();
    dto.id = id;
    dto.threadId = AlmaApi.stringField(raw, 'threadId') ?? '';
    dto.createdAt = AlmaApi.stringField(raw, 'createdAt') ?? '';

    // `message` is a UIMessage: { role, parts: [{ type: 'text', text }] }.
    const message = raw['message'];
    if (message !== undefined && typeof message === 'object') {
      const msg = message as Record<string, Object>;
      dto.role = AlmaApi.stringField(msg, 'role') ?? '';
      const parts = AlmaApi.arrayField(msg, 'parts');
      if (parts !== undefined) {
        const texts: string[] = [];
        const reasonings: string[] = [];
        for (let index = 0; index < parts.length; index++) {
          const part = parts[index];
          const kind = AlmaApi.stringField(part, 'type');
          const text = AlmaApi.stringField(part, 'text');
          if (kind === 'reasoning' || kind === 'reasoning_text') {
            dto.addTextPart(index, true, text ?? '');
            if (text !== undefined) {
              reasonings.push(text);
            }
            continue;
          }
          // The host's tool parts are `dynamic-tool` (with a `toolName`) or
          // `tool-<name>` — not a plain "tool" type (`Models.kt:296-297`).
          if (kind === 'file') {
            const attachment = new MessageAttachment();
            attachment.mediaType = AlmaApi.stringField(part, 'mediaType') ?? '';
            attachment.url = AlmaApi.stringField(part, 'url') ?? '';
            attachment.filename = AlmaApi.stringField(part, 'filename') ?? '';
            dto.attachments.push(attachment);
            continue;
          }
          if (kind !== undefined && (kind === 'dynamic-tool' || kind.startsWith('tool-'))) {
            dto.hasTool = true;
            const name = kind === 'dynamic-tool'
              ? AlmaApi.stringField(part, 'toolName')
              : kind.substring(5);
            if (name !== undefined && name.length > 0) {
              dto.toolName = name;
            }
            const state = AlmaApi.stringField(part, 'state');
            if (state !== undefined) {
              dto.toolState = state;
            }
            // Carry the full tool part for the expandable card: input (or rawInput),
            // output (some hosts send `result`), and any error text.
            const tool = new ToolCallPart();
            tool.toolName = name !== undefined && name.length > 0 ? name : 'tool';
            tool.state = state ?? '';
            const rawInput = part['input'] ?? part['rawInput'];
            tool.inputText = formatToolPayload(rawInput);
            const rawOutput = part['output'] ?? part['result'];
            tool.outputText = formatToolPayload(rawOutput);
            tool.errorText = AlmaApi.stringField(part, 'errorText') ?? '';
            dto.tools.push(tool);
            continue;
          }
          if (text !== undefined) {
            texts.push(text);
          }
          if (kind === 'text' || text !== undefined) {
            dto.addTextPart(index, false, text ?? '');
          }
        }
        dto.text = texts.join('\n\n');
        dto.reasoning = reasonings.join('\n\n');
      }
    }

    const metadata = raw['metadata'];
    if (metadata !== undefined && typeof metadata === 'object') {
      const meta = metadata as Record<string, Object>;
      dto.slotId = AlmaApi.stringField(meta, 'slotId');
      dto.optimisticId = AlmaApi.stringField(meta, 'optimisticId');
      dto.depth = AlmaApi.numberField(meta, 'depth');
      dto.replyTo = ReplyTo.from(objectAt(meta, 'replyTo'));
      dto.voice = VoiceNote.from(meta['voice']);
      dto.streamEpoch = AlmaApi.stringField(meta, 'streamEpoch') ?? '';
      dto.isHiddenRepeat = (AlmaApi.stringField(meta, 'personalDuplicateOf') ?? '').length > 0;
      dto.isCompactionSummary = AlmaApi.boolField(meta, 'isCompactionSummary') ?? false;
      const endResources = meta['endResources'];
      dto.hasEndResources = Array.isArray(endResources) && (endResources as Object[]).length > 0;
      const sequence = AlmaApi.numberField(meta, 'streamSeq');
      if (sequence !== undefined && Number.isInteger(sequence) && sequence >= 0) {
        dto.streamSeq = sequence;
      }
    }
    dto.isSilentReply = dto.role === 'assistant' && !dto.hasTool && dto.attachments.length === 0
      && !dto.hasEndResources && isNoOutputSentinel(dto.text);
    // The server's row also carries `slotId`/`depth` at the top level on
    // some builds; both clients read either place (`ThreadModel.swift:1290`, row
    // decoding). Metadata wins when both are present.
    if (dto.slotId === undefined) {
      dto.slotId = AlmaApi.stringField(raw, 'slotId');
    }
    if (dto.depth === undefined) {
      dto.depth = AlmaApi.numberField(raw, 'depth');
    }
    return dto;
  }

  private addTextPart(index: number, reasoning: boolean, text: string): void {
    const part = new StreamTextPart();
    part.index = index;
    part.reasoning = reasoning;
    part.text = text;
    this.textParts.push(part);
  }
}

const NO_OUTPUT_WORDS = '(?:no output|nothing to report|无输出|無輸出|没有输出|沒有輸出|无内容|出力なし)';
const NO_OUTPUT_BARE = new RegExp("^[\\s\"'`*_“”「」『』]*" + NO_OUTPUT_WORDS
  + "[\\s\"'`*_“”「」『』。.]*$", 'i');
const NO_OUTPUT_TAIL = new RegExp("[(（]\\s*" + NO_OUTPUT_WORDS + "\\s*[)）][\\s\"'`*_“”「」『』。.]*$", 'i');
const NO_OUTPUT_STRAY = new RegExp("^[\\s\"'`*_“”「」『』]*[(（]\\s*" + NO_OUTPUT_WORDS
  + "[^()（）\\n]{0,16}[)）][\\s\"'`*_“”「」『』。.]*$", 'i');

function isNoOutputSentinel(raw: string): boolean {
  const text = raw.trim();
  return text.length > 0 && (NO_OUTPUT_BARE.test(text) || NO_OUTPUT_STRAY.test(text) || NO_OUTPUT_TAIL.test(text));
}

function objectAt(raw: Record<string, Object>, key: string): Record<string, Object> | undefined {
  const value = raw[key];
  return value !== undefined && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object>
    : undefined;
}

function decodeUtf8(bytes: Uint8Array): string {
  return new util.TextDecoder().decodeToString(bytes);
}
