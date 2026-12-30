import { HerdrClient } from '../networking/HerdrClient';
import { HerdrLanded, HerdrPane, HerdrPR, HerdrSnapshot, HerdrTab, HerdrWorkspace } from './HerdrModels';
import { AgentLaunchCatalog, AgentLaunchCommand, HerdrAccount, HerdrInstalledAgents, HerdrLaunchResult } from './AgentLaunch';
import { PromptInfo } from '../settings/AppSettings';

/**
 * The identity used by the merged Agents list. The computer currently on
 * screen keeps its herdr ids; another paired computer uses `@<pairing>/<id>`.
 * Port of `ios-native/Alma/Agents/AgentFleet.swift`'s `HerdrScope`.
 */
export class HerdrScope {
  static scoped(id: string, scope: string | undefined): string {
    return scope === undefined ? id : `@${scope}/${id}`;
  }

  static split(id: string): HerdrScopedID {
    if (!id.startsWith('@')) return new HerdrScopedID(undefined, id);
    const slash = id.indexOf('/');
    if (slash < 0) return new HerdrScopedID(undefined, id);
    return new HerdrScopedID(id.substring(1, slash), id.substring(slash + 1));
  }

  static local(id: string): string {
    return HerdrScope.split(id).local;
  }
}

export class HerdrScopedID {
  readonly scope: string | undefined;
  readonly local: string;

  constructor(scope: string | undefined, local: string) {
    this.scope = scope;
    this.local = local;
  }
}

/** One herdr connection represented in the merged Agents home. */
export class HerdrFleetMember {
  readonly id: string;
  readonly title: string;
  /** Undefined for the active host; otherwise its pairing id. */
  readonly scope: string | undefined;
  readonly client: HerdrClient;

  constructor(id: string, title: string, scope: string | undefined, client: HerdrClient) {
    this.id = id;
    this.title = title;
    this.scope = scope;
    this.client = client;
  }
}

/** The pane and route portion of the iOS/Android multi-host AgentFleet. */
export class HerdrFleet {
  readonly members: HerdrFleetMember[];

  constructor(members: HerdrFleetMember[]) {
    this.members = members.slice();
  }

  /** Remote copies are hidden only while a listed, live owner serves that terminal. */
  get mirrored(): Set<string> {
    if (this.members.length < 2) return new Set<string>();
    const own = new Map<string, string>();
    for (const member of this.members) {
      const client = member.client;
      if (!client.connected || !client.live || !client.herdrOnline) continue;
      for (const pane of client.snapshot.panes) {
        const key = pane.meshKey;
        if (key !== undefined && key.own) own.set(key.key, member.id);
      }
    }
    if (own.size === 0) return new Set<string>();
    const out = new Set<string>();
    for (const member of this.members) {
      for (const pane of member.client.snapshot.panes) {
        const key = pane.meshKey;
        if (key === undefined || key.own) continue;
        const owner = own.get(key.key);
        if (owner !== undefined && owner !== member.id) {
          out.add(HerdrScope.scoped(pane.id, member.scope));
        }
      }
    }
    return out;
  }

  /** Resolve a merged id to the host that owns it. */
  memberFor(id: string): HerdrFleetMember | undefined {
    const scope = HerdrScope.split(id).scope;
    for (const member of this.members) {
      if (member.scope === scope) return member;
    }
    return undefined;
  }

  /** The host's copy of a merged workspace, with only host-local ids. */
  localWorkspace(workspace: HerdrWorkspace): HerdrWorkspace {
    const member = this.memberFor(workspace.id);
    const localID = HerdrScope.local(workspace.id);
    const live = member?.client.snapshot.workspace(localID);
    if (live !== undefined) return live;
    const copy = new HerdrWorkspace();
    copy.id = localID;
    copy.label = workspace.label;
    copy.folder = workspace.folder;
    copy.tabCount = workspace.tabCount;
    copy.also = workspace.also.map((id: string) => HerdrScope.local(id));
    copy.gitRepo = workspace.gitRepo;
    copy.extraDirs = workspace.extraDirs.slice();
    copy.worktree = workspace.worktree;
    copy.machine = workspace.machine;
    return copy;
  }

  /** The host's copy of a merged tab, with only host-local ids. */
  localTab(tab: HerdrTab): HerdrTab {
    const member = this.memberFor(tab.id);
    const localID = HerdrScope.local(tab.id);
    const live = member?.client.snapshot.tab(localID);
    if (live !== undefined) return live;
    const copy = new HerdrTab();
    copy.id = localID;
    copy.workspaceID = HerdrScope.local(tab.workspaceID);
    copy.number = tab.number;
    copy.label = tab.label;
    copy.agentStatus = tab.agentStatus;
    return copy;
  }

  /** The host's copy of a merged pane, with only host-local ids. */
  localPane(pane: HerdrPane): HerdrPane {
    const member = this.memberFor(pane.id);
    const localID = HerdrScope.local(pane.id);
    const live = member?.client.snapshot.pane(localID);
    if (live !== undefined) return live;
    const copy = new HerdrPane();
    copy.id = localID;
    copy.workspaceID = HerdrScope.local(pane.workspaceID);
    copy.tabID = HerdrScope.local(pane.tabID);
    copy.cwd = pane.cwd;
    copy.agent = pane.agent;
    copy.agentPresent = pane.agentPresent;
    copy.title = pane.title;
    copy.turnTitle = pane.turnTitle;
    copy.label = pane.label;
    copy.labelPresent = pane.labelPresent;
    copy.agentStatus = pane.agentStatus;
    copy.sessionAgent = pane.sessionAgent;
    copy.sessionKind = pane.sessionKind;
    copy.sessionID = pane.sessionID;
    copy.blockedKind = pane.blockedKind;
    copy.exitedAgent = pane.exitedAgent;
    copy.exitedAt = pane.exitedAt;
    copy.lastActive = pane.lastActive;
    copy.sleeping = pane.sleeping;
    copy.terminalID = pane.terminalID;
    copy.machineID = pane.machineID;
    copy.parentPaneID = HerdrScope.local(pane.parentPaneID);
    copy.scheduledSend = pane.scheduledSend;
    return copy;
  }

  /** Synced pins across hosts, as the merged list knows the ids. */
  pinnedTabs(): string[] {
    const out: string[] = [];
    for (const member of this.members) {
      for (const id of member.client.pins.tabs) out.push(HerdrScope.scoped(id, member.scope));
    }
    return out;
  }

  /** Synced pinned workspaces across hosts, as the merged list knows ids. */
  pinnedWorkspaces(): string[] {
    const out: string[] = [];
    for (const member of this.members) {
      for (const id of member.client.pins.workspaces) out.push(HerdrScope.scoped(id, member.scope));
    }
    return out;
  }

  /** Synced Later marks across hosts. */
  laterTabs(): Map<string, number> {
    const out = new Map<string, number>();
    for (const member of this.members) {
      const later = member.client.laterTabs;
      if (later === undefined) continue;
      later.forEach((until: number, id: string) => {
        out.set(HerdrScope.scoped(id, member.scope), until);
      });
    }
    return out;
  }

  /** Synced Done marks across hosts. */
  doneTabs(): Map<string, number> {
    const out = new Map<string, number>();
    for (const member of this.members) {
      const done = member.client.doneTabs;
      if (done === undefined) continue;
      done.forEach((at: number, id: string) => {
        out.set(HerdrScope.scoped(id, member.scope), at);
      });
    }
    return out;
  }

  keepsLater(id: string): boolean {
    return this.memberFor(id)?.client.laterTabs !== undefined;
  }

  keepsDone(id: string): boolean {
    return this.memberFor(id)?.client.doneTabs !== undefined;
  }

  isDone(id: string): boolean {
    const member = this.memberFor(id);
    return member?.client.doneTabs?.has(HerdrScope.local(id)) === true;
  }

  isMutedTab(tab: HerdrTab): boolean | undefined {
    const member = this.memberFor(tab.id);
    if (member === undefined) return undefined;
    return member.client.mutedTabs === undefined ? undefined
      : member.client.mutedTabs.indexOf(HerdrScope.local(tab.id)) >= 0;
  }

  isMutedWorkspace(workspace: HerdrWorkspace): boolean | undefined {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return undefined;
    const muted = member.client.mutedWorkspaces;
    if (muted === undefined) return undefined;
    for (const id of workspace.ids()) {
      if (muted.indexOf(HerdrScope.local(id)) >= 0) return true;
    }
    return false;
  }

  /** PR data belongs to the tab's computer; return its host-local snapshot. */
  prForTab(tab: HerdrTab, snapshot: HerdrSnapshot): HerdrPR | undefined {
    const member = this.memberFor(tab.id);
    if (member === undefined) return undefined;
    const panes = snapshot.panesOf(tab);
    for (const ofAgent of [true, false]) {
      for (const pane of panes) {
        if (pane.agentPresent !== ofAgent) continue;
        const pr = member.client.prs.get(HerdrScope.local(pane.id));
        if (pr !== undefined) return pr;
      }
    }
    return undefined;
  }

  prPaneForTab(tab: HerdrTab, snapshot: HerdrSnapshot): HerdrPane | undefined {
    const member = this.memberFor(tab.id);
    if (member === undefined) return undefined;
    const panes = snapshot.panesOf(tab);
    for (const ofAgent of [true, false]) {
      for (const pane of panes) {
        if (pane.agentPresent !== ofAgent) continue;
        if (member.client.prs.has(HerdrScope.local(pane.id))) return pane;
      }
    }
    return undefined;
  }

  landedForTab(tab: HerdrTab, snapshot: HerdrSnapshot): HerdrLanded | undefined {
    const member = this.memberFor(tab.id);
    if (member === undefined) return undefined;
    let landed: HerdrLanded | undefined = undefined;
    for (const pane of snapshot.panesOf(tab)) {
      const status = member.client.landed.get(HerdrScope.local(pane.id));
      if (status === undefined) continue;
      if (status.state !== 'landed') return status;
      if (landed === undefined) landed = status;
    }
    return landed;
  }

  async setLater(id: string, until?: number): Promise<void> {
    const member = this.memberFor(id);
    if (member === undefined) return;
    await member.client.setLater(HerdrScope.local(id), until);
  }

  async setDone(id: string, done: boolean): Promise<void> {
    const member = this.memberFor(id);
    if (member === undefined) return;
    await member.client.setDone(HerdrScope.local(id), done);
  }

  async setMutedTab(tab: HerdrTab, muted: boolean): Promise<void> {
    const member = this.memberFor(tab.id);
    if (member === undefined) return;
    await member.client.setTabMuted(this.localTab(tab), muted);
  }

  async setMutedWorkspace(workspace: HerdrWorkspace, muted: boolean): Promise<void> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return;
    await member.client.setWorkspaceMuted(this.localWorkspace(workspace), muted);
  }

  async renameTab(tab: HerdrTab, label: string): Promise<void> {
    const member = this.memberFor(tab.id);
    if (member === undefined) return;
    await member.client.renameTab(this.localTab(tab), label);
  }

  async renameWorkspace(workspace: HerdrWorkspace, label: string): Promise<void> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return;
    await member.client.renameWorkspace(this.localWorkspace(workspace), label);
  }

  async closeTab(tab: HerdrTab): Promise<void> {
    const member = this.memberFor(tab.id);
    if (member === undefined) return;
    await member.client.closeTab(this.localTab(tab));
  }

  async closeWorkspace(workspace: HerdrWorkspace): Promise<void> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return;
    await member.client.closeWorkspace(this.localWorkspace(workspace));
  }

  async moveTab(tab: HerdrTab, insertIndex: number): Promise<void> {
    const member = this.memberFor(tab.id);
    if (member === undefined) return;
    await member.client.moveTab(this.localTab(tab), insertIndex);
  }

  async setWorktree(workspace: HerdrWorkspace, on?: boolean): Promise<void> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return;
    await member.client.setWorktree(this.localWorkspace(workspace), on);
  }

  async setWorkspaceDirs(workspace: HerdrWorkspace, dirs: string[]): Promise<string[]> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) throw new Error("That computer isn't answering.");
    return member.client.setWorkspaceDirs(this.localWorkspace(workspace), dirs);
  }

  async createTab(workspace: HerdrWorkspace, worktree?: boolean,
    onStep?: (step: string, detail: string) => void): Promise<string | undefined> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) return undefined;
    const localPaneID = await member.client.createTab(this.localWorkspace(workspace), worktree, onStep);
    return localPaneID === undefined ? undefined : HerdrScope.scoped(localPaneID, member.scope);
  }

  async installedAgents(workspaceID: string): Promise<string[]> {
    return this.memberFor(workspaceID)?.client.installedAgents() ?? [];
  }

  async installedAgentInfo(workspaceID: string): Promise<HerdrInstalledAgents> {
    return this.memberFor(workspaceID)?.client.installedAgentInfo() ?? new HerdrInstalledAgents();
  }

  async launchCatalog(workspaceID: string, kind: string, cwd: string = '', fast: boolean = false): Promise<AgentLaunchCatalog | undefined> {
    return this.memberFor(workspaceID)?.client.launchCatalog(kind, cwd, fast);
  }

  async accounts(workspaceID: string, kind: string): Promise<HerdrAccount[]> {
    const member = this.memberFor(workspaceID);
    if (member === undefined) return [];
    const localID = HerdrScope.local(workspaceID);
    const workspace = member.client.snapshot.workspace(localID);
    if (workspace === undefined || workspace.machine.length > 0 || !localID.startsWith('hc:')) return [];
    return (await member.client.installedAgentInfo()).accountsFor(kind);
  }

  async agentCommands(workspaceID: string, kind: string, cwd: string = '', mentions: boolean = false): Promise<AgentLaunchCommand[]> {
    return this.memberFor(workspaceID)?.client.agentCommands(kind, cwd, mentions) ?? [];
  }

  async savedPrompts(workspaceID: string): Promise<PromptInfo[]> {
    return this.memberFor(workspaceID)?.client.savedPrompts() ?? [];
  }

  async uploadBytes(workspaceID: string, data: Uint8Array, mediaType: string, name?: string): Promise<string> {
    const member = this.memberFor(workspaceID);
    if (member === undefined) throw new Error("That computer isn't connected.");
    return member.client.uploadBytes(data, mediaType, name);
  }

  async uploadFile(workspaceID: string, data: Uint8Array, mediaType: string, name: string): Promise<string> {
    const member = this.memberFor(workspaceID);
    if (member === undefined) throw new Error("That computer isn't connected.");
    return member.client.uploadFile(data, mediaType, name);
  }

  async startAgent(paneID: string, kind: string, args: string[] = [], permissionMode: string = '',
    account: string = '', fallbackOnTimeout: boolean = true): Promise<string | undefined> {
    const member = this.memberFor(paneID);
    if (member === undefined) return undefined;
    return member.client.startAgent(HerdrScope.local(paneID), kind, args, permissionMode, account, fallbackOnTimeout);
  }

  async prompt(paneID: string, prompt: string): Promise<void> {
    const member = this.memberFor(paneID);
    if (member === undefined) return;
    await member.client.prompt(HerdrScope.local(paneID), prompt);
  }

  async promptStarted(paneID: string, target: string, prompt: string): Promise<void> {
    const member = this.memberFor(paneID);
    if (member === undefined) throw new Error("That computer isn't connected.");
    await member.client.promptStarted(HerdrScope.local(paneID), target, prompt);
  }

  async launchFirstMessage(workspace: HerdrWorkspace, cwd: string, kind: string, agentName: string,
    worktree: boolean, prompt: string, args: string[], permissionMode: string, account: string,
    onStep?: (step: string, detail: string) => void): Promise<HerdrLaunchResult | undefined> {
    const member = this.memberFor(workspace.id);
    if (member === undefined) throw new Error("That computer isn't connected.");
    const local = this.localWorkspace(workspace);
    const result = await member.client.launchFirstMessage(local, cwd, kind, agentName, worktree, prompt, args,
      permissionMode, account, onStep);
    if (result === undefined) return undefined;
    result.paneID = HerdrScope.scoped(result.paneID, member.scope);
    return result;
  }

  async archivePane(paneID: string): Promise<void> {
    const member = this.memberFor(paneID);
    if (member === undefined) return;
    await member.client.archivePane(HerdrScope.local(paneID));
  }

  async mergePR(pr: HerdrPR, paneID: string): Promise<void> {
    const member = this.memberFor(paneID);
    if (member === undefined) return;
    await member.client.mergePR(pr, HerdrScope.local(paneID));
  }

  /** Merged topology in member order, preserving each host's original order. */
  snapshot(): HerdrSnapshot {
    if (this.members.length === 1 && this.members[0].scope === undefined) {
      return this.members[0].client.snapshot;
    }
    const out = HerdrSnapshot.empty();
    for (const member of this.members) {
      const source = member.client.snapshot;
      if (out.version.length === 0) out.version = source.version;
      for (const workspace of source.workspaces) out.workspaces.push(HerdrFleet.workspace(workspace, member.scope));
      for (const tab of source.tabs) out.tabs.push(HerdrFleet.tab(tab, member.scope));
      for (const pane of source.panes) out.panes.push(HerdrFleet.pane(pane, member.scope));
    }
    return out.without(this.mirrored);
  }

  private static workspace(source: HerdrWorkspace, scope: string | undefined): HerdrWorkspace {
    const copy = new HerdrWorkspace();
    copy.id = HerdrScope.scoped(source.id, scope);
    copy.label = source.label;
    copy.folder = source.folder;
    copy.tabCount = source.tabCount;
    copy.also = source.also.map((id: string) => HerdrScope.scoped(id, scope));
    copy.gitRepo = source.gitRepo;
    copy.extraDirs = source.extraDirs.slice();
    copy.worktree = source.worktree;
    copy.machine = source.machine;
    return copy;
  }

  private static tab(source: HerdrTab, scope: string | undefined): HerdrTab {
    const copy = new HerdrTab();
    copy.id = HerdrScope.scoped(source.id, scope);
    copy.workspaceID = HerdrScope.scoped(source.workspaceID, scope);
    copy.number = source.number;
    copy.label = source.label;
    copy.agentStatus = source.agentStatus;
    return copy;
  }

  private static pane(source: HerdrPane, scope: string | undefined): HerdrPane {
    const copy = new HerdrPane();
    copy.id = HerdrScope.scoped(source.id, scope);
    copy.workspaceID = HerdrScope.scoped(source.workspaceID, scope);
    copy.tabID = HerdrScope.scoped(source.tabID, scope);
    copy.cwd = source.cwd;
    copy.agent = source.agent;
    copy.agentPresent = source.agentPresent;
    copy.title = source.title;
    copy.turnTitle = source.turnTitle;
    copy.label = source.label;
    copy.labelPresent = source.labelPresent;
    copy.agentStatus = source.agentStatus;
    copy.sessionAgent = source.sessionAgent;
    copy.sessionKind = source.sessionKind;
    copy.sessionID = source.sessionID;
    copy.blockedKind = source.blockedKind;
    copy.exitedAgent = source.exitedAgent;
    copy.exitedAt = source.exitedAt;
    copy.lastActive = source.lastActive;
    copy.sleeping = source.sleeping;
    copy.terminalID = source.terminalID;
    copy.machineID = source.machineID;
    copy.parentPaneID = source.parentPaneID;
    copy.scheduledSend = source.scheduledSend;
    return copy;
  }
}
