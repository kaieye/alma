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

/** The pull request of a thread's branch (`pr` on a child or a detail). */
export class LeadPr {
  number: number = 0;
  url: string = '';
  title: string = '';
  state: string = '';
  draft: boolean = false;
  branch: string = '';
  base: string = '';
  checks: string = '';

  static from(raw: Record<string, Object> | undefined): LeadPr | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const pr = new LeadPr();
    pr.number = Wire.num(raw, 'number') ?? 0;
    pr.url = Wire.str(raw, 'url') ?? '';
    pr.title = Wire.str(raw, 'title') ?? '';
    pr.state = Wire.str(raw, 'state') ?? '';
    pr.draft = Wire.bool(raw, 'draft') ?? false;
    pr.branch = Wire.str(raw, 'branch') ?? '';
    pr.base = Wire.str(raw, 'base') ?? '';
    pr.checks = Wire.str(raw, 'checks') ?? '';
    return pr.url.length > 0 || pr.title.length > 0 || pr.number > 0 ? pr : undefined;
  }

  label(): string {
    return this.number > 0 ? `#${this.number} · ${this.title}` : this.title;
  }
}

export class LeadInfo {
  ref: string = '';
  children: string[] = [];
  title: string = '';
  goal: string = '';
  active: boolean = false;
  open: LeadOpen = new LeadOpen();
  createdAt: number = 0;
  total: number = 0;
  needsYou: number = 0;
  working: number = 0;
  done: number = 0;

  static from(raw: Record<string, Object>): LeadInfo {
    const lead = new LeadInfo();
    lead.ref = Wire.str(raw, 'ref')?.trim() ?? '';
    lead.children = Wire.strings(raw, 'children') ?? [];
    lead.title = Wire.str(raw, 'title')?.trim() || lead.ref;
    lead.goal = Wire.str(raw, 'goal') ?? '';
    lead.active = Wire.bool(raw, 'active') ?? false;
    lead.createdAt = Wire.num(raw, 'createdAt') ?? 0;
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

/** The host's lead index. childThreads also includes put-away children that
 *  are no longer present in an individual lead's current child list. */
export class LeadIndex {
  leads: LeadInfo[] = [];
  childThreads: string[] = [];

  static from(raw: Record<string, Object>): LeadIndex {
    const index = new LeadIndex();
    index.leads = LeadInfo.all(raw);
    index.childThreads = Wire.strings(raw, 'childThreads') ?? [];
    return index;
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
  source: string = 'question';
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
    ask.source = Wire.str(raw, 'source') || 'question';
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

  /** One question with one answer: a tap on an option is all of it. */
  atOnce(): boolean {
    return this.questions.length === 1 && !this.questions[0].multi;
  }

  /** The ask in one line, for the thread's card. */
  line(): string {
    const one = (text: string): string => text.trim().split(/\s+/).filter((part: string) => part.length > 0).join(' ');
    if (this.source === 'question') {
      for (const question of this.questions) {
        const text = one(question.text);
        if (text.length > 0) {
          return text;
        }
      }
    }
    const parts = [one(this.title), one(this.code)].filter((part: string) => part.length > 0);
    if (parts.length > 0) {
      return parts.join(' · ');
    }
    return this.questions.length > 0 ? one(this.questions[0].text) : '';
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
  kind: string = '';
  origin: string = 'spawn';
  state: string = '';
  phase: string = '';
  lastReply: string = '';
  updatedAt: number = 0;
  archived: boolean = false;
  open: LeadOpen = new LeadOpen();
  ask?: LeadAsk;
  pr?: LeadPr;

  static from(raw: Record<string, Object>): LeadChild {
    const child = new LeadChild();
    child.ref = Wire.str(raw, 'ref')?.trim() ?? '';
    child.n = Wire.num(raw, 'n') ?? 0;
    child.title = Wire.str(raw, 'title')?.trim() || child.ref;
    child.kind = Wire.str(raw, 'kind') || (child.ref.startsWith('alma:') ? 'alma' : 'herdr');
    child.agent = Wire.str(raw, 'agent') || (child.ref.startsWith('alma:') ? 'alma' : 'herdr');
    child.origin = Wire.str(raw, 'origin') || 'spawn';
    child.state = Wire.str(raw, 'state') || 'idle';
    child.phase = Wire.str(raw, 'phase') ?? '';
    child.archived = Wire.bool(raw, 'archived') ?? false;
    child.updatedAt = Wire.num(raw, 'updatedAt') ?? 0;
    child.lastReply = Wire.str(raw, 'lastReply') ?? '';
    child.open = LeadOpen.from(child.ref, raw);
    child.pr = LeadPr.from(Wire.obj(raw, 'pr'));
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

  /** A pull request whose CI the thread couldn't get to pass. */
  ciFailed(): boolean {
    return this.status() === 'ci_failed';
  }

  /** Whether the thread waits on the person (a question, or a failed CI). */
  needsUser(): boolean {
    return this.status() === 'needs_you' || this.status() === 'ci_failed';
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

/** The other end of a handoff: a conversation and where it opens. */
export class LeadLinkRef {
  ref: string = '';
  agent: string = '';
  kind: string = '';
  title: string = '';
  at: number = 0;
  open: LeadOpen = new LeadOpen();

  static from(raw: Record<string, Object>): LeadLinkRef | undefined {
    const link = new LeadLinkRef();
    link.ref = Wire.str(raw, 'ref')?.trim() ?? '';
    if (!link.ref) {
      return undefined;
    }
    link.kind = Wire.str(raw, 'kind') || (link.ref.startsWith('alma:') ? 'alma' : 'herdr');
    link.agent = Wire.str(raw, 'agent') || (link.kind === 'alma' ? 'alma' : '');
    link.title = Wire.str(raw, 'title') ?? '';
    link.at = Wire.num(raw, 'at') ?? 0;
    link.open = LeadOpen.from(link.ref, raw);
    return link;
  }
}

/** Everything a chat's Lead panel shows (`GET /api/lead/links`). */
export class LeadLinks {
  etag: string = '';
  ref: string = '';
  lead?: LeadInfo = undefined;
  children: LeadChild[] = [];
  ledBy?: LeadInfo = undefined;
  handoffFrom?: LeadLinkRef = undefined;
  handoffTo: LeadLinkRef[] = [];

  static from(raw: Record<string, Object>): LeadLinks {
    const links = new LeadLinks();
    links.etag = Wire.str(raw, 'etag') ?? '';
    links.ref = Wire.str(raw, 'ref') ?? '';
    const lead = Wire.obj(raw, 'lead');
    if (lead !== undefined) {
      links.lead = LeadInfo.from(lead);
    }
    links.children = Wire.list(raw, 'children').map(LeadChild.from).filter((c: LeadChild) => !!c.ref)
      .sort((a: LeadChild, b: LeadChild) => a.rank() - b.rank() || b.n - a.n);
    const ledBy = Wire.obj(raw, 'ledBy');
    if (ledBy !== undefined) {
      links.ledBy = LeadInfo.from(ledBy);
    }
    const from = Wire.obj(raw, 'handoffFrom');
    if (from !== undefined) {
      links.handoffFrom = LeadLinkRef.from(from);
    }
    links.handoffTo = Wire.list(raw, 'handoffTo').map(LeadLinkRef.from)
      .filter((link: LeadLinkRef | undefined) => link !== undefined)
      .map((link: LeadLinkRef | undefined) => link as LeadLinkRef);
    return links;
  }

  /** The threads the cards show. */
  shown(): LeadChild[] {
    return this.children.filter((child: LeadChild) => !child.archived);
  }

  archived(): LeadChild[] {
    return this.children.filter((child: LeadChild) => child.archived);
  }

  /** The same links with one thread's row as an answer or action gave it. */
  with(child: LeadChild): LeadLinks {
    let found = false;
    const next: LeadChild[] = [];
    for (const row of this.children) {
      if (row.ref === child.ref) {
        found = true;
        next.push(child);
      } else {
        next.push(row);
      }
    }
    if (!found) {
      return this;
    }
    const copy = new LeadLinks();
    copy.etag = this.etag;
    copy.ref = this.ref;
    copy.lead = this.lead;
    copy.children = next;
    copy.ledBy = this.ledBy;
    copy.handoffFrom = this.handoffFrom;
    copy.handoffTo = this.handoffTo;
    return copy;
  }

  needsYou(): number {
    return this.shown().filter((child: LeadChild) => child.needsUser()).length;
  }

  working(): number {
    return this.shown().filter((child: LeadChild) => child.status() === 'working' || child.status() === 'starting')
      .length;
  }

  review(): number {
    return this.shown().filter((child: LeadChild) => child.status() === 'review').length;
  }

  latestHandoff(): LeadLinkRef | undefined {
    let latest: LeadLinkRef | undefined = undefined;
    for (const link of this.handoffTo) {
      if (latest === undefined || link.at >= latest.at) {
        latest = link;
      }
    }
    return latest;
  }
}

/** How a lead's threads are ordered in the panel. */
export enum LeadThreadSort {
  Running = 'running',
  Newest = 'newest',
  Oldest = 'oldest',
  Recent = 'recent'
}

export function leadSortTitle(mode: LeadThreadSort): string {
  switch (mode) {
    case LeadThreadSort.Running: return 'Running First';
    case LeadThreadSort.Newest: return 'Newest First';
    case LeadThreadSort.Oldest: return 'Oldest First';
    case LeadThreadSort.Recent: return 'Recently Active';
  }
}

export function leadSortModes(): LeadThreadSort[] {
  return [LeadThreadSort.Running, LeadThreadSort.Newest, LeadThreadSort.Oldest, LeadThreadSort.Recent];
}

export function leadSortOf(raw: string): LeadThreadSort {
  switch (raw) {
    case 'newest': return LeadThreadSort.Newest;
    case 'oldest': return LeadThreadSort.Oldest;
    case 'recent': return LeadThreadSort.Recent;
    default: return LeadThreadSort.Running;
  }
}

/** Lower sorts first in Running mode: what needs the person, then active,
 * then errors, then what waits for review, then finished / idle. */
export function leadSortRank(state: string): number {
  switch (state) {
    case 'needs_you': case 'ci_failed': return 0;
    case 'working': case 'starting': return 1;
    case 'error': return 2;
    case 'review': return 3;
    case 'merging': return 5;
    case 'settled': return 6;
    default: return 4;
  }
}

/** Orders children by a mode with deterministic tie-breaking. */
export function leadSortChildren(children: LeadChild[], mode: LeadThreadSort): LeadChild[] {
  return children.slice().sort((a: LeadChild, b: LeadChild) => {
    if (mode === LeadThreadSort.Running) {
      const rank = leadSortRank(a.status()) - leadSortRank(b.status());
      if (rank !== 0) {
        return rank;
      }
      if (a.n !== b.n) {
        return b.n - a.n;
      }
      if (a.updatedAt !== b.updatedAt) {
        return b.updatedAt - a.updatedAt;
      }
      return a.ref < b.ref ? -1 : a.ref > b.ref ? 1 : 0;
    }
    if (mode === LeadThreadSort.Newest) {
      if (a.n !== b.n) {
        return b.n - a.n;
      }
      if (a.updatedAt !== b.updatedAt) {
        return b.updatedAt - a.updatedAt;
      }
      return a.ref < b.ref ? -1 : a.ref > b.ref ? 1 : 0;
    }
    if (mode === LeadThreadSort.Oldest) {
      if (a.n !== b.n) {
        return a.n - b.n;
      }
      if (a.updatedAt !== b.updatedAt) {
        return a.updatedAt - b.updatedAt;
      }
      return a.ref < b.ref ? -1 : a.ref > b.ref ? 1 : 0;
    }
    if (a.updatedAt !== b.updatedAt) {
      return b.updatedAt - a.updatedAt;
    }
    if (a.n !== b.n) {
      return b.n - a.n;
    }
    return a.ref < b.ref ? -1 : a.ref > b.ref ? 1 : 0;
  });
}

export class LeadAgentOption {
  id: string = '';
  label: string = '';
  installed: boolean = true;

  static from(raw: Record<string, Object>): LeadAgentOption | undefined {
    const agent = new LeadAgentOption();
    agent.id = Wire.str(raw, 'id')?.trim() ?? '';
    if (!agent.id) {
      return undefined;
    }
    agent.label = Wire.str(raw, 'label') || leadAgentLabel(agent.id);
    agent.installed = Wire.bool(raw, 'installed') ?? true;
    return agent;
  }
}

export class LeadComputerOption {
  id: string = '';
  label: string = '';
  state: string = '';
  /** Agents when the server probed it; undefined when unknown. */
  agents?: LeadAgentOption[] = undefined;

  isOffline(): boolean {
    return this.state === 'offline' || this.state === 'unreachable';
  }

  static from(raw: Record<string, Object>): LeadComputerOption | undefined {
    const computer = new LeadComputerOption();
    computer.id = Wire.str(raw, 'id')?.trim() ?? '';
    if (!computer.id) {
      return undefined;
    }
    computer.label = Wire.str(raw, 'label') || computer.id;
    computer.state = Wire.str(raw, 'state') ?? '';
    const agents = raw['agents'];
    if (Array.isArray(agents)) {
      computer.agents = Wire.list(raw, 'agents').map(LeadAgentOption.from)
        .filter((agent: LeadAgentOption | undefined) => agent !== undefined)
        .map((agent: LeadAgentOption | undefined) => agent as LeadAgentOption);
    }
    return computer;
  }
}

/** What the Hand off dialog offers (`GET /api/lead/targets`), prefilled from
 * the source. */
export class LeadTargets {
  agents: LeadAgentOption[] = [];
  computers: LeadComputerOption[] = [];
  computer: string = '';
  cwd: string = '';
  projectId: string = '';
  defaultAgent: string = 'alma';

  static from(raw: Record<string, Object>): LeadTargets {
    const targets = new LeadTargets();
    targets.agents = Wire.list(raw, 'agents').map(LeadAgentOption.from)
      .filter((agent: LeadAgentOption | undefined) => agent !== undefined)
      .map((agent: LeadAgentOption | undefined) => agent as LeadAgentOption);
    targets.computers = Wire.list(raw, 'computers').map(LeadComputerOption.from)
      .filter((computer: LeadComputerOption | undefined) => computer !== undefined)
      .map((computer: LeadComputerOption | undefined) => computer as LeadComputerOption);
    targets.computer = Wire.str(raw, 'computer') ?? '';
    targets.cwd = Wire.str(raw, 'cwd') ?? '';
    targets.projectId = Wire.str(raw, 'projectId') ?? '';
    targets.defaultAgent = Wire.str(raw, 'defaultAgent') || 'alma';
    return targets;
  }

  /** Installed agents on `computer` (empty: this computer), in the contract's
   * order. Keeps Alma available alongside the chosen computer's coding agents. */
  installedAgents(computer: string = ''): LeadAgentOption[] {
    const remote = computer.length > 0
      ? this.computers.find((item: LeadComputerOption) => item.id === computer)?.agents
      : undefined;
    let list: LeadAgentOption[] = [];
    if (remote !== undefined) {
      const alma = this.agents.find((agent: LeadAgentOption) => agent.id === 'alma' && agent.installed);
      if (alma !== undefined) {
        list.push(alma);
      }
      for (const agent of remote) {
        if (agent.installed && agent.id !== 'alma') {
          list.push(agent);
        }
      }
    } else {
      list = this.agents.filter((agent: LeadAgentOption) => agent.installed);
    }
    const order = leadAgentsOrder();
    return list.slice().sort((a: LeadAgentOption, b: LeadAgentOption) => {
      const ia = order.indexOf(a.id);
      const ib = order.indexOf(b.id);
      return (ia < 0 ? order.length : ia) - (ib < 0 ? order.length : ib);
    });
  }

  defaultAgentFor(computer: string = ''): string {
    const installed = this.installedAgents(computer);
    const wanted = installed.find((agent: LeadAgentOption) => agent.id === this.defaultAgent);
    return wanted?.id ?? installed[0]?.id ?? '';
  }

  /** Keeps `current` when available on `computer`, else picks a coding agent
   * there so the Computer picker stays visible when switching computers. */
  reconciledAgent(current: string, computer: string = ''): string {
    const list = this.installedAgents(computer);
    const coding = current.length > 0 && leadTakesFolder(current);
    if ((computer.length === 0 || coding) && current.length > 0 &&
      list.some((agent: LeadAgentOption) => agent.id === current)) {
      return current;
    }
    if (computer.length > 0 || coding) {
      if (leadTakesFolder(this.defaultAgent) && list.some((agent: LeadAgentOption) => agent.id === this.defaultAgent)) {
        return this.defaultAgent;
      }
      const firstCoding = list.find((agent: LeadAgentOption) => leadTakesFolder(agent.id));
      if (firstCoding !== undefined) {
        return firstCoding.id;
      }
    }
    return this.defaultAgentFor(computer);
  }

  /** Merges a probed computer's agents from a follow-up `/api/lead/targets?computer=…` reply. */
  mergingAgents(fresh: LeadTargets, computerId: string): LeadTargets {
    const probed = fresh.computers.find((item: LeadComputerOption) => item.id === computerId)?.agents;
    if (probed === undefined) {
      return this;
    }
    const merged = new LeadTargets();
    merged.agents = this.agents;
    merged.computers = this.computers.map((item: LeadComputerOption) => {
      if (item.id !== computerId) {
        return item;
      }
      const copy = new LeadComputerOption();
      copy.id = item.id;
      copy.label = item.label;
      copy.state = item.state;
      copy.agents = probed;
      return copy;
    });
    merged.computer = this.computer;
    merged.cwd = this.cwd;
    merged.projectId = this.projectId;
    merged.defaultAgent = this.defaultAgent;
    return merged;
  }

  hasCoding(computer: string = ''): boolean {
    return this.installedAgents(computer).some((agent: LeadAgentOption) => leadTakesFolder(agent.id));
  }
}

/** Where a handoff goes: `POST /api/lead/handoff`'s `to`. */
export class LeadHandoffTarget {
  agent: string = '';
  computer: string = '';
  cwd: string = '';
  workspace: string = '';
  projectId: string = '';
  model: string = '';

  body(): Record<string, Object> {
    const out: Record<string, Object> = { 'agent': this.agent };
    if (this.computer.length > 0) {
      out['computer'] = this.computer;
    }
    if (this.cwd.trim().length > 0) {
      out['cwd'] = this.cwd.trim();
    }
    if (this.workspace.length > 0) {
      out['workspace'] = this.workspace;
    }
    if (this.projectId.length > 0) {
      out['projectId'] = this.projectId;
    }
    if (this.model.length > 0) {
      out['model'] = this.model;
    }
    return out;
  }
}

export class LeadHandoffResult {
  target: LeadLinkRef = new LeadLinkRef();
  child?: LeadChild = undefined;

  static from(raw: Record<string, Object>): LeadHandoffResult | undefined {
    const targetRaw = Wire.obj(raw, 'target');
    const target = targetRaw !== undefined ? LeadLinkRef.from(targetRaw) : undefined;
    if (target === undefined) {
      return undefined;
    }
    const result = new LeadHandoffResult();
    result.target = target;
    const childRaw = Wire.obj(raw, 'child');
    if (childRaw !== undefined && Wire.str(childRaw, 'ref') !== undefined) {
      result.child = LeadChild.from(childRaw);
    }
    return result;
  }
}

/** One thread as `GET /api/lead/detail` shows it opened. */
export class LeadDetail {
  child: LeadChild = new LeadChild();
  says: string = '';
  pr?: LeadPr = undefined;

  static from(raw: Record<string, Object>): LeadDetail | undefined {
    const childRaw = Wire.obj(raw, 'child');
    if (childRaw === undefined) {
      return undefined;
    }
    const child = LeadChild.from(childRaw);
    if (!child.ref) {
      return undefined;
    }
    const detail = new LeadDetail();
    detail.child = child;
    detail.says = Wire.str(raw, 'says')?.trim() ?? '';
    detail.pr = LeadPr.from(Wire.obj(raw, 'pr'));
    return detail;
  }
}

/** The agent ids in the contract's order (`Lead.agents` on both clients). */
export function leadAgentsOrder(): string[] {
  return ['alma', 'claude', 'codex', 'pi', 'omp', 'amp', 'opencode', 'devin', 'hermes', 'agy', 'grok'];
}

/** Coding agents take a folder; Alma takes the source's project. */
export function leadTakesFolder(agent: string): boolean {
  return agent !== 'alma';
}

export function leadAgentLabel(agent: string): string {
  switch (agent) {
    case 'alma': return 'Alma';
    case 'claude': return 'Claude Code';
    case 'codex': return 'Codex';
    case 'pi': return 'pi';
    case 'omp': return 'omp';
    case 'amp': return 'Amp';
    case 'opencode': return 'OpenCode';
    case 'devin': return 'Devin';
    case 'hermes': return 'Hermes';
    case 'agy': return 'Antigravity';
    case 'grok': return 'Grok Build';
    default: return agent;
  }
}

export function leadThreadsLabel(count: number): string {
  return count === 1 ? '1 thread' : `${count} threads`;
}

export function leadNeedsYouLabel(count: number): string {
  return `${count} needs you`;
}

export function leadReviewLabel(count: number): string {
  return `${count} in review`;
}

/** `3m`, `2h`, `4d`: the age of the last change, short as on a card. */
export function leadAgo(updatedAt: number, now: number = Date.now()): string {
  if (updatedAt <= 0) {
    return '';
  }
  const seconds = Math.max(0, Math.floor((now - updatedAt) / 1000));
  if (seconds < 60) {
    return 'now';
  }
  if (seconds < 3600) {
    return `${Math.floor(seconds / 60)}m`;
  }
  if (seconds < 86400) {
    return `${Math.floor(seconds / 3600)}h`;
  }
  return `${Math.floor(seconds / 86400)}d`;
}

/** `Claude Code · Mac mini · Needs you · 3m`: the computer only when it is
 * another one. */
export function leadMeta(child: LeadChild, now: number = Date.now()): string {
  const parts: string[] = [leadAgentLabel(child.agent)];
  if (child.open.computer.length > 0 && child.open.computerId.length > 0) {
    parts.push(child.open.computer);
  }
  parts.push(leadStateLabel(child.status()));
  const ago = leadAgo(child.updatedAt, now);
  if (ago.length > 0) {
    parts.push(ago);
  }
  return parts.join(' · ');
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
