import { TunnelHttpResponse } from '../relay/RelayClient';
import { HostTransport } from './HostTransport';
import { PendingQuestion, QuestionAnswer } from './HandoffQuestions';
import { PendingApproval } from './HandoffApprovals';
import { ReplyTo } from '../chat/MessageReply';
import { ScheduledSend } from '../chat/ScheduledSend';
import { VoiceNote } from '../chat/VoiceNote';
import { StreamTextPart } from '../chat/ChatTextStream';
import { ActivityItem } from '../chat/ActivityFolding';
import { McpResult } from '../chat/McpResult';
import { ToolGroupSummaryBackend, ToolGroupSummaryResponse } from '../chat/ToolGroupSummaries';
import { SideAgent, SideChat, SideChatCreated, SideChatRow, SideRecord } from '../chat/SideChat';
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
/** One HTTP response from the paired host, preserving status for newer and
 * optional endpoints whose absence has a meaningful UI state. */
export class ApiRawResponse {
  status: number = 0;
  text: string = '';
}

/** An HTTP failure whose status changes the UI state (for example, an older host without Recently Deleted). */
export class ApiRequestError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

/** Binary body and MIME type from a paired host resource request. */
export class WidgetAssetData {
  readonly body: Uint8Array;
  readonly contentType: string;

  constructor(body: Uint8Array, contentType: string) {
    this.body = body;
    this.contentType = contentType;
  }
}

export class AlmaApi implements ToolGroupSummaryBackend {
  private readonly client: HostTransport;
  private readonly device: DeviceHeaders | undefined;
  private revoked: boolean = false;
  /** Immutable gallery previews and originals share their mobile cache keys. */
  private readonly chatImageCache: Map<string, Uint8Array> = new Map<string, Uint8Array>();
  private readonly widgetShareCache: Map<string, WidgetShareInfo> = new Map<string, WidgetShareInfo>();
  private widgetShareListLoaded: boolean = false;
  private widgetShareFlight: Promise<void> | undefined = undefined;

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

  /** `GET /api/threads/:id/subagent-messages` — stored subagent transcripts,
   *  keyed by the parent Task / Agent tool call. */
  async subagentMessages(threadId: string): Promise<SubagentTranscriptRow[]> {
    const body = await this.getText(`/api/threads/${encodeURIComponent(threadId)}/subagent-messages`);
    if (body === undefined) return [];
    try {
      const parsed = JSON.parse(body) as Object;
      if (!Array.isArray(parsed)) return [];
      const rows: SubagentTranscriptRow[] = [];
      for (const value of parsed as Object[]) {
        if (value === null || typeof value !== 'object' || Array.isArray(value)) continue;
        const raw = value as Record<string, Object>;
        const toolCallId = AlmaApi.stringField(raw, 'parentToolCallId');
        const message = ChatMessageDto.from(raw);
        if (toolCallId === undefined || message === undefined) continue;
        const metadata = objectAt(raw, 'metadata');
        const row = new SubagentTranscriptRow();
        row.toolCallId = toolCallId;
        row.taskId = AlmaApi.stringField(metadata ?? {}, 'subagentTaskId') ?? AlmaApi.subagentTaskIdFromMessageId(message.id);
        row.message = message;
        rows.push(row);
      }
      return rows;
    } catch (_) {
      return [];
    }
  }

  /** `GET /api/threads/:id/subagents/live` — full current snapshots from
   *  the running-turn accumulator. These replace, rather than append to, the
   *  stored transcript while a subagent is live (PM-492). */
  async liveSubagents(threadId: string): Promise<SubagentTranscriptRow[]> {
    const body = await this.getText(`/api/threads/${encodeURIComponent(threadId)}/subagents/live`);
    if (body === undefined) return [];
    try {
      const parsed = JSON.parse(body) as Object;
      if (!Array.isArray(parsed)) return [];
      const rows: SubagentTranscriptRow[] = [];
      for (const value of parsed as Object[]) {
        if (value === null || typeof value !== 'object' || Array.isArray(value)) continue;
        const snapshot = value as Record<string, Object>;
        const context = objectAt(snapshot, 'context');
        const rawMessage = objectAt(snapshot, 'message');
        const toolCallId = context === undefined ? undefined : AlmaApi.stringField(context, 'parentToolCallId');
        if (toolCallId === undefined || rawMessage === undefined) continue;
        const messageId = AlmaApi.stringField(rawMessage, 'id');
        if (messageId === undefined) continue;
        const wrapped: Record<string, Object> = {};
        wrapped['id'] = messageId;
        wrapped['threadId'] = threadId;
        wrapped['message'] = rawMessage;
        const message = ChatMessageDto.from(wrapped);
        if (message === undefined) continue;
        const row = new SubagentTranscriptRow();
        row.toolCallId = toolCallId;
        row.taskId = AlmaApi.stringField(context ?? {}, 'taskId');
        row.message = message;
        rows.push(row);
      }
      return rows;
    } catch (_) {
      return [];
    }
  }

  private static subagentTaskIdFromMessageId(messageId: string): string | undefined {
    const base = messageId.split('--').pop() ?? messageId;
    if (!base.startsWith('subagent-')) return undefined;
    const tail = base.substring('subagent-'.length);
    const lastDash = tail.lastIndexOf('-');
    if (lastDash <= 0) return undefined;
    const timestamp = tail.substring(lastDash + 1);
    if (timestamp.length === 0 || !/^\d+$/.test(timestamp)) return undefined;
    const taskId = tail.substring(0, lastDash);
    return taskId.length > 0 ? taskId : undefined;
  }

  /**
   * `PUT /api/threads/:id/scheduled-send` — the host stores and fires this
   * even when the phone is asleep. The response includes the normalized time.
   */
  async setScheduledSend(threadId: string, text: string, at: number): Promise<ScheduledSend | undefined> {
    const response = await this.request('PUT', ScheduledSend.path(threadId),
      JSON.stringify(ScheduledSend.requestBody(text, at)));
    if (response === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(response) as Record<string, Object>;
      const scheduled = parsed['scheduledSend'];
      if (scheduled === undefined || scheduled === null || typeof scheduled !== 'object' || Array.isArray(scheduled)) {
        return undefined;
      }
      return ScheduledSend.from(scheduled as Record<string, Object>);
    } catch (e) {
      return undefined;
    }
  }

  /** `DELETE /api/threads/:id/scheduled-send`. */
  async cancelScheduledSend(threadId: string): Promise<boolean> {
    return (await this.request('DELETE', ScheduledSend.path(threadId), undefined)) !== undefined;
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

  /** `GET /api/side-chats?parent=...`; undefined means this host has no route
   *  yet or the request failed, as the phone clients handle older hosts. */
  async sideChats(parent: string): Promise<SideChatRow[] | undefined> {
    const response = await this.requestResponse('GET', `/api/side-chats?parent=${encodeURIComponent(parent)}`, undefined);
    if (response.status < 200 || response.status > 299) return undefined;
    try {
      const parsed = JSON.parse(response.text) as Object;
      if (!Array.isArray(parsed)) return [];
      const out: SideChatRow[] = [];
      for (const raw of parsed as Object[]) {
        const row = SideChatRow.from(raw);
        if (row !== undefined) out.push(row);
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /** Whether this host supports agent-session side chats. */
  async keepsSideChats(): Promise<boolean> {
    return await this.sideChats(`${SideAgent.PREFIX}${SideAgent.LOCAL_HOST}:`) !== undefined;
  }

  /** Branch at `messageId` and attach the side record exactly as the phones do. */
  async branchSideChat(id: string, messageId: string, title: string, run: boolean): Promise<SideChatCreated | undefined> {
    const body: Record<string, Object> = {};
    body['targetMessageId'] = messageId;
    body['title'] = title;
    const side: Record<string, Object> = {};
    side['run'] = run;
    body['side'] = side;
    const response = await this.requestResponse('POST', `/api/threads/${encodeURIComponent(id)}/branch`, JSON.stringify(body));
    return response.status >= 200 && response.status <= 299 ? this.sideChatCreated(response.text, id, run) : undefined;
  }

  /** Creates a side chat about a coding agent session in its project when
   *  that folder exists on this host. */
  async createSideChat(agent: SideAgent, title: string, model: string | undefined, run: boolean,
    workspaceId: string | undefined): Promise<SideChatCreated | undefined> {
    const body: Record<string, Object> = {};
    body['title'] = title;
    body['sideChat'] = agent.json();
    const side: Record<string, Object> = {};
    side['run'] = run;
    body['side'] = side;
    if (model !== undefined && model.length > 0) body['model'] = model;
    if (workspaceId !== undefined && workspaceId.length > 0) body['workspaceId'] = workspaceId;
    else body['noProject'] = true;
    const response = await this.requestResponse('POST', '/api/threads', JSON.stringify(body));
    if (response.status < 200 || response.status > 299) return undefined;
    if (!this.responseHasSideAgent(response.text)) {
      try {
        const raw = JSON.parse(response.text) as Record<string, Object>;
        const oldThread = ThreadSummary.from(raw);
        if (oldThread !== undefined) await this.deleteThread(oldThread.id);
      } catch (_) {
        // No usable thread id to remove.
      }
      return undefined;
    }
    const created = this.sideChatCreated(response.text, agent.parent(), run, agent);
    return created;
  }

  /** `PUT /api/threads/:id`, preserving the host timestamp for a preference flip. */
  async saveSide(id: string, record: SideRecord): Promise<boolean> {
    const metadata: Record<string, Object> = {};
    metadata['side'] = record.json();
    const body: Record<string, Object> = { 'skipUpdatedAt': true, 'metadata': metadata };
    return await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, JSON.stringify(body)) !== undefined;
  }

  /** `POST /api/refs/snippets` — the reference a main chat can bring back. */
  async createSnippet(threadId: string, messageId: string | undefined, text: string, title: string): Promise<string | undefined> {
    const body: Record<string, Object> = { 'threadId': threadId, 'text': text, 'title': title };
    if (messageId !== undefined) {
      body['messageId'] = messageId;
    }
    const response = await this.request('POST', '/api/refs/snippets', JSON.stringify(body));
    if (response === undefined) return undefined;
    try {
      const uri = AlmaApi.stringField(JSON.parse(response) as Record<string, Object>, 'uri');
      return uri !== undefined && uri.length > 0 ? uri : undefined;
    } catch (_) {
      return undefined;
    }
  }

  /** Resolve an agent's cwd to the host's workspace (`POST /api/workspaces/resolve-path`). */
  async resolveWorkspacePath(path: string): Promise<Workspace | undefined> {
    const response = await this.request('POST', '/api/workspaces/resolve-path', JSON.stringify({ 'path': path }));
    if (response === undefined) return undefined;
    try {
      const raw = JSON.parse(response) as Record<string, Object>;
      const id = AlmaApi.stringField(raw, 'id');
      if (id === undefined) return undefined;
      const workspace = new Workspace();
      workspace.id = id;
      workspace.name = AlmaApi.stringField(raw, 'name') ?? '';
      workspace.path = AlmaApi.stringField(raw, 'path') ?? '';
      workspace.isTemporary = AlmaApi.boolField(raw, 'isTemporary') ?? false;
      workspace.isWorktree = AlmaApi.boolField(raw, 'isWorktree') ?? false;
      workspace.parentWorkspaceId = AlmaApi.stringField(raw, 'parentWorkspaceId');
      workspace.threadCount = AlmaApi.numberField(raw, 'threadCount') ?? 0;
      return workspace;
    } catch (_) {
      return undefined;
    }
  }

  private sideChatCreated(text: string, parent: string, run: boolean, agent?: SideAgent): SideChatCreated | undefined {
    try {
      const raw = JSON.parse(text) as Record<string, Object>;
      const thread = ThreadSummary.from(raw);
      if (thread === undefined) return undefined;
      const metadataValue = raw['metadata'];
      const metadata = metadataValue !== undefined && metadataValue !== null && typeof metadataValue === 'object' && !Array.isArray(metadataValue)
        ? metadataValue as Record<string, Object> : ({} as Record<string, Object>);
      const pathValue = metadata['activePath'];
      const activePathCount = Array.isArray(pathValue) ? pathValue.length : 0;
      const recorded = SideRecord.from(metadata['side']);
      const selectedAgent = SideAgent.from(metadata['sideChat']) ?? agent;
      const base = recorded?.base ?? activePathCount;
      const side = new SideChat(recorded ?? new SideRecord(parent, base, run), selectedAgent);
      return new SideChatCreated(thread, side, base);
    } catch (_) {
      return undefined;
    }
  }

  private responseHasSideAgent(text: string): boolean {
    try {
      const raw = JSON.parse(text) as Record<string, Object>;
      const metadata = raw['metadata'];
      if (metadata === undefined || metadata === null || typeof metadata !== 'object' || Array.isArray(metadata)) return false;
      return SideAgent.from((metadata as Record<string, Object>)['sideChat']) !== undefined;
    } catch (_) {
      return false;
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

  /**
   * `POST /api/voice-notes` stores raw audio in the host gallery cache. The
   * returned `VoiceNote` is sent in `userMessageMetadata.voice`, alongside the
   * recognized words, matching the mobile clients.
   */
  async uploadVoiceNote(data: Uint8Array, mediaType: string = 'audio/mp4', filename: string = 'voice.m4a'):
    Promise<VoiceNoteUploadResult> {
    if (data.length === 0) {
      return new VoiceNoteUploadResult(0, undefined);
    }
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    headers.set('content-type', mediaType);
    headers.set('x-alma-filename', filename);
    const response = await this.client.fetch('POST', '/api/voice-notes', headers, data);
    this.inspect(response);
    if (response.status < 200 || response.status > 299) {
      Logger.warn(`upload voice note -> ${response.status}`);
      return new VoiceNoteUploadResult(response.status, undefined);
    }
    try {
      const parsed = JSON.parse(decodeUtf8(response.body)) as Record<string, Object>;
      return new VoiceNoteUploadResult(response.status, VoiceNote.from(parsed));
    } catch (e) {
      return new VoiceNoteUploadResult(response.status, undefined);
    }
  }

  /** Downloads a host voice capsule through the paired HTTP transport. */
  async voiceNoteData(url: string): Promise<Uint8Array | undefined> {
    if (url.length === 0) {
      return undefined;
    }
    return this.imageData(url);
  }

  /** Fetches the computer's spoken version of one reply chunk. */
  async voiceAudio(text: string): Promise<Uint8Array | undefined> {
    if (text.length === 0) {
      return undefined;
    }
    const headers = new Map<string, string>();
    headers.set('accept', 'audio/wav');
    headers.set('content-type', 'application/json');
    this.device?.apply(headers);
    const body = new util.TextEncoder().encodeInto(JSON.stringify({ 'text': text }));
    const response = await this.client.fetch('POST', '/api/tts/generate', headers, body);
    this.inspect(response);
    if (response.status < 200 || response.status > 299 || response.body.length === 0) {
      Logger.warn(`api POST /api/tts/generate -> ${response.status}`);
      return undefined;
    }
    const mediaType = response.headers.get('content-type') ?? '';
    if (mediaType.length > 0 && !mediaType.startsWith('audio/')) {
      Logger.warn('api POST /api/tts/generate returned non-audio data');
      return undefined;
    }
    return response.body;
  }

  /** `POST /api/dictation/polish` — clean up one held dictation transcript. */
  async polishDictation(text: string): Promise<string | undefined> {
    if (text.trim().length === 0) {
      return undefined;
    }
    const response = await this.request('POST', '/api/dictation/polish', JSON.stringify({ 'text': text }));
    if (response === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(response) as Record<string, Object>;
      return AlmaApi.stringField(parsed, 'text');
    } catch (e) {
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

  /** The chat row's server-sized image copy. Full-screen viewers keep using
   * imageData(), so they always ask for the original. */
  async chatImageData(src: string, tall: number): Promise<Uint8Array | undefined> {
    const local = tall > 0 && !src.startsWith('data:') ? AlmaApi.localImagePath(src) : undefined;
    if (local === undefined || !AlmaApi.hasSmallCopy(local)) return this.imageData(src);
    const baseKey = local;
    const whole = this.chatImageCache.get(`${baseKey}\nwhole`);
    if (whole !== undefined) return whole;
    const small = this.chatImageCache.get(`${baseKey}\nsmall`);
    if (small !== undefined) return small;
    const path = `${local}${local.includes('?') ? '&' : '?'}preview=${Math.max(1, Math.round(tall))}`;
    const response = await this.client.fetch('GET', path, new Map<string, string>());
    this.inspect(response);
    if (response.status < 200 || response.status > 299 || response.body.length === 0) return undefined;
    const isSmall = response.headers.get('x-alma-preview') !== undefined;
    this.chatImageCache.set(`${baseKey}\n${isSmall ? 'small' : 'whole'}`, response.body);
    while (this.chatImageCache.size > 64) {
      let first: string | undefined = undefined;
      for (const key of this.chatImageCache.keys()) {
        first = key;
        break;
      }
      if (first === undefined) break;
      this.chatImageCache.delete(first);
    }
    return response.body;
  }

  private static hasSmallCopy(path: string): boolean {
    return path.startsWith('/api/gallery/cache/') || path.startsWith('/api/files-abs-binary?') ||
      path.startsWith('/api/herdr/image/') || path.startsWith('/api/herdr/sent?') || path.startsWith('/api/herdr/file?');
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

  /** The subagent detail's task status; 404 means the registry has forgotten
   *  this task, while other HTTP failures are retried by the caller. */
  async subagentTaskDetail(taskId: string): Promise<AgentTaskDetail | undefined> {
    const response = await this.requestResponse('GET', `/api/agents/tasks/${encodeURIComponent(taskId)}`, undefined);
    if (response.status === 404) return undefined;
    if (response.status < 200 || response.status > 299) {
      throw new Error(`GET /api/agents/tasks/${taskId} returned HTTP ${response.status}`);
    }
    try {
      return this.parseAgentTaskDetail(JSON.parse(response.text) as Record<string, Object>, taskId);
    } catch (_) {
      return undefined;
    }
  }

  /** `POST /api/agents/tasks/:id/resume` with the new id/status, for the
   *  chat's inline Resume action. `resumeAgentTask` remains the boolean API
   *  used by the Agents screen. */
  async resumeAgentTaskState(taskId: string): Promise<AgentTaskDetail | undefined> {
    const response = await this.requestResponse('POST', `/api/agents/tasks/${encodeURIComponent(taskId)}/resume`, '{}');
    if (response.status < 200 || response.status > 299) {
      throw new Error(`POST /api/agents/tasks/${taskId}/resume returned HTTP ${response.status}`);
    }
    try {
      return this.parseAgentTaskDetail(JSON.parse(response.text) as Record<string, Object>, '');
    } catch (_) {
      return new AgentTaskDetail();
    }
  }

  private parseAgentTaskDetail(parsed: Record<string, Object>, fallbackTaskId: string): AgentTaskDetail {
    const detail = new AgentTaskDetail();
    const task = objectAt(parsed, 'task');
    if (task !== undefined) {
      detail.id = AlmaApi.stringField(task, 'id') ?? fallbackTaskId;
      detail.description = AlmaApi.stringField(task, 'description') ?? '';
      detail.prompt = AlmaApi.stringField(task, 'prompt') ?? '';
      detail.type = AlmaApi.stringField(task, 'type') ?? '';
      detail.model = AlmaApi.stringField(task, 'model') ?? '';
      detail.status = AlmaApi.stringField(task, 'status') ?? '';
      detail.updatedAt = AlmaApi.stringField(task, 'updatedAt') ?? '';
      const result = task['result'];
      if (typeof result === 'string') {
        detail.result = result as string;
      } else {
        const resultObject = objectAt(task, 'result');
        detail.result = AlmaApi.stringField(resultObject ?? {}, 'result') ?? '';
        detail.error = AlmaApi.stringField(resultObject ?? {}, 'error') ?? '';
      }
    }
    const messages = AlmaApi.arrayField(parsed, 'messages');
    if (messages !== undefined) {
      for (const raw of messages) {
        const message = new AgentTaskMessage();
        message.role = AlmaApi.stringField(raw, 'role') ?? '';
        message.content = AlmaApi.stringField(raw, 'content') ?? '';
        message.createdAt = AlmaApi.stringField(raw, 'createdAt') ?? '';
        detail.messages.push(message);
      }
    }
    return detail;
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
      return this.parseAgentTaskDetail(parsed, taskId);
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
          const providerId = AlmaApi.stringField(raw, 'providerId') ?? '';
          model.id = id;
          model.modelId = id;
          model.name = AlmaApi.stringField(raw, 'name') ?? id;
          model.providerId = providerId;
          model.providerName = AlmaApi.stringField(raw, 'providerName') ?? '';
          model.agent = AlmaApi.stringField(raw, 'providerType') === 'acp';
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
  async setThreadArchived(id: string, archived: boolean, previousStatus: string = 'inbox'): Promise<boolean> {
    const metadata: Record<string, Object> = {};
    metadata['gtdStatus'] = archived ? 'archived' : 'inbox';
    if (archived) {
      metadata['archivedFrom'] = previousStatus.length > 0 && previousStatus !== 'archived' ? previousStatus : 'inbox';
    }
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

  /** `PUT /api/threads/:id` — unarchive under the prior status and clear its saved source. */
  async restoreArchivedThread(id: string, status: string): Promise<boolean> {
    const metadata: Record<string, Object | null> = { 'gtdStatus': status, 'archivedFrom': null };
    const bodyValue: Record<string, Object> = {};
    bodyValue['metadata'] = metadata;
    const body = JSON.stringify(bodyValue);
    return await this.request('PUT', `/api/threads/${encodeURIComponent(id)}`, body) !== undefined;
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

  /** `POST /api/threads/:id/read` — a read here syncs to the host and other devices. */
  async markThreadRead(id: string): Promise<boolean> {
    return (await this.request('POST', `/api/threads/${encodeURIComponent(id)}/read`, '{}')) !== undefined;
  }

  /** `GET /api/trash/threads` — Recently Deleted, newest deleted first. */
  async trashedThreads(): Promise<TrashedThread[]> {
    const response = await this.requestResponse('GET', '/api/trash/threads', undefined);
    if (response.status < 200 || response.status > 299) {
      throw new ApiRequestError(response.status, `GET /api/trash/threads returned HTTP ${response.status}`);
    }
    try {
      const parsed = JSON.parse(response.text) as Record<string, Object>;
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
    const path = `/api/trash/threads/${encodeURIComponent(id)}/restore`;
    const response = await this.requestResponse('POST', path, '{}');
    if (response.status < 200 || response.status > 299) {
      throw new ApiRequestError(response.status, `POST ${path} returned HTTP ${response.status}`);
    }
    try {
      const parsed = JSON.parse(response.text) as Record<string, Object>;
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
    const path = `/api/trash/threads/${encodeURIComponent(id)}`;
    const response = await this.requestResponse('DELETE', path, undefined);
    if (response.status < 200 || response.status > 299) {
      throw new ApiRequestError(response.status, `DELETE ${path} returned HTTP ${response.status}`);
    }
    return true;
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

  /**
   * `PUT /api/settings` — the per-project drag order
   * (`ui.projectThreadOrder = {projectId: [threadId, ...]}`).
   */
  async setProjectThreadOrder(order: ProjectThreadOrder): Promise<boolean> {
    const map: Record<string, Object> = {};
    for (const projectId of order.projectIds()) {
      const ids = order.idsFor(projectId);
      if (ids.length > 0) {
        map[projectId] = ids;
      }
    }
    const ui: Record<string, Object> = {};
    ui['projectThreadOrder'] = map;
    const body: Record<string, Object> = {};
    body['ui'] = ui;
    const text = await this.request('PUT', '/api/settings', JSON.stringify(body));
    return text !== undefined;
  }

  /** `PUT /api/settings` — enable manual order and persist the dragged rows together. */
  async setProjectThreadManualOrder(order: ProjectThreadOrder): Promise<boolean> {
    const map: Record<string, Object> = {};
    for (const projectId of order.projectIds()) {
      const ids = order.idsFor(projectId);
      if (ids.length > 0) {
        map[projectId] = ids;
      }
    }
    const ui: Record<string, Object> = {};
    ui['projectThreadSort'] = 'manual';
    ui['projectThreadOrder'] = map;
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

  /** `POST /api/translate/live` — translates one or more completed prose blocks. */
  async translateLive(segments: string[], source: string, target: string): Promise<LiveTranslationResponse | undefined> {
    const body: Record<string, Object> = {};
    body['segments'] = segments;
    body['source'] = source;
    body['target'] = target;
    const text = await this.request('POST', '/api/translate/live', JSON.stringify(body));
    if (text === undefined) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      const result = new LiveTranslationResponse();
      const translations = parsed['translations'];
      if (Array.isArray(translations)) {
        for (const value of translations as Object[]) {
          result.translations.push(typeof value === 'string' ? value as string : '');
        }
      }
      const skipped = parsed['skipped'];
      if (Array.isArray(skipped)) {
        for (const value of skipped as Object[]) {
          result.skipped.push(value === true);
        }
      }
      return result;
    } catch (e) {
      return undefined;
    }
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

  /** The share record for a widgetRenderer card, loaded from the phone clients' existing endpoint. */
  async widgetShare(sourceKey: string, refresh: boolean = false): Promise<WidgetShareInfo | undefined> {
    if (!refresh && this.widgetShareCache.has(sourceKey)) return this.widgetShareCache.get(sourceKey);
    if (refresh) this.widgetShareListLoaded = false;
    if (!this.widgetShareListLoaded) {
      if (this.widgetShareFlight === undefined) this.widgetShareFlight = this.loadWidgetShareList(refresh);
      try {
        await this.widgetShareFlight;
      } catch (_) {
        this.widgetShareListLoaded = false;
        this.widgetShareFlight = undefined;
      }
    }
    return this.widgetShareCache.get(sourceKey);
  }

  private async loadWidgetShareList(refresh: boolean): Promise<void> {
    let response: ApiRawResponse;
    try {
      response = await this.requestResponse('GET', refresh ? '/api/cards/shares?refresh=1' : '/api/cards/shares', undefined);
    } catch (_) {
      this.widgetShareListLoaded = false;
      this.widgetShareFlight = undefined;
      return;
    }
    if (response.status < 200 || response.status > 299) {
      this.widgetShareListLoaded = false;
      this.widgetShareFlight = undefined;
      return;
    }
    try {
      const body = JSON.parse(response.text) as Record<string, Object>;
      const rows = AlmaApi.arrayField(body, 'shares') ?? [];
      this.widgetShareCache.clear();
      for (const raw of rows) {
        const info = WidgetShareInfo.from(raw);
        if (info !== undefined) this.widgetShareCache.set(info.sourceKey, info);
      }
      this.widgetShareListLoaded = true;
    } catch (_) {
      this.widgetShareListLoaded = false;
    }
    this.widgetShareFlight = undefined;
  }

  /** Publishes a raw widgetRenderer card through the phone clients' existing POST /api/cards/share route. */
  async shareWidget(sourceKey: string, title: string, description: string, html: string,
    dark: boolean, cardId: string = ''): Promise<WidgetShareInfo | undefined> {
    const body: Record<string, Object> = { 'sourceKey': sourceKey, 'dark': dark, 'html': html };
    if (title.length > 0) body['title'] = title;
    if (description.length > 0) body['description'] = description;
    if (cardId.length > 0) body['cardId'] = cardId;
    const response = await this.requestResponse('POST', '/api/cards/share', JSON.stringify(body));
    if (response.status < 200 || response.status > 299) return undefined;
    try {
      const info = WidgetShareInfo.from(JSON.parse(response.text) as Record<string, Object>);
      if (info !== undefined) {
        this.widgetShareCache.set(sourceKey, info);
        this.widgetShareListLoaded = false;
      }
      return info;
    } catch (_) {
      return undefined;
    }
  }

  async updateWidgetShareExpiry(sourceKey: string, slug: string, days: number): Promise<WidgetShareInfo | undefined> {
    const body = JSON.stringify({ 'sourceKey': sourceKey, 'slug': slug, 'expiresInDays': days });
    const response = await this.requestResponse('PATCH', '/api/cards/share', body);
    return this.updatedWidgetShare(response, sourceKey);
  }

  async updateWidgetSharePasscode(sourceKey: string, slug: string, passcode: string): Promise<WidgetShareInfo | undefined> {
    const body = JSON.stringify({ 'sourceKey': sourceKey, 'slug': slug, 'passcode': passcode });
    const response = await this.requestResponse('PATCH', '/api/cards/share', body);
    return this.updatedWidgetShare(response, sourceKey);
  }

  private updatedWidgetShare(response: ApiRawResponse, sourceKey: string): WidgetShareInfo | undefined {
    if (response.status < 200 || response.status > 299) return undefined;
    try {
      const info = WidgetShareInfo.from(JSON.parse(response.text) as Record<string, Object>);
      if (info !== undefined) this.widgetShareCache.set(sourceKey, info);
      return info;
    } catch (_) {
      return undefined;
    }
  }

  async unshareWidget(sourceKey: string, slug: string): Promise<boolean> {
    const path = `/api/cards/share?sourceKey=${encodeURIComponent(sourceKey)}&slug=${encodeURIComponent(slug)}`;
    const response = await this.requestResponse('DELETE', path, undefined);
    if (response.status < 200 || response.status > 299) return false;
    this.widgetShareCache.delete(sourceKey);
    this.widgetShareListLoaded = false;
    return true;
  }

  /** The mobile message link action, backed by the host's herdr open-url route. */
  async openUrlOnComputer(url: string): Promise<boolean | undefined> {
    const response = await this.requestResponse('POST', '/api/herdr/open-url',
      JSON.stringify({ 'url': url, 'chrome': true }));
    if (response.status === 404) return undefined;
    return response.status >= 200 && response.status <= 299;
  }

  /** Fetches one companion asset using the exact `/api/cards/:id/assets/*`
   * route the iOS and Android widget WebViews load through their paired host. */
  async widgetAssetData(path: string): Promise<WidgetAssetData | undefined> {
    if (!path.startsWith('/api/cards/') || !path.includes('/assets/')) return undefined;
    const headers = new Map<string, string>();
    headers.set('accept', '*/*');
    this.device?.apply(headers);
    const response = await this.client.fetch('GET', path, headers);
    this.inspect(response);
    if (response.status < 200 || response.status > 299) return undefined;
    const contentType = response.headers.get('content-type') ?? 'application/octet-stream';
    return new WidgetAssetData(response.body, contentType.split(';', 1)[0].trim());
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

  /**
   * Calls a host endpoint while preserving its HTTP status. Settings pages use
   * this for optional routes such as quotas, where an older host's 400/404
   * needs to be distinguished from a network failure. Device identity and the
   * encrypted HostTransport still apply to every request.
   */
  async requestResponse(method: string, path: string, jsonBody: string | undefined): Promise<ApiRawResponse> {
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
    const out = new ApiRawResponse();
    out.status = response.status;
    try {
      out.text = decodeUtf8(response.body);
    } catch (e) {
      out.text = '';
    }
    return out;
  }

  /** POST used by the phone clients' generated tool and step summaries. */
  async post(path: string, body: Record<string, Object>): Promise<ToolGroupSummaryResponse> {
    const response = await this.requestResponse('POST', path, JSON.stringify(body));
    return new ToolGroupSummaryResponse(response.status, response.text);
  }

  /** A request returning the response body as text, or undefined on a non-2xx. */
  private async request(method: string, path: string, jsonBody: string | undefined): Promise<string | undefined> {
    const response = await this.requestResponse(method, path, jsonBody);
    if (response.status < 200 || response.status > 299) {
      Logger.warn(`api ${method} ${path} -> ${response.status}`);
      return undefined;
    }
    return response.text;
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

/** The index-aligned response from `POST /api/translate/live`. */
export class LiveTranslationResponse {
  translations: string[] = [];
  skipped: boolean[] = [];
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
  error: string = '';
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

/** One stored or live ordinary-chat subagent transcript. */
export class SubagentTranscriptRow {
  toolCallId: string = '';
  taskId: string | undefined = undefined;
  message: ChatMessageDto = new ChatMessageDto();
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
  /** `<providerId>:<modelId>`, the key a chat stores as its model. */
  id: string = '';
  name: string = '';
  providerId: string = '';
  providerName: string = '';
  /** The model's own id without its provider prefix (`GET /api/models` `id`). */
  modelId: string = '';
  /** Whether the model supports reasoning effort levels. */
  reasoning: boolean = false;
  reasoningLevels: string[] = [];
  /** An ACP agent rather than a provider's model (`providerType: "acp"`). */
  agent: boolean = false;

  /** A name without its resource path (Fireworks `accounts/<acct>/models/<name>`). */
  static shortName(name: string): string {
    if (!name.startsWith('accounts/')) return name;
    const parts = name.split('/', 4);
    if (parts.length !== 4 || parts[1].length === 0 || parts[3].length === 0) return name;
    if (parts[2] !== 'models' && parts[2] !== 'routers') return name;
    const model = parts[1] === 'fireworks' ? parts[3] : `${parts[1]}/${parts[3]}`;
    return parts[2] === 'routers' ? `${model} · router` : model;
  }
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
  /** The bot this is (or was) the 1:1 chat of (`metadata.botDm.botId`). */
  botDmId: string | undefined = undefined;
  isGenerating: boolean = false;
  isFavorited: boolean = false;
  /** Renamed by a person (`metadata.titleByUser`), not named by Alma. */
  titleByUser: boolean = false;
  /** Last read on any device (`metadata.readAt`), in epoch milliseconds. */
  readAt: number | undefined = undefined;
  workspaceId: string | undefined = undefined;
  updatedAt: string = '';
  createdAt: string = '';
  model: string | undefined = undefined;
  /** The GTD status: "archived" keeps a chat off the list (metadata.gtdStatus). */
  gtdStatus: string = '';
  /** The GTD status to restore when leaving Archived (`metadata.archivedFrom`). */
  archivedFrom: string | undefined = undefined;
  /** Labels the chat carries (`metadata.labelIds`). */
  labelIds: string[] = [];
  /** Pinned among the favorites (`isFavoritePinned` / `favoritePinnedOrder`). */
  isFavoritePinned: boolean = false;
  favoritePinnedOrder: number = 0;
  /** Persisted Lead parent (`metadata.leadParentId`), for nesting. */
  leadParentId: string | undefined = undefined;
  /** Desktop sidebar pin slot (1..3). */
  sidebarPinSlot: number | undefined = undefined;
  /** A chat started for a background task (`metadata.personalRun`). */
  isBackgroundRun: boolean = false;
  /** Message the host will send later (`metadata.scheduledSend`). */
  scheduledSend: ScheduledSend | undefined = undefined;

  /** True when the chat is archived on the host. */
  isArchived(): boolean {
    return this.gtdStatus === 'archived';
  }

  /** A copy of this row with `changes` applied, for in-place updates. */
  copy(): ThreadSummary {
    const copy = new ThreadSummary();
    copy.id = this.id;
    copy.title = this.title;
    copy.botDmId = this.botDmId;
    copy.isGenerating = this.isGenerating;
    copy.isFavorited = this.isFavorited;
    copy.titleByUser = this.titleByUser;
    copy.readAt = this.readAt;
    copy.workspaceId = this.workspaceId;
    copy.updatedAt = this.updatedAt;
    copy.createdAt = this.createdAt;
    copy.model = this.model;
    copy.gtdStatus = this.gtdStatus;
    copy.archivedFrom = this.archivedFrom;
    copy.isFavoritePinned = this.isFavoritePinned;
    copy.favoritePinnedOrder = this.favoritePinnedOrder;
    copy.leadParentId = this.leadParentId;
    copy.sidebarPinSlot = this.sidebarPinSlot;
    copy.isBackgroundRun = this.isBackgroundRun;
    copy.scheduledSend = this.scheduledSend !== undefined
      ? new ScheduledSend(this.scheduledSend.text, this.scheduledSend.at) : undefined;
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
      const botDm = objectAt(meta, 'botDm');
      thread.botDmId = botDm === undefined ? undefined : AlmaApi.stringField(botDm, 'botId');
      thread.titleByUser = AlmaApi.boolField(meta, 'titleByUser') ?? false;
      thread.readAt = AlmaApi.numberField(meta, 'readAt');
      thread.isBackgroundRun = meta['personalRun'] !== undefined && meta['personalRun'] !== null;
      thread.scheduledSend = ScheduledSend.fromMetadata(meta);
      thread.gtdStatus = AlmaApi.stringField(meta, 'gtdStatus') ?? '';
      thread.archivedFrom = AlmaApi.stringField(meta, 'archivedFrom');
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

  /** Replace the visible order while keeping ids that are currently hidden. */
  putVisible(projectId: string, visibleIds: string[]): void {
    const visible = new Set<string>(visibleIds);
    const ids = visibleIds.slice();
    for (const id of this.idsFor(projectId)) {
      if (!visible.has(id)) {
        ids.push(id);
      }
    }
    this.map.set(projectId, ids);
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

/** Upload status is retained so an older host's 404 can fall back to text. */
export class VoiceNoteUploadResult {
  readonly status: number;
  readonly note: VoiceNote | undefined;

  constructor(status: number, note: VoiceNote | undefined) {
    this.status = status;
    this.note = note;
  }
}

/** One file/attachment part of a message. */
export class MessageAttachment {
  /** Original message part index. */
  index: number = -1;
  mediaType: string = '';
  url: string = '';
  filename: string = '';
}

/** One tool-call part of a message: its name, state and the text of its input/output. */
export class ToolCallPart {
  /** Original message part index. */
  index: number = -1;
  /** `toolCallId` from the original UIMessage part. */
  toolCallId: string = '';
  toolName: string = '';
  /** 'input-streaming' | 'input-available' | 'output-available' | 'output-error' ... */
  state: string = '';
  /** The input, formatted as text (pretty-printed JSON when it is an object). */
  inputText: string = '';
  /** The output, formatted as text (pretty-printed JSON when it is an object). */
  outputText: string = '';
  /** The error message when the call failed. */
  errorText: string = '';
  /** A completed widgetRenderer call becomes an Artifact Card in the chat. */
  widgetHTML: string = '';
  widgetTitle: string = '';
  widgetDescription: string = '';
  widgetCardId: string = '';
  widgetVersion: number = 0;
  widgetSeamless: boolean = false;
  /** Original values needed by Task / Agent status and result handling. */
  inputData: Object | undefined = undefined;
  outputData: Object | undefined = undefined;
  rawPart: Record<string, Object> | undefined = undefined;
}

/** The share state returned by the mobile clients' `/api/cards/shares` and share mutation routes. */
export class WidgetShareInfo {
  sourceKey: string = '';
  cardId: string = '';
  slug: string = '';
  shareUrl: string = '';
  title: string = '';
  publishedHash: string = '';
  currentHash: string = '';
  visibility: string = 'unlisted';
  viewCount: number = 0;
  expiresAt: string = '';

  static from(raw: Record<string, Object>): WidgetShareInfo | undefined {
    const sourceKey = AlmaApi.stringField(raw, 'sourceKey');
    const slug = AlmaApi.stringField(raw, 'slug');
    const shareUrl = AlmaApi.stringField(raw, 'shareUrl');
    if (sourceKey === undefined || sourceKey.length === 0 || slug === undefined || slug.length === 0 ||
      shareUrl === undefined || shareUrl.length === 0) return undefined;
    const info = new WidgetShareInfo();
    info.sourceKey = sourceKey;
    info.cardId = AlmaApi.stringField(raw, 'cardId') ?? '';
    info.slug = slug;
    info.shareUrl = shareUrl;
    info.title = AlmaApi.stringField(raw, 'title') ?? '';
    info.publishedHash = AlmaApi.stringField(raw, 'publishedHash') ?? '';
    info.currentHash = AlmaApi.stringField(raw, 'currentHash') ?? '';
    info.visibility = AlmaApi.stringField(raw, 'visibility') ?? 'unlisted';
    info.viewCount = Math.max(0, AlmaApi.numberField(raw, 'viewCount') ?? 0);
    info.expiresAt = AlmaApi.stringField(raw, 'expiresAt') ?? '';
    return info;
  }
}

/** One emoji the current user put on a message (`metadata.reactions`). */
export class MessageReactionDto {
  emoji: string = '';
  reactedAt: string = '';

  static from(raw: Object): MessageReactionDto | undefined {
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const fields = raw as Record<string, Object>;
    const emoji = AlmaApi.stringField(fields, 'emoji');
    if (emoji === undefined || emoji.length === 0) return undefined;
    const result = new MessageReactionDto();
    result.emoji = emoji;
    result.reactedAt = AlmaApi.stringField(fields, 'reactedAt') ?? '';
    return result;
  }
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
  const mcp = McpResult.text(value);
  if (mcp !== undefined) return mcp;
  try {
    return JSON.stringify(value, undefined, 2);
  } catch (e) {
    return '';
  }
}

const CHAT_NO_OUTPUT_WORDS = '(?:no output|nothing to report|无输出|無輸出|没有输出|沒有輸出|无内容|出力なし)';
const CHAT_NO_OUTPUT_BARE = new RegExp(`^[\\s"'\`*_“”「」『』]*${CHAT_NO_OUTPUT_WORDS}[\\s"'\`*_“”「」『』。.]*$`, 'iu');
const CHAT_NO_OUTPUT_TAIL = new RegExp(`[(（]\\s*${CHAT_NO_OUTPUT_WORDS}\\s*[)）][\\s"'\`*_“”「」『』。.]*$`, 'iu');
const CHAT_NO_OUTPUT_BRACKET_STRAY = new RegExp(`^[\\s"'\`*_“”「」『』]*[(（]\\s*${CHAT_NO_OUTPUT_WORDS}[^()（）\\n]{0,16}[)）][\\s"'\`*_“”「」『』。.]*$`, 'iu');

function chatWholeNoOutputSentinel(text: string): boolean {
  const trimmed = text.trim();
  return trimmed.length > 0 && (CHAT_NO_OUTPUT_BARE.test(trimmed) || CHAT_NO_OUTPUT_BRACKET_STRAY.test(trimmed));
}

function chatNoOutputSentinel(text: string): boolean {
  const trimmed = text.trim();
  return trimmed.length > 0 && (chatWholeNoOutputSentinel(trimmed) || CHAT_NO_OUTPUT_TAIL.test(trimmed));
}

/** The finished-reply counterpart of shared/lib/noOutputReply.ts. */
function silentBotReply(message: Record<string, Object>, metadata: Record<string, Object>, role: string): boolean {
  if (role !== 'assistant') return false;
  const parts = AlmaApi.arrayField(message, 'parts') ?? [];
  if (parts.length === 0) return false;
  const types = parts.map((part: Record<string, Object>) => AlmaApi.stringField(part, 'type') ?? '');
  const text = parts.filter((part: Record<string, Object>) => AlmaApi.stringField(part, 'type') === 'text')
    .map((part: Record<string, Object>) => AlmaApi.stringField(part, 'text') ?? '').join('\n').trim();
  const allText = types.every((type: string) => type === 'text');
  if (allText && metadata['personal'] !== undefined && metadata['personal'] !== null && chatNoOutputSentinel(text)) {
    return true;
  }
  if (!types.every((type: string) => type === 'text' || type === 'step-start' || type === 'reasoning')) return false;
  const resources = AlmaApi.arrayField(metadata, 'endResources');
  return (resources === undefined || resources.length === 0) && chatWholeNoOutputSentinel(text);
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
  /** The tool call's state: 'input-streaming' | 'output-available' | 'error'... */
  toolState: string = '';
  /** Every tool part the message carries, for the expandable call cards. */
  tools: ToolCallPart[] = [];
  /** Reasoning, tools, text and separators in their original wire order. */
  activityItems: ActivityItem[] = [];
  /** File/image parts the message carries. */
  attachments: MessageAttachment[] = [];
  /** The message this one answers (`metadata.replyTo`), for the quote strip. */
  replyTo: ReplyTo | undefined = undefined;
  /** The audio capsule stored in `metadata.voice`. */
  voice: VoiceNote | undefined = undefined;
  /** A compacted history row, which is not a reply to read aloud. */
  isCompactionSummary: boolean = false;
  /** A visible divider for a saved context compaction. */
  isCompactionIndicator: boolean = false;
  /** Reply id and kept-tail boundary for a mid-turn compaction. */
  liveTurnMessageId: string | undefined = undefined;
  compactedPartsBefore: number | undefined = undefined;
  /** Number of wire parts, including parts the activity timeline does not draw. */
  wirePartCount: number = 0;
  compactedMessageCount: number | undefined = undefined;
  originalTokens: number | undefined = undefined;
  compactedTokens: number | undefined = undefined;
  compactionSummary: string | undefined = undefined;
  /** A reply the host marked as a repeated personal-chat answer. */
  isHiddenRepeat: boolean = false;
  /** Internal rows that the mobile bot messenger does not draw. */
  isSilentReply: boolean = false;
  isPersonalNudge: boolean = false;
  isRecoveryInjected: boolean = false;
  /** The reply hands off files or pages and therefore has user-facing content. */
  hasEndResources: boolean = false;
  /** Message-level fallback thinking time for older hosts without per-part stamps. */
  reasoningDuration: number | undefined = undefined;
  createdAt: string = '';
  /** Whether `metadata.botAuthor` identifies a bot-authored room reply. */
  botAuthored: boolean = false;
  /** Bot room author fields used by messenger grouping and its ran badge. */
  botAuthorId: string = '';
  botAuthorSlug: string = '';
  botAuthorName: string = '';
  botAuthorAvatar: string = '';
  botAuthorColor: string = '';
  botAuthorHarness: string = '';
  botAuthorModelName: string = '';
  /** Reactions owned by the current user; tapping one removes it. */
  reactions: MessageReactionDto[] = [];
  /** Whether this assistant row was posted whole by the personal agent. */
  isPostedWhole: boolean = false;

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
        dto.wirePartCount = parts.length;
        const texts: string[] = [];
        const reasonings: string[] = [];
        for (let index = 0; index < parts.length; index++) {
          const part = parts[index];
          const kind = AlmaApi.stringField(part, 'type');
          const text = AlmaApi.stringField(part, 'text');
          if (kind === 'reasoning' || kind === 'reasoning_text') {
            dto.addTextPart(index, true, text ?? '');
            const duration = AlmaApi.numberField(part, 'reasoningDurationMs');
            dto.activityItems.push(new ActivityItem(index, 'reasoning', text ?? '', '',
              AlmaApi.stringField(part, 'state') ?? '', duration === undefined ? undefined : duration / 1000));
            if (text !== undefined) {
              reasonings.push(text);
            }
            continue;
          }
          // The host's tool parts are `dynamic-tool` (with a `toolName`) or
          // `tool-<name>` — not a plain "tool" type (`Models.kt:296-297`).
          if (kind === 'file') {
            const attachment = new MessageAttachment();
            attachment.index = index;
            attachment.mediaType = AlmaApi.stringField(part, 'mediaType') ?? '';
            attachment.url = AlmaApi.stringField(part, 'url') ?? '';
            attachment.filename = AlmaApi.stringField(part, 'filename') ?? '';
            dto.attachments.push(attachment);
            dto.activityItems.push(new ActivityItem(index, 'attachment'));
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
            tool.index = index;
            tool.toolCallId = AlmaApi.stringField(part, 'toolCallId') ?? '';
            tool.toolName = name !== undefined && name.length > 0 ? name : 'tool';
            tool.state = state ?? '';
            const rawInput = part['input'] ?? part['rawInput'];
            tool.inputData = rawInput;
            tool.inputText = formatToolPayload(rawInput);
            const rawOutput = part['output'] ?? part['result'];
            tool.outputData = rawOutput;
            tool.outputText = formatToolPayload(rawOutput);
            tool.errorText = AlmaApi.stringField(part, 'errorText') ?? '';
            tool.rawPart = part;
            dto.tools.push(tool);
            const input = objectAt(part, 'input') ?? objectAt(part, 'rawInput');
            const output = objectAt(part, 'output') ?? objectAt(part, 'result');
            const completionResult = (input === undefined ? undefined : AlmaApi.stringField(input, 'result')) ??
              (output === undefined ? undefined : AlmaApi.stringField(output, 'result')) ?? '';
            const hasCompletion = tool.toolName === 'AttemptCompletion' && completionResult.length > 0;
            const isQuestion = tool.toolName === 'AskUserQuestion' || tool.toolName === 'ask_user_question';
            const widgetHTML = tool.toolName === 'widgetRenderer' && input !== undefined
              ? AlmaApi.stringField(input, 'html') : undefined;
            const hasWidgetHTML = widgetHTML !== undefined && widgetHTML.length > 0;
            if (tool.toolName === 'widgetRenderer' && tool.state !== 'input-streaming' && hasWidgetHTML) {
              tool.widgetHTML = widgetHTML;
              tool.widgetTitle = AlmaApi.stringField(input!, 'title') ?? '';
              tool.widgetDescription = AlmaApi.stringField(input!, 'description') ?? '';
              tool.widgetCardId = AlmaApi.stringField(input!, 'cardId') ?? '';
              tool.widgetVersion = AlmaApi.numberField(input!, 'version') ?? 0;
              tool.widgetSeamless = AlmaApi.boolField(input!, 'seamless') ?? false;
            }
            if (hasCompletion) {
              dto.activityItems.push(new ActivityItem(index, 'completion-text', completionResult));
              texts.push(completionResult);
            } else if (tool.toolName !== 'AttemptCompletion') {
              const exceptional = isQuestion || hasWidgetHTML;
              dto.activityItems.push(new ActivityItem(index, exceptional ? 'tool-break' : 'tool', '', tool.toolName,
                tool.state, undefined, AlmaApi.stringField(part, 'toolCallId') ?? ''));
            }
            continue;
          }
          if (kind === 'text' && (text ?? '').length > 0) {
            dto.activityItems.push(new ActivityItem(index, 'text', text ?? ''));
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
      dto.isCompactionSummary = meta['isCompactionSummary'] === true;
      dto.isCompactionIndicator = meta['isCompactionIndicator'] === true;
      dto.liveTurnMessageId = AlmaApi.stringField(meta, 'liveTurnMessageId');
      dto.compactedPartsBefore = AlmaApi.numberField(meta, 'compactedPartsBefore');
      dto.compactedMessageCount = AlmaApi.numberField(meta, 'compactedMessageCount');
      dto.originalTokens = AlmaApi.numberField(meta, 'originalTokens');
      dto.compactedTokens = AlmaApi.numberField(meta, 'compactedTokens');
      dto.compactionSummary = AlmaApi.stringField(meta, 'compactionSummary');
      const duplicateOf = AlmaApi.stringField(meta, 'personalDuplicateOf');
      dto.isHiddenRepeat = duplicateOf !== undefined && duplicateOf.length > 0;
      const endResources = AlmaApi.arrayField(meta, 'endResources');
      dto.hasEndResources = endResources !== undefined && endResources.length > 0;
      dto.reasoningDuration = AlmaApi.numberField(meta, 'reasoningDuration');
      // The mobile clients use key presence: a present JSON null still marks
      // a reply posted whole by the personal agent.
      dto.isPostedWhole = dto.role === 'assistant' && meta['personal'] !== undefined;
      dto.isPersonalNudge = dto.role === 'user' && meta['personalNudge'] === true;
      const source = AlmaApi.stringField(meta, 'source');
      dto.isRecoveryInjected = dto.role === 'user' && (meta['isRecoveryInjected'] === true || source === 'recovery' ||
        dto.text.startsWith('[System: The app was restarted while you were in the middle of a task') ||
        dto.text.startsWith('[System: The app was restarted mid-task'));
      const rawMessage = objectAt(raw, 'message');
      if (rawMessage !== undefined) dto.isSilentReply = silentBotReply(rawMessage, meta, dto.role);
      const botAuthor = objectAt(meta, 'botAuthor');
      const botId = botAuthor === undefined ? undefined :
        (AlmaApi.stringField(botAuthor, 'botId') ?? AlmaApi.stringField(botAuthor, 'id'));
      const botName = botAuthor === undefined ? undefined : AlmaApi.stringField(botAuthor, 'name');
      dto.botAuthored = (botId !== undefined && botId.length > 0) || (botName !== undefined && botName.length > 0);
      if (botAuthor !== undefined) {
        dto.botAuthorId = botId ?? '';
        dto.botAuthorSlug = AlmaApi.stringField(botAuthor, 'slug') ?? dto.botAuthorId;
        dto.botAuthorName = botName ?? dto.botAuthorSlug;
        dto.botAuthorAvatar = AlmaApi.stringField(botAuthor, 'avatar') ?? '';
        dto.botAuthorColor = AlmaApi.stringField(botAuthor, 'color') ?? '';
        dto.botAuthorHarness = AlmaApi.stringField(botAuthor, 'harness') ?? '';
        dto.botAuthorModelName = AlmaApi.stringField(botAuthor, 'modelName') ?? '';
      }
      const reactionRows = AlmaApi.arrayField(meta, 'reactions');
      if (reactionRows !== undefined) {
        const seen = new Set<string>();
        for (const reactionRaw of reactionRows) {
          const reaction = MessageReactionDto.from(reactionRaw);
          if (reaction !== undefined && !seen.has(reaction.emoji)) {
            seen.add(reaction.emoji);
            dto.reactions.push(reaction);
          }
        }
      }
      dto.replyTo = ReplyTo.from(objectAt(meta, 'replyTo'));
      dto.voice = VoiceNote.from(objectAt(meta, 'voice'));
      dto.streamEpoch = AlmaApi.stringField(meta, 'streamEpoch') ?? '';
      const sequence = AlmaApi.numberField(meta, 'streamSeq');
      if (sequence !== undefined && Number.isInteger(sequence) && sequence >= 0) {
        dto.streamSeq = sequence;
      }
    }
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

function objectAt(raw: Record<string, Object>, key: string): Record<string, Object> | undefined {
  const value = raw[key];
  return value !== undefined && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object>
    : undefined;
}

function decodeUtf8(bytes: Uint8Array): string {
  return new util.TextDecoder().decodeToString(bytes);
}
