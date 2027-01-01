import { ScheduledSend } from '../chat/ScheduledSend';

/**
 * herdr's view of the Mac's terminals: workspaces, tabs, panes and the coding
 * agents running in them, as `/ws/herdr` reports it, plus the chat pages
 * `/api/herdr/chat` returns.
 *
 * Port of `ios-native/Alma/Agents/AgentModels.swift` and
 * `android-native/.../agents/AgentModels.kt`, cut down to the fields the
 * HarmonyOS Agents home and one pane's chat read. Every wire object is parsed
 * defensively (`Record<string, Object>` + the `Wire` helpers) so an older Mac
 * that leaves a field out still yields a usable model.
 */

/** Reads a JSON object field as a typed value, or undefined. */
export class Wire {
  static obj(raw: Record<string, Object> | undefined, key: string): Record<string, Object> | undefined {
    if (raw === undefined) return undefined;
    const v = raw[key];
    if (v !== undefined && v !== null && typeof v === 'object' && !Array.isArray(v)) {
      return v as Record<string, Object>;
    }
    return undefined;
  }

  static str(raw: Record<string, Object> | undefined, key: string): string | undefined {
    if (raw === undefined) return undefined;
    const v = raw[key];
    return typeof v === 'string' ? v as string : undefined;
  }

  static num(raw: Record<string, Object> | undefined, key: string): number | undefined {
    if (raw === undefined) return undefined;
    const v = raw[key];
    return typeof v === 'number' ? v as number : undefined;
  }

  static bool(raw: Record<string, Object> | undefined, key: string): boolean | undefined {
    if (raw === undefined) return undefined;
    const v = raw[key];
    return typeof v === 'boolean' ? v as boolean : undefined;
  }

  /** A JSON array as raw objects; entries that are not objects are dropped. */
  static list(raw: Record<string, Object> | undefined, key: string): Record<string, Object>[] {
    const out: Record<string, Object>[] = [];
    if (raw === undefined) return out;
    const v = raw[key];
    if (!Array.isArray(v)) {
      return out;
    }
    for (const entry of v as Object[]) {
      if (entry !== null && entry !== undefined && typeof entry === 'object' && !Array.isArray(entry)) {
        out.push(entry as Record<string, Object>);
      }
    }
    return out;
  }

  /** String entries from a JSON array, skipping entries of another type. */
  static strings(raw: Record<string, Object> | undefined, key: string): string[] | undefined {
    if (raw === undefined) return undefined;
    const v = raw[key];
    if (!Array.isArray(v)) {
      return undefined;
    }
    const out: string[] = [];
    for (const entry of v as Object[]) {
      if (typeof entry !== 'string') return undefined;
      out.push(entry as string);
    }
    return out;
  }

  /** Parses a JSON document; undefined when it is not an object. */
  static parseObject(text: string): Record<string, Object> | undefined {
    try {
      const parsed = JSON.parse(text) as Object;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return undefined;
      }
      return parsed as Record<string, Object>;
    } catch (e) {
      return undefined;
    }
  }
}

/**
 * The lifecycle state herdr reports for an agent (`agent_status`).
 *
 * Port of Android's `AgentStatus` / iOS's `AgentStatus`: `rank` is the sort
 * order (what needs the user comes first), `needsYou` folds `blocked` and
 * `done` together, `label` is what a row says.
 */
export enum AgentStatus {
  Blocked = 'blocked',
  Working = 'working',
  Done = 'done',
  Idle = 'idle',
  Unknown = 'unknown'
}

export class AgentStatuses {
  /** Lower sorts first: blocked, done, working, idle, unknown. */
  static rank(status: AgentStatus): number {
    switch (status) {
      case AgentStatus.Blocked:
        return 0;
      case AgentStatus.Done:
        return 1;
      case AgentStatus.Working:
        return 2;
      case AgentStatus.Idle:
        return 3;
      default:
        return 4;
    }
  }

  static needsYou(status: AgentStatus): boolean {
    return status === AgentStatus.Blocked || status === AgentStatus.Done;
  }

  static label(status: AgentStatus): string {
    switch (status) {
      case AgentStatus.Blocked:
        return 'Needs input';
      case AgentStatus.Working:
        return 'Working';
      case AgentStatus.Done:
        return 'Done';
      case AgentStatus.Idle:
        return 'Idle';
      default:
        return '—';
    }
  }

  /** Reads `agent_status`; anything unknown is `Unknown`, as in herdr. */
  static of(config: Record<string, Object>): AgentStatus {
    return AgentStatuses.fromRaw(Wire.str(config, 'agent_status'));
  }

  static fromRaw(raw: string | undefined): AgentStatus {
    if (raw === 'blocked') {
      return AgentStatus.Blocked;
    }
    if (raw === 'working') {
      return AgentStatus.Working;
    }
    if (raw === 'done') {
      return AgentStatus.Done;
    }
    if (raw === 'idle') {
      return AgentStatus.Idle;
    }
    return AgentStatus.Unknown;
  }
}

/** `GET /api/herdr/info` — whether herdr runs on the Mac, its name, why not. */
export class HerdrInfo {
  online: boolean = false;
  host: string = '';
  offlineReason: string = '';

  static from(raw: Record<string, Object> | undefined): HerdrInfo | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const online = Wire.bool(raw, 'online');
    if (online === undefined) {
      return undefined;
    }
    const info = new HerdrInfo();
    info.online = online;
    info.host = Wire.str(raw, 'host') ?? '';
    info.offlineReason = Wire.str(raw, 'offline_reason') ?? Wire.str(raw, 'reason') ?? '';
    return info;
  }
}

/** A workspace's worktree choice: on or off, and the branch worktrees start from. */
export class WorktreeSetting {
  on: boolean = false;
  base: string = '';

  static from(raw: Record<string, Object> | undefined): WorktreeSetting {
    const setting = new WorktreeSetting();
    if (raw === undefined) {
      return setting;
    }
    setting.on = Wire.bool(raw, 'on') === true;
    setting.base = Wire.str(raw, 'base') ?? '';
    return setting;
  }
}

/** A directory entry returned by the computer's `/api/fs/browse` route.
 * Paths stay in the computer's spelling; Harmony only displays and sends them. */
export class HerdrFileNode {
  name: string = '';
  path: string = '';
  isDirectory: boolean = false;

  static from(raw: Record<string, Object>): HerdrFileNode | undefined {
    const name = Wire.str(raw, 'name');
    const path = Wire.str(raw, 'path');
    if (name === undefined || name.length === 0 || path === undefined || path.length === 0) {
      return undefined;
    }
    const node = new HerdrFileNode();
    node.name = name;
    node.path = path;
    node.isDirectory = Wire.str(raw, 'type') === 'directory';
    return node;
  }
}

/** A computer wide directory listing from GET `/api/fs/browse`. */
export class HerdrFolderListing {
  path: string = '';
  parent: string = '';
  home: string = '';
  entries: HerdrFileNode[] = [];
  truncated: boolean = false;
  drives: boolean = false;

  static from(raw: Record<string, Object> | undefined): HerdrFolderListing | undefined {
    const path = raw !== undefined ? Wire.str(raw, 'path') : undefined;
    if (path === undefined) return undefined;
    const listing = new HerdrFolderListing();
    listing.path = path;
    listing.parent = Wire.str(raw as Record<string, Object>, 'parent') ?? '';
    listing.home = Wire.str(raw as Record<string, Object>, 'home') ?? path;
    listing.truncated = Wire.bool(raw as Record<string, Object>, 'truncated') ?? false;
    listing.drives = Wire.bool(raw as Record<string, Object>, 'drives') ?? false;
    for (const item of Wire.list(raw as Record<string, Object>, 'entries')) {
      const name = Wire.str(item, 'name');
      const entryPath = Wire.str(item, 'path');
      if (name === undefined || name.length === 0 || entryPath === undefined || entryPath.length === 0) continue;
      const entry = new HerdrFileNode();
      entry.name = name;
      entry.path = entryPath;
      entry.isDirectory = true;
      listing.entries.push(entry);
    }
    return listing;
  }
}

/** One workspace in herdr's snapshot (`workspaces` list). */
export class HerdrWorkspace {
  id: string = '';
  label: string = '';
  folder: string = '';
  tabCount: number = 0;
  /** Other workspaces of the same name folded into this one (herdr-core vs
   *  old herdr during a migration); their tabs and panes read as this one's. */
  also: string[] = [];
  gitRepo: boolean = false;
  /** Additional computer folders passed to agents started in this workspace. */
  extraDirs: string[] = [];
  worktree: WorktreeSetting = new WorktreeSetting();
  machine: string = '';

  /** Its id and those folded into it. */
  ids(): string[] {
    return [this.id].concat(this.also);
  }

  /** The workspace's name, with its remote `hc` machine when it has one. */
  title(): string {
    return this.machine.length > 0 ? `${this.label} · ${this.machine}` : this.label;
  }

  /** The folder as a row shows it: `~/…` inside the Mac's home directory. */
  shortFolder(): string {
    return HerdrPaths.shortenCwd(this.folder) ?? '';
  }

  /** Whether a new chat here opens in a worktree of its own. */
  worktreeOn(): boolean {
    return this.gitRepo && this.worktree.on;
  }

  static from(raw: Record<string, Object>): HerdrWorkspace | undefined {
    const id = Wire.str(raw, 'workspace_id');
    if (id === undefined) {
      return undefined;
    }
    const workspace = new HerdrWorkspace();
    workspace.id = id;
    workspace.label = Wire.str(raw, 'label') ?? id;
    const wt = Wire.obj(raw, 'worktree');
    const folder = Wire.str(raw, 'folder');
    if (folder !== undefined && folder.length > 0) {
      workspace.folder = folder;
    } else if (wt !== undefined && Wire.str(wt, 'checkout_path') !== undefined) {
      workspace.folder = Wire.str(wt, 'checkout_path') ?? '';
    } else if (wt !== undefined) {
      workspace.folder = Wire.str(wt, 'repo_root') ?? '';
    }
    workspace.tabCount = Wire.num(raw, 'tab_count') ?? 0;
    workspace.gitRepo = Wire.bool(raw, 'git_repo') === true;
    workspace.extraDirs = (Wire.strings(raw, 'extra_dirs') ?? []).filter((dir: string) => dir.length > 0);
    workspace.worktree = WorktreeSetting.from(Wire.obj(raw, 'worktree_setting'));
    workspace.machine = Wire.str(raw, 'machine') ?? '';
    return workspace;
  }
}

/** One tab of herdr's snapshot (`tabs` list). `number` can lag behind a tab
 *  that was moved, so lists keep herdr's order rather than sorting by it. */
export class HerdrTab {
  id: string = '';
  workspaceID: string = '';
  number: number = 0;
  label: string = '';
  agentStatus: AgentStatus = AgentStatus.Unknown;

  /** Whether someone gave the tab a name (herdr's unnamed labels are numbers). */
  isNamed(): boolean {
    return this.label.trim().length > 0 && !/^(\d+|tab \d+)$/i.test(this.label.trim());
  }

  displayName(): string {
    return this.isNamed() ? this.label.trim() : `Tab ${this.number}`;
  }

  static from(raw: Record<string, Object>): HerdrTab | undefined {
    const id = Wire.str(raw, 'tab_id');
    const workspaceID = Wire.str(raw, 'workspace_id');
    if (id === undefined || workspaceID === undefined) {
      return undefined;
    }
    const tab = new HerdrTab();
    tab.id = id;
    tab.workspaceID = workspaceID;
    tab.number = Wire.num(raw, 'number') ?? 0;
    tab.label = Wire.str(raw, 'label') ?? '';
    tab.agentStatus = AgentStatuses.of(raw);
    return tab;
  }
}

/** A tab's host-kept Later or Done mark: tab id to Unix milliseconds. */
export class HerdrTabDates {
  static from(raw: Record<string, Object> | undefined): Map<string, number> | undefined {
    const tabs = raw !== undefined ? Wire.obj(raw, 'tabs') : undefined;
    if (tabs === undefined) {
      return undefined;
    }
    const out = new Map<string, number>();
    for (const tabID of Object.keys(tabs)) {
      const value = Wire.num(tabs, tabID);
      if (tabID.trim().length > 0 && value !== undefined && Number.isFinite(value) && value > 0) {
        out.set(tabID.trim(), Math.round(value));
      }
    }
    return out;
  }
}

/** A pane's git state from `GET /api/herdr/landed`. */
export class HerdrLanded {
  state: string = '';
  branch: string = '';
  base: string = '';
  ahead: number = 0;
  changes: number = 0;

  static from(raw: Record<string, Object> | undefined): HerdrLanded | undefined {
    const state = raw !== undefined ? Wire.str(raw, 'state') : undefined;
    if (state !== 'dirty' && state !== 'ahead' && state !== 'landed') {
      return undefined;
    }
    const landed = new HerdrLanded();
    landed.state = state;
    landed.branch = Wire.str(raw as Record<string, Object>, 'branch') ?? '';
    landed.base = Wire.str(raw as Record<string, Object>, 'base') ?? '';
    landed.ahead = Math.max(0, Wire.num(raw as Record<string, Object>, 'ahead') ?? 0);
    landed.changes = Math.max(0, Wire.num(raw as Record<string, Object>, 'changes') ?? 0);
    return landed;
  }
}

export enum HerdrPrState {
  Open = 'OPEN',
  Merged = 'MERGED',
  Closed = 'CLOSED'
}

export enum HerdrPrChecks {
  Pending = 'pending',
  Success = 'success',
  Failure = 'failure'
}

/**
 * The GitHub pull request a pane's folder is on, as the computer's `gh`
 * sees it (`GET /api/herdr/prs`). Port of iOS `HerdrPR` and Android
 * `HerdrPR` in `AgentModels.kt`.
 */
export class HerdrPR {
  number: number = 0;
  url: string = '';
  title: string = '';
  state: HerdrPrState = HerdrPrState.Open;
  draft: boolean = false;
  branch: string = '';
  base: string = '';
  checks: HerdrPrChecks | undefined = undefined;
  /** MERGEABLE, CONFLICTING or UNKNOWN. */
  mergeable: string = 'UNKNOWN';

  static from(raw: Record<string, Object> | undefined): HerdrPR | undefined {
    if (raw === undefined) return undefined;
    const number = Wire.num(raw, 'number');
    const url = Wire.str(raw, 'url');
    if (number === undefined || !Number.isFinite(number) || url === undefined || url.length === 0) return undefined;
    const pr = new HerdrPR();
    pr.number = number;
    pr.url = url;
    pr.title = Wire.str(raw, 'title') ?? '';
    const state = Wire.str(raw, 'state');
    pr.state = state === 'MERGED' ? HerdrPrState.Merged
      : state === 'CLOSED' ? HerdrPrState.Closed : HerdrPrState.Open;
    pr.draft = Wire.bool(raw, 'draft') ?? false;
    pr.branch = Wire.str(raw, 'branch') ?? '';
    pr.base = Wire.str(raw, 'base') ?? '';
    const checks = Wire.str(raw, 'checks');
    pr.checks = checks === 'pending' ? HerdrPrChecks.Pending
      : checks === 'success' ? HerdrPrChecks.Success
      : checks === 'failure' ? HerdrPrChecks.Failure : undefined;
    pr.mergeable = Wire.str(raw, 'mergeable') ?? 'UNKNOWN';
    return pr;
  }

  isOpen(): boolean {
    return this.state === HerdrPrState.Open;
  }

  failing(): boolean {
    return this.isOpen() && this.checks === HerdrPrChecks.Failure;
  }

  /** Open, ready, not in conflict, checks passed (or none): Merge is offered. */
  canMerge(): boolean {
    return this.isOpen() && !this.draft && this.mergeable !== 'CONFLICTING' &&
      (this.checks === undefined || this.checks === HerdrPrChecks.Success);
  }
}

/** One recap Alma wrote of a chat, shown after the chat item it follows. */
export class HerdrRecap {
  id: string = '';
  text: string = '';
  after: string = '';
  ask: string | undefined = undefined;
  /** Unix milliseconds, parsed from the host's ISO-8601 text. */
  time: number | undefined = undefined;

  static from(raw: Record<string, Object> | undefined): HerdrRecap | undefined {
    if (raw === undefined) return undefined;
    const id = Wire.str(raw, 'id');
    const text = Wire.str(raw, 'text');
    const after = Wire.str(raw, 'after');
    if (id === undefined || id.length === 0 || text === undefined || text.trim().length === 0 ||
      after === undefined || after.length === 0) return undefined;
    const recap = new HerdrRecap();
    recap.id = id;
    recap.text = text.trim();
    recap.after = after;
    const ask = Wire.str(raw, 'ask')?.trim() ?? '';
    recap.ask = ask.length > 0 ? ask : undefined;
    const time = Wire.str(raw, 'time');
    if (time !== undefined) {
      const parsed = Date.parse(time);
      recap.time = Number.isFinite(parsed) ? parsed : undefined;
    }
    return recap;
  }
}

/** The answer to GET or POST `/api/herdr/recap`. */
export class HerdrRecapAnswer {
  sessionID: string = '';
  recaps: HerdrRecap[] = [];
  made: boolean = false;
  reason: string | undefined = undefined;

  static from(raw: Record<string, Object> | undefined): HerdrRecapAnswer | undefined {
    if (raw === undefined || raw['error'] !== undefined) return undefined;
    const session = Wire.str(raw, 'session_id');
    if (session === undefined || session.length === 0) return undefined;
    const answer = new HerdrRecapAnswer();
    answer.sessionID = session;
    for (const entry of Wire.list(raw, 'recaps')) {
      const recap = HerdrRecap.from(entry);
      if (recap !== undefined) answer.recaps.push(recap);
    }
    answer.made = Wire.bool(raw, 'made') ?? false;
    answer.reason = Wire.str(raw, 'reason');
    return answer;
  }
}

/** Pure recap placement, as iOS `AgentRecaps` and Android `HerdrRecaps`. */
export class HerdrRecaps {
  static readonly INTERVAL_MS: number = 60 * 1000;

  /** Whether recaps of `recaps` belong in a chat showing `shown`. */
  static sameSession(shown: string | undefined, recaps: string | undefined): boolean {
    if (shown === undefined || shown.length === 0 || recaps === undefined || recaps.length === 0) return false;
    if (shown === recaps) return true;
    const a = shown.indexOf('~');
    const b = recaps.indexOf('~');
    return (a < 0 ? shown : shown.substring(0, a)) === (b < 0 ? recaps : recaps.substring(0, b));
  }

  /** Recap anchored at an item id → the newest such recap, only for loaded items. */
  static placed(recaps: HerdrRecap[], items: string[]): Map<string, HerdrRecap> {
    const ids = new Set<string>(items);
    const out = new Map<string, HerdrRecap>();
    for (const recap of recaps) {
      if (!ids.has(recap.after)) continue;
      const held = out.get(recap.after);
      if (held !== undefined && held.time !== undefined && recap.time !== undefined && recap.time < held.time) continue;
      out.set(recap.after, recap);
    }
    return out;
  }
}

/** Per-pane recap request throttle, as iOS `AgentRecaps.asked` / Android `RecapThrottle`. */
export class HerdrRecapThrottle {
  private readonly everyMs: number;
  private readonly asked: Map<string, number> = new Map<string, number>();
  private readonly pending: Set<string> = new Set<string>();

  constructor(everyMs: number = HerdrRecaps.INTERVAL_MS) {
    this.everyMs = everyMs;
  }

  /** Takes the pane's turn: true when a recap may be asked for now. */
  take(paneID: string, now: number = Date.now()): boolean {
    if (this.pending.has(paneID)) return false;
    const last = this.asked.get(paneID);
    if (last !== undefined && now - last < this.everyMs) return false;
    this.asked.set(paneID, now);
    this.pending.add(paneID);
    return true;
  }

  done(paneID: string): void {
    this.pending.delete(paneID);
  }
}

/** One pane of herdr's snapshot (`panes` list). */
export class HerdrMeshKey {
  key: string;
  own: boolean;

  constructor(key: string, own: boolean) {
    this.key = key;
    this.own = own;
  }
}

export class HerdrPane {
  id: string = '';
  workspaceID: string = '';
  tabID: string = '';
  cwd: string = '';
  agent: string = '';
  /** Mirrors the optional `agent` field: an explicit empty value is present. */
  agentPresent: boolean = false;
  title: string = '';
  turnTitle: string = '';
  label: string = '';
  /** Mirrors the normalized optional pane label from the native clients. */
  labelPresent: boolean = false;
  agentStatus: AgentStatus = AgentStatus.Unknown;
  sessionAgent: string = '';
  sessionKind: string = '';
  sessionID: string = '';
  blockedKind: string = '';
  exitedAgent: string = '';
  exitedAt: number = 0;
  lastActive: number = 0;
  sleeping: boolean = false;
  /** Terminal address on its Herdr Core; remote terminals are `machine/id`. */
  terminalID: string = '';
  /** Permanent Herdr Core id. Older hosts may omit it. */
  machineID: string = '';
  parentPaneID: string = '';
  /** One user-authored message waiting to be typed into this agent chat. */
  scheduledSend: ScheduledSend | undefined = undefined;

  /** The agent quit mid-turn and nothing runs in the pane now. */
  exited(): boolean {
    return !this.agentPresent && this.exitedAgent.length > 0;
  }

  /** What the pane waits on the user for, as a key that changes when it waits
   *  for something new; empty while it waits for nothing. */
  attentionKey(): string {
    if (this.exited()) {
      return `${this.id}|exited|${this.exitedAt}`;
    }
    if (!this.agentPresent) {
      return '';
    }
    if (this.agentStatus === AgentStatus.Blocked) {
      return `${this.id}|blocked`;
    }
    if (this.agentStatus === AgentStatus.Done) {
      return `${this.id}|done`;
    }
    return '';
  }

  /** Needs You's order: questions, then agents that quit, then finished ones. */
  urgency(): number {
    if (this.exited()) {
      return 1;
    }
    return this.agentStatus === AgentStatus.Blocked ? 0 : 2;
  }

  /** Whether the pane can be shown as a chat rather than a terminal screen. */
  hasChat(): boolean {
    const session = this.sessionAgent === 'claude' || this.sessionAgent === 'codex'
      || this.sessionAgent === 'agy' || this.sessionAgent === 'opencode' || this.sessionAgent === 'grok';
    if (session && this.sessionKind === 'id') {
      return true;
    }
    return this.sessionAgent === 'pi' && this.sessionKind.length > 0;
  }

  /** Whether the pane opens as a chat: one with a session, or a new one whose
   *  agent keeps chats (Codex names its session only with the first message). */
  opensInChat(): boolean {
    if (this.hasChat()) {
      return true;
    }
    const agent = this.agent;
    return agent === 'claude' || agent === 'codex' || agent === 'pi' || agent === 'omp'
      || agent === 'agy' || agent === 'opencode' || agent === 'grok';
  }

  /** The title when it says what the conversation is about, not the agent's
   *  or shell's own name. */
  topicTitle(): string {
    const stripped = HerdrPaths.stripTitleMarks(this.title);
    if (stripped.length === 0 || HerdrPaths.isGenericTitle(stripped)) {
      return '';
    }
    return stripped;
  }

  displayName(): string {
    if (this.title.length > 0) {
      return this.title;
    }
    if (this.agentPresent) {
      return HerdrPaths.capitalized(this.agent);
    }
    const last = HerdrPaths.lastPathComponent(this.cwd);
    return last.length > 0 ? last : this.id;
  }

  shortCwd(): string {
    return HerdrPaths.shortenCwd(this.cwd) ?? '';
  }

  /** Terminal identity shared across a mesh, plus whether this pane is its owner's copy. */
  get meshKey(): HerdrMeshKey | undefined {
    if (this.machineID.length === 0 || this.terminalID.length === 0) return undefined;
    const slash = this.terminalID.indexOf('/');
    if (slash < 0) return new HerdrMeshKey(`${this.machineID}|${this.terminalID}`, true);
    return new HerdrMeshKey(`${this.machineID}|${this.terminalID.substring(slash + 1)}`, false);
  }

  /**
   * One chat row of `GET /api/herdr/workspaces`: the web route names its
   * fields `status` and `title` (its workspace is implied by the enclosing
   * entry) rather than the snapshot's `agent_status` /
   * `terminal_title_stripped` / `workspace_id`.
   */
  static fromChatRow(raw: Record<string, Object>, workspaceID: string): HerdrPane | undefined {
    const id = Wire.str(raw, 'pane_id');
    if (id === undefined) {
      return undefined;
    }
    const pane = new HerdrPane();
    pane.id = id;
    pane.workspaceID = workspaceID;
    pane.tabID = Wire.str(raw, 'tab_id') ?? id;
    pane.cwd = Wire.str(raw, 'cwd') ?? '';
    const agent = Wire.str(raw, 'agent');
    pane.agent = agent ?? '';
    pane.agentPresent = agent !== undefined;
    pane.title = Wire.str(raw, 'title') ?? '';
    pane.agentStatus = AgentStatuses.fromRaw(Wire.str(raw, 'status'));
    return pane;
  }

  static from(raw: Record<string, Object>): HerdrPane | undefined {
    const id = Wire.str(raw, 'pane_id');
    const workspaceID = Wire.str(raw, 'workspace_id');
    const tabID = Wire.str(raw, 'tab_id');
    if (id === undefined || workspaceID === undefined || tabID === undefined) {
      return undefined;
    }
    const pane = new HerdrPane();
    pane.id = id;
    pane.workspaceID = workspaceID;
    pane.tabID = tabID;
    pane.cwd = Wire.str(raw, 'cwd') ?? '';
    const agent = Wire.str(raw, 'agent');
    pane.agent = agent ?? '';
    pane.agentPresent = agent !== undefined;
    const title = Wire.str(raw, 'terminal_title_stripped');
    pane.title = title !== undefined && !HerdrPaths.isPastePlaceholder(title) ? title : '';
    const turnTitle = Wire.str(raw, 'turn_title');
    pane.turnTitle = turnTitle !== undefined && !HerdrPaths.isPastePlaceholder(turnTitle) ? turnTitle : '';
    pane.label = (Wire.str(raw, 'label') ?? '').trim();
    pane.labelPresent = pane.label.length > 0;
    pane.agentStatus = AgentStatuses.of(raw);
    const session = Wire.obj(raw, 'agent_session');
    if (session !== undefined) {
      pane.sessionAgent = Wire.str(session, 'agent') ?? '';
      pane.sessionKind = Wire.str(session, 'kind') ?? '';
      pane.sessionID = Wire.str(session, 'value') ?? '';
    }
    pane.blockedKind = Wire.str(raw, 'blocked_kind') ?? '';
    const exited = Wire.obj(raw, 'agent_exited');
    if (exited !== undefined) {
      pane.exitedAgent = Wire.str(exited, 'agent') ?? '';
      pane.exitedAt = Wire.num(exited, 'at') ?? 0;
    }
    pane.lastActive = Wire.num(raw, 'last_active') ?? 0;
    pane.sleeping = Wire.bool(raw, 'sleeping') === true;
    pane.terminalID = Wire.str(raw, 'terminal_id') ?? '';
    pane.machineID = Wire.str(raw, 'machine_id') ?? '';
    pane.parentPaneID = Wire.str(raw, 'parent_pane_id') ?? '';
    pane.scheduledSend = ScheduledSend.from(Wire.obj(raw, 'scheduled_send'));
    return pane;
  }
}

/** Path and title helpers shared by the snapshot and the screens. */
export class HerdrPaths {
  static staticTitle(value: string): string {
    return value.trim();
  }

  /** `~/…` for a folder under `/Users/<name>/`, as both phones show it. */
  static shortenCwd(raw: string): string | undefined {
    if (raw.length === 0) {
      return undefined;
    }
    const home = '/Users/';
    if (raw.startsWith(home)) {
      const slash = raw.indexOf('/', home.length);
      if (slash >= 0) {
        return `~${raw.substring(slash)}`;
      }
    }
    return raw;
  }

  static lastPathComponent(path: string): string {
    if (path.length === 0) {
      return '';
    }
    if (path === '/') {
      return '/';
    }
    let end = path.length;
    while (end > 0 && path.charAt(end - 1) === '/') {
      end -= 1;
    }
    const trimmed = path.substring(0, end);
    const at = trimmed.lastIndexOf('/');
    return at >= 0 ? trimmed.substring(at + 1) : trimmed;
  }

  static capitalized(s: string): string {
    const words = s.split(' ');
    const out: string[] = [];
    for (const word of words) {
      if (word.length === 0) {
        out.push(word);
        continue;
      }
      out.push(word.substring(0, 1).toUpperCase() + word.substring(1).toLowerCase());
    }
    return out.join(' ');
  }

  /** Leading spinner glyphs and whitespace trimmed off a terminal title. */
  static stripTitleMarks(title: string): string {
    let start = 0;
    while (start < title.length) {
      const code = title.charCodeAt(start);
      const ch = title.charAt(start);
      const spinner = (code >= 0x2800 && code <= 0x28ff) || '✳✽✻✶✢✴✵✸✹✷∗✦✧·•●○◐◑◒◓★☆▪▫▸▹▶▷◆◇❖⏳⌛'.indexOf(ch) >= 0;
      if (!spinner && !/\s/.test(ch)) {
        break;
      }
      start += 1;
    }
    return title.substring(start).trim();
  }

  /** A title that only names the agent or the shell, which says nothing about
   *  the conversation. Port of `GENERIC_TITLE` in `AgentModels.kt`. */
  static isGenericTitle(title: string): boolean {
    const t = title.trim();
    return /^(lead mode is (on|off) for this conversation.*|<?lead-report>.*|claude( code)?|codex|pi|omp|agy|antigravity|opencode|amp|devin|hermes|π( - .*)?|zsh|bash|fish|sh|pwsh|powershell|cmd|~.*|\/.*|[a-z]:\\.*|.*\.exe( .*)?)$/i.test(t);
  }

  /** A title that only stands in for pasted text (`<pasted_content …>` or
   *  Claude Code's `[Pasted text #1 +20 lines]`). */
  static isPastePlaceholder(title: string): boolean {
    const t = title.trim();
    return /^(<\/?\\?pasted[_ -]?content\b[^>]*>?|\[pasted text #[0-9]+( \+[0-9]+ lines?)?\])$/i.test(t);
  }
}

/**
 * The whole topology at one moment, as `/ws/herdr` sends it in `snapshot`
 * (and as `snapshot_delta` messages update it).
 */
export class HerdrSnapshot {
  version: string = '';
  workspaces: HerdrWorkspace[] = [];
  tabs: HerdrTab[] = [];
  panes: HerdrPane[] = [];

  static empty(): HerdrSnapshot {
    return new HerdrSnapshot();
  }

  workspace(id: string): HerdrWorkspace | undefined {
    for (const w of this.workspaces) {
      if (w.id === id || w.also.indexOf(id) >= 0) {
        return w;
      }
    }
    return undefined;
  }

  tab(id: string): HerdrTab | undefined {
    for (const t of this.tabs) {
      if (t.id === id) {
        return t;
      }
    }
    return undefined;
  }

  pane(id: string): HerdrPane | undefined {
    for (const p of this.panes) {
      if (p.id === id) {
        return p;
      }
    }
    return undefined;
  }

  /** Removes mirrored mesh panes, then tabs and workspaces left with no panes. */
  without(gone: Set<string>): HerdrSnapshot {
    if (gone.size === 0) return this;
    const touched = new Set<string>();
    const keptPanes: HerdrPane[] = [];
    for (const pane of this.panes) {
      if (gone.has(pane.id)) touched.add(pane.tabID);
      else keptPanes.push(pane);
    }
    if (touched.size === 0) return this;

    const heldTabs = new Set<string>();
    for (const pane of keptPanes) heldTabs.add(pane.tabID);
    const emptied = new Set<string>();
    for (const tabID of touched) {
      if (!heldTabs.has(tabID)) emptied.add(tabID);
    }

    const next = new HerdrSnapshot();
    next.version = this.version;
    next.panes = keptPanes;
    if (emptied.size === 0) {
      next.tabs = this.tabs.slice();
      next.workspaces = this.workspaces.slice();
      return next;
    }

    const lostByWorkspace = new Map<string, number>();
    const keptTabs: HerdrTab[] = [];
    for (const tab of this.tabs) {
      if (emptied.has(tab.id)) {
        lostByWorkspace.set(tab.workspaceID, (lostByWorkspace.get(tab.workspaceID) ?? 0) + 1);
      } else {
        keptTabs.push(tab);
      }
    }
    const heldWorkspaces = new Set<string>();
    for (const tab of keptTabs) heldWorkspaces.add(tab.workspaceID);
    const keptWorkspaces: HerdrWorkspace[] = [];
    for (const workspace of this.workspaces) {
      const lost = lostByWorkspace.get(workspace.id);
      if (lost === undefined) {
        keptWorkspaces.push(workspace);
        continue;
      }
      if (!heldWorkspaces.has(workspace.id)) continue;
      const copy = new HerdrWorkspace();
      copy.id = workspace.id;
      copy.label = workspace.label;
      copy.folder = workspace.folder;
      copy.tabCount = Math.max(0, workspace.tabCount - lost);
      copy.also = workspace.also.slice();
      copy.gitRepo = workspace.gitRepo;
      copy.extraDirs = workspace.extraDirs.slice();
      copy.worktree = workspace.worktree;
      copy.machine = workspace.machine;
      keptWorkspaces.push(copy);
    }
    next.tabs = keptTabs;
    next.workspaces = keptWorkspaces;
    return next;
  }

  /** A workspace's tabs, in herdr's order. */
  tabsOf(workspace: HerdrWorkspace): HerdrTab[] {
    const out: HerdrTab[] = [];
    for (const t of this.tabs) {
      if (t.workspaceID === workspace.id || workspace.also.indexOf(t.workspaceID) >= 0) {
        out.push(t);
      }
    }
    return out;
  }

  /** A tab's panes, in herdr's order. */
  panesOf(tab: HerdrTab): HerdrPane[] {
    const out: HerdrPane[] = [];
    for (const p of this.panes) {
      if (p.tabID === tab.id) {
        out.push(p);
      }
    }
    return out;
  }

  /** The workspace's root directory: its own, else its first pane's cwd. */
  workspaceFolder(ws: HerdrWorkspace): string {
    if (ws.folder.length > 0) {
      return ws.folder;
    }
    for (const t of this.tabsOf(ws)) {
      for (const p of this.panesOf(t)) {
        if (p.cwd.length > 0) {
          return p.cwd;
        }
      }
    }
    return '';
  }

  /** What to call a pane: the tab's name when someone named it, else the
   *  pane's label, else the terminal title's topic, else the latest turn's,
   *  else "Tab N" — as on the Mac. */
  name(pane: HerdrPane): string {
    const tab = this.tab(pane.tabID);
    if (tab !== undefined && tab.isNamed()) {
      return tab.label.trim();
    }
    if (pane.labelPresent) {
      return pane.label;
    }
    const topic = pane.topicTitle();
    if (topic.length > 0) {
      return topic;
    }
    const turn = pane.turnTitle.trim();
    if (turn.length > 0) {
      return turn;
    }
    return tab !== undefined ? tab.displayName() : pane.displayName();
  }

  /** The row's title: the tab's name when someone gave it one, else what its
   *  lead agent's chat is about, else its number. */
  title(tab: HerdrTab): string {
    if (tab.isNamed()) {
      return tab.label.trim();
    }
    const lead = this.leadPane(tab);
    if (lead === undefined) {
      return tab.displayName();
    }
    return this.name(lead);
  }

  /** The lead pane a tab shows: a root agent pane in the tab (not a child of
   *  another pane in the same tab, preferring one that is itself a parent),
   *  else a parent pane, else any agent pane, else the first pane. */
  leadPane(tab: HerdrTab): HerdrPane | undefined {
    const list = this.panesOf(tab);
    if (list.length === 0) {
      return undefined;
    }
    const inTab = new Map<string, boolean>();
    const isParent = new Map<string, boolean>();
    for (const p of list) {
      inTab.set(p.id, true);
    }
    for (const p of list) {
      if (p.parentPaneID.length > 0 && inTab.has(p.parentPaneID)) {
        isParent.set(p.parentPaneID, true);
      }
    }
    let rootAgent: HerdrPane | undefined = undefined;
    let parentPane: HerdrPane | undefined = undefined;
    let anyAgent: HerdrPane | undefined = undefined;
    for (const p of list) {
      const isRoot = p.parentPaneID.length === 0 || !inTab.has(p.parentPaneID);
      if (p.agentPresent && isRoot) {
        if (isParent.has(p.id)) {
          return p;
        }
        if (rootAgent === undefined) {
          rootAgent = p;
        }
      }
      if (isParent.has(p.id) && parentPane === undefined) {
        parentPane = p;
      }
      if (p.agentPresent && anyAgent === undefined) {
        anyAgent = p;
      }
    }
    if (rootAgent !== undefined) {
      return rootAgent;
    }
    if (parentPane !== undefined) {
      return parentPane;
    }
    if (anyAgent !== undefined) {
      return anyAgent;
    }
    return list[0];
  }

  /** When the tab's chat last moved: its latest pane's, in ms. */
  lastActive(tab: HerdrTab): number {
    let best = 0;
    for (const p of this.panesOf(tab)) {
      if (p.lastActive > best) {
        best = p.lastActive;
      }
    }
    return best;
  }

  /** Agents waiting on the user, most urgent first. */
  needsYou(): HerdrPane[] {
    const out: HerdrPane[] = [];
    for (const p of this.panes) {
      const waiting = (p.agentPresent && AgentStatuses.needsYou(p.agentStatus)) || p.exited();
      if (waiting) {
        out.push(p);
      }
    }
    out.sort((a: HerdrPane, b: HerdrPane) => a.urgency() - b.urgency());
    return out;
  }

  /** The most pressing status among a workspace's panes (for Status sorting). */
  statusOf(workspace: HerdrWorkspace): AgentStatus {
    let best = AgentStatus.Unknown;
    let bestRank = 5;
    for (const p of this.panes) {
      if (p.workspaceID !== workspace.id && workspace.also.indexOf(p.workspaceID) < 0) {
        continue;
      }
      const rank = AgentStatuses.rank(p.agentStatus);
      if (rank < bestRank) {
        bestRank = rank;
        best = p.agentStatus;
      }
    }
    return best;
  }

  /** Parses one whole snapshot (`snapshot` of the websocket message, or the
   *  web route's answer). */
  static from(raw: Record<string, Object>): HerdrSnapshot {
    const snap = new HerdrSnapshot();
    snap.version = Wire.str(raw, 'version') ?? '';
    const workspaces: HerdrWorkspace[] = [];
    for (const entry of Wire.list(raw, 'workspaces')) {
      const workspace = HerdrWorkspace.from(entry);
      if (workspace !== undefined) {
        workspaces.push(workspace);
      }
    }
    const folded = HerdrSnapshot.fold(workspaces);
    snap.workspaces = folded.spaces;
    for (const entry of Wire.list(raw, 'tabs')) {
      const tab = HerdrTab.from(entry);
      if (tab === undefined) {
        continue;
      }
      const into = folded.into.get(tab.workspaceID);
      if (into !== undefined) {
        tab.workspaceID = into;
      }
      snap.tabs.push(tab);
    }
    for (const entry of Wire.list(raw, 'panes')) {
      const pane = HerdrPane.from(entry);
      if (pane === undefined) {
        continue;
      }
      const into = folded.into.get(pane.workspaceID);
      if (into !== undefined) {
        pane.workspaceID = into;
      }
      snap.panes.push(pane);
    }
    return snap;
  }

  /** Folds workspaces of the same name when a herdr-core one stands among an
   *  old herdr's: while chats move between the two, both list the same
   *  project. Port of `HerdrSnapshot.fold` in `AgentModels.kt`. */
  static fold(list: HerdrWorkspace[]): FoldedWorkspaces {
    const folders = new Map<string, Map<string, boolean>>();
    const baseKey = (w: HerdrWorkspace): string => `${w.machine}\u0000${w.label}`;
    const normFolder = (folder: string): string => {
      const s = folder.trim().split(String.fromCharCode(92)).join('/');
      if (s.length === 0 || s === '/') {
        return s;
      }
      if (s.length >= 2 && s.charAt(1) === ':') {
        const drive = s.charAt(0).toLowerCase();
        const rest = s.substring(2).replace(/\/+$/, '');
        return rest.length === 0 ? `${drive}:/` : `${drive}:${rest}`;
      }
      return s.replace(/\/+$/, '');
    };
    for (const w of list) {
      const f = normFolder(w.folder);
      if (f.length === 0) {
        continue;
      }
      const key = baseKey(w);
      let set = folders.get(key);
      if (set === undefined) {
        set = new Map<string, boolean>();
        folders.set(key, set);
      }
      set.set(f, true);
    }
    const keyOf = (w: HerdrWorkspace): string => {
      const b = baseKey(w);
      const set = folders.get(b);
      return set !== undefined && set.size > 1 ? `${b}\u0000${normFolder(w.folder)}` : b;
    };
    const named = new Map<string, boolean>();
    for (const w of list) {
      if (w.id.startsWith('hc:')) {
        named.set(keyOf(w), true);
      }
    }
    const lead = new Map<string, HerdrWorkspace>();
    for (const w of list) {
      const key = keyOf(w);
      if (!named.has(key)) {
        continue;
      }
      const current = lead.get(key);
      const core = w.id.startsWith('hc:');
      if (current === undefined || (core && (!current.id.startsWith('hc:') || w.tabCount > current.tabCount))) {
        lead.set(key, w);
      }
    }
    const out: HerdrWorkspace[] = [];
    const at = new Map<string, number>();
    const into = new Map<string, string>();
    for (const w of list) {
      const key = keyOf(w);
      const chosen = lead.get(key);
      if (chosen === undefined) {
        out.push(w);
        continue;
      }
      let index = at.get(key);
      if (index === undefined) {
        const wt: Record<string, Object> = {};
        wt['on'] = chosen.worktree.on;
        wt['base'] = chosen.worktree.base;
        const rawCopy: Record<string, Object> = {};
        rawCopy['workspace_id'] = chosen.id;
        rawCopy['label'] = chosen.label;
        rawCopy['folder'] = chosen.folder;
        rawCopy['tab_count'] = 0;
        rawCopy['git_repo'] = chosen.gitRepo;
        rawCopy['extra_dirs'] = chosen.extraDirs;
        rawCopy['machine'] = chosen.machine;
        rawCopy['worktree_setting'] = wt;
        const copy = HerdrWorkspace.from(rawCopy);
        if (copy === undefined) {
          continue;
        }
        index = out.length;
        out.push(copy);
        at.set(key, index);
      }
      const current = out[index];
      current.tabCount += w.tabCount;
      if (w.id !== chosen.id && current.also.indexOf(w.id) < 0) {
        current.also.push(w.id);
      }
      if (current.folder.length === 0) {
        current.folder = w.folder;
      }
      if (w.id !== chosen.id) {
        into.set(w.id, chosen.id);
      }
    }
    return new FoldedWorkspaces(out, into);
  }
}

/** The result of `HerdrSnapshot.fold`: the spaces to show and where each
 *  folded workspace's id went. */
export class FoldedWorkspaces {
  spaces: HerdrWorkspace[];
  into: Map<string, string>;

  constructor(spaces: HerdrWorkspace[], into: Map<string, string>) {
    this.spaces = spaces;
    this.into = into;
  }
}

/** One image on a chat item. */
export class HerdrImage {
  url: string = '';

  static from(raw: Record<string, Object>): HerdrImage | undefined {
    const url = Wire.str(raw, 'url');
    if (url === undefined) {
      return undefined;
    }
    const image = new HerdrImage();
    image.url = url;
    return image;
  }
}

/** One tool call a chat item carries. */
export class HerdrToolCall {
  id: string = '';
  name: string = '';
  summary: string = '';
  done: boolean = false;
  isError: boolean = false;
  result: string = '';
  input: Record<string, Object> = {};
  resultImages: HerdrImage[] = [];

  static from(raw: Record<string, Object>): HerdrToolCall | undefined {
    const id = Wire.str(raw, 'id');
    const name = Wire.str(raw, 'name');
    if (id === undefined || name === undefined) {
      return undefined;
    }
    const tool = new HerdrToolCall();
    tool.id = id;
    tool.name = name;
    tool.summary = Wire.str(raw, 'summary') ?? '';
    tool.done = Wire.bool(raw, 'done') === true;
    tool.isError = Wire.bool(raw, 'is_error') === true;
    tool.result = Wire.str(raw, 'result') ?? '';
    tool.input = Wire.obj(raw, 'input') ?? {};
    for (const entry of Wire.list(raw, 'result_images')) {
      const image = HerdrImage.from(entry);
      if (image !== undefined) tool.resultImages.push(image);
    }
    return tool;
  }
}

/** The kinds a chat item can have (`kind` in `/api/herdr/chat`). `tool` and
 *  `notice` are folded into text where the row only shows words. */
export enum AgentChatKind {
  User = 'user',
  Assistant = 'assistant',
  Thinking = 'thinking',
  Tool = 'tool',
  Notice = 'notice',
  Recap = 'recap',
  Teammate = 'teammate'
}

/** One item of a pane's conversation (`/api/herdr/chat`'s `page.items`). */
export class AgentChatItem {
  id: string = '';
  kind: string = '';
  text: string = '';
  /** `teammate`: who sent it; `notice`: "input"/"output" for a slash command. */
  from: string = '';
  summary: string = '';
  command: string = '';
  queued: boolean = false;
  images: HerdrImage[] = [];
  tool: HerdrToolCall | undefined = undefined;
  /** When the agent wrote it (epoch ms), 0 when the transcript didn't say. */
  time: number = 0;
  /** A recap's original question, when the host sent one. */
  ask: string = '';

  static recap(recap: HerdrRecap): AgentChatItem {
    const item = new AgentChatItem();
    item.id = `recap:${recap.id}`;
    item.kind = 'recap';
    item.text = recap.text;
    item.ask = recap.ask ?? '';
    item.time = recap.time ?? 0;
    return item;
  }

  static from(raw: Record<string, Object>): AgentChatItem | undefined {
    const id = Wire.str(raw, 'id');
    const kind = Wire.str(raw, 'kind');
    if (id === undefined || kind === undefined) {
      return undefined;
    }
    const known = kind === 'user' || kind === 'assistant' || kind === 'thinking' || kind === 'tool'
      || kind === 'notice' || kind === 'recap' || kind === 'teammate';
    if (!known) {
      return undefined;
    }
    const item = new AgentChatItem();
    item.id = id;
    item.kind = kind;
    item.text = Wire.str(raw, 'text') ?? '';
    item.from = Wire.str(raw, 'from') ?? '';
    item.summary = Wire.str(raw, 'summary') ?? '';
    item.command = Wire.str(raw, 'command') ?? '';
    item.queued = Wire.bool(raw, 'queued') === true;
    for (const img of Wire.list(raw, 'images')) {
      const image = HerdrImage.from(img);
      if (image !== undefined) {
        item.images.push(image);
      }
    }
    const tool = Wire.obj(raw, 'tool');
    if (tool !== undefined) {
      item.tool = HerdrToolCall.from(tool);
    }
    const time = Wire.str(raw, 'time');
    if (time !== undefined) {
      const parsed = Date.parse(time);
      item.time = isNaN(parsed) ? 0 : parsed;
    }
    return item;
  }
}

/** A message waiting for the agent to take it (`queued` in `/api/herdr/chat`). */
export class HerdrQueuedMessage {
  id: string = '';
  text: string = '';
  editable: boolean = false;

  static from(raw: Record<string, Object>): HerdrQueuedMessage | undefined {
    const id = Wire.str(raw, 'id');
    const text = Wire.str(raw, 'text');
    if (id === undefined || text === undefined) return undefined;
    const item = new HerdrQueuedMessage();
    item.id = id;
    item.text = text;
    item.editable = Wire.bool(raw, 'editable') === true;
    return item;
  }

  static list(raw: Record<string, Object> | undefined): HerdrQueuedMessage[] {
    const out: HerdrQueuedMessage[] = [];
    if (raw === undefined) return out;
    for (const value of Wire.list(raw, 'queued')) {
      const item = HerdrQueuedMessage.from(value);
      if (item !== undefined) out.push(item);
    }
    return out;
  }
}

/** What `/api/herdr/chat` answers for one page of a pane's conversation. */
export class HerdrChatPage {
  items: AgentChatItem[] = [];
  /** Cursor for the page before this one (0 at the file's beginning). */
  start: number = 0;
  /** Cursor at the end of this page; `since=end` asks for what came after. */
  end: number = 0;

  /** Parses the answer of `GET /api/herdr/chat`. Undefined when it carries an
   *  error or no page (a pane with no transcript yet, an old Mac). */
  static from(raw: Record<string, Object> | undefined): HerdrChatPage | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      return undefined;
    }
    const page = Wire.obj(raw, 'page');
    if (page === undefined) {
      return undefined;
    }
    const result = new HerdrChatPage();
    for (const entry of Wire.list(page, 'items')) {
      const item = AgentChatItem.from(entry);
      if (item !== undefined) {
        result.items.push(item);
      }
    }
    result.start = Wire.num(page, 'start') ?? 0;
    result.end = Wire.num(page, 'end') ?? 0;
    return result;
  }
}

/** A whole `GET /api/herdr/chat` answer: the page plus the error code an older
 *  Mac or a pane with no transcript sends (`no_agent_session`, ...). */
export class HerdrChatAnswer {
  page: HerdrChatPage | undefined = undefined;
  queued: HerdrQueuedMessage[] = [];
  sessionID: string = '';
  errorCode: string = '';
  errorMessage: string = '';
  /** `/api/herdr/subagent` metadata; absent on ordinary chat answers. */
  agentType: string = '';
  finished: boolean = false;
  httpStatus: number = 0;

  static from(raw: Record<string, Object> | undefined): HerdrChatAnswer {
    const answer = new HerdrChatAnswer();
    if (raw === undefined) {
      return answer;
    }
    answer.sessionID = Wire.str(raw, 'session_id') ?? '';
    answer.queued = HerdrQueuedMessage.list(raw);
    const agent = Wire.obj(raw, 'agent');
    if (agent !== undefined) {
      answer.agentType = Wire.str(agent, 'type') ?? '';
      answer.finished = Wire.bool(agent, 'finished') === true;
    }
    const error = Wire.obj(raw, 'error');
    if (error !== undefined) {
      answer.errorCode = Wire.str(error, 'code') ?? 'error';
      answer.errorMessage = Wire.str(error, 'message') ?? '';
      return answer;
    }
    answer.page = HerdrChatPage.from(raw);
    return answer;
  }
}

/** One message sent in a herdr chat, as `/api/herdr/chat/turns` lists every
 *  one of the session for the rail; the text cut to 400 characters. */
export class HerdrChatTurn {
  id: string = '';
  text: string = '';

  static from(raw: Record<string, Object>): HerdrChatTurn | undefined {
    const id = Wire.str(raw, 'id');
    if (id === undefined) {
      return undefined;
    }
    const turn = new HerdrChatTurn();
    turn.id = id;
    turn.text = Wire.str(raw, 'text') ?? '';
    return turn;
  }
}

/** What `/api/herdr/chat/turns` answers for one pane: one row per user
 *  message of the session, `{id, text}`. */
export class HerdrChatTurns {
  turns: HerdrChatTurn[] = [];
  sessionID: string = '';

  static from(raw: Record<string, Object> | undefined): HerdrChatTurns {
    const out = new HerdrChatTurns();
    if (raw === undefined) {
      return out;
    }
    out.sessionID = Wire.str(raw, 'session_id') ?? '';
    for (const entry of Wire.list(raw, 'turns')) {
      const turn = HerdrChatTurn.from(entry);
      if (turn !== undefined) {
        out.turns.push(turn);
      }
    }
    return out;
  }
}

/** A herdr chat the user archived, kept by the host so its agent session can
 *  be opened again later. `archived_at` is epoch milliseconds. */
export class HerdrArchivedChat {
  id: string = '';
  archivedAt: number = 0;
  workspaceID: string = '';
  workspace: string = '';
  tab: string = '';
  title: string = '';
  agent: string = '';

  static from(raw: Record<string, Object>): HerdrArchivedChat | undefined {
    const id = Wire.str(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const chat = new HerdrArchivedChat();
    chat.id = id;
    chat.archivedAt = Wire.num(raw, 'archived_at') ?? 0;
    chat.workspaceID = Wire.str(raw, 'workspace_id') ?? '';
    chat.workspace = Wire.str(raw, 'workspace') ?? '';
    chat.tab = Wire.str(raw, 'tab') ?? '';
    chat.title = Wire.str(raw, 'title') ?? '';
    chat.agent = Wire.str(raw, 'agent') ?? '';
    return chat;
  }

  displayTitle(): string {
    if (this.title.trim().length > 0) return this.title.trim();
    if (this.tab.trim().length > 0) return this.tab.trim();
    return this.agent.length > 0 ? this.agent : 'Chat';
  }
}

/** The newest first list returned by `GET /api/herdr/archive`. */
export class HerdrArchive {
  chats: HerdrArchivedChat[] = [];

  static from(raw: Record<string, Object> | undefined): HerdrArchive | undefined {
    if (raw === undefined || !Array.isArray(raw['chats'])) {
      return undefined;
    }
    const archive = new HerdrArchive();
    for (const entry of Wire.list(raw, 'chats')) {
      const chat = HerdrArchivedChat.from(entry);
      if (chat !== undefined) archive.chats.push(chat);
    }
    archive.chats.sort((a: HerdrArchivedChat, b: HerdrArchivedChat) => b.archivedAt - a.archivedAt);
    return archive;
  }
}

/** Snippets returned by `POST /api/herdr/archive/search`, keyed by archive id. */
export class HerdrArchiveHits {
  said: Map<string, string> = new Map<string, string>();
  /** Empty on success; otherwise explains incomplete or unavailable results. */
  note: string = '';

  static from(status: number, raw: Record<string, Object> | undefined): HerdrArchiveHits {
    const hits = new HerdrArchiveHits();
    if (status < 200 || status > 299 || raw === undefined || !Array.isArray(raw['hits'])) {
      hits.note = status === 404
        ? 'Update Alma on your computer to search archived chats.'
        : 'The computer could not search archived chats.';
      return hits;
    }
    for (const entry of Wire.list(raw, 'hits')) {
      const id = Wire.str(entry, 'id');
      const snippet = Wire.str(entry, 'snippet');
      if (id !== undefined && snippet !== undefined) hits.said.set(id, snippet);
    }
    if (Wire.bool(raw, 'cut') === true) {
      hits.note = 'Some archived chats could not be read and may be missing.';
    }
    return hits;
  }
}

/** A prompt the Mac took. `interrupted`: the link dropped under it and the
 *  answer came from asking again (the Mac ran it once). */
export class PromptReceipt {
  interrupted: boolean = false;

  constructor(interrupted: boolean) {
    this.interrupted = interrupted;
  }
}

/** What a herdr `/api/herdr/rpc` call returned, or why it failed. Extends
 *  Error so ArkTS lets it be thrown. */
export class HerdrRpcError extends Error {
  code: string = '';

  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

/** How the home page lists chats and spaces (`GET`/`PUT /api/herdr/sort` is
 *  the host's; the phone keeps its own first cut on "As on Computer"). */
export enum AgentSort {
  Herdr = 'herdr',
  Status = 'status',
  Name = 'name'
}

/** Parses the `seq` of a `/ws/herdr` message (a number in the wire JSON). */
export class HerdrEnvelope {
  type: string = '';
  seq: number = 0;
  hasSeq: boolean = false;
  raw: Record<string, Object> = {};

  static fromText(text: string): HerdrEnvelope | undefined {
    const raw = Wire.parseObject(text);
    if (raw === undefined) {
      return undefined;
    }
    const type = Wire.str(raw, 'type');
    if (type === undefined) {
      return undefined;
    }
    const envelope = new HerdrEnvelope();
    envelope.type = type;
    envelope.raw = raw;
    const seq = Wire.num(raw, 'seq');
    if (seq !== undefined) {
      envelope.seq = seq;
      envelope.hasSeq = true;
    }
    return envelope;
  }
}
