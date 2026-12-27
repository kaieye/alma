import { Wire } from '../herdr/HerdrModels';

function nonempty(raw: Record<string, Object>, key: string): string {
  const value = Wire.str(raw, key) ?? '';
  return value.trim().length > 0 ? value : '';
}

/** A bot profile is returned directly by GET /api/bots/:id, and in the `bots` list. */
export class PersonalBot {
  id: string = '';
  name: string = '';
  avatar: string = '';
  color: string = '';
  description: string = '';
  threadId: string = '';
  isDefault: boolean = false;
  enabled: boolean = true;

  static from(raw: Record<string, Object>): PersonalBot | undefined {
    const id = nonempty(raw, 'id');
    if (id.length === 0) {
      return undefined;
    }
    const bot = new PersonalBot();
    bot.id = id;
    bot.name = nonempty(raw, 'name') || nonempty(raw, 'slug') || id;
    bot.avatar = nonempty(raw, 'avatar');
    bot.color = AvatarStyle.color(nonempty(raw, 'color'));
    bot.description = nonempty(raw, 'description');
    bot.threadId = nonempty(raw, 'dmThreadId');
    bot.isDefault = Wire.bool(raw, 'isDefault') ?? (id === 'alma');
    bot.enabled = Wire.bool(raw, 'enabled') ?? true;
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
    fallback.name = 'Alma';
    fallback.isDefault = true;
    fallback.avatar = 'f:pebble:calm';
    return bots.find((bot: PersonalBot) => bot.isDefault) ?? fallback;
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
  memberNames: string[] = [];

  static list(raw: Record<string, Object>): BotRoom[] {
    const rooms: BotRoom[] = [];
    for (const entry of Wire.list(raw, 'rooms')) {
      const id = nonempty(entry, 'threadId');
      if (id.length === 0) {
        continue;
      }
      const room = new BotRoom();
      room.threadId = id;
      room.title = nonempty(entry, 'title') || 'Room';
      for (const member of Wire.list(entry, 'members')) {
        const name = nonempty(member, 'name') || nonempty(member, 'slug');
        if (name.length > 0) {
          room.memberNames.push(name);
        }
      }
      rooms.push(room);
    }
    return rooms;
  }
}

/** Keep avatars on the paired host (including tunnel-only pairings). */
export class AvatarStyle {
  static picturePath(avatar: string): string {
    const prefix = 'pic:';
    if (!avatar.startsWith(prefix)) {
      return '';
    }
    const id = avatar.substring(prefix.length);
    if (!/^[a-fA-F0-9]{32}$/.test(id)) {
      return '';
    }
    return `/api/bots/pictures/${id}`;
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

export class PersonalOverview {
  threadId: string = '';
  running: number = 0;
  pendingApprovals: number = 0;

  static from(raw: Record<string, Object>): PersonalOverview {
    const overview = new PersonalOverview();
    overview.threadId = nonempty(raw, 'threadId');
    overview.running = Wire.num(raw, 'running') ?? 0;
    overview.pendingApprovals = Wire.num(raw, 'pendingApprovals') ?? 0;
    return overview;
  }

  companionThread(bot: PersonalBot): string {
    return this.threadId || bot.threadId;
  }
}

export class PersonalTodayRow {
  id: string = '';
  kind: string = 'routine';
  title: string = 'Background run';
  status: string = 'done';
  summary: string = '';
  threadId: string = '';
  runThreadId: string = '';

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
    row.threadId = nonempty(raw, 'threadId');
    row.runThreadId = nonempty(raw, 'runThreadId');
    return row;
  }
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
    return copy;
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

/** `/api/memories` wraps the rows in `items`. */
export class PersonalMemory {
  id: string = '';
  content: string = '';

  static list(raw: Record<string, Object>): PersonalMemory[] {
    const memories: PersonalMemory[] = [];
    for (const entry of Wire.list(raw, 'items')) {
      const id = nonempty(entry, 'id');
      const content = nonempty(entry, 'content');
      if (id.length === 0 || content.length === 0) {
        continue;
      }
      const memory = new PersonalMemory();
      memory.id = id;
      memory.content = content;
      memories.push(memory);
    }
    return memories;
  }
}
