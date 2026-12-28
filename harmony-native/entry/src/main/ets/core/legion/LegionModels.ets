import { Wire } from '../herdr/HerdrModels';
import { LeadOpen } from '../lead/LeadModels';

export class LegionMember {
  id: string = '';
  callsign: string = '';
  role: string = 'eng';
  agent: string = '';
  model: string = '';
  rank: number = 0;
  rankName: string = 'Recruit';
  state: string = 'idle';
  ref: string = '';
  area: string = '';
  base: string = '';
  round: number = 0;
  cost: number = 0;
  reworked: boolean = false;
  reinforces: string = '';

  static compare(a: LegionMember, b: LegionMember): number {
    return b.rank - a.rank || a.callsign.localeCompare(b.callsign) || a.id.localeCompare(b.id);
  }

  static from(raw: Record<string, Object>, opMembers: LegionMember[] = []): LegionMember | undefined {
    const unit = Wire.obj(raw, 'unit') ?? raw;
    const member = new LegionMember();
    member.id = Wire.str(unit, 'id') ?? Wire.str(raw, 'unitId') ?? '';
    member.callsign = Wire.str(unit, 'callsign')?.trim() ?? '';
    if (!member.callsign) {
      return undefined;
    }
    member.role = Wire.str(unit, 'role') || Wire.str(raw, 'role') || 'eng';
    member.agent = Wire.str(unit, 'agent') ?? '';
    member.model = Wire.str(unit, 'model') ?? '';
    member.rank = Wire.num(unit, 'rank') ?? 0;
    member.rankName = Wire.str(unit, 'rankName') || 'Recruit';
    member.ref = Wire.str(raw, 'ref') ?? Wire.str(unit, 'ref') ?? '';
    member.area = Wire.str(raw, 'area') ?? '';
    member.base = Wire.str(raw, 'base') ?? '';
    member.round = Wire.num(raw, 'round') ?? 0;
    member.cost = Wire.num(raw, 'cost') ?? 0;
    member.reworked = Wire.bool(raw, 'reworked') ?? false;
    member.reinforces = Wire.str(raw, 'reinforces') ?? '';
    const opRow = opMembers.find((item: LegionMember) => item.callsign === member.callsign);
    member.state = opRow?.state ?? Wire.str(raw, 'state') ?? ((Wire.bool(unit, 'busy') ?? false) ? 'working' : 'idle');
    return member;
  }

  /** A member of an operation (the `members` array of `OpView.op`). */
  static fromOp(raw: Record<string, Object>): LegionMember | undefined {
    const callsign = Wire.str(raw, 'callsign')?.trim() ?? '';
    if (!callsign) {
      return undefined;
    }
    const member = new LegionMember();
    member.callsign = callsign;
    member.id = Wire.str(raw, 'unitId') ?? '';
    member.role = Wire.str(raw, 'role') || 'eng';
    member.agent = Wire.str(raw, 'agent') ?? '';
    member.model = Wire.str(raw, 'model') ?? '';
    member.ref = Wire.str(raw, 'ref') ?? '';
    member.state = Wire.str(raw, 'state') || 'pending';
    member.area = Wire.str(raw, 'area') ?? '';
    member.base = Wire.str(raw, 'base') ?? '';
    member.round = Wire.num(raw, 'round') ?? 0;
    member.cost = Wire.num(raw, 'cost') ?? 0;
    member.reworked = Wire.bool(raw, 'reworked') ?? false;
    member.reinforces = Wire.str(raw, 'reinforces') ?? '';
    return member;
  }

  /** At work: starting or working. */
  isWorking(): boolean {
    return this.state === 'working' || this.state === 'starting';
  }

  needsUser(): boolean {
    return this.state === 'needs_you';
  }
}

export class LegionAsk {
  id: string = '';
  from: string = '';
  text: string = '';
  options: string[] = [];
  answer: string = '';
  answeredAt: number = 0;
  at: number = 0;
  auto: boolean = false;
  kind: string = '';

  static from(raw: Record<string, Object>): LegionAsk | undefined {
    const ask = new LegionAsk();
    ask.id = Wire.str(raw, 'id') ?? '';
    if (!ask.id) {
      return undefined;
    }
    ask.from = Wire.str(raw, 'from') ?? '';
    ask.text = Wire.str(raw, 'text') ?? '';
    ask.options = Wire.strings(raw, 'options') ?? [];
    ask.answer = Wire.str(raw, 'answer') ?? '';
    ask.answeredAt = Wire.num(raw, 'answeredAt') ?? 0;
    ask.at = Wire.num(raw, 'at') ?? 0;
    ask.auto = Wire.bool(raw, 'auto') ?? false;
    ask.kind = Wire.str(raw, 'kind') ?? '';
    return ask;
  }

  open(): boolean {
    return this.answeredAt === 0;
  }

  /** Whether the person's own words answer it, beside its options. */
  inWords(): boolean {
    return !this.auto && (this.kind.length === 0 || this.kind === 'stall');
  }
}

export class LegionCell {
  q: number = 0;
  r: number = 0;

  static from(raw: Record<string, Object>): LegionCell | undefined {
    const q = Wire.num(raw, 'q');
    const r = Wire.num(raw, 'r');
    if (q === undefined || r === undefined) {
      return undefined;
    }
    const cell = new LegionCell();
    cell.q = q;
    cell.r = r;
    return cell;
  }
}

/** A project folder on the battle board. [state]: idle, active, taken, conflict. */
export class LegionRegion {
  dir: string = '';
  kind: string = 'dir';
  cells: LegionCell[] = [];
  scouted: boolean = false;
  owner: string = '';
  state: string = 'idle';
  progress: number = 0;
  tests: string = '';

  static from(raw: Record<string, Object>): LegionRegion | undefined {
    const dir = Wire.str(raw, 'dir');
    if (dir === undefined) {
      return undefined;
    }
    const region = new LegionRegion();
    region.dir = dir;
    region.kind = Wire.str(raw, 'kind') || 'dir';
    region.cells = Wire.list(raw, 'cells').map(LegionCell.from)
      .filter((cell: LegionCell | undefined) => cell !== undefined)
      .map((cell: LegionCell | undefined) => cell as LegionCell);
    region.scouted = Wire.bool(raw, 'scouted') ?? false;
    region.owner = Wire.str(raw, 'owner') ?? '';
    region.state = Wire.str(raw, 'state') || 'idle';
    region.progress = Math.min(1, Math.max(0, Wire.num(raw, 'progress') ?? 0));
    region.tests = Wire.str(raw, 'tests') ?? '';
    return region;
  }
}

export class LegionTask {
  callsign: string = '';
  what: string = '';
  area: string = '';
  est: number = 0;

  static from(raw: Record<string, Object>): LegionTask | undefined {
    const callsign = Wire.str(raw, 'callsign')?.trim() ?? '';
    if (!callsign) {
      return undefined;
    }
    const task = new LegionTask();
    task.callsign = callsign;
    task.what = Wire.str(raw, 'what') ?? '';
    task.area = Wire.str(raw, 'area') ?? '';
    task.est = Wire.num(raw, 'est') ?? 0;
    return task;
  }
}

export class LegionRound {
  title: string = '';
  tasks: LegionTask[] = [];

  static from(raw: Record<string, Object>): LegionRound {
    const round = new LegionRound();
    round.title = Wire.str(raw, 'title') ?? '';
    round.tasks = Wire.list(raw, 'tasks').map(LegionTask.from)
      .filter((task: LegionTask | undefined) => task !== undefined)
      .map((task: LegionTask | undefined) => task as LegionTask);
    return round;
  }
}

/** An operation as `GET /api/legion/op` describes it (`op` of an OpView). */
export class LegionOp {
  id: string = '';
  task: string = '';
  lead: string = '';
  state: string = 'active';
  phase: string = '';
  paused: boolean = false;
  round: number = 0;
  rounds: LegionRound[] = [];
  members: LegionMember[] = [];
  asks: LegionAsk[] = [];
  regions: LegionRegion[] = [];
  cost: number = 0;

  static from(raw: Record<string, Object>): LegionOp | undefined {
    const id = Wire.str(raw, 'id')?.trim() ?? '';
    if (!id) {
      return undefined;
    }
    const op = new LegionOp();
    op.id = id;
    op.task = Wire.str(raw, 'task') ?? '';
    op.lead = Wire.str(raw, 'lead') ?? '';
    op.state = Wire.str(raw, 'state') || 'active';
    op.phase = Wire.str(raw, 'phase') ?? '';
    op.paused = Wire.bool(raw, 'paused') ?? false;
    op.round = Wire.num(raw, 'round') ?? 0;
    op.rounds = Wire.list(raw, 'rounds').map(LegionRound.from);
    op.members = Wire.list(raw, 'members').map(LegionMember.fromOp)
      .filter((member: LegionMember | undefined) => member !== undefined)
      .map((member: LegionMember | undefined) => member as LegionMember);
    op.asks = Wire.list(raw, 'asks').map(LegionAsk.from)
      .filter((ask: LegionAsk | undefined) => ask !== undefined)
      .map((ask: LegionAsk | undefined) => ask as LegionAsk);
    const board = Wire.obj(raw, 'board');
    if (board !== undefined) {
      op.regions = Wire.list(board, 'regions').map(LegionRegion.from)
        .filter((region: LegionRegion | undefined) => region !== undefined)
        .map((region: LegionRegion | undefined) => region as LegionRegion);
    }
    op.cost = Wire.num(raw, 'cost') ?? 0;
    return op;
  }

  active(): boolean {
    return this.state === 'active';
  }

  briefing(): boolean {
    return this.phase === 'briefing';
  }

  openAsks(): LegionAsk[] {
    return this.asks.filter((ask: LegionAsk) => ask.open());
  }
}

/** The squad of an OpView (`squad`): id, name, formation, budget. */
export class LegionOpSquad {
  id: string = '';
  name: string = '';
  formation: string = 'relay';
  budget: number = 0;

  static from(raw: Record<string, Object> | undefined): LegionOpSquad {
    const squad = new LegionOpSquad();
    if (raw === undefined) {
      return squad;
    }
    squad.id = Wire.str(raw, 'id') ?? '';
    squad.name = Wire.str(raw, 'name') ?? '';
    squad.formation = Wire.str(raw, 'formation') || 'relay';
    const orders = Wire.obj(raw, 'orders');
    if (orders !== undefined) {
      squad.budget = Wire.num(orders, 'budget') ?? 0;
    }
    return squad;
  }
}

/** `{op, squad, progress}`: an operation with what a battle panel needs. */
export class LegionView {
  op: LegionOp = new LegionOp();
  squad: LegionOpSquad = new LegionOpSquad();
  progress: Map<string, number> = new Map<string, number>();

  static from(raw: Record<string, Object> | undefined): LegionView | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const opRaw = Wire.obj(raw, 'op');
    const op = opRaw !== undefined ? LegionOp.from(opRaw) : undefined;
    if (op === undefined) {
      return undefined;
    }
    const view = new LegionView();
    view.op = op;
    view.squad = LegionOpSquad.from(Wire.obj(raw, 'squad'));
    const progress = Wire.obj(raw, 'progress');
    if (progress !== undefined) {
      for (const key of Object.keys(progress)) {
        const value = progress[key];
        if (typeof value === 'number') {
          view.progress.set(key, Math.min(1, Math.max(0, value as number)));
        }
      }
    }
    return view;
  }

  /** A member's share of its cells taken, 0..1. */
  progressOf(callsign: string): number {
    const value = this.progress.get(callsign);
    return value === undefined ? 0 : Math.min(1, Math.max(0, value));
  }

  active(): boolean {
    return this.op.active();
  }

  briefing(): boolean {
    return this.op.briefing();
  }

  openAsks(): LegionAsk[] {
    return this.op.openAsks();
  }

  /** The plan is filed and waits for the person's go. */
  awaitsGo(): boolean {
    return this.briefing() && !this.op.paused && this.op.rounds.length > 0;
  }

  /** Who waits on the person: a member waiting, or one with an open
   * question (the commander's too), each once. */
  needsYou(): number {
    const who: string[] = this.op.members.filter((m: LegionMember) => m.needsUser())
      .map((m: LegionMember) => m.callsign);
    for (const ask of this.openAsks()) {
      who.push(ask.from);
    }
    return who.filter((name: string, index: number) => who.indexOf(name) === index).length;
  }

  working(): number {
    return this.op.members.filter((m: LegionMember) => m.isWorking()).length;
  }
}

export class LegionSquad {
  id: string = '';
  name: string = '';
  cwd: string = '';
  formation: string = 'relay';
  opId: string = '';
  activeLead: string = '';
  lastTask: string = '';
  paused: boolean = false;
  members: LegionMember[] = [];
  asks: LegionAsk[] = [];

  static list(raw: Record<string, Object>): LegionSquad[] {
    return Wire.list(raw, 'squads').map(LegionSquad.from)
      .filter((squad: LegionSquad | undefined) => squad !== undefined && squad.id.length > 0)
      .map((squad: LegionSquad | undefined) => squad as LegionSquad);
  }

  static from(raw: Record<string, Object>): LegionSquad | undefined {
    const squad = new LegionSquad();
    squad.id = Wire.str(raw, 'id')?.trim() ?? '';
    if (!squad.id) {
      return undefined;
    }
    squad.name = Wire.str(raw, 'name')?.trim() || squad.id;
    squad.cwd = Wire.str(raw, 'cwd') ?? '';
    squad.formation = Wire.str(raw, 'formation') || 'relay';
    const op = Wire.obj(raw, 'activeOp');
    if (op !== undefined && Wire.str(op, 'state') === 'active') {
      squad.opId = Wire.str(op, 'id') ?? '';
      squad.activeLead = Wire.str(op, 'lead') ?? '';
      squad.paused = Wire.bool(op, 'paused') ?? false;
      squad.asks = Wire.list(op, 'asks').map(LegionAsk.from).filter((ask: LegionAsk | undefined) => ask !== undefined)
        .map((ask: LegionAsk | undefined) => ask as LegionAsk);
    }
    const lastOp = Wire.obj(raw, 'lastOp');
    if (lastOp !== undefined) {
      squad.lastTask = Wire.str(lastOp, 'task') ?? '';
    }
    const opMembers: LegionMember[] = op === undefined ? [] : Wire.list(op, 'members').map((row: Record<string, Object>) => {
      const member = LegionMember.from(row);
      const item = new LegionMember();
      item.callsign = member?.callsign ?? '';
      item.state = Wire.str(row, 'state') ?? 'pending';
      return item;
    });
    squad.members = Wire.list(raw, 'slots').map((slot: Record<string, Object>) => LegionMember.from(slot, opMembers))
      .filter((member: LegionMember | undefined) => member !== undefined)
      .map((member: LegionMember | undefined) => member as LegionMember)
      .sort(LegionMember.compare);
    return squad;
  }

  folder(): string {
    const cleaned = this.cwd.replace(/\/+$/, '');
    const at = cleaned.lastIndexOf('/');
    return at >= 0 ? cleaned.substring(at + 1) : cleaned;
  }
}

/** `POST /api/legion/deploy`: the commander's ref and the operation's id. */
export class LegionDeployResult {
  lead: string = '';
  opId: string = '';

  static from(raw: Record<string, Object>): LegionDeployResult {
    const result = new LegionDeployResult();
    result.lead = Wire.str(raw, 'lead') ?? '';
    const op = Wire.obj(raw, 'op');
    if (op !== undefined) {
      result.opId = Wire.str(op, 'id') ?? '';
    }
    return result;
  }
}

/** The stage a squad bar shows. */
export enum LegionStage {
  Briefing = 'briefing',
  ToConfirm = 'confirm',
  Round = 'round',
  Paused = 'paused'
}

export class LegionSummary {
  name: string = '';
  stage: LegionStage = LegionStage.Round;
  round: number = 1;
  cost: number = 0;
  budget: number = 0;
  needsYou: number = 0;
  working: number = 0;
}

export function legionSummary(view: LegionView): LegionSummary {
  const summary = new LegionSummary();
  const op = view.op;
  const waiting: string[] = op.members.filter((m: LegionMember) => m.state === 'needs_you')
    .map((m: LegionMember) => m.callsign)
    .concat(op.openAsks().map((ask: LegionAsk) => ask.from));
  summary.name = view.squad.name.trim() || 'Legion';
  if (op.paused) {
    summary.stage = LegionStage.Paused;
  } else if (op.briefing()) {
    summary.stage = op.rounds.length === 0 ? LegionStage.Briefing : LegionStage.ToConfirm;
  } else {
    summary.stage = LegionStage.Round;
  }
  summary.round = Math.max(1, op.round);
  summary.cost = op.cost;
  summary.budget = view.squad.budget;
  summary.needsYou = waiting.filter((name: string, index: number) => waiting.indexOf(name) === index).length;
  summary.working = op.members.filter((m: LegionMember) =>
    (m.state === 'working' || m.state === 'starting') && !waiting.includes(m.callsign)).length;
  return summary;
}

export function legionStageLabel(summary: LegionSummary): string {
  switch (summary.stage) {
    case LegionStage.Paused: return 'Paused';
    case LegionStage.ToConfirm: return 'To confirm';
    case LegionStage.Briefing: return 'Briefing';
    default: return `Round ${summary.round}`;
  }
}

/** `$1.24`; a whole budget as `$5`. */
export function legionMoney(value: number, whole: boolean = false): string {
  const amount = Math.max(0, value);
  if (whole && Math.abs(amount - Math.round(amount)) < 1e-9) {
    return `$${Math.round(amount)}`;
  }
  const total = Math.round(amount * 100);
  const dollars = Math.floor(total / 100);
  const cents = total % 100;
  return `$${dollars}.${cents < 10 ? '0' : ''}${cents}`;
}

/** `$1.24 / $5`, or the spend alone without a budget. */
export function legionSpend(summary: LegionSummary): string {
  return summary.budget > 0
    ? `${legionMoney(summary.cost)} / ${legionMoney(summary.budget, true)}`
    : legionMoney(summary.cost);
}

/** `iron-wolf` → `Iron-Wolf`, as the server titles a callsign. */
export function legionCallsign(value: string): string {
  let out = '';
  let uppercase = true;
  for (let i = 0; i < value.length; i++) {
    const ch = value.charAt(i);
    out += uppercase && ch >= 'a' && ch <= 'z' ? ch.toUpperCase() : ch;
    uppercase = ch === '-';
  }
  return out;
}

export function legionRoleLabel(role: string): string {
  switch (role) {
    case 'cmd': return 'Commander';
    case 'rev': return 'Reviewer';
    case 'sco': return 'Scout';
    case 'eng': return 'Engineer';
    default: return role;
  }
}

export function legionMembersLabel(count: number): string {
  return count === 1 ? '1 member' : `${count} members`;
}

/** An option as a button says it: the server's own ids read as words. */
export function legionOptionLabel(ask: LegionAsk, option: string): string {
  if (ask.kind === 'budget' && option === 'raise') {
    return 'Raise budget';
  }
  if (ask.kind === 'budget' && option === 'end') {
    return 'End';
  }
  if (ask.kind === 'rework' && option === 'once_more') {
    return 'Once more';
  }
  if (ask.kind === 'rework' && option === 'withdraw') {
    return 'Withdraw';
  }
  switch (option) {
    case 'raise': return 'Raise budget';
    case 'end': return 'End';
    case 'once_more': return 'Once more';
    case 'withdraw': return 'Withdraw';
    default: return option;
  }
}

/** `Claude Code · opus-4.5`: the member's agent and model. */
export function legionMemberMeta(member: LegionMember): string {
  return [legionAgentTitle(member.agent), member.model]
    .filter((part: string) => part.length > 0).join(' · ');
}

export function legionAgentTitle(agent: string): string {
  switch (agent) {
    case 'alma': return 'Alma';
    case 'claude': return 'Claude Code';
    case 'codex': return 'Codex';
    case 'pi': return 'pi';
    case 'omp': return 'omp';
    case 'agy': return 'Antigravity';
    case 'amp': return 'Amp';
    case 'opencode': return 'OpenCode';
    case 'devin': return 'Devin';
    case 'hermes': return 'Hermes';
    case 'grok': return 'Grok Build';
    default: return agent;
  }
}

/** Where a Lead ref opens: an Alma chat, or a herdr chat (on another computer). */
export function legionOpenOf(ref: string): LeadOpen | undefined {
  const trimmed = ref.trim();
  if (trimmed.length === 0) {
    return undefined;
  }
  if (trimmed.startsWith('alma:')) {
    const open = LeadOpen.from(trimmed);
    return open.threadId.length > 0 ? open : undefined;
  }
  if (trimmed.startsWith('herdr:')) {
    const open = LeadOpen.from(trimmed);
    return open.pane.length > 0 ? open : undefined;
  }
  return undefined;
}

/** Who asks: the member by its callsign, else the commander. */
export function legionAsker(view: LegionView, ask: LegionAsk): string {
  const member = view.op.members.find((m: LegionMember) => m.callsign === ask.from);
  return member !== undefined ? legionCallsign(member.callsign) : 'Commander';
}

export function legionStateLabel(state: string): string {
  switch (state) {
    case 'needs_you': return 'Needs you';
    case 'starting': return 'Starting';
    case 'working': return 'Working';
    case 'pending': return 'Pending';
    case 'withdrawn': return 'Withdrawn';
    case 'missing': return 'Gone';
    default: return state.charAt(0).toUpperCase() + state.substring(1);
  }
}
