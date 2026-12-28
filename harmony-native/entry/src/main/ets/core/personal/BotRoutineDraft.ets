import { BotChannelBinding, PersonalRoutine } from './PersonalModels';

export enum BotRoutineMode { Daily, Every, Cron, Once }
export enum BotRoutineProblem { Prompt, Interval, Cron, FutureTime }

/** The bot routine form shared by creation and editing. */
export class BotRoutineDraft {
  name: string = '';
  prompt: string = '';
  mode: BotRoutineMode = BotRoutineMode.Daily;
  hour: number = 9;
  minute: number = 0;
  count: string = '1';
  unit: string = 'h';
  cron: string = '0 9 * * 1-5';
  once: number = 0;
  timezone: string = '';
  channelId: string = '';
  model: string = '';
  effort: string = '';

  static from(original: PersonalRoutine | undefined, timezone: string, now: number = Date.now()): BotRoutineDraft {
    const draft = new BotRoutineDraft();
    draft.timezone = original?.timezone || timezone;
    const hourMs = 60 * 60 * 1000;
    draft.once = (Math.floor(now / hourMs) + 1) * hourMs;
    if (original === undefined) {
      return draft;
    }
    draft.name = original.name;
    draft.prompt = original.prompt;
    draft.model = original.model;
    draft.effort = original.reasoningEffort;
    draft.channelId = BotRoutineDraft.savedChannel(original)?.id ?? '';
    if (original.scheduleType === 'at') {
      draft.mode = BotRoutineMode.Once;
      const at = Date.parse(original.schedule);
      if (Number.isFinite(at)) {
        draft.once = at;
      }
    } else if (original.scheduleType === 'every') {
      draft.mode = BotRoutineMode.Every;
      draft.count = original.schedule.slice(0, -1);
      draft.unit = original.schedule.slice(-1);
    } else {
      draft.cron = original.schedule;
      const daily = /^(\d{1,2})\s+(\d{1,2})\s+\*\s+\*\s+\*$/.exec(original.schedule.trim());
      if (daily !== null && Number(daily[1]) < 60 && Number(daily[2]) < 24) {
        draft.minute = Number(daily[1]);
        draft.hour = Number(daily[2]);
      } else {
        draft.mode = BotRoutineMode.Cron;
      }
    }
    return draft;
  }

  static savedChannel(routine: PersonalRoutine | undefined): BotChannelBinding | undefined {
    if (routine === undefined || routine.deliverTo.length === 0) {
      return undefined;
    }
    return new BotChannelBinding(routine.deliveryPlatform || 'telegram', routine.deliverTo);
  }

  private get scheduleType(): string {
    if (this.mode === BotRoutineMode.Every) { return 'every'; }
    if (this.mode === BotRoutineMode.Once) { return 'at'; }
    return 'cron';
  }

  get schedule(): string {
    switch (this.mode) {
      case BotRoutineMode.Daily: return this.minute + ' ' + this.hour + ' * * *';
      case BotRoutineMode.Every: return this.count.trim() + this.unit;
      case BotRoutineMode.Cron: return this.cron.trim().replace(/\s+/g, ' ');
      case BotRoutineMode.Once: return new Date(this.once).toISOString();
    }
  }

  problem(original?: PersonalRoutine, now: number = Date.now()): BotRoutineProblem | undefined {
    if (!original?.isCheckIn() && this.prompt.trim().length === 0) {
      return BotRoutineProblem.Prompt;
    }
    if (this.mode === BotRoutineMode.Every) {
      const unitSeconds = new Map<string, number>([['s', 1], ['m', 60], ['h', 3600], ['d', 86400]]);
      const seconds = Number(this.count) * (unitSeconds.get(this.unit) ?? 0);
      if (!/^\d+$/.test(this.count.trim()) || seconds <= 0 || seconds * 1000 > 2147483647) {
        return BotRoutineProblem.Interval;
      }
    }
    // Keep an existing cron pattern that uses extensions outside the mobile form's grammar.
    if (this.mode === BotRoutineMode.Cron && this.schedule !== original?.schedule.trim().replace(/\s+/g, ' ') &&
      !validCron(this.schedule)) {
      return BotRoutineProblem.Cron;
    }
    if (this.mode === BotRoutineMode.Once && this.once <= now && this.once !== Date.parse(original?.schedule ?? '')) {
      return BotRoutineProblem.FutureTime;
    }
    return undefined;
  }

  body(botId: string, original: PersonalRoutine | undefined, channel: BotChannelBinding | undefined): Record<string, Object> {
    const payload: Record<string, Object> = { 'botId': botId };
    if (!original?.isCheckIn()) { payload['agentTurn'] = this.prompt.trim(); }
    if (this.scheduleType === 'cron') { payload['timezone'] = this.timezone; }
    if (channel !== undefined) {
      payload['deliverTo'] = channel.chatId;
      payload['deliveryPlatform'] = channel.platform;
    } else if (original?.deliverTo) {
      // The host merges payloads; the existing delivery platform must stay a valid string.
      payload['deliverTo'] = '';
    }
    if (this.model.length > 0 || original?.model) { payload['model'] = this.model; }
    if (this.effort.length > 0 || original?.reasoningEffort) { payload['reasoningEffort'] = this.effort; }

    const firstLine = this.prompt.trim().split('\n')[0].trim();
    const characters = Array.from(firstLine);
    const fallback = characters.length > 40 ? characters.slice(0, 39).join('') + '…' : firstLine;
    const body: Record<string, Object> = {
      'name': this.name.trim() || fallback,
      'scheduleType': this.scheduleType,
      'schedule': this.schedule,
      'executionMode': channel === undefined ? 'main' : 'isolated',
      'payload': payload
    };
    if (original === undefined) { body['enabled'] = true; }
    return body;
  }
}

/** The five numeric fields supported by the iOS and Android routine editors. */
function validCron(expression: string): boolean {
  const fields = expression.split(' ');
  const lows = [0, 0, 1, 1, 0];
  const highs = [59, 23, 31, 12, 7];
  return fields.length === 5 && fields.every((field: string, index: number) =>
    field.split(',').every((part: string) => validCronPart(part, lows[index], highs[index])));
}

function validCronPart(part: string, low: number, high: number): boolean {
  const match = /^(\*|\?|\d+(?:-\d+)?)(?:\/(\d+))?$/.exec(part);
  if (match === null || (match[2] !== undefined && Number(match[2]) < 1)) { return false; }
  if (match[1] === '*' || match[1] === '?') { return true; }
  const bounds = match[1].split('-');
  const first = Number(bounds[0]);
  const last = bounds.length === 2 ? Number(bounds[1]) : first;
  return first >= low && first <= last && last <= high;
}
