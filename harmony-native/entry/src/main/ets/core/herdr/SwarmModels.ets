import { HerdrSnapshot, Wire } from './HerdrModels';

/** What the host reports for one member of a herdr swarm. */
export class SwarmMember {
  name: string = '';
  role: string = 'worker';
  pane: string = '';
  agent: string = '';
  model: string = '';
  parent: string = '';
  group: string = '';
  state: string = 'waiting';
  done: boolean = false;
  posts: number = 0;
  activity: string = '';
  unread: number = 0;
  brief: string = '';

  isCoordinator(): boolean { return this.role === 'coordinator'; }
  isKilled(): boolean { return this.state === 'killed'; }

  static from(raw: Record<string, Object>): SwarmMember | undefined {
    const name = Wire.str(raw, 'name');
    if (name === undefined || name.length === 0) return undefined;
    const member = new SwarmMember();
    member.name = name;
    member.role = Wire.str(raw, 'role') ?? 'worker';
    member.pane = Wire.str(raw, 'pane') ?? '';
    member.agent = Wire.str(raw, 'agent') ?? '';
    member.model = Wire.str(raw, 'model') ?? '';
    member.parent = Wire.str(raw, 'parent') ?? '';
    member.group = Wire.str(raw, 'group') ?? '';
    member.state = Wire.str(raw, 'state') ?? 'waiting';
    member.done = Wire.bool(raw, 'done') ?? false;
    member.posts = Wire.num(raw, 'posts') ?? 0;
    member.activity = Wire.str(raw, 'activity') ?? '';
    member.unread = Wire.num(raw, 'unread') ?? 0;
    member.brief = Wire.str(raw, 'brief') ?? '';
    return member;
  }
}

export class SwarmPost {
  seq: number = 0;
  agent: string = '';
  text: string = '';
  time: string = '';
  channel: string = '';
  to: string[] = [];
  all: boolean = false;
  kind: string = '';
  refs: number[] = [];

  names(who: string): boolean { return this.to.indexOf(who) >= 0; }

  static from(raw: Record<string, Object>): SwarmPost | undefined {
    const seq = Wire.num(raw, 'seq');
    if (seq === undefined) return undefined;
    const post = new SwarmPost();
    post.seq = seq;
    post.agent = Wire.str(raw, 'agent') ?? '';
    post.text = Wire.str(raw, 'text') ?? '';
    post.time = Wire.str(raw, 'time') ?? '';
    post.channel = Wire.str(raw, 'channel') ?? 'main';
    post.to = Wire.strings(raw, 'to') ?? [];
    post.all = Wire.bool(raw, 'all') ?? false;
    post.kind = Wire.str(raw, 'kind') ?? '';
    const refs = raw['refs'];
    if (Array.isArray(refs)) {
      for (const ref of refs as Object[]) if (typeof ref === 'number') post.refs.push(ref as number);
    }
    return post;
  }
}

export class SwarmInfo {
  id: string = '';
  title: string = '';
  createdAt: string = '';
  doneSeq: number | undefined = undefined;
  doneSummary: string = '';
  counts: Map<string, number> = new Map<string, number>();
  stalls: number = 0;
  /** Undefined means an older server omitted asks; [] means none are open. */
  asks: number[] | undefined = undefined;

  static from(raw: Record<string, Object>): SwarmInfo | undefined {
    const id = Wire.str(raw, 'id');
    if (id === undefined || id.length === 0) return undefined;
    const info = new SwarmInfo();
    info.id = id;
    info.title = Wire.str(raw, 'title') ?? '';
    info.createdAt = Wire.str(raw, 'createdAt') ?? '';
    const done = Wire.obj(raw, 'done');
    if (done !== undefined) {
      info.doneSeq = Wire.num(done, 'seq') ?? 0;
      info.doneSummary = Wire.str(done, 'summary') ?? '';
    }
    const counts = Wire.obj(raw, 'counts');
    if (counts !== undefined) {
      Object.keys(counts).forEach((key: string) => {
        const value = Wire.num(counts as Record<string, Object>, key);
        if (value !== undefined) info.counts.set(key, value);
      });
    }
    info.stalls = Wire.num(raw, 'stalls') ?? 0;
    const asks = raw['asks'];
    if (Array.isArray(asks)) {
      info.asks = [];
      for (const ask of asks as Object[]) if (typeof ask === 'number') info.asks.push(ask as number);
    }
    return info;
  }

  count(state: string): number { return this.counts.get(state) ?? 0; }
}

export class SwarmThread {
  id: string = '';
  title: string = '';
  goal: string = '';
  tasks: string[] = [];
}

export class SwarmPlan {
  goalTitle: string = '';
  goalLine: string = '';
  tasks: Map<string, string> = new Map<string, string>();
  threads: SwarmThread[] = [];
}

export class SwarmChannel {
  name: string = '';
  archived: boolean = false;
}

export class SwarmEdge {
  from: string = '';
  to: string = '';
  count: number = 1;
  last: number = 0;
}

export class SwarmTreeRow {
  member: SwarmMember;
  depth: number;

  constructor(member: SwarmMember, depth: number) {
    this.member = member;
    this.depth = depth;
  }
}

/** The coordinator and member panes used to nest worker tabs on the Agents
 *  home, matching GET /api/herdr/swarms on iOS and Android. */
export class AgentSwarmTeam {
  lead: string = '';
  panes: string[] = [];

  static from(raw: Record<string, Object>): AgentSwarmTeam | undefined {
    const lead = Wire.str(raw, 'coordinatorPane');
    if (lead === undefined || lead.length === 0) return undefined;
    const team = new AgentSwarmTeam();
    team.lead = lead;
    team.panes = (Wire.strings(raw, 'panes') ?? []).filter((pane: string) => pane.length > 0 && pane !== lead);
    return team;
  }

  static under(snapshot: HerdrSnapshot, teams: AgentSwarmTeam[]): Map<string, string> {
    const direct = new Map<string, string>();
    for (const team of teams) {
      const lead = snapshot.pane(team.lead);
      const leadTab = lead !== undefined ? snapshot.tab(lead.tabID) : undefined;
      if (lead === undefined || leadTab === undefined) continue;
      for (const paneID of team.panes) {
        const pane = snapshot.pane(paneID);
        const tab = pane !== undefined ? snapshot.tab(pane.tabID) : undefined;
        if (pane === undefined || tab === undefined || pane.tabID === lead.tabID || direct.has(pane.tabID)) continue;
        if (tab.workspaceID === leadTab.workspaceID) direct.set(pane.tabID, lead.tabID);
      }
    }
    for (const tab of snapshot.tabs) {
      if (direct.has(tab.id)) continue;
      const lead = snapshot.leadPane(tab);
      const parentID = lead?.parentPaneID ?? '';
      if (parentID.length === 0) continue;
      const parent = snapshot.pane(parentID);
      if (parent !== undefined && parent.tabID !== tab.id && snapshot.tab(parent.tabID) !== undefined) direct.set(tab.id, parent.tabID);
    }
    const out = new Map<string, string>();
    for (const entry of direct.entries()) {
      const tab = entry[0];
      const first = entry[1];
      let home = first;
      const seen = new Set<string>([tab]);
      let cycle = false;
      for (let depth = 0; depth < 8; depth += 1) {
        if (seen.has(home)) { cycle = true; break; }
        seen.add(home);
        const up = direct.get(home);
        if (up === undefined) break;
        if (up === tab) { cycle = true; break; }
        home = up;
      }
      if (!cycle && home !== tab) out.set(tab, home);
    }
    return out;
  }
}

export class SwarmSnapshot {
  etag: string = '';
  me: string = '';
  total: number = 0;
  info: SwarmInfo = new SwarmInfo();
  members: SwarmMember[] = [];
  posts: SwarmPost[] = [];
  edges: SwarmEdge[] = [];
  channels: SwarmChannel[] = [];
  plan: SwarmPlan | undefined = undefined;

  member(name: string): SwarmMember | undefined { return this.members.find((m: SwarmMember) => m.name === name); }

  /** Coordinator first, followed by each worker and its helpers; killed
   *  members are kept at the end, as in the iOS and Android Members tabs. */
  tree(): SwarmTreeRow[] {
    const kids: Map<string, SwarmMember[]> = new Map<string, SwarmMember[]>();
    const roots: SwarmMember[] = [];
    const killed: SwarmMember[] = [];
    for (const member of this.members) {
      if (member.isKilled()) {
        killed.push(member);
      } else if (member.isCoordinator() || member.parent.length === 0 || this.member(member.parent) === undefined) {
        roots.push(member);
      } else {
        const list = kids.get(member.parent) ?? [];
        list.push(member);
        kids.set(member.parent, list);
      }
    }
    const orderedRoots = roots.filter((member: SwarmMember) => member.isCoordinator())
      .concat(roots.filter((member: SwarmMember) => !member.isCoordinator()));
    const rows: SwarmTreeRow[] = [];
    const seen: Set<string> = new Set<string>();
    const walk = (member: SwarmMember, depth: number): void => {
      if (seen.has(member.name)) return;
      seen.add(member.name);
      rows.push(new SwarmTreeRow(member, depth));
      for (const child of kids.get(member.name) ?? []) walk(child, member.isCoordinator() ? 0 : depth + 1);
    };
    for (const root of orderedRoots) walk(root, 0);
    for (const list of kids.values()) for (const child of list) if (!seen.has(child.name)) walk(child, 1);
    for (const member of killed) rows.push(new SwarmTreeRow(member, 0));
    return rows;
  }

  workers(): SwarmMember[] {
    return this.members.filter((member: SwarmMember) => !member.isCoordinator() && !member.isKilled());
  }

  doneCount(): number { return this.workers().filter((member: SwarmMember) => member.done).length; }

  /** Use the host's still-open questions when available. Board history alone
   *  cannot see answers sent in a member's chat. */
  mentions(): number {
    return this.info.asks?.length ?? 0;
  }

  blocked(): number { return this.members.filter((m: SwarmMember) => m.state === 'blocked').length; }
  needsYou(): boolean { return this.info.doneSeq === undefined && this.mentions() + this.blocked() > 0; }

  title(): string {
    if (this.info.title.length > 0) return this.info.title;
    return this.plan?.goalTitle ?? 'Swarm';
  }

  static from(raw: Record<string, Object>): SwarmSnapshot | undefined {
    const swarm = Wire.obj(raw, 'swarm');
    if (swarm === undefined) return undefined;
    const info = SwarmInfo.from(swarm);
    if (info === undefined) return undefined;
    const snapshot = new SwarmSnapshot();
    snapshot.etag = Wire.str(raw, 'etag') ?? '';
    snapshot.me = Wire.str(raw, 'me') ?? '';
    snapshot.info = info;
    for (const entry of Wire.list(raw, 'members')) {
      const member = SwarmMember.from(entry);
      if (member !== undefined) snapshot.members.push(member);
    }
    for (const entry of Wire.list(raw, 'posts')) {
      const post = SwarmPost.from(entry);
      if (post !== undefined) snapshot.posts.push(post);
    }
    snapshot.posts.sort((a: SwarmPost, b: SwarmPost) => a.seq - b.seq);
    snapshot.total = Wire.num(raw, 'total') ?? snapshot.posts.length;
    for (const entry of Wire.list(raw, 'edges')) {
      const from = Wire.str(entry, 'from');
      const to = Wire.str(entry, 'to');
      if (from === undefined || to === undefined) continue;
      const edge = new SwarmEdge();
      edge.from = from;
      edge.to = to;
      edge.count = Wire.num(entry, 'count') ?? 1;
      edge.last = Wire.num(entry, 'last') ?? 0;
      snapshot.edges.push(edge);
    }
    const channels = raw['channels'];
    if (Array.isArray(channels)) {
      for (const entry of channels as Object[]) {
        let name = '';
        let archived = false;
        if (typeof entry === 'string') {
          name = entry as string;
        } else if (entry !== null && typeof entry === 'object' && !Array.isArray(entry)) {
          const object = entry as Record<string, Object>;
          name = Wire.str(object, 'name') ?? '';
          archived = Wire.bool(object, 'archived') ?? false;
        }
        if (name.length > 0 && !archived) {
          const channel = new SwarmChannel();
          channel.name = name;
          snapshot.channels.push(channel);
        }
      }
    }
    const plan = Wire.obj(raw, 'plan');
    if (plan !== undefined) {
      const decoded = new SwarmPlan();
      const goal = Wire.obj(plan, 'goal');
      decoded.goalTitle = goal !== undefined ? Wire.str(goal, 'title') ?? '' : '';
      decoded.goalLine = goal !== undefined ? Wire.str(goal, 'line') ?? '' : '';
      const tasks = Wire.obj(plan, 'tasks');
      if (tasks !== undefined) Object.keys(tasks).forEach((key: string) => {
        const value = Wire.str(tasks as Record<string, Object>, key);
        if (value !== undefined) decoded.tasks.set(key, value);
      });
      const threads = Wire.list(plan, 'threads');
      for (let i = 0; i < threads.length; i++) {
        const item = threads[i];
        if (item === undefined) continue;
        const thread = new SwarmThread();
        thread.id = Wire.str(item, 'id') ?? `${i}`;
        thread.title = Wire.str(item, 'title') ?? '';
        thread.goal = Wire.str(item, 'goal') ?? '';
        thread.tasks = Wire.strings(item, 'tasks') ?? [];
        decoded.threads.push(thread);
      }
      snapshot.plan = decoded;
    }
    return snapshot;
  }
}

/** `GET /api/herdr/swarm`: an empty swarm, an unchanged etag, or a snapshot. */
export class SwarmReply {
  state: string = 'none';
  snapshot: SwarmSnapshot | undefined = undefined;
}
