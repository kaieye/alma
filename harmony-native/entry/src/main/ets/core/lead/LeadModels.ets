import { Wire } from '../herdr/HerdrModels';

/** A conversation reference is not a thread id. In particular, never open a
 * remote pane with the same id on the current computer. */
export class LeadOpen {
  threadId: string = '';
  pane: string = '';
  computerId: string = '';
  computer: string = '';

  static from(ref: string, raw?: Record<string, Object>): LeadOpen {
    const value = new LeadOpen();
    if (ref.startsWith('alma:')) {
      value.threadId = ref.substring(5).replace(/^\/\/thread\//, '');
    } else if (ref.startsWith('herdr:')) {
      const rest = ref.substring(6);
      const slash = rest.indexOf('/');
      value.pane = rest.substring(slash + 1);
      if (slash > 0) {
        value.computerId = rest.substring(0, slash);
      }
    }
    if (raw !== undefined) {
      const open = Wire.obj(raw, 'open') ?? raw;
      value.threadId = Wire.str(open, 'threadId') || value.threadId;
      value.pane = Wire.str(open, 'pane') || value.pane;
      const computer = Wire.obj(open, 'computer') ?? Wire.obj(raw, 'computer');
      if (computer !== undefined) {
        value.computerId = Wire.str(computer, 'id') || value.computerId;
        value.computer = Wire.str(computer, 'label') ?? '';
      }
    }
    value.computer = value.computer || value.computerId;
    return value;
  }
}

export class LeadInfo {
  ref: string = '';
  title: string = '';
  goal: string = '';
  active: boolean = false;
  open: LeadOpen = new LeadOpen();
  total: number = 0;
  needsYou: number = 0;
  working: number = 0;
  done: number = 0;

  static from(raw: Record<string, Object>): LeadInfo {
    const lead = new LeadInfo();
    lead.ref = Wire.str(raw, 'ref')?.trim() ?? '';
    lead.title = Wire.str(raw, 'title')?.trim() || lead.ref;
    lead.goal = Wire.str(raw, 'goal') ?? '';
    lead.active = Wire.bool(raw, 'active') ?? false;
    lead.open = LeadOpen.from(lead.ref, raw);
    const counts = Wire.obj(raw, 'counts');
    if (counts !== undefined) {
      lead.total = Wire.num(counts, 'total') ?? 0;
      lead.needsYou = Wire.num(counts, 'needs_you') ?? 0;
      lead.working = Wire.num(counts, 'working') ?? 0;
      lead.done = Wire.num(counts, 'done') ?? 0;
    }
    return lead;
  }

  static all(raw: Record<string, Object>): LeadInfo[] {
    return Wire.list(raw, 'leads').map(LeadInfo.from).filter((lead: LeadInfo) => lead.ref.length > 0);
  }
}

export class LeadOption {
  label: string = '';
  description: string = '';
  checked: boolean = false;

  static from(raw: Record<string, Object>): LeadOption {
    const option = new LeadOption();
    const kind = Wire.str(raw, 'kind');
    option.label = kind === 'allow_once' ? 'Allow once' : kind === 'allow_always' ? 'Always allow' :
      kind === 'deny' ? 'Deny' : Wire.str(raw, 'label') ?? '';
    option.description = Wire.str(raw, 'description') ?? '';
    option.checked = Wire.bool(raw, 'checked') ?? false;
    return option;
  }
}

export class LeadQuestion {
  header: string = '';
  text: string = '';
  multi: boolean = false;
  custom: boolean = false;
  secret: boolean = false;
  options: LeadOption[] = [];
}

export class LeadAsk {
  id: string = '';
  title: string = '';
  detail: string = '';
  code: string = '';
  danger: boolean = false;
  questions: LeadQuestion[] = [];

  /** Answers are positional (questions and 1-based options). Reject malformed
   * arrays rather than dropping a row and sending a different choice. */
  static from(raw: Record<string, Object>): LeadAsk | undefined {
    const ask = new LeadAsk();
    ask.id = Wire.str(raw, 'id') ?? '';
    ask.title = Wire.str(raw, 'title') ?? '';
    ask.detail = Wire.str(raw, 'detail') ?? '';
    ask.code = Wire.str(raw, 'code') ?? '';
    ask.danger = Wire.bool(raw, 'danger') ?? false;
    const questions = Wire.list(raw, 'questions');
    const questionValues = raw['questions'];
    if (!ask.id || !Array.isArray(questionValues) || !questions.length ||
      questions.length !== (questionValues as Object[]).length) {
      return undefined;
    }
    for (const row of questions) {
      const question = new LeadQuestion();
      question.header = Wire.str(row, 'header') ?? '';
      question.text = Wire.str(row, 'question') ?? '';
      question.multi = Wire.bool(row, 'multi') ?? false;
      question.custom = Wire.bool(row, 'custom') ?? false;
      question.secret = Wire.bool(row, 'secret') ?? false;
      question.options = Wire.list(row, 'options').map(LeadOption.from);
      const optionsValue = row['options'];
      if ((!question.custom && !question.options.length) || question.options.some((o: LeadOption) => !o.label) ||
        (optionsValue !== undefined && (!Array.isArray(optionsValue) || question.options.length !== (optionsValue as Object[]).length))) {
        return undefined;
      }
      ask.questions.push(question);
    }
    return ask;
  }
}

/** Only the user's explicit choices leave the phone, never option labels. */
export class LeadAnswer {
  selected: number[] = [];
  text: string = '';

  toggle(index: number, multi: boolean): LeadAnswer {
    const next = new LeadAnswer();
    if (this.selected.includes(index)) {
      next.selected = this.selected.filter((n: number) => n !== index);
    } else {
      next.selected = multi ? this.selected.concat([index]) : [index];
    }
    next.text = multi ? this.text : '';
    return next;
  }

  body(): Record<string, Object> {
    const result: Record<string, Object> = { 'selected': this.selected };
    if (this.text.length > 0) {
      result['text'] = this.text;
    }
    return result;
  }
}

export class LeadChild {
  ref: string = '';
  n: number = 0;
  title: string = '';
  agent: string = '';
  state: string = '';
  phase: string = '';
  lastReply: string = '';
  archived: boolean = false;
  open: LeadOpen = new LeadOpen();
  ask?: LeadAsk;

  static from(raw: Record<string, Object>): LeadChild {
    const child = new LeadChild();
    child.ref = Wire.str(raw, 'ref')?.trim() ?? '';
    child.n = Wire.num(raw, 'n') ?? 0;
    child.title = Wire.str(raw, 'title')?.trim() || child.ref;
    child.agent = Wire.str(raw, 'agent') || (child.ref.startsWith('alma:') ? 'alma' : 'herdr');
    child.state = Wire.str(raw, 'state') || 'idle';
    child.phase = Wire.str(raw, 'phase') ?? '';
    child.archived = Wire.bool(raw, 'archived') ?? false;
    child.lastReply = Wire.str(raw, 'lastReply') ?? '';
    child.open = LeadOpen.from(child.ref, raw);
    const ask = Wire.obj(raw, 'ask');
    if (child.state === 'needs_you' && ask !== undefined) {
      child.ask = LeadAsk.from(ask);
    }
    return child;
  }

  /** A previous PR phase must not hide a new working turn or question. */
  status(): string {
    if (this.state === 'done' || this.state === 'idle') {
      if (['review', 'merging', 'settled', 'ci_failed'].includes(this.phase)) {
        return this.phase;
      }
    }
    return this.state;
  }

  rank(): number {
    switch (this.status()) {
      case 'ci_failed': case 'needs_you': return 0;
      case 'starting': case 'working': return 1;
      case 'error': return 2;
      case 'review': return 3;
      case 'merging': return 5;
      case 'settled': return 6;
      default: return 4;
    }
  }
}

export function leadStateLabel(state: string): string {
  switch (state) {
    case 'needs_you': return 'Needs you';
    case 'ci_failed': return 'CI still fails';
    case 'review': return 'In review';
    case 'missing': return 'Gone';
    default: return state.charAt(0).toUpperCase() + state.substring(1);
  }
}

/** /links is the detail of a lead; /detail would describe just one child. */
export class LeadLinks {
  etag: string = '';
  lead: LeadInfo = new LeadInfo();
  children: LeadChild[] = [];

  static from(raw: Record<string, Object>): LeadLinks {
    const links = new LeadLinks();
    links.etag = Wire.str(raw, 'etag') ?? '';
    links.lead = LeadInfo.from(Wire.obj(raw, 'lead') ?? raw);
    links.children = Wire.list(raw, 'children').map(LeadChild.from).filter((c: LeadChild) => !!c.ref)
      .sort((a: LeadChild, b: LeadChild) => a.rank() - b.rank() || b.n - a.n);
    return links;
  }
}
