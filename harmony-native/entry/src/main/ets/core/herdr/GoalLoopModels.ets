import { Wire } from './HerdrModels';

export class HerdrGoalCheck {
  at: number = 0;
  met: boolean = false;
  reason: string = '';

  static from(raw: Record<string, Object> | undefined): HerdrGoalCheck | undefined {
    if (raw === undefined) return undefined;
    const check = new HerdrGoalCheck();
    check.at = Wire.num(raw, 'at') ?? 0;
    check.met = Wire.bool(raw, 'met') ?? false;
    check.reason = Wire.str(raw, 'reason') ?? '';
    return check;
  }
}

export class HerdrGoal {
  objective: string = '';
  status: string = 'active';
  since: number = 0;
  at: number = 0;
  checks: number = 0;
  last: HerdrGoalCheck | undefined = undefined;
  earlier: HerdrGoalCheck[] = [];
  tokenBudget: number | undefined = undefined;
  tokensUsed: number | undefined = undefined;
  timeUsedSeconds: number | undefined = undefined;

  isOver(): boolean { return this.status === 'met' || this.status === 'failed' || this.status === 'complete'; }
  isHeld(): boolean { return this.status === 'paused' || this.status === 'blocked' || this.status === 'usage_limited' || this.status === 'budget_limited'; }
  isActive(): boolean { return this.status === 'active'; }
  isCodex(): boolean {
    return this.tokenBudget !== undefined || this.tokensUsed !== undefined || this.timeUsedSeconds !== undefined ||
      this.status === 'paused' || this.status === 'blocked' || this.status === 'usage_limited' || this.status === 'budget_limited' || this.status === 'complete';
  }

  static from(raw: Record<string, Object> | undefined): HerdrGoal | undefined {
    if (raw === undefined) return undefined;
    const objective = Wire.str(raw, 'objective');
    if (objective === undefined) return undefined;
    const goal = new HerdrGoal();
    goal.objective = objective;
    const status = Wire.str(raw, 'status') ?? 'active';
    goal.status = status === 'active' || status === 'met' || status === 'failed' || status === 'paused' || status === 'blocked' ||
      status === 'usage_limited' || status === 'budget_limited' || status === 'complete' ? status : 'active';
    goal.since = Wire.num(raw, 'since') ?? Date.now();
    goal.at = Wire.num(raw, 'at') ?? goal.since;
    goal.checks = Wire.num(raw, 'checks') ?? 0;
    goal.last = HerdrGoalCheck.from(Wire.obj(raw, 'last'));
    for (const entry of Wire.list(raw, 'earlier')) {
      const check = HerdrGoalCheck.from(entry);
      if (check !== undefined) goal.earlier.push(check);
    }
    goal.tokenBudget = Wire.num(raw, 'tokenBudget');
    goal.tokensUsed = Wire.num(raw, 'tokensUsed');
    goal.timeUsedSeconds = Wire.num(raw, 'timeUsedSeconds');
    return goal;
  }
}

export class HerdrLoop {
  prompt: string = '';
  every: number | undefined = undefined;
  cron: string = '';
  next: number | undefined = undefined;
  runs: number = 0;
  since: number = 0;
  last: number | undefined = undefined;

  static from(raw: Record<string, Object> | undefined): HerdrLoop | undefined {
    if (raw === undefined) return undefined;
    const loop = new HerdrLoop();
    loop.prompt = Wire.str(raw, 'prompt') ?? '';
    loop.every = Wire.num(raw, 'every');
    loop.cron = Wire.str(raw, 'cron') ?? '';
    loop.next = Wire.num(raw, 'next');
    loop.runs = Wire.num(raw, 'runs') ?? 0;
    loop.since = Wire.num(raw, 'since') ?? 0;
    loop.last = Wire.num(raw, 'last');
    return loop;
  }
}

export class HerdrGoalLoop {
  goal: HerdrGoal | undefined = undefined;
  loop: HerdrLoop | undefined = undefined;

  static from(raw: Record<string, Object> | undefined): HerdrGoalLoop | undefined {
    if (raw === undefined) return undefined;
    const detail = new HerdrGoalLoop();
    detail.goal = HerdrGoal.from(Wire.obj(raw, 'goal'));
    detail.loop = HerdrLoop.from(Wire.obj(raw, 'loop'));
    return detail.goal === undefined && detail.loop === undefined ? undefined : detail;
  }

  static map(raw: Record<string, Object> | undefined): Map<string, HerdrGoalLoop> | undefined {
    if (raw === undefined) return undefined;
    const ongoing = Wire.obj(raw, 'ongoing');
    if (ongoing === undefined) return undefined;
    const map = new Map<string, HerdrGoalLoop>();
    Object.keys(ongoing).forEach((paneID: string) => {
      const detail = HerdrGoalLoop.from(Wire.obj(ongoing as Record<string, Object>, paneID));
      if (detail !== undefined) map.set(paneID, detail);
    });
    return map;
  }
}

export class LoopPace {
  static readonly TenMinutes: string = '10m';
  static readonly HalfHour: string = '30m';
  static readonly Hour: string = '1h';
  static readonly SelfPaced: string = '';
}

export class GoalLoopCommands {
  static supports(agent: string): boolean { return agent === 'claude' || agent === 'codex'; }
  static loops(agent: string): boolean { return agent === 'claude'; }
  static pauses(agent: string): boolean { return agent === 'codex'; }
  static goal(condition: string): string { return `/goal ${condition.trim()}`; }
  static readonly ClearGoal: string = '/goal clear';
  static readonly PauseGoal: string = '/goal pause';
  static readonly ResumeGoal: string = '/goal resume';
  static readonly StopLoop: string = "Stop the loop: don't schedule another wakeup, and delete the cron jobs you created for it.";

  static loop(prompt: string, pace: string): string {
    const body = prompt.trim();
    return pace.length > 0 ? `/loop ${pace} ${body}` : `/loop ${body}`;
  }
}
