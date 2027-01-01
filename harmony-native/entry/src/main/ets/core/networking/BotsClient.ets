import { DeviceHeaders } from '../../features/pairing/DeviceIdentity';
import { HostTransport } from './HostTransport';
import { TunnelHttpResponse } from '../relay/RelayClient';
import { Wire } from '../herdr/HerdrModels';
import { Utf8 } from '../markdown/Utf8';
import {
  AvatarStyle,
  BotDetail,
  BotGroupMembership,
  BotGroupTargets,
  BotMemory,
  BotMemoryHit,
  BotPastChat,
  BotProfileDraft,
  BotGoal,
  BotGoalTask,
  BotRoom,
  PersonalBotOverview,
  PersonalBotRunContext,
  PersonalBotOrdering,
  BotTemplate,
  MemorySleep,
  PersonalActivity,
  PersonalBot,
  PersonalMemory,
  PersonalMemoryPage,
  PersonalOverview,
  PersonalRoutine,
  PersonalRoutineRun,
  PersonalRun,
  PersonalToday,
  RunLookup
} from '../personal/PersonalModels';

/** A failed personal/bot request, keeping the host's HTTP status for 404/409 handling. */
export class BotsError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

export interface BotProactiveState {
  on: boolean;
  expectsCheckIn: boolean;
}

/** `/api/personal/*`, `/api/bots*`, `/api/rooms` and `/api/memories*` on the paired computer. */
export class BotsClient {
  private readonly transport: HostTransport;
  private readonly device: DeviceHeaders | undefined;

  constructor(transport: HostTransport, device?: DeviceHeaders) {
    this.transport = transport;
    this.device = device;
  }

  private headers(json: boolean): Map<string, string> {
    const headers = new Map<string, string>();
    headers.set('accept', 'application/json');
    if (json) {
      headers.set('content-type', 'application/json');
    }
    this.device?.apply(headers);
    return headers;
  }

  /** One request; returns the decoded body text (empty string on a 204). */
  private async raw(method: string, path: string, body?: Record<string, Object>,
    bytes?: Uint8Array): Promise<string> {
    const headers = this.headers(body !== undefined);
    let payload: Uint8Array | undefined = bytes;
    if (body !== undefined) {
      payload = Utf8.encode(JSON.stringify(body));
    }
    const response = await this.transport.fetch(method, path, headers, payload);
    const text = response.body.length > 0 ? Utf8.decode(response.body) : '';
    if (response.status < 200 || response.status > 299) {
      const parsed = Wire.parseObject(text);
      const serverMessage = parsed !== undefined ? Wire.str(parsed, 'error') : undefined;
      throw new BotsError(response.status, serverMessage ?? `The computer answered with HTTP ${response.status}.`);
    }
    return text;
  }

  private async request(method: string, path: string, body?: Record<string, Object>): Promise<Record<string, Object>> {
    const text = await this.raw(method, path, body);
    if (text.trim().length === 0) {
      return {};
    }
    const raw = Wire.parseObject(text);
    if (raw === undefined) {
      throw new Error('The computer returned an invalid personal response.');
    }
    return raw;
  }

  /** A request whose body may be a JSON object or the legacy flat array. */
  private async requestAny(method: string, path: string, body?: Record<string, Object>): Promise<Object> {
    const text = await this.raw(method, path, body);
    if (text.trim().length === 0) {
      const empty: Record<string, Object> = {};
      return empty as Object;
    }
    try {
      return JSON.parse(text) as Object;
    } catch (e) {
      throw new Error('The computer returned an invalid personal response.');
    }
  }

  private async cronRows(path: string): Promise<Record<string, Object>[]> {
    const parsed = await this.requestAny('GET', path);
    return WireObjects.rows(parsed);
  }

  async bots(): Promise<PersonalBot[]> {
    return PersonalBot.list(await this.request('GET', '/api/bots?all=1'));
  }

  /** `GET /api/bots?all=1`, including the order flag used by both phones. */
  async botsOverview(): Promise<PersonalBotOverview> {
    const raw = await this.request('GET', '/api/bots?all=1');
    const overview = new PersonalBotOverview();
    overview.bots = PersonalBot.list(raw);
    overview.templates = BotTemplate.list(raw);
    overview.arranged = Wire.bool(raw, 'arranged');
    if (overview.templates.length === 0) {
      try {
        overview.templates = await this.templates();
      } catch (_) {
        overview.templates = [];
      }
    }
    return overview;
  }

  /** `POST /api/bots` — makes the custom bot used by the Room Members sheet. */
  async createBot(name: string, description: string, slug: string, avatar: string, color: string): Promise<PersonalBot> {
    const body: Record<string, Object> = {
      'name': name.trim(),
      'description': description.trim()
    };
    if (slug.trim().length > 0) body['slug'] = slug.trim();
    if (avatar.trim().length > 0) body['avatar'] = avatar.trim();
    if (color.trim().length > 0) body['color'] = color.trim();
    const raw = await this.request('POST', '/api/bots', body);
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) throw new Error('The computer returned no bot.');
    return bot;
  }

  /** Model fallbacks used by the iOS/Android bot and room captions. */
  async botRunContext(): Promise<PersonalBotRunContext> {
    const context = new PersonalBotRunContext();
    const settings = await this.request('GET', '/api/settings');
    const threads = await this.requestAny('GET', '/api/threads?fields=list');
    const chat = Wire.obj(settings, 'chat');
    context.defaultModel = chat === undefined ? '' : (Wire.str(chat, 'defaultModel') ?? '');
    for (const row of WireObjects.rows(threads)) {
      const id = Wire.str(row, 'id') ?? '';
      const model = Wire.str(row, 'model') ?? '';
      if (id.length > 0 && model.trim().length > 0) context.threadModels.set(id, model.trim());
    }
    return context;
  }

  async routines(): Promise<PersonalRoutine[]> {
    return PersonalRoutine.list(WireObjects.rows(await this.requestAny('GET', '/api/cron/jobs')));
  }

  async botRoutines(botId: string): Promise<PersonalRoutine[] | undefined> {
    try {
      const raw = await this.request('GET', '/api/bots/' + encodeURIComponent(botId) + '/routines');
      return PersonalRoutine.list(Wire.list(raw, 'routines'));
    } catch (error) {
      if (error instanceof BotsError && error.status === 404) {
        return undefined;
      }
      throw error as Error;
    }
  }

  async saveBotRoutine(body: Record<string, Object>, id?: string): Promise<PersonalRoutine> {
    const path = id === undefined ? '/api/cron/jobs' : '/api/cron/jobs/' + encodeURIComponent(id);
    const raw = await this.request(id === undefined ? 'POST' : 'PUT', path, body);
    const routine = PersonalRoutine.from(raw);
    if (routine === undefined) {
      throw new Error('The computer returned no saved routine.');
    }
    return routine;
  }

  async toggleRoutine(id: string, enabled: boolean): Promise<void> {
    const body: Record<string, Object> = {};
    body['enabled'] = enabled;
    await this.request('POST', `/api/cron/jobs/${encodeURIComponent(id)}/toggle`, body);
  }

  async routineRuns(id: string): Promise<PersonalRoutineRun[]> {
    const rows = await this.cronRows(`/api/cron/jobs/${encodeURIComponent(id)}/runs?limit=5`);
    const runs: PersonalRoutineRun[] = [];
    for (const row of rows) {
      const run = PersonalRoutineRun.from(row);
      if (run !== undefined) {
        runs.push(run);
      }
    }
    return runs;
  }

  async updateRoutineEffort(id: string, effort: string): Promise<PersonalRoutine> {
    const payload: Record<string, Object> = {};
    payload['reasoningEffort'] = effort;
    const patch: Record<string, Object> = {};
    patch['payload'] = payload;
    const raw = await this.request('PUT', `/api/cron/jobs/${encodeURIComponent(id)}`, patch);
    const routine = PersonalRoutine.from(raw);
    if (routine === undefined) {
      throw new Error('The computer returned no updated routine.');
    }
    return routine;
  }

  async runRoutine(id: string): Promise<void> {
    const body: Record<string, Object> = {};
    await this.request('POST', `/api/cron/jobs/${encodeURIComponent(id)}/run`, body);
  }

  async deleteRoutine(id: string): Promise<void> {
    await this.request('DELETE', `/api/cron/jobs/${encodeURIComponent(id)}`);
  }

  async bot(id: string): Promise<PersonalBot | undefined> {
    const raw = await this.request('GET', `/api/bots/${encodeURIComponent(id)}`);
    return PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
  }

  /** `/api/bots/:id` detail, including SOUL.md, optional USER.md and memberships. */
  async botDetail(id: string): Promise<BotDetail> {
    const raw = await this.request('GET', `/api/bots/${encodeURIComponent(id)}`);
    const detail = BotDetail.from(raw);
    if (detail === undefined) {
      throw new Error('The computer returned no bot detail.');
    }
    return detail;
  }

  /** Save the bot's SOUL.md through the host's supported route. */
  async updateBotSoul(id: string, content: string): Promise<void> {
    await this.request('PUT', `/api/bots/${encodeURIComponent(id)}/soul`, { 'content': content });
  }

  /** Save a bot-owned USER.md. An empty string returns to the owner's profile. */
  async updateBotUser(id: string, content: string): Promise<void> {
    await this.request('PUT', `/api/bots/${encodeURIComponent(id)}/user`, { 'content': content });
  }

  /**
   * `GET /api/bots/:id/memory` — `MEMORY.md`, the daily notes and people.
   * undefined when the host predates bot memory (404), as both phones treat
   * it; a payload without any of the keys is unreadable, not empty.
   */
  async botMemory(id: string): Promise<BotMemory | undefined> {
    try {
      const raw = await this.request('GET', `/api/bots/${encodeURIComponent(id)}/memory`);
      const memory = BotMemory.from(raw);
      if (memory === undefined) {
        throw new BotsError(500, "The computer's answer couldn't be read.");
      }
      return memory;
    } catch (error) {
      if (error instanceof BotsError && error.status === 404) {
        return undefined;
      }
      throw error as Error;
    }
  }

  /** `PUT /api/bots/:id/memory` — what the bot keeps in mind in every chat. */
  async saveBotMemory(id: string, content: string): Promise<BotMemory | undefined> {
    const raw = await this.request('PUT', `/api/bots/${encodeURIComponent(id)}/memory`, { 'content': content });
    return BotMemory.from(raw);
  }

  /** `GET /api/bots/:id/memory/notes/:date` — one daily note's text. */
  async botMemoryNote(id: string, date: string): Promise<string> {
    const raw = await this.request('GET', `/api/bots/${encodeURIComponent(id)}/memory/notes/${encodeURIComponent(date)}`);
    return Wire.str(raw, 'content') ?? '';
  }

  /** `GET /api/bots/:id/memory/search?q=&limit=` — a bot's own memories only. */
  async searchBotMemory(id: string, query: string, limit: number = 20): Promise<BotMemoryHit[]> {
    const path = `/api/bots/${encodeURIComponent(id)}/memory/search?q=${encodeURIComponent(query)}&limit=${limit}`;
    const raw = await this.request('GET', path);
    return BotMemoryHit.list(raw);
  }

  /** The known groups and all channel bindings, used to avoid stealing a chat silently. */
  async groupTargets(): Promise<BotGroupTargets> {
    try {
      return BotGroupTargets.from(await this.request('GET', '/api/groups/targets'));
    } catch (error) {
      if (error instanceof BotsError && error.status === 404) return new BotGroupTargets();
      throw error as Error;
    }
  }

  /** Bind a known external chat to this bot; the host moves ownership if needed. */
  async bindBotChannel(botId: string, platform: string, chatId: string, name: string): Promise<PersonalBot> {
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(botId)}/channels`, {
      'platform': platform,
      'chatId': chatId,
      'name': name
    });
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) throw new Error('The computer returned no updated bot.');
    return bot;
  }

  /** Remove this bot's channel binding; the chat returns to a standalone thread. */
  async unbindBotChannel(botId: string, platform: string, chatId: string): Promise<void> {
    const query = `platform=${encodeURIComponent(platform)}&chatId=${encodeURIComponent(chatId)}`;
    await this.request('DELETE', `/api/bots/${encodeURIComponent(botId)}/channels?${query}`);
  }

  async joinBotGroup(botId: string, targetKind: string, platform: string, targetId: string,
    targetName: string, mode: string): Promise<BotGroupMembership> {
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(botId)}/groups`, {
      'targetKind': targetKind,
      'platform': platform,
      'targetId': targetId,
      'targetName': targetName.length > 0 ? targetName : targetId,
      'mode': mode
    });
    const membership = BotGroupMembership.from(raw);
    if (membership === undefined) throw new Error('The computer returned no group membership.');
    return membership;
  }

  async leaveBotGroup(botId: string, membershipId: string): Promise<void> {
    await this.request('DELETE', `/api/bots/${encodeURIComponent(botId)}/groups/${encodeURIComponent(membershipId)}`);
  }

  /**
   * `PUT /api/bots/:id` — the profile fields iOS `BotDetailView.saveProfile`
   * sends. The host answers the full bot detail payload (`bot` fields at the
   * top level), and `Clear*` fields ride as JSON null.
   */
  async updateBot(id: string, profile: BotProfileDraft): Promise<PersonalBot> {
    return this.patchBot(id, profile.body());
  }

  async updateBotProactive(bot: PersonalBot, on: boolean): Promise<BotProactiveState> {
    const patch: Record<string, Object> = { 'proactive': on };
    if (bot.isDefault) {
      const overview = await this.updatePersonalRules(patch);
      return { on: overview.rules.proactive, expectsCheckIn: overview.rules.proactive && overview.threadId.length > 0 };
    }
    const updated = await this.patchBot(bot.id, patch);
    const active = updated.proactive ?? on;
    return { on: active, expectsCheckIn: active && updated.enabled };
  }

  private async patchBot(id: string, patch: Record<string, Object>): Promise<PersonalBot> {
    const raw = await this.request('PUT', `/api/bots/${encodeURIComponent(id)}`, patch);
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) {
      throw new Error('The computer returned no updated bot.');
    }
    return bot;
  }

  /** `DELETE /api/bots/:id` — removes a custom bot (the default bot is protected). */
  async deleteBot(id: string): Promise<void> {
    await this.request('DELETE', `/api/bots/${encodeURIComponent(id)}`);
  }

  /** `POST /api/bots/pictures` — keeps the picture on the host and returns its id. */
  async saveBotPicture(data: Uint8Array): Promise<string> {
    const body: Record<string, Object> = {};
    body['data'] = BotsClient.encodeBase64(data);
    let raw: Record<string, Object>;
    try {
      raw = await this.request('POST', '/api/bots/pictures', body);
    } catch (e) {
      const error = e as BotsError;
      if (error.status === 404 || error.status === 405) {
        throw new Error('Update Alma on your computer to give a bot a picture.');
      }
      throw error;
    }
    const id = Wire.str(raw, 'id') ?? '';
    if (!AvatarStyle.isPictureId(id)) {
      throw new Error('Couldn\'t save');
    }
    return id;
  }

  /**
   * The bytes of a bot's picture through the paired transport (the same
   * path resolution `AlmaApi.imageData` uses for `/api/bots/pictures/:id`).
   */
  async pictureBytes(avatar: string): Promise<Uint8Array | undefined> {
    const path = AvatarStyle.picturePath(avatar);
    if (path.length === 0) {
      return undefined;
    }
    const response = await this.transport.fetch('GET', path, this.headers(false));
    return response.status >= 200 && response.status <= 299 && response.body.length > 0 ? response.body : undefined;
  }

  /** The bytes of a file on the computer (`/api/files-abs-binary?path=…`). */
  async fileBytes(path: string): Promise<Uint8Array | undefined> {
    if (path.length === 0) {
      return undefined;
    }
    const route = `/api/files-abs-binary?path=${encodeURIComponent(path)}`;
    const response = await this.transport.fetch('GET', route, this.headers(false));
    return response.status >= 200 && response.status <= 299 && response.body.length > 0 ? response.body : undefined;
  }

  /** Standard base64, for the picture upload body (`POST /api/bots/pictures`). */
  static encodeBase64(bytes: Uint8Array): string {
    return BotsBase64.encode(bytes);
  }

  async templates(): Promise<BotTemplate[]> {
    return BotTemplate.list(await this.request('GET', '/api/bots/templates'));
  }

  async createFromTemplate(templateId: string): Promise<PersonalBot> {
    const body: Record<string, Object> = {};
    body['templateId'] = templateId;
    const raw = await this.request('POST', '/api/bots/from-template', body);
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) {
      throw new Error('The computer returned no bot.');
    }
    return bot;
  }

  async openBotChat(id: string): Promise<string> {
    const body: Record<string, Object> = {};
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(id)}/dm`, body);
    const threadId = Wire.str(raw, 'threadId') ?? '';
    if (threadId.length === 0) {
      throw new Error('The computer returned no bot chat.');
    }
    return threadId;
  }

  async newBotChat(id: string): Promise<string> {
    const body: Record<string, Object> = {};
    const raw = await this.request('POST', `/api/bots/${encodeURIComponent(id)}/dm/new`, body);
    const threadId = Wire.str(raw, 'threadId') ?? '';
    if (threadId.length === 0) {
      throw new Error('The computer returned no bot chat.');
    }
    return threadId;
  }

  async pastChats(bot: PersonalBot, currentId: string = bot.threadId): Promise<BotPastChat[]> {
    const route = bot.isDefault ? '/api/personal/past' : '/api/bots/' + encodeURIComponent(bot.id) + '/dm/past';
    try {
      const raw = await this.request('GET', route);
      return BotPastChat.list(Wire.list(raw, 'threads'), currentId);
    } catch (error) {
      if (!(error instanceof BotsError) || error.status !== 404) { throw error as Error; }
      if (bot.isDefault) { return []; }
    }
    // Older hosts expose these same bot DMs through the ordinary thread list.
    const rows = WireObjects.rows(await this.requestAny('GET', '/api/threads?fields=list'));
    const matching = rows.filter((row: Record<string, Object>) => {
      const metadata = Wire.obj(row, 'metadata');
      const dm = metadata === undefined ? undefined : Wire.obj(metadata, 'botDm');
      return dm !== undefined && Wire.str(dm, 'botId') === bot.id;
    });
    matching.sort((a: Record<string, Object>, b: Record<string, Object>) =>
      (Date.parse(Wire.str(b, 'updatedAt') ?? '') || 0) - (Date.parse(Wire.str(a, 'updatedAt') ?? '') || 0));
    return BotPastChat.list(matching, currentId, 'id');
  }

  picturePath(avatar: string): string {
    return AvatarStyle.picturePath(avatar);
  }

  async rooms(): Promise<BotRoom[]> {
    return BotRoom.list(await this.request('GET', '/api/rooms'));
  }

  async createRoom(title: string, memberBotIds: string[]): Promise<BotRoom> {
    const body: Record<string, Object> = { 'title': title, 'memberBotIds': memberBotIds };
    const room = BotRoom.from(await this.request('POST', '/api/rooms', body));
    if (room === undefined) { throw new Error('The computer returned no chat for the new room.'); }
    return room;
  }

  /** `PUT /api/bots/order`; an empty id list restores creation order. */
  async orderBots(ids: string[]): Promise<void> {
    await this.request('PUT', '/api/bots/order', { 'ids': ids });
  }

  private async changedRoom(method: string, path: string, body?: Record<string, Object>): Promise<BotRoom> {
    const raw = await this.request(method, path, body);
    const room = BotRoom.from(Wire.obj(raw, 'room') ?? raw);
    if (room === undefined) { throw new Error('The computer returned no updated room.'); }
    return room;
  }

  async addRoomMember(threadId: string, botId: string, role: string = 'member'): Promise<BotRoom> {
    const body: Record<string, Object> = { 'botId': botId, 'role': role };
    return this.changedRoom('POST', `/api/rooms/${encodeURIComponent(threadId)}/members`, body);
  }

  async removeRoomMember(threadId: string, botId: string): Promise<BotRoom> {
    return this.changedRoom('DELETE', `/api/rooms/${encodeURIComponent(threadId)}/members/${encodeURIComponent(botId)}`);
  }

  async pauseRoom(threadId: string): Promise<BotRoom> {
    return this.changedRoom('POST', `/api/rooms/${encodeURIComponent(threadId)}/pause`, {});
  }

  async resumeRoom(threadId: string): Promise<BotRoom> {
    return this.changedRoom('POST', `/api/rooms/${encodeURIComponent(threadId)}/resume`, {});
  }

  async setRoomGoal(threadId: string, title: string, objective: string, acceptanceCriteria: string[]): Promise<BotGoal> {
    const body: Record<string, Object> = {
      'title': title,
      'objective': objective,
      'acceptanceCriteria': acceptanceCriteria
    };
    const raw = await this.request('PUT', `/api/rooms/${encodeURIComponent(threadId)}/goal`, body);
    const goal = BotGoal.from(Wire.obj(raw, 'goal') ?? raw);
    if (goal === undefined) { throw new Error('The computer returned no saved goal.'); }
    return goal;
  }

  async updateRoomGoalStatus(threadId: string, status: string): Promise<BotGoal> {
    const body: Record<string, Object> = { 'status': status };
    const raw = await this.request('POST', `/api/rooms/${encodeURIComponent(threadId)}/goal/status`, body);
    const goal = BotGoal.from(Wire.obj(raw, 'goal') ?? raw);
    if (goal === undefined) { throw new Error('The computer returned no updated goal.'); }
    return goal;
  }

  async startRoomGoal(threadId: string): Promise<BotGoal> {
    const raw = await this.request('POST', `/api/rooms/${encodeURIComponent(threadId)}/goal/start`, {});
    const goal = BotGoal.from(Wire.obj(raw, 'goal') ?? raw);
    if (goal === undefined) { throw new Error('The computer returned no started goal.'); }
    return goal;
  }

  async addRoomGoalTask(threadId: string, title: string, description: string, ownerBotId: string): Promise<BotGoalTask> {
    const body: Record<string, Object> = { 'title': title, 'description': description, 'ownerBotId': ownerBotId };
    const raw = await this.request('POST', `/api/rooms/${encodeURIComponent(threadId)}/goal/tasks`, body);
    const task = BotGoalTask.from(Wire.obj(raw, 'task') ?? raw);
    if (task === undefined) { throw new Error('The computer returned no saved task.'); }
    return task;
  }

  async updateRoomGoalTask(threadId: string, taskId: string, status: string): Promise<BotGoalTask> {
    const body: Record<string, Object> = { 'status': status };
    const raw = await this.request('PUT', `/api/rooms/${encodeURIComponent(threadId)}/goal/tasks/${encodeURIComponent(taskId)}`, body);
    const task = BotGoalTask.from(Wire.obj(raw, 'task') ?? raw);
    if (task === undefined) { throw new Error('The computer returned no updated task.'); }
    return task;
  }

  async personal(): Promise<PersonalOverview> {
    return PersonalOverview.from(await this.request('GET', '/api/personal'));
  }

  /** `PUT /api/personal/settings` — the rules patch, answering the new overview. */
  async updatePersonalRules(patch: Record<string, Object>): Promise<PersonalOverview> {
    return PersonalOverview.from(await this.request('PUT', '/api/personal/settings', patch));
  }

  /** `GET /api/personal/runs?limit=…` — runs, pending approvals and followed herdr chats. */
  async personalActivity(limit: number = 50): Promise<PersonalActivity> {
    return PersonalActivity.from(await this.request('GET', `/api/personal/runs?limit=${limit}`));
  }

  /** `GET /api/personal/runs/:id` — one run by id; 404 means the host no longer keeps it. */
  async personalRun(id: string): Promise<RunLookup> {
    try {
      const raw = await this.request('GET', `/api/personal/runs/${encodeURIComponent(id)}`);
      const run = PersonalRun.from(raw);
      return run !== undefined ? RunLookup.found(run) : RunLookup.error();
    } catch (e) {
      const error = e as BotsError;
      if (error.status === 404) {
        return RunLookup.gone();
      }
      return RunLookup.error();
    }
  }

  /** `POST /api/personal/approvals/:id` — `approve` or `deny` one waiting request. */
  async decidePersonal(approvalId: string, approve: boolean): Promise<void> {
    const body: Record<string, Object> = {};
    body['decision'] = approve ? 'approve' : 'deny';
    await this.request('POST', `/api/personal/approvals/${encodeURIComponent(approvalId)}`, body);
  }

  async today(date: string, days: number, timezoneOffsetMinutes: number): Promise<PersonalToday> {
    const query = `?date=${encodeURIComponent(date)}&days=${days}&tz=${timezoneOffsetMinutes}`;
    return PersonalToday.from(await this.request('GET', `/api/personal/today${query}`));
  }

  /** The newest memories (`GET /api/memories?limit=8`), for the home summary. */
  async memories(): Promise<PersonalMemory[]> {
    return PersonalMemory.list(await this.request('GET', '/api/memories?limit=8'));
  }

  /** `/api/memories?limit=…&offset=…` — the page and the full count. */
  async memoryPage(limit: number = 300, offset: number = 0): Promise<PersonalMemoryPage> {
    const parsed = await this.requestAny('GET', `/api/memories?limit=${limit}&offset=${offset}`);
    if (Array.isArray(parsed)) {
      const rows = WireObjects.rows(parsed);
      return PersonalMemoryPage.fromRows(rows, rows.length);
    }
    const raw = parsed as Record<string, Object>;
    const total = Wire.num(raw, 'total');
    return PersonalMemoryPage.fromRows(Wire.list(raw, 'items'), total);
  }

  /** `DELETE /api/memories/:id` — forget one memory (the host answers 204). */
  async deleteMemory(id: string): Promise<void> {
    await this.request('DELETE', `/api/memories/${encodeURIComponent(id)}`);
  }

  /** `PUT /api/memories/:id` — rewrite a memory's content; answers the updated row. */
  async updateMemory(id: string, content: string): Promise<PersonalMemory> {
    const body: Record<string, Object> = {};
    body['content'] = content;
    const raw = await this.request('PUT', `/api/memories/${encodeURIComponent(id)}`, body);
    const memory = PersonalMemory.from(raw);
    if (memory === undefined) {
      throw new Error('The computer returned no updated memory.');
    }
    return memory;
  }

  /** `POST /api/memories/search` — semantic search for the truncated list. */
  async searchMemories(query: string, limit: number = 10): Promise<PersonalMemory[]> {
    const body: Record<string, Object> = {};
    body['query'] = query;
    body['limit'] = limit;
    const raw = await this.request('POST', '/api/memories/search', body);
    return PersonalMemory.entries(Wire.list(raw, 'results'));
  }

  /** `GET /api/memories/sleep/status` — when the nightly tidy next runs. */
  async memorySleep(): Promise<MemorySleep> {
    return MemorySleep.from(await this.request('GET', '/api/memories/sleep/status'));
  }

  /** `POST /api/memories/sleep/run` — run the consolidation cycle now. */
  async runMemorySleep(): Promise<void> {
    await this.request('POST', '/api/memories/sleep/run', {});
  }

  async setMainThread(threadId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['threadId'] = threadId;
    await this.request('PUT', '/api/personal/main', body);
  }
}

/** Object entries of a JSON array (anything else is dropped). */
class WireObjects {
  static rows(value: Object): Record<string, Object>[] {
    if (!Array.isArray(value)) {
      return [];
    }
    const out: Record<string, Object>[] = [];
    for (const entry of value as Object[]) {
      if (entry !== null && entry !== undefined && typeof entry === 'object' && !Array.isArray(entry)) {
        out.push(entry as Record<string, Object>);
      }
    }
    return out;
  }
}

/** Standard base64 (the picture upload body), pure so the host previewer can test it. */
export class BotsBase64 {
  private static readonly ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  static encode(bytes: Uint8Array): string {
    let out = '';
    let i = 0;
    while (i < bytes.length) {
      const b0 = bytes[i];
      const has1 = i + 1 < bytes.length;
      const has2 = i + 2 < bytes.length;
      const b1 = has1 ? bytes[i + 1] : 0;
      const b2 = has2 ? bytes[i + 2] : 0;
      const chunk = (b0 << 16) | (b1 << 8) | b2;
      out += BotsBase64.ALPHABET.charAt((chunk >> 18) & 63);
      out += BotsBase64.ALPHABET.charAt((chunk >> 12) & 63);
      out += has1 ? BotsBase64.ALPHABET.charAt((chunk >> 6) & 63) : '=';
      out += has2 ? BotsBase64.ALPHABET.charAt(chunk & 63) : '=';
      i += 3;
    }
    return out;
  }
}
