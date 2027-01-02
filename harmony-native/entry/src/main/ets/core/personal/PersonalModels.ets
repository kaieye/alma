import { Wire } from '../herdr/HerdrModels';
import { AgentStatus, AgentStatuses } from '../herdr/HerdrModels';
import { ModelInfo } from '../networking/AlmaApi';

function nonempty(raw: Record<string, Object>, key: string): string {
  const value = Wire.str(raw, key) ?? '';
  return value.trim().length > 0 ? value : '';
}

/** The model a bot answers with, and the harness behind that model. */
export class BotRoomModels {
  static key(bot: string | undefined, room: string | undefined, fallback: string | undefined): string | undefined {
    for (const value of [bot, room, fallback]) {
      const key = value?.trim() ?? '';
      if (key.length > 0) return key;
    }
    return undefined;
  }

  private static model(key: string, models: ModelInfo[]): ModelInfo | undefined {
    const exact = models.find((model: ModelInfo) => model.id === key ||
      (model.providerId.length > 0 && model.modelId.length > 0 && `${model.providerId}:${model.modelId}` === key));
    if (exact !== undefined) return exact;
    const same = models.filter((model: ModelInfo) => model.modelId === key);
    return same.length === 1 ? same[0] : undefined;
  }

  /** A model's picker name, with the id as a useful fallback. */
  static displayName(key: string, models: ModelInfo[]): string {
    const model = BotRoomModels.model(key, models);
    if (model !== undefined) return model.name;
    const id = key.split(':').pop() ?? key;
    return ModelInfo.shortName(id);
  }

  /** ACP models run in their provider's harness; other models run in Alma. */
  static harness(model: ModelInfo): string {
    if (!model.agent) return 'Alma';
    const provider = model.providerName.replaceAll('(ACP)', '').trim();
    return provider.length > 0 ? provider : model.providerId;
  }

  /** The harness and model, without repeating a matching name. */
  static ran(bot: string, harness: string | undefined, model: string | undefined): string | undefined {
    if (harness === undefined || harness.length === 0) return undefined;
    if (model === undefined || model.length === 0 || model === harness) return harness === bot ? undefined : harness;
    return harness === bot ? model : `${harness} · ${model}`;
  }

  /** What this bot runs now. Unknown models retain their own readable name. */
  static runs(bot: string, key: string | undefined, models: ModelInfo[]): string | undefined {
    if (key === undefined) return undefined;
    const model = BotRoomModels.model(key, models);
    if (model === undefined) return BotRoomModels.displayName(key, models);
    return BotRoomModels.ran(bot, BotRoomModels.harness(model), model.name);
  }

  static caption(slug: string, role: string | undefined, model: string | undefined): string {
    const parts: string[] = [`@${slug}`];
    if (role !== undefined && role.length > 0) parts.push(role);
    if (model !== undefined && model.length > 0) parts.push(model);
    return parts.join(' · ');
  }
}

/** A bot profile is returned directly by GET /api/bots/:id, and in the `bots` list. */
export class PersonalBot {
  id: string = '';
  slug: string = '';
  name: string = '';
  /** The position the bot holds; name is the person-like label. */
  title: string = '';
  avatar: string = '';
  color: string = '';
  description: string = '';
  model: string = '';
  channels: BotChannelBinding[] = [];
  dailyBudgetUsd: number | undefined = undefined;
  threadId: string = '';
  isDefault: boolean = false;
  enabled: boolean = true;
  proactive: boolean | undefined = undefined;

  static from(raw: Record<string, Object>): PersonalBot | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const bot = new PersonalBot();
    bot.id = id;
    bot.slug = nonempty(raw, 'slug') || id;
    bot.name = nonempty(raw, 'name') || nonempty(raw, 'slug') || id;
    bot.title = nonempty(raw, 'title');
    bot.avatar = nonempty(raw, 'avatar');
    bot.color = AvatarStyle.color(nonempty(raw, 'color'));
    bot.description = nonempty(raw, 'description');
    bot.model = nonempty(raw, 'model');
    bot.channels = BotChannelBinding.list(raw);
    const budget = Wire.num(raw, 'dailyBudgetUsd');
    bot.dailyBudgetUsd = budget !== undefined && budget >= 0 ? budget : undefined;
    bot.threadId = nonempty(raw, 'dmThreadId');
    bot.isDefault = Wire.bool(raw, 'isDefault') ?? (id === 'alma');
    bot.enabled = Wire.bool(raw, 'enabled') ?? true;
    bot.proactive = Wire.bool(raw, 'proactive');
    return bot;
  }

  static list(raw: Record<string, Object>): PersonalBot[] {
    const bots: PersonalBot[] = [];
    for (const entry of Wire.list(raw, 'bots')) {
      const bot = PersonalBot.from(entry);
      if (bot !== undefined) {
        bots.push(bot);
      }
    }
    return bots;
  }

  static companion(bots: PersonalBot[]): PersonalBot {
    const fallback = new PersonalBot();
    fallback.id = 'alma';
    fallback.slug = 'alma';
    fallback.name = 'Alma';
    fallback.isDefault = true;
    fallback.avatar = 'f:pebble:calm';
    return bots.find((bot: PersonalBot) => bot.isDefault) ?? fallback;
  }
}

/** `/api/bots?all=1`, including the computer's cross-device order state. */
export class PersonalBotOverview {
  bots: PersonalBot[] = [];
  templates: BotTemplate[] = [];
  arranged: boolean | undefined = undefined;
}

/** Model context used by the bot and room captions on the mobile clients. */
export class PersonalBotRunContext {
  defaultModel: string = '';
  threadModels: Map<string, string> = new Map<string, string>();
}

/** The main bot stays in place; only enabled custom bots can be ordered. */
export class PersonalBotOrdering {
  static orderable(bots: PersonalBot[]): PersonalBot[] {
    return bots.filter((bot: PersonalBot) => bot.enabled && !bot.isDefault);
  }

  /** Put only named bots into their requested slots, preserving every other row. */
  static inOrder(bots: PersonalBot[], ids: string[]): PersonalBot[] {
    const byId = new Map<string, PersonalBot>();
    for (const bot of bots) byId.set(bot.id, bot);
    const named: PersonalBot[] = [];
    const seen = new Set<string>();
    for (const id of ids) {
      const bot = byId.get(id);
      if (bot !== undefined && !seen.has(id)) {
        named.push(bot);
        seen.add(id);
      }
    }
    let next = 0;
    return bots.map((bot: PersonalBot) => {
      if (!seen.has(bot.id)) return bot;
      return named[next++];
    });
  }
}

export class BotChannelBinding {
  readonly platform: string;
  readonly chatId: string;
  readonly name: string;
  readonly botId: string;

  constructor(platform: string, chatId: string, name: string = '', botId: string = '') {
    this.platform = platform;
    this.chatId = chatId;
    this.name = name;
    this.botId = botId;
  }

  get id(): string {
    return `${this.platform}:${this.chatId}`;
  }

  get label(): string {
    return `${this.displayName} · ${this.platform}`;
  }

  get displayName(): string {
    return this.name || this.chatId;
  }

  static list(raw: Record<string, Object>): BotChannelBinding[] {
    const channels: BotChannelBinding[] = [];
    for (const entry of Wire.list(raw, 'channels')) {
      const platform = nonempty(entry, 'platform');
      const chatId = nonempty(entry, 'chatId');
      if (platform.length > 0 && chatId.length > 0) {
        channels.push(new BotChannelBinding(platform, chatId, nonempty(entry, 'name'), nonempty(entry, 'botId')));
      }
    }
    return channels;
  }
}

/** A bot's participation in an external group or an Alma Team channel. */
export class BotGroupMembership {
  id: string = '';
  botId: string = '';
  targetKind: string = 'external_group';
  platform: string = 'telegram';
  targetId: string = '';
  targetName: string = '';
  mode: string = 'on_mention';
  enabled: boolean = true;

  get modeLabel(): string {
    switch (this.mode) {
      case 'active': return 'Active';
      case 'silent': return 'Silent';
      default: return 'On @mention';
    }
  }

  static from(raw: Record<string, Object>): BotGroupMembership | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) return undefined;
    const row = new BotGroupMembership();
    row.id = id;
    row.botId = nonempty(raw, 'botId');
    row.targetKind = nonempty(raw, 'targetKind') || 'external_group';
    row.platform = nonempty(raw, 'platform') || 'telegram';
    row.targetId = nonempty(raw, 'targetId');
    row.targetName = nonempty(raw, 'targetName') || row.targetId;
    row.mode = nonempty(raw, 'mode') || 'on_mention';
    row.enabled = Wire.bool(raw, 'enabled') ?? true;
    return row;
  }

  static list(raw: Record<string, Object>, key: string = 'groups'): BotGroupMembership[] {
    const rows: BotGroupMembership[] = [];
    for (const item of Wire.list(raw, key)) {
      const row = BotGroupMembership.from(item);
      if (row !== undefined) rows.push(row);
    }
    return rows;
  }
}

/** A known external group or Team channel that can receive a bot. */
export class GroupTarget {
  targetKind: string = 'external_group';
  platform: string = 'team';
  targetId: string = '';
  targetName: string = '';

  get id(): string {
    return `${this.targetKind}:${this.platform}:${this.targetId}`;
  }

  static from(raw: Record<string, Object>): GroupTarget | undefined {
    const targetId = nonempty(raw, 'targetId');
    if (targetId.length === 0) return undefined;
    const row = new GroupTarget();
    row.targetKind = nonempty(raw, 'targetKind') || 'external_group';
    row.platform = nonempty(raw, 'platform') || 'team';
    row.targetId = targetId;
    row.targetName = nonempty(raw, 'targetName') || targetId;
    return row;
  }

  static list(raw: Record<string, Object>, key: string = 'targets'): GroupTarget[] {
    const rows: GroupTarget[] = [];
    for (const item of Wire.list(raw, key)) {
      const row = GroupTarget.from(item);
      if (row !== undefined) rows.push(row);
    }
    return rows;
  }
}

/** The detail response read by the bot page, matching iOS / Android. */
export class BotDetail {
  bot: PersonalBot = new PersonalBot();
  soul: string = '';
  /** undefined means this host cannot provide USER.md for this bot. */
  user: string | undefined = undefined;
  groups: BotGroupMembership[] = [];

  static from(raw: Record<string, Object>): BotDetail | undefined {
    const bot = PersonalBot.from(Wire.obj(raw, 'bot') ?? raw);
    if (bot === undefined) return undefined;
    const detail = new BotDetail();
    detail.bot = bot;
    detail.soul = Wire.str(raw, 'soul') ?? '';
    detail.user = Wire.str(raw, 'user');
    detail.groups = BotGroupMembership.list(raw);
    return detail;
  }
}

/** `/api/groups/targets`, including channel ownership used by Bind a Chat. */
export class BotGroupTargets {
  targets: GroupTarget[] = [];
  memberships: BotGroupMembership[] = [];
  bindings: BotChannelBinding[] = [];

  static from(raw: Record<string, Object>): BotGroupTargets {
    const result = new BotGroupTargets();
    result.targets = GroupTarget.list(raw);
    result.memberships = BotGroupMembership.list(raw, 'memberships');
    result.bindings = BotChannelBinding.list({ 'channels': Wire.list(raw, 'bindings') } as Record<string, Object>);
    return result;
  }
}

/** One day's note in a bot's memory folder (`memory/YYYY-MM-DD.md`). */
export class BotMemoryNoteRef {
  date: string = '';
  path: string = '';
  size: number = 0;

  get id(): string {
    return this.date;
  }

  /** "Sat, Dec 20" (with the year when it isn't this one); iOS `title`. */
  title(nowMs: number = Date.now()): string {
    const parts = this.date.split('-');
    if (parts.length !== 3) {
      return this.date;
    }
    const year = Number(parts[0]);
    const month = Number(parts[1]);
    const day = Number(parts[2]);
    if (!Number.isFinite(year) || !Number.isFinite(month) || !Number.isFinite(day)) {
      return this.date;
    }
    const date = new Date(year, month - 1, day);
    if (!Number.isFinite(date.getTime())) {
      return this.date;
    }
    const sameYear = date.getFullYear() === new Date(nowMs).getFullYear();
    const weekday = BotMemoryNoteRef.WEEKDAYS[date.getDay()];
    const monthName = BotMemoryNoteRef.MONTHS[date.getMonth()];
    return sameYear
      ? `${weekday}, ${monthName} ${day}`
      : `${monthName} ${day}, ${year}`;
  }

  static readonly WEEKDAYS: string[] = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  static readonly MONTHS: string[] = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static from(raw: Record<string, Object>): BotMemoryNoteRef | undefined {
    const date = nonempty(raw, 'date');
    if (date.length === 0) {
      return undefined;
    }
    const note = new BotMemoryNoteRef();
    note.date = date;
    note.path = nonempty(raw, 'path');
    note.size = Wire.num(raw, 'size') ?? 0;
    return note;
  }
}

/** Someone the bot keeps a profile of (`people/<name>.md`). */
export class BotMemoryPerson {
  name: string = '';
  title: string = '';
  path: string = '';

  get id(): string {
    return this.path.length > 0 ? this.path : this.name;
  }

  static from(raw: Record<string, Object>): BotMemoryPerson | undefined {
    const name = nonempty(raw, 'name');
    if (name.length === 0) {
      return undefined;
    }
    const person = new BotMemoryPerson();
    person.name = name;
    person.path = nonempty(raw, 'path');
    return person;
  }
}

/**
 * A bot's memory folder: `MEMORY.md`, its daily notes (newest first) and the
 * people it knows (`GET`/`PUT /api/bots/:id/memory`), as iOS `BotMemory` and
 * Android `BotMemory` read it.
 */
export class BotMemory {
  dir: string = '';
  memoryPath: string = '';
  memory: string = '';
  notes: BotMemoryNoteRef[] = [];
  people: BotMemoryPerson[] = [];

  static from(raw: Record<string, Object> | undefined): BotMemory | undefined {
    if (raw === undefined) {
      return undefined;
    }
    // Android treats a payload with none of these keys as unreadable.
    if (raw['memory'] === undefined && raw['notes'] === undefined && raw['dir'] === undefined) {
      return undefined;
    }
    const memory = new BotMemory();
    memory.dir = nonempty(raw, 'dir');
    memory.memoryPath = nonempty(raw, 'memoryPath');
    memory.memory = Wire.str(raw, 'memory') ?? '';
    for (const entry of Wire.list(raw, 'notes')) {
      const note = BotMemoryNoteRef.from(entry);
      if (note !== undefined) {
        memory.notes.push(note);
      }
    }
    for (const entry of Wire.list(raw, 'people')) {
      const person = BotMemoryPerson.from(entry);
      if (person !== undefined) {
        memory.people.push(person);
      }
    }
    return memory;
  }

  /** `memoryPreview`: the first two prose lines, headings and rules dropped. */
  preview(): string | undefined {
    const lines: string[] = [];
    for (const raw of this.memory.split(/\r?\n/)) {
      let line = raw.trim();
      if (line.length === 0 || line.startsWith('#') || line === '---') {
        continue;
      }
      if (line.startsWith('- ') || line.startsWith('* ')) {
        line = line.substring(2).trim();
      }
      if (line.length > 0) {
        lines.push(line);
      }
      if (lines.length >= 2) {
        break;
      }
    }
    return lines.length > 0 ? lines.join(' · ') : undefined;
  }
}

/** One search hit: a line of one of its files, or a stored memory. */
export class BotMemoryHit {
  source: string = 'memory';
  text: string = '';
  path: string = '';
  line: number | undefined = undefined;
  id: string = '';

  /** "2026-12-20" when the hit is in a daily note. */
  get noteDate(): string | undefined {
    if (this.path.length === 0) {
      return undefined;
    }
    const match = this.path.match(BotMemoryHit.NOTE_PATH);
    return match === null ? undefined : match[1];
  }

  /** "memory/2026-12-20.md:12", "MEMORY.md:3", or undefined for a memory. */
  get place(): string | undefined {
    if (this.path.length === 0) {
      return undefined;
    }
    const parts = this.path.split('/');
    const parent = parts.length >= 2 ? parts[parts.length - 2] : '';
    const short = (parent === 'memory' || parent === 'people')
      ? `${parent}/${parts[parts.length - 1]}`
      : parts[parts.length - 1];
    if (this.line !== undefined && this.line > 0) {
      return `${short}:${this.line}`;
    }
    return short;
  }

  static readonly NOTE_PATH: RegExp = /(?:^|\/)memory\/(\d{4}-\d{2}-\d{2})\.md$/;

  static from(raw: Record<string, Object>, index: number = 0): BotMemoryHit | undefined {
    const path = nonempty(raw, 'path');
    const source = nonempty(raw, 'source') || (path.length > 0 ? 'file' : 'memory');
    const text = (Wire.str(raw, 'text') ?? Wire.str(raw, 'content') ?? '').trim();
    if (text.length === 0) {
      return undefined;
    }
    const hit = new BotMemoryHit();
    hit.source = source;
    hit.text = text;
    hit.path = path;
    hit.line = Wire.num(raw, 'line');
    hit.id = nonempty(raw, 'id') || `${index}:${hit.place ?? ''}:${text.substring(0, 40)}`;
    return hit;
  }

  static list(raw: Record<string, Object>, key: string = 'results'): BotMemoryHit[] {
    const hits: BotMemoryHit[] = [];
    let index = 0;
    for (const entry of Wire.list(raw, key)) {
      const hit = BotMemoryHit.from(entry, index);
      if (hit !== undefined) {
        hits.push(hit);
      }
      index += 1;
    }
    return hits;
  }
}

/** A prior Alma or bot conversation, listed newest first by the host. */
export class BotPastChat {
  static readonly LIMIT: number = 20;
  id: string = '';
  title: string = '';

  static list(rows: Record<string, Object>[], currentId: string, idKey: string = 'threadId'): BotPastChat[] {
    const chats: BotPastChat[] = [];
    const seen = new Set<string>();
    for (const row of rows) {
      const id = nonempty(row, idKey);
      if (id.length === 0 || id === currentId || seen.has(id)) { continue; }
      const chat = new BotPastChat();
      chat.id = id;
      chat.title = nonempty(row, 'title');
      seen.add(id);
      chats.push(chat);
      if (chats.length === BotPastChat.LIMIT) { break; }
    }
    return chats;
  }

  displayTitle(bot: PersonalBot, fallback: string): string {
    const prefix = bot.name + ' · ';
    const title = !bot.isDefault && this.title.startsWith(prefix) ? this.title.slice(prefix.length) : this.title;
    return title.trim().length === 0 || title === 'New Chat' ? fallback : title;
  }
}

/** The profile fields `PUT /api/bots/:id` takes (iOS `saveProfile`, Android's edit). */
export class BotProfileDraft {
  /** JSON null: the host reads an explicit null as "clear this field". */
  private static readonly NULL: Object = JSON.parse('null') as Object;

  name: string = '';
  title: string = '';
  avatar: string = '';
  color: string = '';
  description: string = '';
  model: string = '';
  budgetText: string = '';
  enabled: boolean = true;

  static from(bot: PersonalBot): BotProfileDraft {
    const draft = new BotProfileDraft();
    draft.name = bot.name;
    draft.title = bot.title;
    draft.avatar = bot.avatar;
    draft.color = bot.color;
    draft.description = bot.description;
    draft.model = bot.model;
    draft.budgetText = bot.dailyBudgetUsd === undefined ? '' : `${bot.dailyBudgetUsd}`;
    draft.enabled = bot.enabled;
    return draft;
  }

  /** The trimmed body; empty optional fields go as null (`Clear*` on the host). */
  body(): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['name'] = this.name.trim();
    body['title'] = this.title.trim().length > 0 ? this.title.trim() : BotProfileDraft.NULL;
    const avatar = this.avatar.trim();
    // JSON.stringify drops undefined; the host clears a field only on an explicit null.
    body['avatar'] = avatar.length > 0 ? avatar : BotProfileDraft.NULL;
    const color = this.color.trim();
    body['color'] = color.length > 0 ? color : BotProfileDraft.NULL;
    body['description'] = this.description.trim();
    const model = this.model.trim();
    body['model'] = model.length > 0 ? model : BotProfileDraft.NULL;
    body['enabled'] = this.enabled;
    const trimmedBudget = this.budgetText.trim();
    if (trimmedBudget.length === 0) {
      body['dailyBudgetUsd'] = BotProfileDraft.NULL;
    } else {
      const value = Number(trimmedBudget);
      if (Number.isFinite(value) && value >= 0) {
        body['dailyBudgetUsd'] = value;
      }
    }
    return body;
  }
}

export class BotTemplate {
  id: string = '';
  name: string = '';
  summary: string = '';
  avatar: string = '';
  color: string = '';

  static from(raw: Record<string, Object>): BotTemplate | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const template = new BotTemplate();
    template.id = id;
    template.name = nonempty(raw, 'name') || id;
    template.summary = nonempty(raw, 'description') || nonempty(raw, 'summary');
    template.avatar = nonempty(raw, 'avatar');
    template.color = AvatarStyle.color(nonempty(raw, 'color'));
    return template;
  }

  static list(raw: Record<string, Object>): BotTemplate[] {
    const templates: BotTemplate[] = [];
    for (const entry of Wire.list(raw, 'templates')) {
      const template = BotTemplate.from(entry);
      if (template !== undefined) {
        templates.push(template);
      }
    }
    return templates;
  }
}

export class BotRoom {
  threadId: string = '';
  title: string = '';
  mode: string = 'lead';
  paused: boolean = false;
  pauseReason: string = '';
  budgetUsd: number | undefined = undefined;
  spentUsd: number = 0;
  members: BotRoomMember[] = [];
  memberNames: string[] = [];
  activeGoal: BotGoal | undefined = undefined;

  static list(raw: Record<string, Object>): BotRoom[] {
    const rooms: BotRoom[] = [];
    for (const entry of Wire.list(raw, 'rooms')) {
      const room = BotRoom.from(entry);
      if (room !== undefined) { rooms.push(room); }
    }
    return rooms;
  }

  static from(raw: Record<string, Object>): BotRoom | undefined {
    const id = nonempty(raw, 'threadId');
    if (id.length === 0) { return undefined; }
    const room = new BotRoom();
    room.threadId = id;
    room.title = nonempty(raw, 'title') || 'Room';
    room.mode = nonempty(raw, 'mode') || 'lead';
    room.paused = Wire.bool(raw, 'paused') ?? false;
    room.pauseReason = nonempty(raw, 'pauseReason');
    room.budgetUsd = Wire.num(raw, 'budgetUsd');
    room.spentUsd = Wire.num(raw, 'spentUsd') ?? 0;
    room.members = BotRoomMember.list(raw);
    room.activeGoal = BotGoal.from(Wire.obj(raw, 'goal') ?? Wire.obj(raw, 'activeGoal'));
    for (const member of room.members) {
      room.memberNames.push(member.name);
    }
    return room;
  }
}

/** The room member shape used by the face strip and room detail screens. */
export class BotRoomMember {
  botId: string = '';
  slug: string = '';
  name: string = '';
  avatar: string = '';
  color: string = '';
  role: string = 'member';
  muted: boolean = false;

  static list(raw: Record<string, Object>): BotRoomMember[] {
    const members: BotRoomMember[] = [];
    for (const entry of Wire.list(raw, 'members')) {
      const member = BotRoomMember.from(entry);
      if (member !== undefined) {
        members.push(member);
      }
    }
    return members;
  }

  static from(raw: Record<string, Object>): BotRoomMember | undefined {
    // Room responses have appeared with all three identity shapes: botId,
    // slug, or just a display name. Keep the room row for the latter two so
    // the face strip and member label do not silently lose valid members.
    const slug = nonempty(raw, 'slug');
    const name = nonempty(raw, 'name');
    const id = nonempty(raw, 'botId') || slug || name;
    if (id.length === 0) {
      return undefined;
    }
    const member = new BotRoomMember();
    member.botId = id;
    member.slug = slug || id;
    member.name = name || member.slug;
    member.avatar = nonempty(raw, 'avatar');
    member.color = AvatarStyle.color(nonempty(raw, 'color'));
    member.role = nonempty(raw, 'role') || 'member';
    member.muted = Wire.bool(raw, 'muted') ?? false;
    return member;
  }
}

export class BotGoalDecision {
  text: string = '';
  byBotId: string = '';
  at: string = '';

  static from(raw: Record<string, Object>): BotGoalDecision | undefined {
    const text = nonempty(raw, 'text');
    if (text.length === 0) { return undefined; }
    const row = new BotGoalDecision();
    row.text = text;
    row.byBotId = nonempty(raw, 'byBotId');
    row.at = nonempty(raw, 'at');
    return row;
  }
}

export class BotGoalTask {
  id: string = '';
  goalId: string = '';
  title: string = '';
  description: string = '';
  ownerBotId: string = '';
  dependsOn: string[] = [];
  status: string = 'todo';
  resultSummary: string = '';

  static from(raw: Record<string, Object>): BotGoalTask | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) { return undefined; }
    const task = new BotGoalTask();
    task.id = id;
    task.goalId = nonempty(raw, 'goalId');
    task.title = nonempty(raw, 'title');
    task.description = nonempty(raw, 'description');
    task.ownerBotId = nonempty(raw, 'ownerBotId');
    task.dependsOn = Wire.strings(raw, 'dependsOn') ?? [];
    task.status = nonempty(raw, 'status') || 'todo';
    task.resultSummary = nonempty(raw, 'resultSummary');
    return task;
  }
}

export class BotGoal {
  id: string = '';
  roomThreadId: string = '';
  title: string = '';
  objective: string = '';
  acceptanceCriteria: string[] = [];
  decisions: BotGoalDecision[] = [];
  status: string = 'planning';
  tasks: BotGoalTask[] = [];

  static from(raw: Record<string, Object> | undefined): BotGoal | undefined {
    if (raw === undefined) { return undefined; }
    const id = nonempty(raw, 'id');
    if (id.length === 0) { return undefined; }
    const goal = new BotGoal();
    goal.id = id;
    goal.roomThreadId = nonempty(raw, 'roomThreadId');
    goal.title = nonempty(raw, 'title');
    goal.objective = nonempty(raw, 'objective');
    goal.acceptanceCriteria = Wire.strings(raw, 'acceptanceCriteria') ?? [];
    for (const row of Wire.list(raw, 'decisions')) {
      const decision = BotGoalDecision.from(row);
      if (decision !== undefined) { goal.decisions.push(decision); }
    }
    goal.status = nonempty(raw, 'status') || 'planning';
    for (const row of Wire.list(raw, 'tasks')) {
      const task = BotGoalTask.from(row);
      if (task !== undefined) { goal.tasks.push(task); }
    }
    return goal;
  }
}

export class BotRoomSelection {
  static members(bots: PersonalBot[], selected: string[]): PersonalBot[] {
    const enabled = new Map<string, PersonalBot>();
    for (const bot of bots) {
      if (bot.enabled) { enabled.set(bot.id, bot); }
    }
    const members: PersonalBot[] = [];
    for (const id of selected) {
      const bot = enabled.get(id);
      if (bot !== undefined) {
        members.push(bot);
        enabled.delete(id);
      }
    }
    return members;
  }

  static title(members: PersonalBot[], zh: boolean): string {
    const names = members.map((bot: PersonalBot) => bot.name);
    switch (names.length) {
      case 0: return '';
      case 1: return names[0];
      case 2: return names[0] + (zh ? ' 和 ' : ' & ') + names[1];
      case 3: return zh ? names[0] + '、' + names[1] + ' 和 ' + names[2] : names[0] + ', ' + names[1] + ' & ' + names[2];
      default: return zh ? names[0] + '、' + names[1] + ' 和另外 ' + (names.length - 2) + ' 位'
        : names[0] + ', ' + names[1] + ' & ' + (names.length - 2) + ' more';
    }
  }
}

/** The 12 geometric bot-avatar shapes, as the token names them. */
export class BotAvatarShapes {
  static readonly ALL: string[] = [
    'orb', 'squircle', 'pebble', 'pill', 'bean', 'dome',
    'egg', 'drop', 'cloud', 'hex', 'diamond', 'shield'
  ];

  static has(id: string): boolean {
    return BotAvatarShapes.ALL.includes(id);
  }
}

/** The 8 selectable expressions (`f:<shape>:<expr>`). */
export class BotAvatarExprs {
  static readonly ALL: string[] = ['calm', 'happy', 'wink', 'keen', 'focus', 'wow', 'doze', 'curio'];

  static has(id: string): boolean {
    return BotAvatarExprs.ALL.includes(id);
  }
}

/** The 12 quiet avatar tints of both clients' palettes (iOS `BotAvatarColor.palette`). */
export class BotAvatarColors {
  static readonly ALL: string[] = [
    '#1f1f23', '#6b6b70', '#eceae4', '#52647a', '#565e8a', '#527966',
    '#447478', '#a8844c', '#a86452', '#9a6374', '#735f84', '#7c6352'
  ];
  static readonly DEFAULT: string = '#52647a';
}

/**
 * A bot's avatar token (`f:<shape>:<expr>` or `f:<shape>:<expr>:<pictureId>`),
 * or a custom emoji/glyph string. Port of iOS `BotAvatarSpec` /
 * Android `BotAvatarSpec.kt`: an unknown `f:` value falls back to the seed's
 * deterministic face instead of leaking raw tokens into the UI.
 */
export class BotAvatarSpec {
  shape: string = 'orb';
  expr: string = 'calm';
  custom: string = '';
  picture: string = '';

  get isFace(): boolean {
    return this.custom.length === 0;
  }

  /** The token an app stores in `avatar`. */
  get token(): string {
    if (!this.isFace) {
      return this.custom;
    }
    const face = `f:${this.shape}:${this.expr}`;
    return this.picture.length > 0 ? `${face}:${this.picture}` : face;
  }

  /** FNV-1a 32-bit over the ASCII seed, as iOS/Android/desktop hash it. */
  static fnv1a(seed: string): number {
    let h = 2166136261;
    for (let i = 0; i < seed.length; i++) {
      const code = seed.charCodeAt(i);
      if (code > 0x7f) {
        // Only ASCII seeds are hashed by the clients; non-ASCII falls back to the orb.
        return 0;
      }
      h ^= code;
      h = Math.imul(h, 16777619) >>> 0;
    }
    return h >>> 0;
  }

  static defaultShape(seed: string): string {
    if (seed.length === 0) {
      return 'orb';
    }
    return BotAvatarShapes.ALL[BotAvatarSpec.fnv1a(seed) % BotAvatarShapes.ALL.length];
  }

  static defaultToken(seed: string): string {
    return `f:${BotAvatarSpec.defaultShape(seed)}:calm`;
  }

  static isFaceToken(raw: string | undefined): boolean {
    return (raw ?? '').trim().startsWith('f:');
  }

  static resolve(avatar: string | undefined, seed: string): BotAvatarSpec {
    const spec = new BotAvatarSpec();
    const clean = (avatar ?? '').trim();
    if (clean.length === 0) {
      spec.shape = BotAvatarSpec.defaultShape(seed);
      spec.expr = 'calm';
      return spec;
    }
    if (clean.startsWith('f:')) {
      const parts = clean.substring(2).split(':');
      const shape = parts.length >= 1 && BotAvatarShapes.has(parts[0]) ? parts[0] : BotAvatarSpec.defaultShape(seed);
      const expr = parts.length >= 2 && BotAvatarExprs.has(parts[1]) ? parts[1] : 'calm';
      spec.shape = shape;
      spec.expr = expr;
      // iOS/Android accept a picture id only as the exact third part.
      spec.picture = parts.length === 3 && AvatarStyle.isPictureId(parts[2]) ? parts[2] : '';
      return spec;
    }
    spec.custom = clean;
    return spec;
  }
}

/** Keep avatars on the paired host (including tunnel-only pairings). */
export class AvatarStyle {
  /**
   * The `/api/bots/pictures/:id` route an avatar names, or ''. Both the
   * modern face-with-picture token (`f:<shape>:<expr>:<id>`, iOS
   * `BotPicture.swift` / Android `BotPicture.kt`) and the earlier `pic:<id>`
   * token resolve here; anything else — a traversal, an uppercase id — is ''.
   */
  static picturePath(avatar: string): string {
    const id = AvatarStyle.pictureId(avatar);
    return id.length > 0 ? `/api/bots/pictures/${id}` : '';
  }

  /** The 32-char lowercase hex content id an avatar carries, else ''. */
  static pictureId(avatar: string): string {
    const clean = avatar.trim();
    if (clean.startsWith('f:')) {
      const parts = clean.substring(2).split(':');
      return parts.length === 3 && AvatarStyle.isPictureId(parts[2]) ? parts[2] : '';
    }
    const prefix = 'pic:';
    if (!clean.startsWith(prefix)) {
      return '';
    }
    const id = clean.substring(prefix.length);
    return AvatarStyle.isPictureId(id) ? id : '';
  }

  /** A picture id is 32 lowercase hex characters (the server's hash). */
  static isPictureId(id: string): boolean {
    return /^[0-9a-f]{32}$/.test(id);
  }

  static color(value: string): string {
    return /^#[a-fA-F0-9]{6}$/.test(value) ? value : '';
  }

  static label(avatar: string, name: string): string {
    if (avatar.length > 0 && !avatar.startsWith('f:') && !avatar.startsWith('pic:')) {
      return Array.from(avatar)[0] ?? '•';
    }
    return (Array.from(name)[0] ?? '•').toUpperCase();
  }

  /**
   * The luminance of a `#rrggbb` colour, 0..1, or -1 when the value is not a
   * colour. iOS computes the same value from its own hex parse
   * (`botAvatarLuminance`, `BotAvatar.swift:265`).
   */
  static luminance(hex: string): number {
    const clean = AvatarStyle.color(hex);
    if (clean.length === 0) {
      return -1;
    }
    const r = parseInt(clean.substring(1, 3), 16) / 255;
    const g = parseInt(clean.substring(3, 5), 16) / 255;
    const b = parseInt(clean.substring(5, 7), 16) / 255;
    return 0.299 * r + 0.587 * g + 0.114 * b;
  }
}

/** The personal agent's permission modes (`PersonalRules.Mode`). */
export class PersonalRuleMode {
  static readonly ALLOW: string = 'allow';
  static readonly ASK: string = 'ask';
  static readonly NEVER: string = 'never';
  static readonly ALL: string[] = ['allow', 'ask', 'never'];

  static label(mode: string): string {
    switch (mode) {
      case PersonalRuleMode.ASK:
        return 'Ask first';
      case PersonalRuleMode.NEVER:
        return 'Never';
      default:
        return 'Allow';
    }
  }
}

/** What background runs may do (iOS `PersonalRules`, Android `PersonalRules`). */
export class PersonalRules {
  static readonly CATEGORIES: string[] = ['web', 'browser', 'files', 'send', 'spend'];

  reportResults: boolean = true;
  proactive: boolean = true;
  web: string = PersonalRuleMode.ALLOW;
  browser: string = PersonalRuleMode.ALLOW;
  files: string = PersonalRuleMode.ALLOW;
  send: string = PersonalRuleMode.ASK;
  spend: string = PersonalRuleMode.ASK;
  dailyBudgetUsd: number | undefined = undefined;
  routeEmail: boolean = false;
  routeTelegram: boolean = true;
  routeNotifications: boolean = false;
  autoHandle: boolean = true;

  static from(raw: Record<string, Object> | undefined): PersonalRules {
    const rules = new PersonalRules();
    if (raw === undefined) {
      return rules;
    }
    const permissions = Wire.obj(raw, 'permissions');
    if (permissions !== undefined) {
      rules.web = PersonalRules.modeFor(permissions, 'web', PersonalRuleMode.ALLOW);
      rules.browser = PersonalRules.modeFor(permissions, 'browser', PersonalRuleMode.ALLOW);
      rules.files = PersonalRules.modeFor(permissions, 'files', PersonalRuleMode.ALLOW);
      rules.send = PersonalRules.modeFor(permissions, 'send', PersonalRuleMode.ASK);
      rules.spend = PersonalRules.modeFor(permissions, 'spend', PersonalRuleMode.ASK);
    }
    rules.reportResults = Wire.bool(raw, 'reportResults') ?? true;
    rules.proactive = Wire.bool(raw, 'proactive') ?? true;
    const budget = Wire.num(raw, 'dailyBudgetUsd');
    rules.dailyBudgetUsd = budget !== undefined && budget >= 0 ? budget : undefined;
    const routing = Wire.obj(raw, 'routing');
    if (routing !== undefined) {
      rules.routeEmail = Wire.bool(routing, 'email') ?? false;
      rules.routeTelegram = Wire.bool(routing, 'telegram') ?? true;
      rules.routeNotifications = Wire.bool(routing, 'notifications') ?? false;
      rules.autoHandle = Wire.bool(routing, 'autoHandle') ?? true;
    }
    return rules;
  }

  private static modeFor(permissions: Record<string, Object>, category: string, fallback: string): string {
    const parsed = Wire.str(permissions, category);
    return parsed !== undefined && PersonalRuleMode.ALL.includes(parsed) ? parsed : fallback;
  }

  mode(category: string): string {
    switch (category) {
      case 'web': return this.web;
      case 'browser': return this.browser;
      case 'files': return this.files;
      case 'send': return this.send;
      case 'spend': return this.spend;
      default: return PersonalRuleMode.ALLOW;
    }
  }

  static label(category: string): string {
    switch (category) {
      case 'web': return 'Search and read the web';
      case 'browser': return 'Use the browser';
      case 'files': return 'Change files and run commands';
      case 'send': return 'Send messages as you';
      case 'spend': return 'Buy, pay or book';
      default: return category;
    }
  }

  static hint(category: string): string {
    switch (category) {
      case 'web': return 'Web search, fetching pages';
      case 'browser': return 'Clicking and typing on pages';
      case 'files': return 'Writing files, shell commands';
      case 'send': return 'Email, chat, posts';
      case 'spend': return 'Orders, payments, reservations';
      default: return '';
    }
  }
}

/** `GET /api/personal`: the main thread, rules, spend and counters. */
export class PersonalOverview {
  threadId: string = '';
  running: number = 0;
  pendingApprovals: number = 0;
  spentUsd: number = 0;
  budgetUsd: number | undefined = undefined;
  overBudget: boolean = false;
  rules: PersonalRules = new PersonalRules();
  notificationStatus: string = '';
  notificationPlatform: string = '';

  static from(raw: Record<string, Object>): PersonalOverview {
    const overview = new PersonalOverview();
    overview.threadId = nonempty(raw, 'threadId');
    overview.running = Wire.num(raw, 'running') ?? 0;
    overview.pendingApprovals = Wire.num(raw, 'pendingApprovals') ?? 0;
    const today = Wire.obj(raw, 'today');
    if (today !== undefined) {
      overview.spentUsd = Wire.num(today, 'spentUsd') ?? 0;
      const budget = Wire.num(today, 'budgetUsd');
      overview.budgetUsd = budget !== undefined && budget >= 0 ? budget : undefined;
      overview.overBudget = Wire.bool(today, 'over') ?? false;
    }
    overview.rules = PersonalRules.from(Wire.obj(raw, 'settings'));
    const notifications = Wire.obj(raw, 'notifications');
    if (notifications !== undefined) {
      overview.notificationStatus = nonempty(notifications, 'status');
      overview.notificationPlatform = nonempty(notifications, 'platform');
    }
    return overview;
  }

  companionThread(bot: PersonalBot): string {
    return this.threadId || bot.threadId;
  }
}

export class PersonalBudget {
  private static readonly NULL: Object = JSON.parse('null') as Object;

  static patch(text: string, current: number | undefined): Record<string, Object> | undefined {
    const cleaned = text.trim().replace(',', '.');
    if (cleaned.length === 0) {
      return current === undefined ? undefined : { 'dailyBudgetUsd': PersonalBudget.NULL };
    }
    if (!/^(\d+(\.\d*)?|\.\d+)$/.test(cleaned)) { return undefined; }
    const amount = Number(cleaned);
    return !Number.isFinite(amount) || amount === current ? undefined : { 'dailyBudgetUsd': amount };
  }
}

/** `PersonalMoney.format`: sub-cent costs keep three decimals, else two. */
export class PersonalMoney {
  static format(value: number): string {
    if (!Number.isFinite(value)) {
      return '$0.00';
    }
    return value > 0 && value < 0.01 ? `$${value.toFixed(3)}` : `$${value.toFixed(2)}`;
  }
}

/** A file a run handed over (`files` on Today rows / `endResources`). */
export class PersonalTodayFile {
  path: string = '';
  title: string = '';
  description: string = '';

  get name(): string {
    if (this.title.length > 0) {
      return this.title;
    }
    const clean = this.path.replace(/\\/g, '/').replace(/\/+$/, '');
    return clean.substring(clean.lastIndexOf('/') + 1);
  }

  static from(raw: Record<string, Object>): PersonalTodayFile | undefined {
    const path = nonempty(raw, 'path');
    if (path.length === 0) {
      return undefined;
    }
    const file = new PersonalTodayFile();
    file.path = path;
    file.title = nonempty(raw, 'title');
    file.description = nonempty(raw, 'description');
    return file;
  }
}

export class PersonalTodayRow {
  id: string = '';
  kind: string = 'routine';
  title: string = 'Background run';
  status: string = 'done';
  summary: string = '';
  at: string = '';
  messageId: string = '';
  threadId: string = '';
  runThreadId: string = '';
  herdrPaneId: string = '';
  failure: string = '';
  retries: number = 0;
  files: PersonalTodayFile[] = [];

  static from(raw: Record<string, Object>): PersonalTodayRow | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const row = new PersonalTodayRow();
    row.id = id;
    row.kind = nonempty(raw, 'kind') || 'routine';
    row.title = nonempty(raw, 'title') || 'Background run';
    row.status = nonempty(raw, 'status') || 'done';
    row.summary = nonempty(raw, 'summary');
    row.at = nonempty(raw, 'at');
    row.messageId = nonempty(raw, 'messageId');
    row.threadId = nonempty(raw, 'threadId');
    row.runThreadId = nonempty(raw, 'runThreadId');
    row.herdrPaneId = nonempty(raw, 'herdrPaneId');
    row.failure = nonempty(raw, 'failure');
    row.retries = Wire.num(raw, 'retries') ?? 0;
    for (const entry of Wire.list(raw, 'files')) {
      const file = PersonalTodayFile.from(entry);
      if (file !== undefined) {
        row.files.push(file);
      }
    }
    return row;
  }

  /** Resolve the destination used by both phones for a Today result tap. */
  openTarget(personalThreadId: string): PersonalTodayTarget | undefined {
    const target = new PersonalTodayTarget();
    if (this.messageId.length > 0) {
      target.threadId = this.threadId.length > 0 ? this.threadId : personalThreadId;
      target.messageId = this.messageId;
      if (target.threadId.length > 0) return target;
    }
    if (this.herdrPaneId.length > 0) {
      target.kind = 'herdr';
      target.id = this.herdrPaneId;
      return target;
    }
    const threadId = this.threadId.length > 0 ? this.threadId : this.runThreadId;
    if (threadId.length > 0) {
      target.threadId = threadId;
      return target;
    }
    return undefined;
  }

  /** `routine` | `dispatch` | `inbound` | `approval` | `herdr`, as iOS/Android label it. */
  kindLabel(): string {
    switch (this.kind) {
      case 'dispatch': return 'Dispatched';
      case 'inbound': return 'Message';
      case 'approval': return 'Needs your OK';
      case 'herdr': return 'Needs input';
      default: return 'Routine';
    }
  }
}

/** The resolved tap destination for one Today row. */
export class PersonalTodayTarget {
  kind: string = 'thread';
  id: string = '';
  threadId: string = '';
  messageId: string = '';
}

export class PersonalToday {
  running: number = 0;
  attention: PersonalTodayRow[] = [];
  items: PersonalTodayRow[] = [];
  quiet: PersonalTodayRow[] = [];

  static from(raw: Record<string, Object>): PersonalToday {
    const today = new PersonalToday();
    today.running = Wire.num(raw, 'running') ?? 0;
    today.attention = PersonalToday.rows(raw, 'attention');
    today.items = PersonalToday.rows(raw, 'items');
    today.quiet = PersonalToday.rows(raw, 'quiet');
    return today;
  }

  private static rows(raw: Record<string, Object>, key: string): PersonalTodayRow[] {
    const rows: PersonalTodayRow[] = [];
    for (const entry of Wire.list(raw, key)) {
      const row = PersonalTodayRow.from(entry);
      if (row !== undefined) {
        rows.push(row);
      }
    }
    return rows;
  }
}

export class PersonalRoutine {
  id: string = '';
  name: string = 'Routine';
  schedule: string = '';
  enabled: boolean = false;
  prompt: string = '';
  lastRunAt: string = '';
  scheduleType: string = 'cron';
  model: string = '';
  reasoningEffort: string = '';
  timezone: string = '';
  deliverTo: string = '';
  deliveryPlatform: string = '';
  botCheckIn: boolean = false;
  personalCheckIn: boolean = false;

  static from(raw: Record<string, Object>): PersonalRoutine | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const routine = new PersonalRoutine();
    routine.id = id;
    routine.name = nonempty(raw, 'name') || 'Routine';
    routine.schedule = nonempty(raw, 'schedule');
    routine.scheduleType = nonempty(raw, 'scheduleType') || 'cron';
    routine.enabled = Wire.bool(raw, 'enabled') ?? false;
    const payload = Wire.obj(raw, 'payload');
    routine.prompt = payload !== undefined ? (Wire.str(payload, 'agentTurn') ?? Wire.str(payload, 'systemEvent') ?? '') : '';
    if (payload !== undefined) {
      routine.model = nonempty(payload, 'model');
      routine.reasoningEffort = nonempty(payload, 'reasoningEffort');
      routine.timezone = nonempty(payload, 'timezone');
      routine.deliverTo = nonempty(payload, 'deliverTo');
      routine.deliveryPlatform = nonempty(payload, 'deliveryPlatform');
      routine.botCheckIn = Wire.bool(payload, 'botCheckIn') ?? false;
      routine.personalCheckIn = Wire.bool(payload, 'personalCheckIn') ?? false;
    }
    routine.lastRunAt = nonempty(raw, 'lastRunAt');
    return routine;
  }

  static list(rows: Record<string, Object>[]): PersonalRoutine[] {
    const routines: PersonalRoutine[] = [];
    for (const entry of rows) {
      const routine = PersonalRoutine.from(entry);
      if (routine !== undefined) {
        routines.push(routine);
      }
    }
    return routines;
  }

  copyEnabled(enabled: boolean): PersonalRoutine {
    const copy = new PersonalRoutine();
    copy.id = this.id;
    copy.name = this.name;
    copy.schedule = this.schedule;
    copy.enabled = enabled;
    copy.prompt = this.prompt;
    copy.lastRunAt = this.lastRunAt;
    copy.scheduleType = this.scheduleType;
    copy.model = this.model;
    copy.reasoningEffort = this.reasoningEffort;
    copy.timezone = this.timezone;
    copy.deliverTo = this.deliverTo;
    copy.deliveryPlatform = this.deliveryPlatform;
    copy.botCheckIn = this.botCheckIn;
    copy.personalCheckIn = this.personalCheckIn;
    return copy;
  }

  isCheckIn(): boolean {
    return this.botCheckIn || this.personalCheckIn;
  }
}

export class PersonalRoutineRun {
  id: string = '';
  startedAt: string = '';
  completedAt: string = '';
  result: string = '';
  error: string = '';
  skipped: boolean = false;

  static from(raw: Record<string, Object>): PersonalRoutineRun | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const run = new PersonalRoutineRun();
    run.id = id;
    run.startedAt = nonempty(raw, 'startedAt');
    run.completedAt = nonempty(raw, 'completedAt');
    const error = nonempty(raw, 'error');
    run.skipped = error.startsWith('[Delivery Skipped]');
    run.result = run.skipped ? '' : nonempty(raw, 'result');
    run.error = run.skipped || error.startsWith('[Delivery Success]') ? '' : error;
    return run;
  }
}

/** One background run from `/api/personal/runs` (iOS `BackgroundRun`). */
export class PersonalRun {
  id: string = '';
  kind: string = 'routine';
  title: string = 'Background run';
  status: string = 'done';
  threadId: string = '';
  startedAt: string = '';
  completedAt: string = '';
  summary: string = '';
  error: string = '';
  costUsd: number = 0;
  progress: string = '';

  static from(raw: Record<string, Object>): PersonalRun | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const run = new PersonalRun();
    run.id = id;
    run.kind = nonempty(raw, 'kind') || 'routine';
    run.title = nonempty(raw, 'title') || 'Background run';
    const status = nonempty(raw, 'status');
    run.status = ['running', 'waiting', 'done', 'failed', 'skipped'].includes(status) ? status : 'done';
    run.threadId = nonempty(raw, 'threadId');
    run.startedAt = nonempty(raw, 'startedAt');
    run.completedAt = nonempty(raw, 'completedAt');
    run.summary = nonempty(raw, 'summary');
    run.error = nonempty(raw, 'error');
    const cost = Wire.num(raw, 'costUsd');
    run.costUsd = cost !== undefined && cost >= 0 ? cost : 0;
    run.progress = nonempty(raw, 'milestone') || nonempty(raw, 'lastStep');
    return run;
  }

  static list(raw: Record<string, Object>, key: string): PersonalRun[] {
    const runs: PersonalRun[] = [];
    for (const entry of Wire.list(raw, key)) {
      const run = PersonalRun.from(entry);
      if (run !== undefined) {
        runs.push(run);
      }
    }
    return runs;
  }

  isActive(): boolean {
    return this.status === 'running' || this.status === 'waiting';
  }

  kindLabel(): string {
    switch (this.kind) {
      case 'dispatch': return 'Dispatched';
      case 'inbound': return 'Message';
      default: return 'Routine';
    }
  }

  statusLabel(): string {
    switch (this.status) {
      case 'running': return 'Running';
      case 'waiting': return 'Waiting for you';
      case 'failed': return 'Failed';
      case 'skipped': return 'Skipped';
      default: return 'Done';
    }
  }

  /** The live milestone while running/waiting, else the summary/error line. */
  detail(): string {
    const live = this.isActive() ? this.progress : '';
    return this.error.length > 0 ? this.error : (this.summary.length > 0 ? this.summary : live);
  }
}

/** One run lookup: found, missing (404, the host no longer keeps it) or failed. */
export class RunLookup {
  run: PersonalRun | undefined = undefined;
  missing: boolean = false;
  failed: boolean = false;

  static found(run: PersonalRun): RunLookup {
    const out = new RunLookup();
    out.run = run;
    return out;
  }

  static gone(): RunLookup {
    const out = new RunLookup();
    out.missing = true;
    return out;
  }

  static error(): RunLookup {
    const out = new RunLookup();
    out.failed = true;
    return out;
  }
}

/** A herdr chat the personal agent follows (`herdrChats` beside the runs). */
export class FollowedHerdrChat {
  paneId: string = '';
  workspace: string = '';
  agent: string = '';
  title: string = '';
  task: string = '';
  status: AgentStatus = AgentStatus.Unknown;
  cwd: string = '';
  startedAt: string = '';
  activeAt: string = '';

  static from(raw: Record<string, Object>): FollowedHerdrChat | undefined {
    const paneId = nonempty(raw, 'paneId');
    if (paneId.length === 0) {
      return undefined;
    }
    const chat = new FollowedHerdrChat();
    chat.paneId = paneId;
    chat.workspace = nonempty(raw, 'workspace');
    chat.agent = nonempty(raw, 'agent') || 'agent';
    chat.title = nonempty(raw, 'title');
    chat.task = nonempty(raw, 'task');
    chat.status = AgentStatuses.fromRaw(Wire.str(raw, 'status'));
    chat.cwd = nonempty(raw, 'cwd');
    chat.startedAt = nonempty(raw, 'startedAt');
    chat.activeAt = nonempty(raw, 'activeAt');
    return chat;
  }

  static list(raw: Record<string, Object>, key: string): FollowedHerdrChat[] {
    const out: FollowedHerdrChat[] = [];
    for (const entry of Wire.list(raw, key)) {
      const chat = FollowedHerdrChat.from(entry);
      if (chat !== undefined) {
        out.push(chat);
      }
    }
    return out;
  }

  /**
   * herdr's states in the run's terms: working → running, blocked → waiting,
   * done/idle → done, an unreadable agent → running for two minutes after it
   * last moved, else done (`PersonalRunsView.swift`'s `PersonalTask.status`).
   */
  runStatus(nowMs: number = Date.now()): string {
    switch (this.status) {
      case AgentStatus.Working:
        return 'running';
      case AgentStatus.Blocked:
        return 'waiting';
      case AgentStatus.Done:
      case AgentStatus.Idle:
        return 'done';
      default: {
        const since = PersonalRunDates.parseMs(this.activeAt) ?? PersonalRunDates.parseMs(this.startedAt);
        return since !== undefined && nowMs - since < 120000 ? 'running' : 'done';
      }
    }
  }

  isActive(nowMs: number = Date.now()): boolean {
    const status = this.runStatus(nowMs);
    return status === 'running' || status === 'waiting';
  }

  /** "Herdr chat · <workspace> · <when> — <ask>", the ask left out when it is the title. */
  detail(shownTitle: string, when: string): string {
    const bits: string[] = ['Herdr chat'];
    if (this.workspace.length > 0) {
      bits.push(this.workspace);
    }
    if (when.length > 0) {
      bits.push(when);
    }
    const head = bits.join(' · ');
    return this.task.length > 0 && this.task !== shownTitle ? `${head} — ${this.task}` : head;
  }
}

/** ISO-8601 parsing shared by the personal wire models (null-safe on older hosts). */
export class PersonalRunDates {
  static parseMs(value: string): number | undefined {
    if (value.length === 0) {
      return undefined;
    }
    const ms = new Date(value).getTime();
    return Number.isFinite(ms) ? ms : undefined;
  }
}

/** A request waiting for the user's OK (`/api/personal/approvals`). */
export class PersonalApproval {
  id: string = '';
  threadId: string = '';
  category: string = '';
  action: string = '';
  createdAt: string = '';

  static from(raw: Record<string, Object>): PersonalApproval | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const approval = new PersonalApproval();
    approval.id = id;
    approval.threadId = nonempty(raw, 'threadId');
    approval.category = nonempty(raw, 'category');
    approval.action = nonempty(raw, 'action');
    approval.createdAt = nonempty(raw, 'createdAt');
    return approval;
  }

  static list(raw: Record<string, Object>, key: string): PersonalApproval[] {
    const out: PersonalApproval[] = [];
    for (const entry of Wire.list(raw, key)) {
      const approval = PersonalApproval.from(entry);
      if (approval !== undefined) {
        out.push(approval);
      }
    }
    return out;
  }

  /** What the approval asks about, in the rules' own words. */
  categoryLabel(): string {
    return this.category.length > 0 ? PersonalRules.label(this.category) : 'Action';
  }
}

/** `/api/personal/runs`: everything running or just finished, + approvals. */
export class PersonalActivity {
  runs: PersonalRun[] = [];
  approvals: PersonalApproval[] = [];
  herdrChats: FollowedHerdrChat[] = [];

  static from(raw: Record<string, Object>): PersonalActivity {
    const activity = new PersonalActivity();
    activity.runs = PersonalRun.list(raw, 'runs');
    activity.approvals = PersonalApproval.list(raw, 'approvals');
    activity.herdrChats = FollowedHerdrChat.list(raw, 'herdrChats');
    return activity;
  }
}

/** `/api/memories`: rows wrapped in `items`, with `total` when paged. */
export class PersonalMemory {
  id: string = '';
  content: string = '';
  tags: string[] = [];
  permanent: boolean = false;
  accessCount: number = 0;
  createdAt: string = '';
  updatedAt: string = '';

  static from(entry: Record<string, Object>): PersonalMemory | undefined {
    const id = nonempty(entry, 'id');
    const content = nonempty(entry, 'content');
    if (id.length === 0 || content.length === 0) {
      return undefined;
    }
    const memory = new PersonalMemory();
    memory.id = id;
    memory.content = content;
    memory.createdAt = nonempty(entry, 'createdAt');
    memory.updatedAt = nonempty(entry, 'updatedAt');
    const meta = Wire.obj(entry, 'metadata');
    if (meta !== undefined) {
      memory.tags = Wire.strings(meta, 'tags') ?? [];
      memory.permanent = Wire.str(meta, 'durability') === 'permanent';
      memory.accessCount = Wire.num(meta, 'accessCount') ?? 0;
    }
    return memory;
  }

  static list(raw: Record<string, Object>): PersonalMemory[] {
    return PersonalMemory.entries(Wire.list(raw, 'items'));
  }

  static entries(rows: Record<string, Object>[]): PersonalMemory[] {
    const memories: PersonalMemory[] = [];
    for (const entry of rows) {
      const memory = PersonalMemory.from(entry);
      if (memory !== undefined) {
        memories.push(memory);
      }
    }
    return memories;
  }

  copyContent(content: string): PersonalMemory {
    const copy = new PersonalMemory();
    copy.id = this.id;
    copy.content = content;
    copy.tags = this.tags.slice();
    copy.permanent = this.permanent;
    copy.accessCount = this.accessCount;
    copy.createdAt = this.createdAt;
    copy.updatedAt = this.updatedAt;
    return copy;
  }
}

/** A page of memories (`items` + `total`), the legacy flat array tolerated. */
export class PersonalMemoryPage {
  items: PersonalMemory[] = [];
  total: number = 0;

  static fromRows(rows: Record<string, Object>[], total: number | undefined): PersonalMemoryPage {
    const page = new PersonalMemoryPage();
    page.items = PersonalMemory.entries(rows);
    page.total = total !== undefined && total >= page.items.length ? total : page.items.length;
    return page;
  }
}

/** `GET /api/memories/sleep/status` (iOS `MemorySleep`). */
export class MemorySleep {
  sleeping: boolean = false;
  nextRunDate: string = '';
  lastRunAt: string = '';
  archiveCount: number = 0;

  static from(raw: Record<string, Object> | undefined): MemorySleep {
    const sleep = new MemorySleep();
    if (raw === undefined) {
      return sleep;
    }
    sleep.sleeping = Wire.bool(raw, 'sleeping') ?? false;
    sleep.nextRunDate = nonempty(raw, 'nextRunDate');
    const lastRun = Wire.obj(raw, 'lastRun');
    if (lastRun !== undefined) {
      sleep.lastRunAt = nonempty(lastRun, 'completedAt') || nonempty(lastRun, 'startedAt');
    }
    const archive = Wire.num(raw, 'archiveCount');
    sleep.archiveCount = archive !== undefined && archive >= 0 ? archive : 0;
    return sleep;
  }
}

/**
 * What a memory is about and how a memory row reads: the port of iOS/Android
 * `MemoryLook` (topic guess from tags + content, "Travel · Nov 2" header,
 * first sentence split for the two-tone panel).
 */
export class MemoryLook {
  static readonly TOPICS: string[] = [
    'Travel', 'People', 'Calendar', 'Work', 'Food', 'Preferences'
  ];
  private static readonly MONTHS: string[] = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  /** The guessed topic, or the first tag capitalised, or ''. */
  static topic(memory: PersonalMemory): string {
    const prefix = Array.from(memory.content).slice(0, 120).join('');
    const haystack = (memory.tags.join(' ') + ' ' + prefix).toLowerCase();
    const has = (words: string[]): boolean => words.some((word: string) => haystack.includes(word));
    if (has(['travel', 'flight', 'trip', 'hotel', '出行', '航班', '机票', '酒店'])) {
      return 'Travel';
    }
    if (has(['email', 'mail', '邮件'])) {
      return 'People';
    }
    if (has(['person', 'people', 'colleague', 'friend', 'family', 'mom', 'wife', 'husband', '同事', '朋友', '妈妈', '家人'])) {
      return 'People';
    }
    if (has(['schedule', 'calendar', 'meeting', 'birthday', '日历', '会议', '生日'])) {
      return 'Calendar';
    }
    if (has(['code', 'git', 'build', 'release', 'testflight', 'deploy', '代码', '发布'])) {
      return 'Work';
    }
    if (has(['food', 'eat', 'diet', 'coffee', '吃', '咖啡'])) {
      return 'Food';
    }
    if (has(['prefer', 'like', 'always', 'never', '喜欢', '不要', '总是'])) {
      return 'Preferences';
    }
    if (memory.tags.length > 0 && memory.tags[0].length > 0) {
      const first = Array.from(memory.tags[0]);
      return first[0].toUpperCase() + first.slice(1).join('');
    }
    return '';
  }

  /** "Travel · Nov 2" — "Today" for a memory learned on the local day of `nowMs`. */
  static header(memory: PersonalMemory, nowMs: number = Date.now()): string {
    const topic = MemoryLook.topic(memory);
    let when = '';
    const ms = PersonalRunDates.parseMs(memory.createdAt);
    if (ms !== undefined) {
      const date = new Date(ms);
      when = MemoryLook.isToday(ms, nowMs) ? 'Today' : `${MemoryLook.MONTHS[date.getMonth()]} ${date.getDate()}`;
    }
    return [topic, when].filter((part: string) => part.length > 0).join(' · ');
  }

  static isToday(ms: number, nowMs: number = Date.now()): boolean {
    const a = new Date(ms);
    const b = new Date(nowMs);
    return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
  }

  /**
   * The first sentence and the rest: an ender (。！？.!?；;) followed by a
   * space (ASCII enders) or anything (CJK) with at least six chars before it
   * and a non-empty tail. Port of `MemoryLook.split`.
   */
  static split(text: string): string[] {
    const trimmed = text.trim();
    const chars = Array.from(trimmed);
    const enders = ['。', '！', '？', '.', '!', '?', '；', ';'];
    for (let i = 0; i < chars.length; i++) {
      const c = chars[i];
      if (!enders.includes(c)) {
        continue;
      }
      const next = i + 1;
      if (next >= chars.length) {
        break;
      }
      const ascii = c.charCodeAt(0) < 128;
      if (ascii && chars[next] !== ' ') {
        continue;
      }
      const rest = chars.slice(next).join('').trim();
      if (rest.length > 0 && next >= 6) {
        return [chars.slice(0, next).join(''), rest];
      }
    }
    return [trimmed, ''];
  }

  static isShort(content: string): boolean {
    return Array.from(content).length <= 90 && !content.includes('\n') && !content.includes('```');
  }

  /** The newest things learned this week (no code blocks), newest first, at most 2. */
  static recent(items: PersonalMemory[], nowMs: number = Date.now()): PersonalMemory[] {
    const weekAgo = nowMs - 7 * 86400000;
    return items
      .filter((memory: PersonalMemory) => {
        const ms = PersonalRunDates.parseMs(memory.createdAt);
        return ms !== undefined && ms > weekAgo && !memory.content.includes('```');
      })
      .sort((a: PersonalMemory, b: PersonalMemory) =>
        (PersonalRunDates.parseMs(b.createdAt) ?? 0) - (PersonalRunDates.parseMs(a.createdAt) ?? 0))
      .slice(0, 2);
  }

  /** Long-held, often-used short memories, permanent ones first, at most 4. */
  static kept(items: PersonalMemory[], recent: PersonalMemory[]): PersonalMemory[] {
    const shown = new Set<string>();
    for (const memory of recent) {
      shown.add(memory.id);
    }
    const pool = items.filter((memory: PersonalMemory) => !shown.has(memory.id) && MemoryLook.isShort(memory.content));
    const permanent = pool.filter((memory: PersonalMemory) => memory.permanent);
    const source = permanent.length > 0 ? permanent : pool;
    return source.slice().sort((a: PersonalMemory, b: PersonalMemory) => {
      if (a.accessCount !== b.accessCount) {
        return b.accessCount - a.accessCount;
      }
      return (PersonalRunDates.parseMs(a.createdAt) ?? 0) - (PersonalRunDates.parseMs(b.createdAt) ?? 0);
    }).slice(0, 4);
  }

  /** Local filtering, as both phone apps do (`content` or `tags`, case-insensitive). */
  static matches(memory: PersonalMemory, query: string): boolean {
    const needle = query.trim().toLowerCase();
    if (needle.length === 0) {
      return true;
    }
    return memory.content.toLowerCase().includes(needle)
      || memory.tags.some((tag: string) => tag.toLowerCase().includes(needle));
  }

  /** How many of the items were learned today (local day of `nowMs`). */
  static newToday(items: PersonalMemory[], nowMs: number = Date.now()): number {
    let count = 0;
    for (const memory of items) {
      const ms = PersonalRunDates.parseMs(memory.createdAt);
      if (ms !== undefined && MemoryLook.isToday(ms, nowMs)) {
        count += 1;
      }
    }
    return count;
  }
}
