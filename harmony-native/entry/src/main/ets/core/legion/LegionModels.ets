import { Wire } from '../herdr/HerdrModels';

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
    member.ref = Wire.str(raw, 'ref') ?? '';
    const opRow = opMembers.find((item: LegionMember) => item.callsign === member.callsign);
    member.state = opRow?.state ?? ((Wire.bool(unit, 'busy') ?? false) ? 'working' : 'idle');
    return member;
  }
}

export class LegionAsk {
  id: string = '';
  from: string = '';
  text: string = '';
  options: string[] = [];
  answer: string = '';
  answeredAt: number = 0;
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
    ask.auto = Wire.bool(raw, 'auto') ?? false;
    ask.kind = Wire.str(raw, 'kind') ?? '';
    return ask;
  }

  open(): boolean {
    return this.answeredAt === 0;
  }
}

export class LegionSquad {
  id: string = '';
  name: string = '';
  cwd: string = '';
  formation: string = 'relay';
  opId: string = '';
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
      squad.paused = Wire.bool(op, 'paused') ?? false;
      squad.asks = Wire.list(op, 'asks').map(LegionAsk.from).filter((ask: LegionAsk | undefined) => ask !== undefined)
        .map((ask: LegionAsk | undefined) => ask as LegionAsk);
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
