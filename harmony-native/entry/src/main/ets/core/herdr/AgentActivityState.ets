import { AgentStatus, HerdrPane, HerdrSnapshot } from './HerdrModels';

/** One of the first three agent rows shown by the native clients' activity. */
export class AgentActivityRow {
  title: string = '';
  workspace: string = '';
  agent: string = '';
  status: AgentStatus = AgentStatus.Unknown;
}

/**
 * The single status card shown while herdr agents are working or need input.
 * Port of `AgentsActivity.ContentState` (iOS) and `AgentsActivityState.of`
 * (Android). The card chooses the first blocked agent, else the first working
 * agent, and lists at most three blocked agents before working agents.
 */
export class AgentActivityState {
  static readonly LISTED: number = 3;

  working: number = 0;
  blocked: number = 0;
  workspace: string = '';
  agent: string = '';
  title: string = '';
  status: AgentStatus = AgentStatus.Idle;
  paneID: string = '';
  agents: AgentActivityRow[] = [];

  active(): boolean {
    return this.working + this.blocked > 0;
  }

  /** Folds the current host snapshot using the exact native activity order. */
  static of(snapshot: HerdrSnapshot): AgentActivityState {
    const state = new AgentActivityState();
    const agents = snapshot.panes.filter((pane: HerdrPane) => pane.agentPresent);
    const blocked = agents.filter((pane: HerdrPane) => pane.agentStatus === AgentStatus.Blocked);
    const working = agents.filter((pane: HerdrPane) => pane.agentStatus === AgentStatus.Working);
    state.blocked = blocked.length;
    state.working = working.length;
    const top = blocked[0] ?? working[0];
    if (top !== undefined) {
      state.workspace = snapshot.workspace(top.workspaceID)?.title() ?? '';
      state.agent = top.agent.length > 0 ? top.agent[0].toUpperCase() + top.agent.substring(1) : '';
      state.title = AgentActivityState.title(top, snapshot);
      state.status = top.agentStatus;
      state.paneID = top.id;
    }
    const listed = blocked.concat(working).slice(0, AgentActivityState.LISTED);
    for (const pane of listed) {
      const row = new AgentActivityRow();
      row.title = AgentActivityState.title(pane, snapshot);
      row.workspace = snapshot.workspace(pane.workspaceID)?.title() ?? '';
      row.agent = pane.agent.length > 0 ? pane.agent[0].toUpperCase() + pane.agent.substring(1) : '';
      row.status = pane.agentStatus;
      state.agents.push(row);
    }
    return state;
  }

  private static title(pane: HerdrPane, snapshot: HerdrSnapshot): string {
    if (pane.labelPresent) return pane.label;
    if (pane.turnTitle.length > 0) return pane.turnTitle;
    return snapshot.tab(pane.tabID)?.displayName() ?? '';
  }
}
