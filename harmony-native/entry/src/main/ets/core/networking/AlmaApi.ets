import { TunnelHttpResponse } from '../relay/RelayClient';
import { HostTransport } from './HostTransport';
import { util } from '@kit.ArkTS';
import { Logger } from '../../platform/Logger';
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
  stringField,
  TrashedThread,
  TrashList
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
 */
export class AlmaApi {
  private readonly client: HostTransport;

  constructor(client: HostTransport) {
    this.client = client;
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
   * `GET /api/threads` — the thread list.
   *
   * The desktop returns an array of thread rows (the phone's `fields=list`
   * delta form is an optimisation the other clients use; the plain route is
   * the same data and is what a first cut needs).
   */
  async threads(): Promise<ThreadSummary[]> {
    const body = await this.getText('/api/threads');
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
        const provider = ProviderConfig.from(raw);
        if (provider !== undefined) {
          out.push(provider);
        }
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

  /** `DELETE /api/messages/:messageId` — remove one message. */
  async deleteMessage(messageId: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    const response = await this.client.fetch('DELETE', `/api/messages/${encodeURIComponent(messageId)}`, headers);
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
    const response = await this.client.fetch('DELETE', `/api/providers/${encodeURIComponent(id)}`, headers);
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
   * `GET /api/providers/:id/models` — the models a provider exposes.
   * Each entry has `id`, and `isManual` when it was added by hand.
   */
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
            const reasoning = (caps as Record<string, Object>)['reasoning'];
            model.reasoning = reasoning === true;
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
    const response = await this.client.fetch('DELETE', `/api/threads/${encodeURIComponent(id)}`, headers);
    return response.status >= 200 && response.status <= 299;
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

  /** `GET /api/trash/threads` — Recently Deleted, newest deleted first.
   *  `supported` is false on a host that predates the route (404). */
  async trashedThreads(): Promise<TrashList> {
    const result = new TrashList();
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let response: TunnelHttpResponse;
    try {
      response = await this.client.fetch('GET', '/api/trash/threads', headers);
    } catch (e) {
      return result;
    }
    if (response.status === 404) {
      result.supported = false;
      return result;
    }
    if (response.status < 200 || response.status > 299) {
      return result;
    }
    try {
      const parsed = JSON.parse(decodeUtf8(response.body)) as Record<string, Object>;
      result.threads = TrashedThread.list(parsed);
    } catch (e) {
      // Leave empty.
    }
    return result;
  }

  /** `POST /api/trash/threads/:id/restore` — brings a deleted chat back. */
  async restoreTrashedThread(id: string): Promise<boolean> {
    const text = await this.request('POST', `/api/trash/threads/${encodeURIComponent(id)}/restore`, '{}');
    return text !== undefined;
  }

  /** `DELETE /api/trash/threads/:id` — deletes a Recently Deleted chat for
   *  good, now. */
  async purgeTrashedThread(id: string): Promise<boolean> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    const response = await this.client.fetch('DELETE', `/api/trash/threads/${encodeURIComponent(id)}`, headers);
    return response.status >= 200 && response.status <= 299;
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

  /** A GET returning the response body as text, or undefined on a non-2xx. */
  private async getText(path: string): Promise<string | undefined> {
    return this.request('GET', path, undefined);
  }

  /** A request returning the response body as text, or undefined on a non-2xx. */
  private async request(method: string, path: string, jsonBody: string | undefined): Promise<string | undefined> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    let body: Uint8Array | undefined = undefined;
    if (jsonBody !== undefined) {
      headers.set('content-type', 'application/json');
      body = new util.TextEncoder().encodeInto(jsonBody);
    }
    const response: TunnelHttpResponse = await this.client.fetch(method, path, headers, body);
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

/** The `POST /api/providers/:id/test` answer. */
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



/** One agent discovered on the host (`GET /api/agents`). */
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
  isFavorited: boolean = false;
  workspaceId: string | undefined = undefined;
  updatedAt: string = '';
  createdAt: string = '';
  model: string | undefined = undefined;
  /** The GTD status: "archived" keeps a chat off the list (metadata.gtdStatus). */
  gtdStatus: string = '';

  /** True when the chat is archived on the host. */
  isArchived(): boolean {
    return this.gtdStatus === 'archived';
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
    const metadata = raw['metadata'];
    if (metadata !== undefined && typeof metadata === 'object') {
      thread.gtdStatus = AlmaApi.stringField(metadata as Record<string, Object>, 'gtdStatus') ?? '';
    }
    return thread;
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

/** One file/attachment part of a message. */
export class MessageAttachment {
  mediaType: string = '';
  url: string = '';
  filename: string = '';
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
  /** A tool call's name, when the last part is a tool call. */
  toolName: string = '';
  /** Whether the message has any tool part. */
  hasTool: boolean = false;
  /** The tool call's state: 'input-streaming' | 'output-available' | 'error'... */
  toolState: string = '';
  /** File/image parts the message carries. */
  attachments: MessageAttachment[] = [];
  createdAt: string = '';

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
        for (const part of parts) {
          const kind = AlmaApi.stringField(part, 'type');
          const text = AlmaApi.stringField(part, 'text');
          if (kind === 'reasoning' || kind === 'reasoning_text') {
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
            continue;
          }
          if (text !== undefined) {
            texts.push(text);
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
    }
    return dto;
  }
}

function decodeUtf8(bytes: Uint8Array): string {
  return new util.TextDecoder().decodeToString(bytes);
}
