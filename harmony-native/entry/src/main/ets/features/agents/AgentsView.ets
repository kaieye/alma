import {
  AgentsInfo,
  AgentTask,
  AgentTaskDetail,
  AgentTaskMessage,
  DiscoveredAgent
} from '../../core/networking/AlmaApi';
import { HerdrClient, HerdrEvent } from '../../core/networking/HerdrClient';
import { HostTransport } from '../../core/networking/HostTransport';
import { WorkspaceClient } from '../../core/networking/WorkspaceClient';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { BoardWorkspaceChoice, PaneBoard } from '../../core/boards/BoardModels';
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import { Dependencies, PeerHerdrConnection } from '../../app/Dependencies';
import {
  AgentSort,
  AgentStatus,
  AgentStatuses,
  HerdrLanded,
  HerdrPane,
  HerdrPaths,
  HerdrPR,
  HerdrPrChecks,
  HerdrPrState,
  HerdrSnapshot,
  HerdrTab,
  HerdrWorkspace
} from '../../core/herdr/HerdrModels';
import { HerdrFleet, HerdrFleetMember, HerdrScope } from '../../core/herdr/HerdrFleet';
import { AgentLaunchHandoff } from '../../core/herdr/AgentLaunch';
import { AgentSwarmTeam } from '../../core/herdr/SwarmModels';
import { TerminalSide } from '../../core/herdr/AgentTerminals';
import { AgentKidTree, AgentKidTreeLine } from '../../core/herdr/AgentKidTree';
import { AgentGames } from '../../core/herdr/AgentGames';
import { AgentAttention, AgentStatusView, HomeOrder, NeedsYouRow, WorkspaceGroup } from '../../core/herdr/HerdrModel';
import { LocalHerdrLater } from '../../core/herdr/LocalHerdrLater';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { AppSettings, Feature } from '../../core/settings/AppSettings';
import { systemDark } from '../settings/SettingsTheme';
import { common } from '@kit.AbilityKit';
import { openSystemBrowser } from '../chat/ChatBrowser';
import { AgentChatView, AgentWorkingIndicator } from './AgentChatView';
import { AgentGamesPanel } from './AgentGamesPanel';
import { AgentGamePicker } from './AgentGamePicker';
import { AgentArchiveView } from './AgentArchiveView';
import { AgentLaunchView, agentOpensInChat } from './AgentLaunchView';
import { WorkspaceManagementView } from './WorkspaceManagementView';
import { BoardsView } from '../boards/BoardsView';
import { BoardsClient } from '../../core/networking/BoardsClient';
import { LeadClient } from '../../core/networking/LeadClient';
import { LeadOpen } from '../../core/lead/LeadModels';
import { LegionClient } from '../../core/networking/LegionClient';
import { LeadView } from '../lead/LeadView';
import { LegionView } from '../legion/LegionView';
import { Logger } from '../../platform/Logger';
import { IconButton } from '../../design/Controls';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';
import { VoiceNoteHost } from '../../platform/VoiceNoteMedia';
import { RemotePushRoute } from '../../platform/DeepLink';
import { SideChatLaunch, SideChatReturn } from '../../core/chat/SideChatLaunch';
import { SideAgent } from '../../core/chat/SideChat';
import { Pairing } from '../pairing/Pairing';

class AgentSwarmPollAnswer {
  readonly member: HerdrFleetMember;
  readonly teams: AgentSwarmTeam[] | undefined;

  constructor(member: HerdrFleetMember, teams: AgentSwarmTeam[] | undefined) {
    this.member = member;
    this.teams = teams;
  }
}

/** A blocked agent's status ring, matching iOS AgentStatusDot / PulseRing. */
@Component
struct AgentStatusPulseDot {
  @Prop color: string = '#777777';

  @State private effectsEnabled: boolean = false;
  @State private pulseScale: number = 1;
  @State private pulseOpacity: number = 0.45;
  private pulseRunning: boolean = false;
  private settingsUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.refreshEffects();
    this.settingsUnsubscribe = SettingsStore.onChange(() => this.refreshEffects());
  }

  aboutToDisappear(): void {
    this.settingsUnsubscribe?.();
    this.settingsUnsubscribe = undefined;
    this.effectsEnabled = false;
    this.stopPulse();
  }

  private refreshEffects(): void {
    const enabled = SettingsStore.visualEffectsEnabled() && !SettingsStore.reduceMotionEnabled();
    if (enabled) {
      this.effectsEnabled = true;
      this.startPulse();
    } else {
      this.stopPulse();
      this.effectsEnabled = false;
    }
  }

  private startPulse(): void {
    if (this.pulseRunning) return;
    this.pulseRunning = true;
    this.getUIContext().animateTo({ duration: 1600, curve: Curve.EaseOut, iterations: -1 }, () => {
      this.pulseScale = 2.6;
      this.pulseOpacity = 0;
    });
  }

  private stopPulse(): void {
    this.pulseRunning = false;
    this.getUIContext().animateTo({ duration: 0 }, () => {
      this.pulseScale = 1;
      this.pulseOpacity = 0.45;
    });
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.effectsEnabled) {
        Circle()
          .width(7)
          .height(7)
          .fill(Color.Transparent)
          .stroke(this.color)
          .strokeWidth(1)
          .scale({ x: this.pulseScale, y: this.pulseScale })
          .opacity(this.pulseOpacity)
      }
      Circle().width(7).height(7).fill(this.color)
    }
    .width(18)
    .height(18)
    .accessibilityLevel('no')
  }
}

/**
 * Agents: the coding agents running in herdr panes on the Mac, and — when the
 * Mac has no herdr — the older `GET /api/agents` view (installed CLIs and
 * subagent tasks) so nothing regresses.
 *
 * Behaviour reference: `ios-native/Alma/Agents/AgentsHomeView.swift` and
 * `android-native/.../agents/AgentsHomeView.kt` (the herdr Agents home), with
 * the state model in `core/herdr/HerdrModel.ets` and the socket/REST in
 * `core/networking/HerdrClient.ets`.
 *
 * Sections, in order: Needs You (questions, then agents that quit, then the
 * chutes waiting on you), Working (an agent at work in the tab), then the
 * rest ("Needs You First" — the `AgentSort.Status` layout both clients
 * offer). Tapping a chat opens `AgentChatView` on its pane.
 */
@Component
export struct AgentsView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  /** The `/api/agents` answer; shown when the host has no herdr. */
  info: AgentsInfo = new AgentsInfo();
  onClose: (() => void) | undefined = undefined;
  /** Loads one task's detail; the shell supplies the API call. */
  loadTask: ((id: string) => Promise<AgentTaskDetail | undefined>) | undefined = undefined;
  /** Resumes a stopped task on the host. */
  onResumeTask: ((id: string) => Promise<boolean>) | undefined = undefined;
  /** The herdr client, supplied by the shell once the host is connected. */
  herdr: HerdrClient | undefined = undefined;
  /** Every saved host; the active pairing is kept local in the merged fleet. */
  @Prop @Watch('onFleetPairingsChanged') pairings: Pairing[] = [];
  @Prop @Watch('onFleetPairingsChanged') activePairingID: string = '';
  onPeerRevoked: ((id: string) => void) | undefined = undefined;
  onPeerConnected: ((host: PeerHerdrConnection) => void) | undefined = undefined;
  onPeerSnapshot: (() => void) | undefined = undefined;
  workspaceClient: WorkspaceClient | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  voiceHost: VoiceNoteHost | undefined = undefined;
  agentBack: ThreadHomeBack | undefined = undefined;
  @Prop terminalNotice: TerminalNotice = TerminalNotice.none();
  @Prop showGit: boolean = true;
  @Prop showTerminal: boolean = true;
  @Prop showOutputs: boolean = true;
  @Prop showScheduledSend: boolean = false;
  @Prop showSideChat: boolean = false;
  @Prop sideChatReturn: SideChatReturn | undefined = undefined;
  onSideChatReturnConsumed: ((token: string) => void) | undefined = undefined;
  onOpenSideChat: ((launch: SideChatLaunch) => void) | undefined = undefined;
  /** Mirrors the user's Goals & Loops feature setting from the app shell. */
  @Prop showGoals: boolean = false;
  /** Host chat preferences used by AgentChatView's shared activity folding. */
  @Prop hostSettings: AppSettings = new AppSettings();
  /** Features the host hides from its Agents surface. */
  @Prop hiddenFeatures: string[] = [];
  /** Boards REST client for the connected host. */
  boardsClient: BoardsClient | undefined = undefined;
  /** Increments when the shell receives a board_changed event. */
  @Prop @Watch('onBoardRevisionChanged') boardRevision: number = 0;
  leadClient: LeadClient | undefined = undefined;
  legionClient: LegionClient | undefined = undefined;
  @Prop legionOpenRequest: RemotePushRoute | undefined = undefined;
  onLegionOpenRequestConsumed: ((token: string) => void) | undefined = undefined;
  onOpenThread: ((id: string) => void) | undefined = undefined;
  onOpenLeadRef: ((open: LeadOpen) => void) | undefined = undefined;
  /** Whether the host's herdr answered `/api/herdr/info` (null while asking). */
  @Prop @Watch('onHerdrAvailableChanged') herdrAvailable: boolean | undefined = undefined;
  /** Whether herdr is running on the Mac. */
  @Prop herdrOnline: boolean = true;
  /** The host shell already owns the top switch and page chrome. */
  @Prop embeddedInHome: boolean = false;
  /** Reports horizontal drags on the herdr home back to the host pager. */
  onHomeSideSwipe: ((offsetX: number, phase: string) => void) | undefined = undefined;
  /** Opens a pane selected by a Today result after the herdr surface mounts. */
  @Prop @Watch('onInitialPaneChanged') initialPaneId: string = '';
  onInitialPaneConsumed: ((paneId: string) => void) | undefined = undefined;
  /** Keeps the shell's per-host cold-launch pane preference current. */
  onPaneChanged: ((paneId: string) => void) | undefined = undefined;

  @State private snapshot: HerdrSnapshot = HerdrSnapshot.empty();
  @State private fleetHasHerdr: boolean = false;
  @State private order: HomeOrder = new HomeOrder([], [], [], []);
  @State private swarmTeams: AgentSwarmTeam[] = [];
  private swarmTeamsByHost: Map<string, AgentSwarmTeam[]> = new Map<string, AgentSwarmTeam[]>();
  @State private swarmUnder: Map<string, string> = new Map<string, string>();
  /** Swarm nesting used by home ordering, excluding tabs put away until Later. */
  @State private homeSwarmUnder: Map<string, string> = new Map<string, string>();
  @State private sort: AgentSort = AgentSort.Status;
  /** Whether the home groups its rows under workspace headers (label, folder)
   *  instead of working/settled sections — the "By Workspace" layout the
   *  Android home offers. */
  @State private byWorkspace: boolean = false;
  /** The inline Spaces switcher keeps the current workspace visible, as iOS does. */
  @State private selectedWorkspace: string = '';
  @State private groups: WorkspaceGroup[] = [];
  @State private openPane: string = '';
  /** Agent panes opened on this phone, scoped to the paired computer. */
  @State private readDone: Set<string> = new Set<string>();
  /** The phone's Later fallback for older herdr hosts. */
  @State private localLaterUntil: Map<string, number> = new Map<string, number>();
  /** The two host-kept sections have independent fold state on this phone. */
  @State private laterFolded: boolean = false;
  @State private doneFolded: boolean = true;
  @State private kidTreeFolded: string[] = [];
  @State private showBoards: boolean = false;
  /** Board selected from the current pane's title menu. */
  @State private boardInitialID: string = '';
  @State private paneBoard: PaneBoard | undefined = undefined;
  @State private showArchive: boolean = false;
  /** Pairing whose local archive screen is open; empty means the host on screen. */
  @State private archiveHostScope: string = '';
  @State private showLead: boolean = false;
  @State private showLegion: boolean = false;
  /** More → Games, available while the agents list is open. */
  @State private gamesShown: boolean = false;
  @State private gameKey: string = 'bubbles';
  @State private gamesOwnerPane: string = '';
  @State private gamesAgentName: string = '';
  @State private gamesStatus: string = '';
  @State private gamesWorking: boolean = false;
  @State private gamesNeedsYou: boolean = false;
  @State private gamesActivity: string = '';
  @State private gamesStartedAt: number = 0;
  private gamesPreviousBack: (() => boolean) | undefined = undefined;
  private gamesBackHandler: (() => boolean) | undefined = undefined;
  /** Inline error for a tab/workspace rename sheet. */
  @State private managementError: string = '';
  @State private loading: boolean = true;
  /** Whether the socket has sent its first snapshot (before that the home
   *  shows the spinner, not "No agents yet"). */
  @State private sawSnapshot: boolean = false;
  @State private error: string = '';
  @State private detail: AgentTaskDetail | undefined = undefined;
  @State private loadingDetail: boolean = false;
  @State private renameTabTarget: HerdrTab | undefined = undefined;
  @State private renameWorkspaceTarget: HerdrWorkspace | undefined = undefined;
  @State private renameDraft: string = '';
  @State private renameBusy: boolean = false;
  @State private creatingWorkspaceID: string = '';
  @State private createProgress: string = '';
  @State private launchWorkspace: HerdrWorkspace | undefined = undefined;
  @State private launchKind: string = '';
  @State private launchCwd: string = '';
  @State private launchWorktree: boolean = false;
  @State private launchHandoff: AgentLaunchHandoff | undefined = undefined;
  @State private workspaceScreen: string = '';
  @State private workspaceTarget: HerdrWorkspace | undefined = undefined;
  @State private reorderingChats: boolean = false;
  @State private draggingTabID: string = '';
  /** The PR waiting for a merge confirmation. */
  @State private mergingPR: HerdrPR | undefined = undefined;
  @State private mergePaneID: string = '';
  @State private merging: boolean = false;
  @State private mergeError: string = '';
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribePins: (() => void) | undefined = undefined;
  private peerConnections: Map<string, PeerHerdrConnection> = new Map<string, PeerHerdrConnection>();
  private peerSnapshotUnsubscribes: Map<string, (() => void)[]> = new Map<string, (() => void)[]>();
  private peerRetryTimers: Map<string, number> = new Map<string, number>();
  private peerAttachSequence: number = 0;
  private readDoneHost: string = '';
  /** Read marks are local to each computer and routed by that computer's scope. */
  private readDoneByHost: Map<string, Set<string>> = new Map<string, Set<string>>();
  private localLaterHost: string = '';
  private localLaterLoadedHost: string = '';
  private localLaterMigrated: boolean = false;
  private localLaterMigrationHost: string = '';
  private laterExpiryTimer: number = -1;
  private laterMigrationRetryTimer: number = -1;
  private ongoingPollTimer: number = -1;
  private ongoingPollSeq: number = 0;
  private swarmPollTimer: number = -1;
  private swarmPollSeq: number = 0;
  private swarmTabIDs: string = '';
  private viewActive: boolean = false;
  private paneBoardRequest: number = 0;
  private paneBoardRouteKey: string = '';
  private paneBoardClient: BoardsClient | undefined = undefined;
  private readStore: preferences.Preferences | undefined = undefined;

  aboutToAppear(): void {
    this.viewActive = true;
    const abilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (abilityContext !== undefined) this.gameKey = AgentGames.load(abilityContext);
    if (this.initialPaneId.length > 0) {
      this.setOpenPane(this.initialPaneId);
      this.onInitialPaneConsumed?.(this.initialPaneId);
    }
    this.refreshPaneBoard();
    this.attachHerdr();
  }

  onInitialPaneChanged(): void {
    if (this.initialPaneId.length > 0) {
      this.setOpenPane(this.initialPaneId);
      this.onInitialPaneConsumed?.(this.initialPaneId);
    }
  }

  onFleetPairingsChanged(): void {
    this.attachPeerHerdrs();
    this.refreshPaneBoard();
  }

  onBoardRevisionChanged(): void {
    this.refreshPaneBoard();
  }

  aboutToDisappear(): void {
    this.viewActive = false;
    this.closeGames();
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribePins?.();
    this.unsubscribePins = undefined;
    for (const unsubscribes of this.peerSnapshotUnsubscribes.values()) {
      for (const unsubscribe of unsubscribes) unsubscribe();
    }
    this.peerSnapshotUnsubscribes.clear();
    if (this.laterExpiryTimer !== -1) {
      clearTimeout(this.laterExpiryTimer);
      this.laterExpiryTimer = -1;
    }
    if (this.laterMigrationRetryTimer !== -1) {
      clearTimeout(this.laterMigrationRetryTimer);
      this.laterMigrationRetryTimer = -1;
    }
    if (this.ongoingPollTimer !== -1) {
      clearTimeout(this.ongoingPollTimer);
      this.ongoingPollTimer = -1;
    }
    if (this.swarmPollTimer !== -1) {
      clearTimeout(this.swarmPollTimer);
      this.swarmPollTimer = -1;
    }
  }

  /** Watches the herdr client once the host has said it has herdr. */
  onHerdrAvailableChanged(): void {
    this.attachHerdr();
  }

  private attachHerdr(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribePins?.();
    this.unsubscribePins = undefined;
    if (this.ongoingPollTimer !== -1) {
      clearTimeout(this.ongoingPollTimer);
      this.ongoingPollTimer = -1;
    }
    if (this.swarmPollTimer !== -1) {
      clearTimeout(this.swarmPollTimer);
      this.swarmPollTimer = -1;
    }
    this.swarmPollSeq += 1;
    this.attachPeerHerdrs();
    // The shell may set the prop or the shared graph may already hold the
    // client; either way there is one owner (`Dependencies`).
    const client = this.herdrClient();
    if (client === undefined) {
      return;
    }
    this.localLaterHost = client.localScopeKey();
    this.localLaterLoadedHost = '';
    this.localLaterUntil = new Map<string, number>();
    this.localLaterMigrated = false;
    this.syncFleetSnapshot();
    this.swarmTeams = [];
    this.swarmTeamsByHost.clear();
    this.swarmUnder = new Map<string, string>();
    this.homeSwarmUnder = new Map<string, string>();
    this.swarmTabIDs = this.tabIDs(this.snapshot);
    this.sawSnapshot = client.live;
    this.loadReadDone(client);
    this.rebuildOrder();
    this.loading = !client.live && !client.isOpen();
    this.pollOngoing();
    this.scheduleSwarmPoll(client, 0);
    this.unsubscribe = client.onSnapshot((snap: HerdrSnapshot) => {
      const previousTabs = this.swarmTabIDs;
      this.syncFleetSnapshot();
      this.swarmTabIDs = this.tabIDs(this.snapshot);
      this.refreshSwarmUnder();
      if (this.swarmTabIDs !== previousTabs) this.scheduleSwarmPoll(client, 4000);
      this.sawSnapshot = true;
      this.pruneReadDone(client);
      this.pruneLocalLater(client);
      this.markOpenPaneRead(client);
      this.rebuildOrder();
      this.migrateLocalLater(client);
      this.loading = false;
    });
    // A `pins` message from another phone moves a chat into Pinned.
    this.unsubscribePins = client.onEvent((event: HerdrEvent) => {
      if (event.type === 'pins') {
        this.rebuildOrder();
      } else if (event.type === 'mutes') {
        this.rebuildOrder();
      } else if (event.type === 'later' || event.type === 'done' || event.type === 'landed' || event.type === 'prs') {
        this.rebuildOrder();
        if (event.type === 'later') this.migrateLocalLater(client);
      } else if (event.type === 'disposed') {
        this.setOpenPane('');
        this.snapshot = HerdrSnapshot.empty();
        this.sawSnapshot = false;
        this.loading = true;
        this.swarmTeams = [];
        this.swarmUnder = new Map<string, string>();
        this.homeSwarmUnder = new Map<string, string>();
        if (this.swarmPollTimer !== -1) clearTimeout(this.swarmPollTimer);
        this.swarmPollTimer = -1;
        this.rebuildOrder();
      }
    });
  }

  /** Keeps the peer clients alive while pairing membership changes. */
  private attachPeerHerdrs(): void {
    const wanted = new Map<string, Pairing>();
    for (const pairing of this.pairings) {
      if (pairing.id !== this.activePairingID) wanted.set(pairing.id, pairing);
    }
    const dependencies = Dependencies.shared();
    let removed = false;
    for (const entry of this.peerConnections.entries()) {
      const id = entry[0];
      if (wanted.has(id)) continue;
      removed = true;
      const retry = this.peerRetryTimers.get(id);
      if (retry !== undefined) clearTimeout(retry);
      this.peerRetryTimers.delete(id);
      const unsubscribes = this.peerSnapshotUnsubscribes.get(id) ?? [];
      for (const unsubscribe of unsubscribes) unsubscribe();
      this.peerSnapshotUnsubscribes.delete(id);
      this.peerConnections.delete(id);
      this.swarmTeamsByHost.delete(id);
      dependencies.releasePeerHerdr(id);
    }
    if (removed) {
      // Ignore any poll that began with the old member list, then redraw from
      // the members still paired. Per-host read marks stay cached so pairing
      // the same computer again can restore them from its local preferences.
      this.swarmPollSeq += 1;
      const openRoute = HerdrScope.split(this.openPane);
      if (openRoute.scope === this.activePairingID) this.setOpenPane(openRoute.local);
      else if (openRoute.scope !== undefined && !wanted.has(openRoute.scope)) this.setOpenPane('');
      if (this.archiveHostScope === this.activePairingID) {
        this.archiveHostScope = '';
      } else if (this.archiveHostScope.length > 0 && !wanted.has(this.archiveHostScope)) {
        this.showArchive = false;
        this.archiveHostScope = '';
      }
      if (this.workspaceTarget !== undefined) {
        const workspaceScope = HerdrScope.split(this.workspaceTarget.id).scope;
        if (workspaceScope === this.activePairingID) {
          this.workspaceTarget = this.herdrFleet().localWorkspace(this.workspaceTarget);
        } else if (workspaceScope !== undefined && !wanted.has(workspaceScope)) {
          this.closeWorkspaceScreen();
        }
      }
      this.refreshReadDone();
      this.syncFleetSnapshot();
      this.refreshSwarmTeams();
      this.rebuildOrder();
      this.scheduleSwarmPoll(this.herdrClient(), 0);
    }
    for (const pairing of wanted.values()) {
      const existing = this.peerConnections.get(pairing.id);
      if (existing !== undefined && !existing.closed) {
        this.observePeerHerdr(existing);
        continue;
      }
      dependencies.peerHerdr(pairing, () => this.onPeerRevoked?.(pairing.id)).then((host: PeerHerdrConnection) => {
        if (this.activePairingID === host.id || !this.pairings.some((row: Pairing) => row.id === host.id)) {
          dependencies.releasePeerHerdr(host.id);
          return;
        }
        const retry = this.peerRetryTimers.get(host.id);
        if (retry !== undefined) clearTimeout(retry);
        this.peerRetryTimers.delete(host.id);
        const held = this.peerConnections.get(host.id);
        if (held !== undefined && held !== host) return;
        this.observePeerHerdr(host);
      }).catch(() => {
        if (!this.viewActive || this.peerRetryTimers.has(pairing.id)) return;
        const timer = setTimeout(() => {
          this.peerRetryTimers.delete(pairing.id);
          if (this.viewActive && this.pairings.some((row: Pairing) => row.id === pairing.id)) {
            this.attachPeerHerdrs();
          }
        }, 5000);
        this.peerRetryTimers.set(pairing.id, timer);
      });
    }
  }

  private observePeerHerdr(host: PeerHerdrConnection): void {
    const current = this.peerConnections.get(host.id);
    if (current !== host) {
      const oldUnsubscribes = this.peerSnapshotUnsubscribes.get(host.id) ?? [];
      for (const unsubscribe of oldUnsubscribes) unsubscribe();
      this.peerSnapshotUnsubscribes.delete(host.id);
      this.swarmTeamsByHost.delete(host.id);
      this.swarmPollSeq += 1;
      this.onPeerConnected?.(host);
    }
    this.peerConnections.set(host.id, host);
    if (this.peerSnapshotUnsubscribes.has(host.id)) return;
    const refresh = (): void => {
      const previousTabs = this.swarmTabIDs;
      this.syncFleetSnapshot();
      this.swarmTabIDs = this.tabIDs(this.snapshot);
      if (this.swarmTabIDs !== previousTabs) {
        this.scheduleSwarmPoll(this.herdrClient(), 4000);
      }
      this.pruneReadDone(host.herdr);
      this.markOpenPaneRead(host.herdr);
      this.refreshSwarmUnder();
      this.rebuildOrder();
      this.onPeerSnapshot?.();
    };
    const unsubscribes: (() => void)[] = [host.herdr.onSnapshot(refresh), host.herdr.onEvent(refresh)];
    this.peerSnapshotUnsubscribes.set(host.id, unsubscribes);
    this.loadPeerReadDone(host.herdr).catch(() => {});
    this.scheduleSwarmPoll(this.herdrClient(), 0);
    this.pollOngoing();
    this.syncFleetSnapshot();
    this.refreshReadDone();
    this.refreshSwarmTeams();
    this.rebuildOrder();
    host.ready.then(() => this.syncFleetSnapshot()).catch(() => this.syncFleetSnapshot());
  }

  /** Rebuilds the merged topology after any member's snapshot changes. */
  private syncFleetSnapshot(): void {
    const fleet = this.herdrFleet();
    const members = fleet.members;
    this.snapshot = fleet.snapshot();
    this.fleetHasHerdr = members.some((member: HerdrFleetMember) => member.client.available === true);
    this.sawSnapshot = members.some((member: HerdrFleetMember) => member.client.live);
    this.swarmTabIDs = this.tabIDs(this.snapshot);
    this.rebuildOrder();
  }

  private herdrFleet(): HerdrFleet {
    const members: HerdrFleetMember[] = [];
    const active = this.herdrClient();
    if (active !== undefined) members.push(new HerdrFleetMember(this.activePairingID, '', undefined, active));
    for (const pairing of this.pairings) {
      if (pairing.id === this.activePairingID) continue;
      const host = this.peerConnections.get(pairing.id);
      if (host !== undefined && !host.closed) members.push(new HerdrFleetMember(host.id, host.title, host.id, host.herdr));
    }
    return new HerdrFleet(members);
  }

  private fleetMember(id: string): HerdrFleetMember | undefined {
    return this.herdrFleet().memberFor(id);
  }

  private clientForPane(id: string): HerdrClient | undefined {
    return this.fleetMember(id)?.client;
  }

  private transportForPane(id: string): HostTransport | undefined {
    const member = this.fleetMember(id);
    if (member?.scope !== undefined) return this.peerConnections.get(member.scope)?.transport;
    return Dependencies.shared().getTransport();
  }

  private legionClientForPane(id: string): LegionClient | undefined {
    const member = this.fleetMember(id);
    if (member?.scope !== undefined) return this.peerConnections.get(member.scope)?.legionClient;
    return this.legionClient;
  }

  private workspaceClientForPane(id: string): WorkspaceClient | undefined {
    const member = this.fleetMember(id);
    if (member?.scope !== undefined) return this.peerConnections.get(member.scope)?.workspaceClient;
    return this.workspaceClient;
  }

  private clientForWorkspace(id: string): HerdrClient | undefined {
    return this.fleetMember(id)?.client;
  }

  private localWorkspace(workspace: HerdrWorkspace): HerdrWorkspace {
    return this.herdrFleet().localWorkspace(workspace);
  }

  private voiceHostForPane(id: string): VoiceNoteHost | undefined {
    const member = this.fleetMember(id);
    if (member?.scope !== undefined) return this.peerConnections.get(member.scope)?.api;
    return this.voiceHost;
  }

  /** AgentChatView receives a host-local pane id and returns host-local ids. */
  private setPaneForCurrentHost(localPaneID: string): void {
    const scope = HerdrScope.split(this.openPane).scope;
    this.setOpenPane(HerdrScope.scoped(localPaneID, scope));
  }

  /** Side Chat's host and parent reference must follow the selected pane. */
  private routeSideChatLaunch(launch: SideChatLaunch): void {
    const scope = HerdrScope.split(this.openPane).scope;
    const source = launch.agent;
    if (scope === undefined || source === undefined) {
      this.onOpenSideChat?.(launch);
      return;
    }
    const member = this.fleetMember(this.openPane);
    const pane = member === undefined ? undefined : member.client.snapshot.pane(HerdrScope.local(source.pane));
    const workspace = pane === undefined || member === undefined
      ? undefined : member.client.snapshot.workspace(pane.workspaceID);
    const routeToCurrentHost = workspace !== undefined && workspace.machine.length > 0;
    const agent = new SideAgent(scope, HerdrScope.local(source.pane), source.session,
      source.agent, source.cwd, source.title, source.away);
    const parent = launch.parent.copy();
    parent.id = agent.parent();
    this.onOpenSideChat?.(new SideChatLaunch(parent, launch.lastMessageId,
      launch.question, launch.reply, agent, launch.draftHostId, routeToCurrentHost));
  }

  /** The phone clients refresh goal/loop marks on the Agents rows every 30 s. */
  private pollOngoing(): void {
    if (!this.viewActive) return;
    if (this.ongoingPollTimer !== -1) {
      clearTimeout(this.ongoingPollTimer);
      this.ongoingPollTimer = -1;
    }
    const seq = ++this.ongoingPollSeq;
    const members = this.herdrFleet().members;
    Promise.all(members.map((member: HerdrFleetMember) => member.client.isClosed()
      ? Promise.resolve() : member.client.loadOngoing())).then(() => {
      if (seq !== this.ongoingPollSeq || !this.viewActive) return;
      this.rebuildOrder();
      this.ongoingPollTimer = setTimeout(() => {
        this.ongoingPollTimer = -1;
        this.pollOngoing();
      }, 30000);
    }).catch(() => {
      if (seq !== this.ongoingPollSeq || !this.viewActive) return;
      this.ongoingPollTimer = setTimeout(() => {
        this.ongoingPollTimer = -1;
        this.pollOngoing();
      }, 30000);
    });
  }

  /** The herdr client the home and the chat view share. */
  private herdrClient(): HerdrClient | undefined {
    const client = this.herdr;
    return client !== undefined && !client.isClosed() ? client : Dependencies.shared().getHerdr();
  }

  private hasFleetHerdr(): boolean {
    return this.herdrAvailable === true || this.fleetHasHerdr;
  }

  private fleetOnline(): boolean {
    const active = this.herdrClient();
    if (active !== undefined && active.available === true && active.herdrOnline) return true;
    for (const host of this.peerConnections.values()) {
      if (!host.closed && host.herdr.available === true && host.herdr.herdrOnline) return true;
    }
    return false;
  }

  private rebuildOrder(): void {
    if (this.selectedWorkspace.length > 0 &&
      !this.snapshot.workspaces.some((workspace: HerdrWorkspace) => workspace.id === this.selectedWorkspace)) {
      this.selectedWorkspace = '';
    }
    const fleet = this.herdrFleet();
    const pinned = fleet.pinnedTabs();
    const later = this.laterAll();
    const done = fleet.doneTabs();
    const nested = new Map<string, string>();
    for (const entry of this.swarmUnder.entries()) {
      const child = entry[0];
      const parent = entry[1];
      if (later.has(child) || later.has(parent) || this.snapshot.tab(parent) === undefined) continue;
      nested.set(child, parent);
    }
    this.homeSwarmUnder = nested;
    const away: string[] = [];
    for (const id of later.keys()) away.push(id);
    for (const id of done.keys()) if (away.indexOf(id) < 0) away.push(id);
    this.order = AgentAttention.homeOrder(this.snapshot, this.sort, pinned, later, done, nested);
    this.groups = AgentAttention.byWorkspace(this.snapshot, this.sort, away);
    this.scheduleLaterExpiry(later);
  }

  private tabIDs(snapshot: HerdrSnapshot): string {
    return snapshot.tabs.map((tab: HerdrTab) => tab.id).join('\u0001');
  }

  private refreshSwarmUnder(): void {
    this.swarmUnder = AgentSwarmTeam.under(this.snapshot, this.swarmTeams);
  }

  /** Combines only the teams that belong to current fleet members. */
  private refreshSwarmTeams(): void {
    const merged: AgentSwarmTeam[] = [];
    for (const member of this.herdrFleet().members) {
      const hostTeams = this.swarmTeamsByHost.get(member.id) ?? [];
      for (const source of hostTeams) {
        const team = new AgentSwarmTeam();
        team.lead = HerdrScope.scoped(source.lead, member.scope);
        team.panes = source.panes.map((id: string) => HerdrScope.scoped(id, member.scope));
        merged.push(team);
      }
    }
    this.swarmTeams = merged;
    this.refreshSwarmUnder();
  }

  private scheduleSwarmPoll(client: HerdrClient | undefined, delay: number): void {
    if (this.swarmPollTimer !== -1) clearTimeout(this.swarmPollTimer);
    this.swarmPollTimer = -1;
    if (!this.viewActive || (client !== undefined && client.isClosed())) return;
    this.swarmPollTimer = setTimeout(() => {
      this.swarmPollTimer = -1;
      this.pollSwarmTeams(client);
    }, delay);
  }

  private async pollSwarmTeams(client: HerdrClient | undefined): Promise<void> {
    if (!this.viewActive || (client !== undefined && this.herdrClient() !== client)) return;
    const activeAtStart = this.herdrClient();
    const seq = ++this.swarmPollSeq;
    const members = this.herdrFleet().members;
    const requests = members.map(async (member: HerdrFleetMember): Promise<AgentSwarmPollAnswer> => {
      if (!member.client.swarmTeamsSupported) return new AgentSwarmPollAnswer(member, undefined);
      try {
        let teams = await member.client.readSwarmTeams();
        if (teams === undefined) return new AgentSwarmPollAnswer(member, undefined);
        if (member.scope === undefined && this.leadClient !== undefined) {
          try {
            const index = await this.leadClient.all();
            for (const lead of index.leads) {
              if (seq !== this.swarmPollSeq) return new AgentSwarmPollAnswer(member, undefined);
              const coordinator = this.localLeadPane(lead.ref);
              if (coordinator === undefined) continue;
              const panes: string[] = [];
              for (const ref of lead.children) {
                const pane = this.localLeadPane(ref);
                if (pane !== undefined && pane !== coordinator) panes.push(pane);
              }
              if (panes.length === 0) continue;
              const team = new AgentSwarmTeam();
              team.lead = coordinator;
              team.panes = panes;
              teams = teams.concat([team]);
            }
          } catch (_) {}
        }
        return new AgentSwarmPollAnswer(member, teams);
      } catch (_) {
        return new AgentSwarmPollAnswer(member, undefined);
      }
    });
    const answers = await Promise.all(requests);
    if (seq !== this.swarmPollSeq || !this.viewActive || this.herdrClient() !== activeAtStart) return;
    for (const answer of answers) {
      if (!answer.member.client.swarmTeamsSupported) this.swarmTeamsByHost.delete(answer.member.id);
      else if (answer.teams !== undefined) this.swarmTeamsByHost.set(answer.member.id, answer.teams);
    }
    this.refreshSwarmTeams();
    this.rebuildOrder();
    if (seq === this.swarmPollSeq) this.scheduleSwarmPoll(this.herdrClient(), 30000);
  }

  private localLeadPane(ref: string): string | undefined {
    if (!ref.startsWith('herdr:')) return undefined;
    const pane = ref.substring(6);
    return pane.length > 0 && pane.indexOf('/') < 0 ? pane : undefined;
  }

  private workspaceScreenScope(): string | undefined {
    const target = this.workspaceTarget;
    return target === undefined ? undefined : HerdrScope.split(target.id).scope;
  }

  private workspaceScreenClient(): HerdrClient | undefined {
    const target = this.workspaceTarget;
    return target === undefined ? this.herdrClient() : this.clientForWorkspace(target.id);
  }

  private workspaceScreenValue(): HerdrWorkspace | undefined {
    const target = this.workspaceTarget;
    return target === undefined ? undefined : this.localWorkspace(target);
  }

  private archiveClientValue(): HerdrClient | undefined {
    return this.archiveHostScope.length > 0
      ? this.clientForPane(HerdrScope.scoped('', this.archiveHostScope)) : this.herdrClient();
  }

  private archiveSnapshotValue(): HerdrSnapshot {
    return this.archiveHostScope.length > 0
      ? this.fleetMember(HerdrScope.scoped('', this.archiveHostScope))?.client.snapshot ?? HerdrSnapshot.empty()
      : this.snapshot;
  }

  build() {
    Stack() {
      Column() {
      this.embeddedNewTabAction()
      if (this.workspaceScreen.length > 0) {
        WorkspaceManagementView({
          mode: this.workspaceScreen,
          client: this.workspaceScreenClient(),
          workspace: this.workspaceScreenValue(),
          dark: this.dark(),
          onBack: () => { this.closeWorkspaceScreen(); },
          onCreated: (paneID: string | undefined, failure?: string) => {
            this.closeWorkspaceScreen();
            if (paneID !== undefined && paneID.length > 0) this.setOpenPane(HerdrScope.scoped(paneID, this.workspaceScreenScope()));
            if (failure !== undefined && failure.length > 0) this.showManagementError(failure);
          }
        })
      } else if (this.renameTabTarget !== undefined || this.renameWorkspaceTarget !== undefined) {
        this.renameSurface()
      } else if (this.launchWorkspace !== undefined) {
        AgentLaunchView({
          workspace: this.launchWorkspace,
          fleet: this.herdrFleet(),
          kind: this.launchKind,
          cwd: this.launchCwd,
          wantsWorktree: this.launchWorktree,
          themeMode: this.themeMode,
          agentBack: this.agentBack,
          onBack: () => { this.clearLaunch(); },
          onOpenPane: (paneID: string, handoff?: AgentLaunchHandoff) => { this.setOpenPane(paneID, handoff); }
        })
      } else {
        if (!this.showBoards && !this.showArchive && !this.showLead && !this.showLegion &&
          !this.embeddedInHome && (this.openPane.length === 0 || this.clientForPane(this.openPane) === undefined)) {
          this.header()
        }
        if (this.mergingPR !== undefined) {
          this.mergeSurface()
        } else if (this.showArchive) {
          AgentArchiveView({
            herdr: this.archiveClientValue(), snapshot: this.archiveSnapshotValue(), themeMode: this.themeMode,
            onBack: () => { this.showArchive = false; this.archiveHostScope = ''; },
            onOpenPane: (paneID: string) => {
              this.showArchive = false;
              this.setOpenPane(HerdrScope.scoped(paneID, this.archiveHostScope.length > 0 ? this.archiveHostScope : undefined));
              this.archiveHostScope = '';
            }
          })
        } else if (this.showLead) {
          LeadView({
            client: this.leadClient,
            themeMode: this.themeMode,
            onOpenThread: (id: string) => { this.onOpenThread?.(id); },
            onOpenRef: (open: LeadOpen) => { this.onOpenLeadRef?.(open); },
            onBack: () => { this.showLead = false; }
          })
        } else if (this.showLegion) {
          LegionView({
            client: this.legionClient,
            themeMode: this.themeMode,
            onOpenRef: (open: LeadOpen) => { this.onOpenLeadRef?.(open); },
            onBack: () => { this.showLegion = false; }
          })
        } else if (this.showBoards) {
          BoardsView({
            client: this.boardsClient,
            themeMode: this.themeMode,
            workspaces: this.boardWorkspaceChoices(),
            revision: this.boardRevision,
            initialBoardID: this.boardInitialID,
            onBack: () => {
              this.showBoards = false;
              this.boardInitialID = '';
            },
            onOpenChat: (paneID: string) => {
              this.showBoards = false;
              this.boardInitialID = '';
              this.setOpenPane(paneID);
            }
          })
        } else if (this.openPane.length > 0 && this.clientForPane(this.openPane) !== undefined) {
          AgentChatView({
            paneID: HerdrScope.local(this.openPane),
            paneBoard: this.paneBoard,
            onOpenPaneBoard: (paneID: string, boardID: string) => { this.openBoardFromPane(paneID, boardID); },
            draftHostId: this.fleetMember(this.openPane)?.scope ?? this.activePairingID,
            launchHandoff: this.launchHandoff?.paneID === this.openPane ? this.launchHandoff : undefined,
            onLaunchHandoffConsumed: (token: string) => {
              if (this.launchHandoff?.token === token) this.launchHandoff = undefined;
            },
            hostSettings: this.hostSettings,
            herdr: this.clientForPane(this.openPane),
            workspaceClient: this.workspaceClientForPane(this.openPane),
            transport: this.transportForPane(this.openPane),
            legionClient: this.legionClientForPane(this.openPane),
            legionOpenRequest: this.legionOpenRequest,
            onLegionOpenRequestConsumed: (token: string) => this.onLegionOpenRequestConsumed?.(token),
            onOpenLeadRef: (open: LeadOpen) => this.onOpenLeadRef?.(open),
            voiceHost: this.voiceHostForPane(this.openPane),
            terminalNotice: this.terminalNotice,
            agentBack: this.agentBack,
            showDockGit: this.showGit,
            showDockTerminal: this.showTerminal,
            showDockOutputs: this.showOutputs,
            showScheduledSend: this.showScheduledSend,
            showSideChat: this.showSideChat,
            showShip: Feature.shows(this.hiddenFeatures, Feature.Ship.id),
            sideChatReturn: this.sideChatReturn,
            onSideChatReturnConsumed: (token: string) => this.onSideChatReturnConsumed?.(token),
            onOpenSideChat: (launch: SideChatLaunch) => this.routeSideChatLaunch(launch),
            showGoals: this.showGoals,
            selectedGame: this.gameKey,
            themeMode: this.themeMode,
            onOpenGames: (paneID: string, agentName: string, status: string,
              working: boolean, needsYou: boolean, activity: string, startedAt: number) => {
              this.setGamesContext(paneID, agentName, status, working, needsYou, activity, startedAt, true);
            },
            onGamesContextChanged: (paneID: string, agentName: string, status: string,
              working: boolean, needsYou: boolean, activity: string, startedAt: number) => {
              this.setGamesContext(paneID, agentName, status, working, needsYou, activity, startedAt, false);
            },
            onOpenPane: (paneID: string) => { this.setPaneForCurrentHost(paneID); },
            onBack: () => {
              this.setOpenPane('');
            }
          })
        } else if (this.hasFleetHerdr()) {
          if (this.embeddedInHome) {
            Column() {
              this.herdrBody()
            }
            .width('100%')
            .height('100%')
            .gesture(this.homeSidePanGesture())
          } else {
            this.herdrBody()
          }
        } else {
          if (this.embeddedInHome) {
            Column() {
              this.legacyBody()
            }
            .width('100%')
            .height('100%')
            .gesture(this.homeSidePanGesture())
          } else {
            this.legacyBody()
          }
        }
      }
    }
      .width('100%')
      .height('100%')
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)

      AgentGamesPanel({
        shown: this.gamesShown,
        selectedGame: this.gameKey,
        dark: this.dark(),
        zh: i18n.System.getSystemLanguage().toLowerCase().startsWith('zh'),
        agentName: this.gamesAgentName,
        status: this.gamesStatus,
        working: this.gamesWorking,
        needsYou: this.gamesNeedsYou,
        activity: this.gamesActivity,
        startedAt: this.gamesStartedAt,
        onClose: () => { this.closeGames(); },
        onGameSelected: (key: string) => { this.gameKey = key; }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private openGame(key: string): void {
    this.gameKey = AgentGames.fromKey(key).key;
    this.gamesOwnerPane = '';
    this.gamesAgentName = '';
    this.gamesStatus = '';
    this.gamesWorking = false;
    this.gamesNeedsYou = false;
    this.gamesActivity = '';
    this.gamesStartedAt = 0;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    this.presentGames();
    if (context !== undefined) void AgentGames.save(context, this.gameKey);
  }

  private presentGames(): void {
    this.gamesShown = true;
    if (this.agentBack === undefined || this.gamesBackHandler !== undefined) return;
    this.gamesPreviousBack = this.agentBack.handle;
    this.gamesBackHandler = () => {
      this.closeGames();
      return true;
    };
    this.agentBack.handle = this.gamesBackHandler;
  }

  private closeGames(): void {
    this.gamesShown = false;
    if (this.agentBack !== undefined && this.gamesBackHandler !== undefined &&
      this.agentBack.handle === this.gamesBackHandler) {
      this.agentBack.handle = this.gamesPreviousBack;
    }
    this.gamesPreviousBack = undefined;
    this.gamesBackHandler = undefined;
  }

  private setGamesContext(paneID: string, agentName: string, status: string,
    working: boolean, needsYou: boolean, activity: string, startedAt: number, open: boolean): void {
    if (open) {
      this.gamesOwnerPane = paneID;
      this.presentGames();
    } else if (this.gamesOwnerPane !== paneID) {
      return;
    }
    this.gamesAgentName = agentName;
    this.gamesStatus = status;
    this.gamesWorking = working;
    this.gamesNeedsYou = needsYou;
    this.gamesActivity = activity;
    this.gamesStartedAt = startedAt;
  }

  private boardWorkspaceChoices(): BoardWorkspaceChoice[] {
    const choices: BoardWorkspaceChoice[] = [];
    for (const workspace of this.snapshot.workspaces) {
      const choice = new BoardWorkspaceChoice();
      choice.id = workspace.id;
      choice.label = workspace.label;
      choice.folder = this.snapshot.workspaceFolder(workspace);
      choice.shortFolder = HerdrPaths.shortenCwd(choice.folder) ?? '';
      choices.push(choice);
    }
    return choices;
  }

  private homeSidePanGesture(): PanGestureInterface {
    return PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 10 })
      .onActionStart((event: GestureEvent) => { this.onHomeSideSwipe?.(event.offsetX, 'start'); })
      .onActionUpdate((event: GestureEvent) => { this.onHomeSideSwipe?.(event.offsetX, 'update'); })
      .onActionEnd((event: GestureEvent) => { this.onHomeSideSwipe?.(event.offsetX, 'end'); })
      .onActionCancel(() => { this.onHomeSideSwipe?.(0, 'cancel'); });
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_backward'),
        iconSize: 20,
        diameter: 36,
        dark: this.dark(),
        immersive: true,
        label: 'Back',
        onTap: () => {
          if (this.openPane.length > 0) {
            this.setOpenPane('');
          } else if (this.detail !== undefined) {
            this.detail = undefined;
          } else {
            this.onClose?.();
          }
        }
      })
      Text(this.headerTitle())
        .fontSize(this.fs(Tokens.textBody))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 0 })

    // Actions share a scrollable row, so none of the page names get squeezed
    // off the right edge on a narrow phone.
    if (this.openPane.length === 0 && this.detail === undefined
      && !this.showBoards && !this.showLead && !this.showLegion) {
      Scroll() {
        Row({ space: 8 }) {
          AgentGamePicker({ dark: this.dark(), onPick: (key: string) => this.openGame(key) })
          if (this.boardsClient !== undefined && Feature.shows(this.hiddenFeatures, Feature.Boards.id)) {
            Button('Boards').fontSize(this.fs(Tokens.textCaption)).height(30)
              .padding({ left: 10, right: 10 }).borderRadius(15)
              .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.showBoards = true; })
          }
          Button('Lead').fontSize(this.fs(Tokens.textCaption)).height(30)
            .padding({ left: 10, right: 10 }).borderRadius(15)
            .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .onClick(() => { this.showLead = true; })
          if (Feature.shows(this.hiddenFeatures, Feature.Legion.id)) {
            Button('Legion').fontSize(this.fs(Tokens.textCaption)).height(30)
              .padding({ left: 10, right: 10 }).borderRadius(15)
              .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.showLegion = true; })
          }
          if (this.hasFleetHerdr()) {
            Button($r('app.string.archive_title'))
              .fontSize(this.fs(Tokens.textCaption)).height(30)
              .padding({ left: 10, right: 10 }).borderRadius(15)
              .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.archiveHostScope = ''; this.showArchive = true; })
            if (this.snapshot.workspaces.length > 0) {
              Button(this.creatingWorkspaceID.length > 0
                ? (this.createProgress.length > 0 ? this.createProgress : 'Opening…') : '+ New Tab')
                .fontSize(this.fs(Tokens.textCaption)).height(30)
                .padding({ left: 10, right: 10 }).borderRadius(15)
                .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
                .enabled(this.creatingWorkspaceID.length === 0)
                .onClick(() => { this.chooseNewTabWorkspace(); })
            }
            Button(this.label('New Workspace', '新建工作区'))
              .fontSize(this.fs(Tokens.textCaption)).height(30)
              .padding({ left: 10, right: 10 }).borderRadius(15)
              .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.openWorkspaceScreen('new'); })
            if (this.reorderingChats) {
              Button(this.label('Done', '完成'))
                .fontSize(this.fs(Tokens.textCaption)).height(30)
                .padding({ left: 10, right: 10 }).borderRadius(15)
                .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
                .onClick(() => { this.reorderingChats = false; this.draggingTabID = ''; })
            } else if (this.snapshot.tabs.length > 1) {
              Button(this.label('Reorder Chats', '调整聊天顺序'))
                .fontSize(this.fs(Tokens.textCaption)).height(30)
                .padding({ left: 10, right: 10 }).borderRadius(15)
                .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
                .onClick(() => { this.beginReorderingChats(); })
            }
            Button(this.byWorkspace ? 'Sections' : 'Spaces')
              .fontSize(this.fs(Tokens.textCaption))
              .height(30)
              .padding({ left: 10, right: 10 })
              .borderRadius(15)
              .fontColor(this.byWorkspace ? this.fg() : this.secondary())
              .backgroundColor(this.byWorkspace ? (this.dark() ? Palette.pillDark : Palette.pill) : Color.Transparent)
              .onClick(() => {
                this.byWorkspace = !this.byWorkspace;
              })
            Button(this.sort === AgentSort.Status ? 'Needs You First' : 'As on Computer')
              .fontSize(this.fs(Tokens.textCaption))
              .height(30)
              .padding({ left: 10, right: 10 })
              .borderRadius(15)
              .fontColor(this.secondary())
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => {
                this.sort = this.sort === AgentSort.Status ? AgentSort.Herdr : AgentSort.Status;
                this.rebuildOrder();
              })
          }
        }
        .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd })
      }
      .width('100%').height(38).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      if (this.hasFleetHerdr()) {
        this.workspaceBar()
      }
    }
  }

  /** A visible, one-tap workspace filter, matching iOS's inline WorkspaceBar. */
  @Builder
  private workspaceBar() {
    if (this.snapshot.workspaces.length > 1) {
      Scroll() {
        Row({ space: 8 }) {
          this.workspaceChip('All', '')
          ForEach(this.snapshot.workspaces, (workspace: HerdrWorkspace) => {
            this.workspaceChip(workspace.label, workspace.id)
          }, (workspace: HerdrWorkspace) => workspace.id)
        }
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 1, bottom: 7 })
      }
      .width('100%').height(42).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    }
  }

  @Builder
  private workspaceChip(title: string, id: string) {
    Button(title)
      .fontSize(this.fs(Tokens.textCaption))
      .fontWeight(this.workspaceSelected(id) ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.workspaceSelected(id) ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.fg())
      .height(30)
      .padding({ left: 13, right: 13 })
      .borderRadius(16)
      .backgroundColor(this.workspaceSelected(id)
        ? (this.dark() ? Palette.primaryDark : Palette.primary)
        : (this.dark() ? Palette.pillDark : Palette.pill))
      .onClick(() => {
        this.selectedWorkspace = id;
      })
  }

  private workspaceSelected(id: string): boolean {
    return this.selectedWorkspace === id;
  }

  private headerTitle(): string {
    if (this.openPane.length > 0) {
      const pane = this.snapshot.pane(this.openPane);
      if (pane !== undefined) {
        return this.snapshot.name(pane);
      }
      return 'Chat';
    }
    if (this.detail !== undefined) {
      return this.detail.description.length > 0 ? this.detail.description : 'Task';
    }
    if (this.hasFleetHerdr()) {
      return 'Agents';
    }
    return 'Agents';
  }

  /** The herdr Agents home. */
  @Builder
  private herdrBody() {
    if (!this.fleetOnline()) {
      Column({ space: 8 }) {
        Text('herdr is offline on your computer')
          .fontSize(this.fs(Tokens.textBody))
          .fontColor(this.fg())
        Text(this.herdr?.offlineReason !== undefined && this.herdr.offlineReason.length > 0
          ? this.herdr.offlineReason : 'Start herdr on your computer, then come back.')
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
    } else if (!this.sawSnapshot && this.snapshot.workspaces.length === 0 && this.snapshot.panes.length === 0) {
      Column() {
        LoadingProgress()
          .width(28)
          .height(28)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.byWorkspace) {
      if (this.visibleGroups().length === 0 && this.visibleOrder().later.length === 0 && this.visibleOrder().done.length === 0) {
        Column({ space: 4 }) {
          Text(this.selectedWorkspace.length > 0 ? 'No agents in this space' : 'No agents yet')
            .fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
          Text(this.selectedWorkspace.length > 0
            ? 'Choose All to see agents in every space.'
            : 'Start an agent in herdr on your computer and it shows here.')
            .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
      } else {
        List() {
          if (this.reorderingChats) {
            ForEach(this.reorderGroups(), (group: WorkspaceGroup) => {
              ListItemGroup({ header: this.workspaceHeader(group.workspace) }) {
                ForEach(group.tabs, (tab: HerdrTab, index: number) => {
                  ListItem() { this.reorderTabRowView(tab) }
                    .onDragStart(() => { this.draggingTabID = tab.id; })
                    .onDrop(() => { this.dropTab(group.workspace, index); return true; })
                }, (tab: HerdrTab) => `reorder-${group.workspace.id}-${tab.id}`)
              }
            }, (group: WorkspaceGroup) => `reorder-group-${group.workspace.id}`)
          } else {
            ForEach(this.visibleGroups(), (group: WorkspaceGroup) => {
              ListItemGroup({ header: this.workspaceHeader(group.workspace) }) {
                ForEach(group.tabs, (tab: HerdrTab) => {
                  ListItem() {
                    this.tabRow(tab, this.tabWorking(tab))
                  }
                }, (tab: HerdrTab) => `ws-${group.workspace.id}-${tab.id}`)
              }
            }, (group: WorkspaceGroup) => `group-${group.workspace.id}`)
            this.laterDoneSections()
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    } else {
      List() {
        if (this.visibleOrder().needsYou.length > 0) {
          ListItemGroup({ header: this.section('Needs You') }) {
            ForEach(this.visibleOrder().needsYou, (row: NeedsYouRow) => {
              ListItem() {
                this.needsYouRow(row)
              }
            }, (row: NeedsYouRow) => `needs-${row.tab.id}-${row.pane.id}`)
          }
        }
        if (this.visibleOrder().pinned.length > 0) {
          ListItemGroup({ header: this.section('Pinned') }) {
            ForEach(this.visibleOrder().pinned, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, this.tabWorking(tab))
              }
            }, (tab: HerdrTab) => `pinned-${tab.id}`)
          }
        }
        if (this.visibleOrder().working.length > 0) {
          ListItemGroup({ header: this.section('Working') }) {
            ForEach(this.visibleOrder().working, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, true)
              }
            }, (tab: HerdrTab) => `working-${tab.id}`)
          }
        }
        if (this.visibleOrder().settled.length > 0) {
          ListItemGroup({ header: this.section('Settled') }) {
            ForEach(this.visibleOrder().settled, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, false)
              }
            }, (tab: HerdrTab) => `settled-${tab.id}`)
          }
        }
        this.laterDoneSections()
        if (this.visibleOrder().needsYou.length === 0 && this.visibleOrder().pinned.length === 0 &&
          this.visibleOrder().working.length === 0 && this.visibleOrder().settled.length === 0 &&
          this.visibleOrder().later.length === 0 && this.visibleOrder().done.length === 0) {
          ListItem() {
            Column({ space: 4 }) {
              Text(this.selectedWorkspace.length > 0 ? 'No agents in this space' : 'No agents yet')
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.fg())
              Text(this.selectedWorkspace.length > 0
                ? 'Choose All to see agents in every space.'
                : 'Start an agent in herdr on your computer and it shows here.')
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.secondary())
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 40, left: Tokens.spaceLg, right: Tokens.spaceLg })
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  private embeddedNewTabAction() {
    if (this.embeddedInHome && this.openPane.length === 0 && this.detail === undefined &&
      this.workspaceScreen.length === 0 && !this.showBoards && !this.showArchive && !this.showLead && !this.showLegion) {
      Row() {
        AgentGamePicker({ dark: this.dark(), onPick: (key: string) => this.openGame(key) })
        if (this.herdrOnline) {
          Button(this.label('New Workspace', '新建工作区'))
            .fontSize(this.fs(Tokens.textCaption)).height(32).borderRadius(16)
            .padding({ left: 12, right: 12 })
            .fontColor(this.secondary()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .onClick(() => { this.openWorkspaceScreen('new'); })
          Blank()
          if (this.snapshot.workspaces.length > 0) {
            Button(this.creatingWorkspaceID.length > 0
              ? (this.createProgress.length > 0 ? this.createProgress : 'Opening…') : '+ New Tab')
              .fontSize(this.fs(Tokens.textCaption)).height(32).borderRadius(16)
              .padding({ left: 12, right: 12 })
              .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .enabled(this.creatingWorkspaceID.length === 0)
              .onClick(() => { this.chooseNewTabWorkspace(); })
          }
          if (this.reorderingChats) {
            Button(this.label('Done', '完成')).fontSize(this.fs(Tokens.textCaption)).height(32).borderRadius(16)
              .padding({ left: 12, right: 12 }).fontColor(this.fg())
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.reorderingChats = false; this.draggingTabID = ''; })
          } else if (this.snapshot.tabs.length > 1) {
            Button(this.label('Reorder', '排序')).fontSize(this.fs(Tokens.textCaption)).height(32).borderRadius(16)
              .padding({ left: 12, right: 12 }).fontColor(this.secondary())
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .onClick(() => { this.beginReorderingChats(); })
          }
        }
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
    }
  }

  private visibleGroups(): WorkspaceGroup[] {
    const groups = this.selectedWorkspace.length === 0
      ? this.groups
      : this.groups.filter((group: WorkspaceGroup) => group.workspace.id === this.selectedWorkspace);
    const out: WorkspaceGroup[] = [];
    for (const group of groups) {
      const tabs = group.tabs.filter((tab: HerdrTab) => this.nestedParent(tab.id).length === 0);
      if (tabs.length > 0) out.push(new WorkspaceGroup(group.workspace, tabs));
    }
    return out;
  }

  private visibleOrder(): HomeOrder {
    const isNested = (tab: HerdrTab): boolean => this.nestedParent(tab.id).length > 0;
    if (this.selectedWorkspace.length === 0) {
      return new HomeOrder(
        this.order.needsYou.filter((row: NeedsYouRow) => !isNested(row.tab)),
        this.order.pinned.filter((tab: HerdrTab) => !isNested(tab)),
        this.order.working.filter((tab: HerdrTab) => !isNested(tab)),
        this.order.settled.filter((tab: HerdrTab) => !isNested(tab)),
        this.order.later.filter((tab: HerdrTab) => !isNested(tab)),
        this.order.done.filter((tab: HerdrTab) => !isNested(tab))
      );
    }
    return new HomeOrder(
      this.order.needsYou.filter((row: NeedsYouRow) => row.pane.workspaceID === this.selectedWorkspace && !isNested(row.tab)),
      this.order.pinned.filter((tab: HerdrTab) => tab.workspaceID === this.selectedWorkspace && !isNested(tab)),
      this.order.working.filter((tab: HerdrTab) => tab.workspaceID === this.selectedWorkspace && !isNested(tab)),
      this.order.settled.filter((tab: HerdrTab) => tab.workspaceID === this.selectedWorkspace && !isNested(tab)),
      this.order.later.filter((tab: HerdrTab) => tab.workspaceID === this.selectedWorkspace && !isNested(tab)),
      this.order.done.filter((tab: HerdrTab) => tab.workspaceID === this.selectedWorkspace && !isNested(tab))
    );
  }

  private nestedParent(tabID: string): string {
    return this.homeSwarmUnder.get(tabID) ?? '';
  }

  private nestedChildren(parentID: string): HerdrTab[] {
    return this.snapshot.tabs.filter((tab: HerdrTab) => this.nestedParent(tab.id) === parentID);
  }

  private kidsOf(home: HerdrTab): HerdrTab[] {
    const out: HerdrTab[] = [];
    for (const tab of this.snapshot.tabs) {
      let parent = this.nestedParent(tab.id);
      while (parent.length > 0 && parent !== home.id) parent = this.nestedParent(parent);
      if (parent === home.id) out.push(tab);
    }
    return out;
  }

  private kidTree(parentID: string): AgentKidTree {
    const home = this.snapshot.tab(parentID);
    const kids = home === undefined ? [] : this.kidsOf(home);
    const parents = new Map<string, string>();
    for (const kid of kids) {
      const parent = this.nestedParent(kid.id);
      if (parent.length > 0) parents.set(kid.id, parent);
    }
    return new AgentKidTree(parentID, kids.map((kid: HerdrTab) => kid.id), parents,
      (id: string) => {
        const tab = this.snapshot.tab(id);
        return tab !== undefined && !AgentAttention.isWorking(tab, this.snapshot, this.homeSwarmUnder);
      }, (id: string) => id === this.openPane);
  }

  private nestedLines(parentID: string): AgentKidTreeLine[] {
    return this.kidTree(parentID).lines(new Set<string>(this.kidTreeFolded), new Set<string>());
  }

  private hasKidFold(parentID: string): boolean {
    return this.nestedChildren(parentID).length > 0;
  }

  private kidFoldLabel(parentID: string): string {
    const folded = this.kidTreeFolded.indexOf(parentID) >= 0;
    return folded ? `Show ${this.nestedChildren(parentID).length} agents` : 'Fold agents';
  }

  private toggleKidFold(parentID: string): void {
    const index = this.kidTreeFolded.indexOf(parentID);
    this.kidTreeFolded = index >= 0
      ? this.kidTreeFolded.filter((id: string) => id !== parentID)
      : this.kidTreeFolded.concat([parentID]);
  }

  private tabWorking(tab: HerdrTab): boolean {
    return AgentAttention.isWorking(tab, this.snapshot, this.homeSwarmUnder);
  }

  /** Tabs moved out of the main sections: Later first, then Done. */
  @Builder
  private laterDoneSections() {
    if (this.visibleOrder().later.length > 0) {
      ListItemGroup({ header: this.foldableSection($r('app.string.agent_later'), this.visibleOrder().later.length, this.laterFolded,
        () => { this.toggleLaterFolded(); }) }) {
        if (!this.laterFolded) {
          ForEach(this.visibleOrder().later, (tab: HerdrTab) => {
            ListItem() {
              this.tabRow(tab, this.tabWorking(tab))
            }
          }, (tab: HerdrTab) => `later-${tab.id}`)
        }
      }
    }
    if (this.visibleOrder().done.length > 0) {
      ListItemGroup({ header: this.foldableSection($r('app.string.agent_done'), this.visibleOrder().done.length, this.doneFolded,
        () => { this.toggleDoneFolded(); }) }) {
        if (!this.doneFolded) {
          ForEach(this.visibleOrder().done, (tab: HerdrTab) => {
            ListItem() {
              this.tabRow(tab, this.tabWorking(tab))
            }
          }, (tab: HerdrTab) => `done-${tab.id}`)
        }
      }
    }
  }

  @Builder
  private foldableSection(title: ResourceStr, count: number, folded: boolean, onToggle: () => void) {
    Row({ space: Tokens.spaceXs }) {
      Text(title)
        .fontSize(this.fs(Tokens.textCaption + 1))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.secondary())
        .layoutWeight(1)
      Text(`${count}`)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
      Text(folded ? '›' : '⌄')
        .fontSize(this.fs(Tokens.textCaption + 2))
        .fontColor(this.secondary())
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
    .onClick(onToggle)
  }

  /** One Needs You row: the tab, the pane that asked, and its status. */
  @Builder
  private needsYouRow(row: NeedsYouRow) {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        AgentStatusPulseDot({ color: this.secondary() })
        Text(this.tabTitle(row.tab))
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      Text(this.subtitleForPane(row.pane))
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .onClick(() => {
      this.setOpenPane(row.pane.id);
    })
    if (this.hasKidFold(row.tab.id)) {
      Button(this.kidFoldLabel(row.tab.id))
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .height(24)
        .backgroundColor(Color.Transparent)
        .onClick(() => { this.toggleKidFold(row.tab.id); })
      ForEach(this.nestedLines(row.tab.id), (line: AgentKidTreeLine) => {
        this.nestedTabRowLine(line)
      }, (line: AgentKidTreeLine) => `needs-tree-${row.tab.id}-${line.id}`)
    }
  }

  /** One chat row: its title, agent and status, and where it runs. */
  @Builder
  private tabRow(tab: HerdrTab, working: boolean) {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        if (working) {
          AgentWorkingIndicator({ sideLength: 14, color: this.secondary() })
        } else {
          this.statusDot()
        }
        Text(this.tabTitle(tab))
          .fontSize(this.fs(Tokens.textBody))
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.tabAgents(tab).length > 0) {
          Text(this.tabAgents(tab))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .maxLines(1)
        }
        if (this.prForTab(tab) !== undefined) {
          this.prBadge(this.prForTab(tab))
        }
        if (this.unreadDonePane(tab) !== undefined && !this.herdrFleet().isDone(tab.id)) {
          Text('●')
            .fontSize(9)
            .fontColor(this.dark() ? '#7fd18b' : '#2f9e44')
            .accessibilityText($r('app.string.agent_done_unread'))
        }
        if (this.herdrFleet().isMutedTab(tab) === true) {
          Text($r('app.string.agent_muted'))
            .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
        }
        Button('⋯').fontSize(18).width(32).height(30).fontColor(this.secondary())
          .backgroundColor(Color.Transparent).accessibilityText('Tab options')
          .bindMenu(this.tabMenu(tab))
      }
      .width('100%')
      Row({ space: 6 }) {
        Text(this.tabSubtitle(tab))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.laterTime(tab).length > 0) {
          Text($r('app.string.agent_later_until'))
            .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
          Text(this.laterTime(tab))
            .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
        }
      }
      .width('100%')
      this.landedMark(this.landedForTab(tab))
      if (this.hasKidFold(tab.id)) {
        Button(this.kidFoldLabel(tab.id))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .height(24)
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.toggleKidFold(tab.id); })
      }
      ForEach(this.nestedLines(tab.id), (line: AgentKidTreeLine) => {
        this.nestedTabRowLine(line)
      }, (line: AgentKidTreeLine) => `swarm-child-${line.id}`)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .onClick(() => {
      this.openTab(tab);
    })
  }

  @Builder
  private nestedTabRowView(tab: HerdrTab) {
    Button() {
      Row({ space: Tokens.spaceXs }) {
        Text('↳').fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
        if (AgentAttention.isWorking(tab, this.snapshot)) {
          AgentWorkingIndicator({ sideLength: 12, color: this.secondary() })
        } else {
          Text('●').fontSize(9).fontColor(this.nestedPane(tab) !== undefined ? this.nestedStatusColor(this.nestedPane(tab)) : this.secondary())
            .accessibilityText(this.nestedPane(tab) !== undefined ? this.nestedStatusLabel(this.nestedPane(tab)) : this.label('Idle', '空闲'))
        }
        Text(this.tabTitle(tab)).fontSize(this.fs(Tokens.textCaption)).fontColor(this.fg())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text(this.tabAgents(tab)).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.nestedPane(tab) !== undefined && !AgentAttention.isWorking(tab, this.snapshot)) {
          Text(this.nestedStatusText(tab)).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.unreadDonePane(tab) !== undefined && !this.herdrFleet().isDone(tab.id)) {
          Text('●').fontSize(9).fontColor(this.dark() ? '#7fd18b' : '#2f9e44')
            .accessibilityText($r('app.string.agent_done_unread'))
        }
      }.width('100%').padding({ left: 22, right: 2, top: 4, bottom: 4 })
    }
    .width('100%').height(30).backgroundColor(Color.Transparent)
    .onClick(() => { this.openTab(tab); })
  }

  private kidTreeTab(line: AgentKidTreeLine): HerdrTab | undefined {
    return this.snapshot.tab(line.id);
  }

  @Builder
  private nestedTabRowLine(line: AgentKidTreeLine) {
    if (line.finished) {
      Text(`+${line.total}`)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .padding({ left: 22, top: 4, bottom: 4 })
    } else if (this.kidTreeTab(line) !== undefined) {
      Row() {
        this.nestedTabRowView(this.kidTreeTab(line) as HerdrTab)
      }
      .padding({ left: Math.min(line.step - 1, AgentKidTree.maxStep - 1) * 14 })
    }
  }

  private nestedStatusText(tab: HerdrTab): string {
    const pane = this.nestedPane(tab);
    return pane === undefined ? this.secondary() : this.nestedStatusLabel(pane);
  }

  private nestedPane(tab: HerdrTab): HerdrPane | undefined {
    const lead = this.snapshot.leadPane(tab);
    return lead ?? this.snapshot.panesOf(tab)[0];
  }

  private nestedStatusColor(pane: HerdrPane): string {
    if (pane.exited()) return this.dark() ? '#f6a35c' : '#d9822b';
    switch (pane.agentStatus) {
      case AgentStatus.Blocked: return this.dark() ? '#f6a35c' : '#d9822b';
      case AgentStatus.Working: return this.dark() ? '#6fb8ff' : '#2f7fd6';
      case AgentStatus.Done: return this.dark() ? '#7fd18b' : '#2f9e44';
      default: return this.secondary();
    }
  }

  private nestedStatusLabel(pane: HerdrPane): string {
    switch (AgentStatusView.label(pane)) {
      case 'gone': return this.label('gone', '已退出');
      case 'shell': return this.label('shell', '终端');
      case 'needs you': return this.label('needs you', '需要你');
      case 'working': return this.label('working', '进行中');
      case 'done': return this.label('done', '已完成');
      default: return this.label('idle', '空闲');
    }
  }

  @Builder
  private tabMenu(tab: HerdrTab) {
    Menu() {
      MenuItem({ content: 'Rename Tab' }).onClick(() => { this.beginRenameTab(tab); })
      if (this.herdrFleet().isDone(tab.id) || this.isLater(tab)) {
        MenuItem({ content: $r('app.string.agent_back_to_list') }).onClick(() => { this.backToList(tab); })
      }
      if (this.canMarkDone(tab)) {
        MenuItem({ content: $r('app.string.agent_done') }).onClick(() => { this.setDone(tab, true); })
      }
      if (this.clientForWorkspace(tab.workspaceID) !== undefined) {
        MenuItem({ content: 'New Terminal' }) {
          MenuItem({ content: 'Split Right' }).onClick(() => { this.splitTerminal(tab, TerminalSide.Right); })
          MenuItem({ content: 'Split Down' }).onClick(() => { this.splitTerminal(tab, TerminalSide.Down); })
        }
        if (this.isPlainTab(tab)) {
          MenuItem({ content: 'Close Terminal' }).onClick(() => { this.closeTerminalTab(tab); })
        }
        MenuItem({ content: $r('app.string.agent_later_one_hour') })
          .onClick(() => { this.setLater(tab, Date.now() + 60 * 60 * 1000); })
        if (this.eveningLaterTime() !== undefined) {
          MenuItem({ content: $r('app.string.agent_later_evening') }).onClick(() => { this.setLaterEvening(tab); })
        }
        MenuItem({ content: $r('app.string.agent_later_tomorrow') })
          .onClick(() => { this.setLater(tab, this.tomorrowLaterTime()); })
      }
      if (this.herdrFleet().isMutedTab(tab) === true) {
        MenuItem({ content: $r('app.string.agent_unmute_tab') }).onClick(() => { this.muteTab(tab, false); })
      } else if (this.herdrFleet().isMutedTab(tab) === false) {
        MenuItem({ content: $r('app.string.agent_mute_tab') }).onClick(() => { this.muteTab(tab, true); })
      }
      if (this.archiveablePane(tab) !== undefined) {
        MenuItem({ content: $r('app.string.archive_chat') }).onClick(() => { this.archiveTab(tab); })
      }
      if (this.prForTab(tab) !== undefined && this.prPaneForTab(tab) !== undefined) {
        MenuItem({ content: `Open Pull Request #${(this.prForTab(tab) as HerdrPR).number}` })
          .onClick(() => { this.openPR(this.prForTab(tab) as HerdrPR); })
        if ((this.prForTab(tab) as HerdrPR).failing() && (this.prPaneForTab(tab) as HerdrPane).agentPresent) {
          MenuItem({ content: 'Fix CI' })
            .onClick(() => { this.fixCI(this.prForTab(tab) as HerdrPR, this.prPaneForTab(tab) as HerdrPane); })
        }
        if ((this.prForTab(tab) as HerdrPR).canMerge()) {
          MenuItem({ content: 'Merge Pull Request…' })
            .onClick(() => { this.beginMerge(this.prForTab(tab) as HerdrPR, this.prPaneForTab(tab) as HerdrPane); })
        }
      }
      MenuItem({ content: 'Close Tab' }).onClick(() => { this.confirmCloseTab(tab); })
    }
  }

  private canMarkDone(tab: HerdrTab): boolean {
    const fleet = this.herdrFleet();
    if (!fleet.keepsDone(tab.id) || fleet.isDone(tab.id)) return false;
    for (const pane of this.snapshot.panesOf(tab)) {
      if (pane.agentPresent && (pane.agentStatus === AgentStatus.Blocked ||
        (!pane.sleeping && pane.agentStatus === AgentStatus.Working))) return false;
    }
    return true;
  }

  private eveningLaterTime(): number | undefined {
    const evening = new Date();
    evening.setHours(20, 0, 0, 0);
    return evening.getTime() - Date.now() > 2 * 60 * 60 * 1000 ? evening.getTime() : undefined;
  }

  private setLaterEvening(tab: HerdrTab): void {
    const evening = this.eveningLaterTime();
    if (evening !== undefined) this.setLater(tab, evening);
  }

  private tomorrowLaterTime(): number {
    const morning = new Date();
    morning.setDate(morning.getDate() + 1);
    morning.setHours(9, 0, 0, 0);
    return morning.getTime();
  }

  private async setLater(tab: HerdrTab, until?: number): Promise<void> {
    const client = this.clientForPane(tab.id);
    if (client === undefined) return;
    try {
      if (client.laterTabs !== undefined) {
        await this.herdrFleet().setLater(tab.id, until);
      } else {
        const active = this.herdrClient();
        if (active !== undefined) await this.loadLocalLater(active);
        if (client.laterTabs !== undefined) {
          await this.herdrFleet().setLater(tab.id, until);
        } else {
          this.setLocalLaterForFleetTab(tab.id, until);
        }
      }
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private async setDone(tab: HerdrTab, done: boolean): Promise<void> {
    if (this.clientForPane(tab.id) === undefined) return;
    try {
      await this.herdrFleet().setDone(tab.id, done);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private backToList(tab: HerdrTab): void {
    if (this.herdrFleet().isDone(tab.id)) {
      this.setDone(tab, false);
    } else if (this.isLater(tab)) {
      this.setLater(tab);
    }
  }

  private unreadDonePane(tab: HerdrTab): HerdrPane | undefined {
    return AgentAttention.unreadDoneForTab(tab, this.snapshot, this.readDone);
  }

  private landedForTab(tab: HerdrTab): HerdrLanded | undefined {
    return this.herdrFleet().landedForTab(tab, this.snapshot);
  }

  private prForTab(tab: HerdrTab): HerdrPR | undefined {
    return this.herdrFleet().prForTab(tab, this.snapshot);
  }

  private prPaneForTab(tab: HerdrTab): HerdrPane | undefined {
    return this.herdrFleet().prPaneForTab(tab, this.snapshot);
  }

  private prTint(pr: HerdrPR): string {
    if (pr.state === HerdrPrState.Merged) return this.dark() ? '#b9a6ff' : '#7c5cff';
    if (pr.state === HerdrPrState.Closed) return this.secondary();
    if (pr.draft) return this.secondary();
    if (pr.checks === HerdrPrChecks.Failure) return this.dark() ? Palette.destructiveDark : Palette.destructive;
    if (pr.checks === HerdrPrChecks.Pending) return this.dark() ? '#f6a35c' : '#d9822b';
    return this.dark() ? '#7fd18b' : '#2f9e44';
  }

  private prLabel(pr: HerdrPR): string {
    if (pr.state === HerdrPrState.Merged) return `Pull request ${pr.number}, merged`;
    if (pr.state === HerdrPrState.Closed) return `Pull request ${pr.number}, closed`;
    if (pr.draft) return `Pull request ${pr.number}, draft`;
    if (pr.checks === HerdrPrChecks.Failure) return `Pull request ${pr.number}, checks failing`;
    if (pr.checks === HerdrPrChecks.Pending) return `Pull request ${pr.number}, checks running`;
    return `Pull request ${pr.number}`;
  }

  @Builder
  private prBadge(pr: HerdrPR | undefined) {
    if (pr !== undefined) {
      Text(`#${pr.number}`)
        .fontSize(this.fs(Tokens.textCaption)).fontWeight(FontWeight.Medium)
        .fontColor(this.prTint(pr)).maxLines(1)
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .backgroundColor(this.dark() ? 'rgba(255,255,255,0.06)' : 'rgba(0,0,0,0.06)')
        .borderRadius(10)
        .accessibilityText(this.prLabel(pr))
    }
  }

  private openPR(pr: HerdrPR): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    openSystemBrowser(context, pr.url).catch(() => {});
  }

  private async fixCI(pr: HerdrPR, pane: HerdrPane): Promise<void> {
    try {
      await this.herdrFleet().prompt(pane.id, HerdrClient.fixCIPrompt(pr));
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private beginMerge(pr: HerdrPR, pane: HerdrPane): void {
    this.mergingPR = pr;
    this.mergePaneID = pane.id;
    this.mergeError = '';
    this.merging = false;
  }

  private cancelMerge(): void {
    if (this.merging) return;
    this.mergingPR = undefined;
    this.mergePaneID = '';
    this.mergeError = '';
  }

  private async confirmMerge(): Promise<void> {
    const pr = this.mergingPR;
    if (this.clientForPane(this.mergePaneID) === undefined || pr === undefined || this.merging) return;
    this.merging = true;
    this.mergeError = '';
    try {
      await this.herdrFleet().mergePR(pr, this.mergePaneID);
      this.mergingPR = undefined;
      this.mergePaneID = '';
    } catch (error) {
      this.mergeError = (error as Error).message;
    } finally {
      this.merging = false;
    }
  }

  @Builder
  private mergeSurface() {
    Column({ space: Tokens.spaceMd }) {
      Row({ space: Tokens.spaceSm }) {
        Button('Cancel').fontSize(this.fs(Tokens.textBody)).height(40)
          .enabled(!this.merging).onClick(() => { this.cancelMerge(); })
        Text(`Merge pull request #${this.mergingPR?.number ?? 0}?`)
          .fontSize(this.fs(Tokens.textTitle)).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .layoutWeight(1)
        Button(this.merging ? 'Merging…' : 'Merge').fontSize(this.fs(Tokens.textBody)).height(40)
          .enabled(!this.merging).onClick(() => { this.confirmMerge(); })
      }.width('100%')
      if (this.mergingPR !== undefined) {
        Text(this.mergingPR.title).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
        Text(`${this.mergingPR.branch} → ${this.mergingPR.base}`)
          .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
      }
      if (this.mergeError.length > 0) {
        Text(`Couldn't merge`).fontSize(this.fs(Tokens.textBody)).fontWeight(FontWeight.Medium)
          .fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive)
        Text(this.mergeError).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
      }
      Blank()
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .padding(Tokens.spaceMd)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private landedMark(landed: HerdrLanded | undefined) {
    if (landed !== undefined && landed.state === 'dirty') {
      Text($r('app.string.agent_landed_dirty'))
        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.dark() ? '#f6a35c' : '#d9822b')
        .maxLines(1).width('100%').padding({ left: Tokens.spaceLg, right: Tokens.spaceMd })
    } else if (landed !== undefined && landed.state === 'ahead') {
      Text($r('app.string.agent_landed_ahead'))
        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.dark() ? '#f6a35c' : '#d9822b')
        .maxLines(1).width('100%').padding({ left: Tokens.spaceLg, right: Tokens.spaceMd })
    } else if (landed !== undefined) {
      Text($r('app.string.agent_landed_clean'))
        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
        .maxLines(1).width('100%').padding({ left: Tokens.spaceLg, right: Tokens.spaceMd })
    }
  }

  private archiveablePane(tab: HerdrTab): HerdrPane | undefined {
    for (const pane of this.snapshot.panesOf(tab)) {
      if (pane.agent === 'claude' || pane.agent === 'codex' || pane.agent === 'pi' ||
        pane.agent === 'omp' || pane.agent === 'agy') {
        return pane;
      }
    }
    return undefined;
  }

  private async archiveTab(tab: HerdrTab): Promise<void> {
    const pane = this.archiveablePane(tab);
    if (this.clientForPane(tab.id) === undefined || pane === undefined) return;
    try {
      await this.herdrFleet().archivePane(pane.id);
      if (this.openPane.length > 0 && this.snapshot.pane(this.openPane)?.tabID === tab.id) {
        this.setOpenPane('');
      }
      this.archiveHostScope = HerdrScope.split(tab.id).scope ?? '';
      this.showArchive = true;
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private async muteTab(tab: HerdrTab, muted: boolean): Promise<void> {
    if (this.clientForPane(tab.id) === undefined) return;
    try {
      await this.herdrFleet().setMutedTab(tab, muted);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private async muteWorkspace(workspace: HerdrWorkspace, muted: boolean): Promise<void> {
    if (this.clientForWorkspace(workspace.id) === undefined) return;
    try {
      await this.herdrFleet().setMutedWorkspace(workspace, muted);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  @Builder
  private renameSurface() {
    Column({ space: Tokens.spaceMd }) {
      Row({ space: Tokens.spaceSm }) {
        Button('Cancel').fontSize(this.fs(Tokens.textBody)).height(40)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .enabled(!this.renameBusy).onClick(() => { this.cancelRename(); })
        Text(this.renameTabTarget !== undefined ? 'Rename Tab' : 'Rename Workspace')
          .fontSize(this.fs(Tokens.textTitle)).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).textAlign(TextAlign.Center)
        Button(this.renameBusy ? 'Saving…' : 'Save').fontSize(this.fs(Tokens.textBody)).height(40)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.renameBusy && this.renameDraft.trim().length > 0)
          .onClick(() => { this.saveRename(); })
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })
      TextInput({ text: this.renameDraft, placeholder: 'Name' })
        .fontSize(this.fs(Tokens.textBody)).height(48).width('100%')
        .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
        .enabled(!this.renameBusy).onChange((value: string) => { this.renameDraft = value; })
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      if (this.managementError.length > 0) {
        Text(this.managementError).fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive)
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Blank()
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private beginRenameTab(tab: HerdrTab): void {
    this.renameWorkspaceTarget = undefined;
    this.renameTabTarget = tab;
    this.renameDraft = tab.isNamed() ? tab.label : '';
    this.managementError = '';
  }

  private beginRenameWorkspace(workspace: HerdrWorkspace): void {
    this.renameTabTarget = undefined;
    this.renameWorkspaceTarget = workspace;
    this.renameDraft = workspace.label;
    this.managementError = '';
  }

  private cancelRename(): void {
    if (this.renameBusy) return;
    this.renameTabTarget = undefined;
    this.renameWorkspaceTarget = undefined;
    this.managementError = '';
  }

  private async saveRename(): Promise<void> {
    const fleet = this.herdrFleet();
    const label = this.renameDraft.trim();
    if (label.length === 0 || this.renameBusy) return;
    this.renameBusy = true;
    this.managementError = '';
    try {
      if (this.renameTabTarget !== undefined) {
        await fleet.renameTab(this.renameTabTarget, label);
      } else if (this.renameWorkspaceTarget !== undefined) {
        await fleet.renameWorkspace(this.renameWorkspaceTarget, label);
      }
      this.renameTabTarget = undefined;
      this.renameWorkspaceTarget = undefined;
    } catch (error) {
      this.managementError = (error as Error).message;
    } finally {
      this.renameBusy = false;
    }
  }

  private chooseNewTabWorkspace(): void {
    if (this.snapshot.workspaces.length === 0) return;
    if (this.snapshot.workspaces.length === 1) {
      this.chooseNewTabInWorkspace(this.snapshot.workspaces[0]);
      return;
    }
    const sheets: SheetInfo[] = this.snapshot.workspaces.map((workspace: HerdrWorkspace): SheetInfo => ({
      title: workspace.title(),
      action: () => { this.chooseNewTabInWorkspace(workspace); }
    }));
    this.getUIContext().showActionSheet({
      title: 'New Tab', message: 'Choose a workspace', autoCancel: true,
      confirm: { value: 'Cancel', action: () => {} }, sheets: sheets
    });
  }

  private async chooseNewTabInWorkspace(workspace: HerdrWorkspace): Promise<void> {
    const client = this.clientForWorkspace(workspace.id);
    if (client === undefined) return;
    let installed: string[] = [];
    try {
      installed = await client.installedAgents();
    } catch (error) {
      this.showManagementError((error as Error).message);
      return;
    }
    const sheets: SheetInfo[] = installed.map((kind: string): SheetInfo => ({
      title: this.agentTitle(kind),
      action: () => { this.createTab(workspace, kind, workspace.worktreeOn()); }
    }));
    sheets.push({ title: 'Terminal', action: () => { this.createTab(workspace, '', workspace.worktreeOn()); } });
    if (workspace.gitRepo) {
      sheets.push({
        title: this.label(`Worktree: ${workspace.worktree.on ? 'On' : 'Off'}`, `Worktree：${workspace.worktree.on ? '开' : '关'}`),
        action: () => { this.toggleWorktree(workspace); }
      });
    }
    this.getUIContext().showActionSheet({
      title: this.label(`New Tab in ${workspace.title()}`, `在 ${workspace.title()} 中新建标签页`),
      message: '',
      autoCancel: true,
      confirm: { value: this.label('Cancel', '取消'), action: () => {} },
      sheets: sheets
    });
  }

  private agentTitle(kind: string): string {
    switch (kind) {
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
      default: return kind;
    }
  }

  private async toggleWorktree(workspace: HerdrWorkspace): Promise<void> {
    try {
      await this.herdrFleet().setWorktree(workspace, !workspace.worktree.on);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private async createTab(workspace: HerdrWorkspace, agentKind: string = '', worktree?: boolean): Promise<void> {
    const fleet = this.herdrFleet();
    if (this.clientForWorkspace(workspace.id) === undefined || this.creatingWorkspaceID.length > 0) return;
    if (agentKind.length > 0 && agentOpensInChat(agentKind)) {
      this.launchWorkspace = workspace;
      this.launchKind = agentKind;
      this.launchCwd = fleet.snapshot().workspaceFolder(workspace);
      this.launchWorktree = worktree ?? workspace.worktreeOn();
      return;
    }
    this.creatingWorkspaceID = workspace.id;
    this.createProgress = '';
    try {
      const paneID = await fleet.createTab(workspace, worktree, (step: string, detail: string) => {
        this.createProgress = this.worktreeProgressText(step, detail);
      });
      if (paneID !== undefined && paneID.length > 0) {
        if (agentKind.length > 0) {
          try {
            await fleet.startAgent(paneID, agentKind);
          } catch (error) {
            this.setOpenPane(paneID);
            this.showManagementError((error as Error).message);
            return;
          }
        }
        this.setOpenPane(paneID);
      } else {
        this.showManagementError('The computer did not return the new tab.');
      }
    } catch (error) {
      this.showManagementError((error as Error).message);
    } finally {
      this.creatingWorkspaceID = '';
      this.createProgress = '';
    }
  }

  private openWorkspaceScreen(mode: string, workspace?: HerdrWorkspace): void {
    this.workspaceTarget = workspace;
    this.workspaceScreen = mode;
  }

  private closeWorkspaceScreen(): void {
    this.workspaceScreen = '';
    this.workspaceTarget = undefined;
  }

  private beginReorderingChats(): void {
    this.sort = AgentSort.Herdr;
    this.byWorkspace = true;
    this.reorderingChats = true;
  }

  private label(en: string, zh: string): string {
    return i18n.System.getSystemLanguage().toLowerCase().startsWith('zh') ? zh : en;
  }

  private worktreeProgressText(step: string, detail: string): string {
    const value = detail.length > 0 ? ` ${detail}` : '';
    switch (step) {
      case 'repo': return this.label(`Checking repository${value}`, `正在检查仓库${value}`);
      case 'fetch': return this.label(`Pulling the latest from${value}`, `正在拉取${value}的最新内容`);
      case 'base': return this.label(`Starting from${value}`, `正在从${value}开始`);
      case 'dir': return this.label(`Creating folder${value}`, `正在创建文件夹${value}`);
      case 'branch': return this.label(`Checking out branch${value}`, `正在检出分支${value}`);
      case 'open': return this.label('Opening the tab', '正在打开标签页');
      case 'agent': return this.label(`Starting${value}`, `正在启动${value}`);
      case 'send': return this.label('Sending message', '正在发送消息');
      default: return value.trim().length > 0 ? value.trim() : this.label('Opening…', '正在打开…');
    }
  }

  private reorderGroups(): WorkspaceGroup[] {
    const groups: WorkspaceGroup[] = [];
    for (const workspace of this.snapshot.workspaces) {
      if (this.selectedWorkspace.length > 0 && workspace.id !== this.selectedWorkspace) continue;
      groups.push(new WorkspaceGroup(workspace, this.snapshot.tabsOf(workspace)));
    }
    return groups;
  }

  @Builder
  private reorderTabRowView(tab: HerdrTab) {
    Row({ space: Tokens.spaceSm }) {
      Text(this.tabTitle(tab)).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.tabAgents(tab).length > 0) {
        Text(this.tabAgents(tab)).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
      }
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(16).fontColor([this.secondary()])
    }
    .width('100%').height(52).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    .backgroundColor(this.draggingTabID === tab.id ? (this.dark() ? Palette.pillHoverDark : Palette.pillHover) : Color.Transparent)
  }

  private dropTab(workspace: HerdrWorkspace, to: number): void {
    const sourceID = this.draggingTabID;
    this.draggingTabID = '';
    if (sourceID.length === 0) return;
    const tabs = this.snapshot.tabsOf(workspace);
    const from = tabs.findIndex((tab: HerdrTab) => tab.id === sourceID);
    if (from < 0 || from === to) return;
    const insert = to > from ? to + 1 : to;
    const moved = tabs[from];
    if (moved === undefined) return;
    this.herdrFleet().moveTab(moved, insert).catch((error: Error) => { this.showManagementError(error.message); });
  }

  private confirmCloseTab(tab: HerdrTab): void {
    this.getUIContext().showAlertDialog({
      title: `Close “${this.snapshot.title(tab)}”?`,
      message: 'Everything running in this tab on your computer stops.',
      autoCancel: true,
      primaryButton: { value: 'Cancel', action: () => {} },
      secondaryButton: { value: 'Close Tab', action: () => { this.closeTab(tab); } }
    });
  }

  private async closeTab(tab: HerdrTab): Promise<void> {
    try {
      await this.herdrFleet().closeTab(tab);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private confirmCloseWorkspace(workspace: HerdrWorkspace): void {
    this.getUIContext().showAlertDialog({
      title: `Close “${workspace.title()}”?`,
      message: 'Every tab in this workspace closes, and their agents quit.',
      autoCancel: true,
      primaryButton: { value: 'Cancel', action: () => {} },
      secondaryButton: { value: 'Close Workspace', action: () => { this.closeWorkspace(workspace); } }
    });
  }

  private async closeWorkspace(workspace: HerdrWorkspace): Promise<void> {
    try {
      await this.herdrFleet().closeWorkspace(workspace);
    } catch (error) {
      this.showManagementError((error as Error).message);
    }
  }

  private showManagementError(message: string): void {
    this.getUIContext().showAlertDialog({ title: 'Could not update herdr', message: message, autoCancel: true,
      primaryButton: { value: 'OK', action: () => {} } });
  }

  private async loadReadDone(client: HerdrClient): Promise<void> {
    const host = client.localScopeKey();
    this.readDoneHost = host;
    this.localLaterHost = host;
    this.localLaterLoadedHost = '';
    this.localLaterUntil = new Map<string, number>();
    this.localLaterMigrated = false;
    this.readDoneByHost.set(host, new Set<string>());
    this.refreshReadDone();
    try {
      const store = await this.openReadStore();
      if (store === undefined || this.readDoneHost !== host) return;
      this.localLaterUntil = LocalHerdrLater.parse(String(this.readStoreValue(store, `later-local.${host}`, '{}')));
      this.localLaterMigrated = this.readStoreValue(store, `later-migrated.${host}`, false) === true;
      this.localLaterLoadedHost = host;
      this.laterFolded = this.readStoreValue(store, 'later.folded', false) === true;
      this.doneFolded = this.readStoreValue(store, 'done.folded', true) === true;
      const raw = this.readStoreValue(store, `read-done.${host}`, '[]');
      const saved: string[] = [];
      try {
        const parsed = JSON.parse(String(raw)) as Object;
        if (Array.isArray(parsed)) {
          for (const value of parsed as Object[]) {
            if (typeof value === 'string') saved.push(value as string);
          }
        }
      } catch (e) {
        // A corrupt local attention list is treated as empty.
      }
      if (this.readDoneHost === host && this.herdrClient() === client) {
        this.pruneLocalLater(client);
        const merged = this.readDoneByHost.get(host) ?? new Set<string>();
        for (const id of saved) merged.add(id);
        this.readDoneByHost.set(host, merged);
        this.refreshReadDone();
        this.pruneReadDone(client);
        this.markOpenPaneRead(client);
        this.rebuildOrder();
        this.migrateLocalLater(client);
      }
    } catch (e) {
      Logger.warn('could not load agent read state');
    }
  }

  private async loadPeerReadDone(client: HerdrClient): Promise<void> {
    const host = client.localScopeKey();
    this.readDoneByHost.set(host, this.readDoneByHost.get(host) ?? new Set<string>());
    const store = await this.openReadStore();
    if (!this.herdrFleet().members.some((member: HerdrFleetMember) => member.client === client)) return;
    if (store === undefined) return;
    const saved: string[] = [];
    try {
      const parsed = JSON.parse(String(this.readStoreValue(store, `read-done.${host}`, '[]'))) as Object;
      if (Array.isArray(parsed)) {
        for (const value of parsed as Object[]) if (typeof value === 'string') saved.push(value as string);
      }
    } catch (_) {}
    const merged = this.readDoneByHost.get(host) ?? new Set<string>();
    for (const id of saved) merged.add(id);
    this.readDoneByHost.set(host, merged);
    this.refreshReadDone();
    this.pruneReadDone(client);
    this.markOpenPaneRead(client);
    this.rebuildOrder();
  }

  private refreshReadDone(): void {
    const next = new Set<string>();
    for (const member of this.herdrFleet().members) {
      const host = member.client.localScopeKey();
      const ids = this.readDoneByHost.get(host);
      if (ids === undefined) continue;
      for (const id of ids) next.add(HerdrScope.scoped(id, member.scope));
    }
    this.readDone = next;
  }

  private readStoreValue(store: preferences.Preferences, key: string, fallback: preferences.ValueType): preferences.ValueType {
    try {
      return store.getSync(key, fallback);
    } catch (_) {
      return fallback;
    }
  }

  private async openReadStore(): Promise<preferences.Preferences | undefined> {
    if (this.readStore !== undefined) return this.readStore;
    try {
      const context = this.getUIContext().getHostContext() as common.Context;
      this.readStore = await preferences.getPreferences(context, { name: 'alma.herdr.attention' });
      return this.readStore;
    } catch (e) {
      Logger.warn('agent read state is unavailable');
      return undefined;
    }
  }

  private persistReadDone(host: string, ids: Set<string>): void {
    this.openReadStore().then(async (store: preferences.Preferences | undefined) => {
      if (store === undefined) return;
      try {
        const values: string[] = [];
        for (const id of ids) values.push(id);
        values.sort();
        await store.put(`read-done.${host}`, JSON.stringify(values));
        await store.flush();
      } catch (e) {
        Logger.warn('could not save agent read state');
      }
    }).catch(() => { Logger.warn('could not save agent read state'); });
  }

  private toggleLaterFolded(): void {
    this.laterFolded = !this.laterFolded;
    this.persistSectionFold('later.folded', this.laterFolded);
  }

  private toggleDoneFolded(): void {
    this.doneFolded = !this.doneFolded;
    this.persistSectionFold('done.folded', this.doneFolded);
  }

  private persistSectionFold(key: string, folded: boolean): void {
    this.openReadStore().then(async (store: preferences.Preferences | undefined) => {
      if (store === undefined) return;
      try {
        await store.put(key, folded);
        await store.flush();
      } catch (e) {
        Logger.warn('could not save agent section state');
      }
    }).catch(() => { Logger.warn('could not save agent section state'); });
  }

  /** Reads this pairing's local fallback before a user changes Later. */
  private async loadLocalLater(client: HerdrClient): Promise<void> {
    const host = client.localScopeKey();
    if (this.localLaterLoadedHost === host) return;
    const store = await this.openReadStore();
    if (this.herdrClient() !== client || this.localLaterHost !== host) return;
    if (store !== undefined) {
      this.localLaterUntil = LocalHerdrLater.parse(String(this.readStoreValue(store, `later-local.${host}`, '{}')));
      this.localLaterMigrated = this.readStoreValue(store, `later-migrated.${host}`, false) === true;
    }
    this.localLaterLoadedHost = host;
    this.pruneLocalLater(client);
    this.rebuildOrder();
    this.migrateLocalLater(client);
  }

  private persistLocalLater(host: string, tabs: Map<string, number>, migrated: boolean): void {
    this.openReadStore().then(async (store: preferences.Preferences | undefined) => {
      if (store === undefined || host !== this.localLaterHost) return;
      try {
        await store.put(`later-local.${host}`, LocalHerdrLater.encode(tabs));
        await store.put(`later-migrated.${host}`, migrated);
        await store.flush();
      } catch (e) {
        Logger.warn('could not save local Later state');
      }
    }).catch(() => { Logger.warn('could not save local Later state'); });
  }

  private setLocalLater(client: HerdrClient, tabID: string, until?: number): void {
    const host = client.localScopeKey();
    if (host !== this.localLaterHost || this.localLaterLoadedHost !== host) return;
    this.updateLocalLater(host, tabID, until);
  }

  /** Older paired hosts without synced Later share the phone's local map. */
  private setLocalLaterForFleetTab(tabID: string, until?: number): void {
    const host = this.localLaterHost;
    if (host.length === 0 || this.localLaterLoadedHost !== host) return;
    this.updateLocalLater(host, tabID, until);
  }

  private updateLocalLater(host: string, tabID: string, until?: number): void {
    const next = new Map<string, number>(this.localLaterUntil);
    if (until !== undefined && Number.isFinite(until) && until > Date.now()) {
      next.set(tabID, Math.round(until));
    } else {
      next.delete(tabID);
    }
    this.localLaterUntil = next;
    this.localLaterMigrated = false;
    this.persistLocalLater(host, next, false);
    this.rebuildOrder();
  }

  /** Expired entries return to the list; live snapshots also prune closed tabs. */
  private pruneLocalLater(client: HerdrClient): void {
    const host = client.localScopeKey();
    if (this.localLaterLoadedHost !== host || this.localLaterUntil.size === 0) return;
    const now = Date.now();
    const fleet = this.herdrFleet();
    const next = new Map<string, number>();
    for (const id of this.localLaterUntil.keys()) {
      const until = this.localLaterUntil.get(id);
      if (until === undefined) continue;
      const member = fleet.memberFor(id);
      const hostLive = member !== undefined && member.client.live && member.client.herdrOnline;
      if (until > now && (this.snapshot.tab(id) !== undefined || !hostLive)) next.set(id, until);
    }
    if (next.size !== this.localLaterUntil.size) {
      this.localLaterUntil = next;
      this.persistLocalLater(host, next, this.localLaterMigrated);
    }
  }

  private scheduleLaterExpiry(later: Map<string, number>): void {
    if (this.laterExpiryTimer !== -1) {
      clearTimeout(this.laterExpiryTimer);
      this.laterExpiryTimer = -1;
    }
    let soonest = Number.MAX_VALUE;
    for (const id of later.keys()) {
      const until = later.get(id);
      if (until !== undefined && until < soonest) soonest = until;
    }
    if (soonest === Number.MAX_VALUE) return;
    const delay = Math.max(0, Math.min(2147000000, soonest - Date.now() + 30));
    this.laterExpiryTimer = setTimeout(() => {
      this.laterExpiryTimer = -1;
      const client = this.herdrClient();
      if (client !== undefined) this.pruneLocalLater(client);
      this.rebuildOrder();
    }, delay);
  }

  /** Merges local entries into a newly supported host without replacing its map. */
  private migrateLocalLater(client: HerdrClient): void {
    const host = client.localScopeKey();
    if (client.laterTabs === undefined || this.localLaterLoadedHost !== host || this.localLaterHost !== host ||
      this.localLaterMigrated || this.localLaterMigrationHost === host) return;
    if (this.localLaterUntil.size === 0) {
      this.localLaterMigrated = true;
      this.persistLocalLater(host, this.localLaterUntil, true);
      return;
    }
    this.localLaterMigrationHost = host;
    this.finishLocalLaterMigration(client, host);
  }

  private async finishLocalLaterMigration(client: HerdrClient, host: string): Promise<void> {
    let succeeded = false;
    try {
      const pending = LocalHerdrLater.toSync(this.localLaterUntil, client.laterTabs ?? new Map<string, number>());
      for (const tabID of pending.keys()) {
        const localUntil = pending.get(tabID);
        if (localUntil === undefined) continue;
        if (this.localLaterHost !== host || this.localLaterLoadedHost !== host || this.herdrClient() !== client) return;
        const remoteUntil = client.laterTabs?.get(tabID) ?? 0;
        const until = Math.max(localUntil, remoteUntil);
        if (until > Date.now() && until > remoteUntil) await client.setLater(tabID, until);
      }
      if (this.localLaterHost !== host || this.localLaterLoadedHost !== host || this.herdrClient() !== client) return;
      this.localLaterUntil = new Map<string, number>();
      this.localLaterMigrated = true;
      this.persistLocalLater(host, this.localLaterUntil, true);
      this.rebuildOrder();
      succeeded = true;
    } catch (e) {
      Logger.warn('local Later migration will retry');
    } finally {
      if (this.localLaterMigrationHost === host) this.localLaterMigrationHost = '';
      if (!succeeded && this.localLaterHost === host && this.laterMigrationRetryTimer === -1) {
        this.laterMigrationRetryTimer = setTimeout(() => {
          this.laterMigrationRetryTimer = -1;
          this.migrateLocalLater(client);
        }, 5000);
      }
    }
  }

  private markPaneRead(client: HerdrClient, paneID: string): void {
    if (!client.live) return;
    const localID = HerdrScope.local(paneID);
    const pane = client.snapshot.pane(localID);
    if (pane === undefined || !pane.agentPresent || pane.agentStatus !== AgentStatus.Done) return;
    const host = client.localScopeKey();
    const next = new Set<string>(this.readDoneByHost.get(host) ?? []);
    if (next.has(localID)) return;
    next.add(localID);
    this.readDoneByHost.set(host, next);
    this.refreshReadDone();
    this.persistReadDone(host, next);
    this.rebuildOrder();
  }

  private markOpenPaneRead(client: HerdrClient): void {
    const member = this.fleetMember(this.openPane);
    if (this.openPane.length > 0 && member !== undefined && member.client === client) {
      this.markPaneRead(client, this.openPane);
    }
  }

  private pruneReadDone(client: HerdrClient): void {
    if (!client.live) return;
    const host = client.localScopeKey();
    const previous = this.readDoneByHost.get(host);
    if (previous === undefined || previous.size === 0) return;
    const next = new Set<string>();
    for (const id of previous) {
      const pane = client.snapshot.pane(id);
      if (pane !== undefined && pane.agentPresent && pane.agentStatus === AgentStatus.Done) next.add(id);
    }
    if (next.size !== previous.size) {
      this.readDoneByHost.set(host, next);
      this.refreshReadDone();
      this.persistReadDone(host, next);
    }
  }

  private setOpenPane(paneID: string, handoff: AgentLaunchHandoff | undefined = undefined): void {
    this.launchHandoff = handoff;
    if (paneID.length > 0) this.clearLaunch();
    if (this.openPane === paneID) return;
    this.openPane = paneID;
    this.refreshPaneBoard(paneID);
    const member = this.fleetMember(paneID);
    if (member !== undefined && paneID.length > 0) {
      this.markPaneRead(member.client, paneID);
    }
    this.onPaneChanged?.(paneID);
  }

  /** Boards belong to the active computer. Remote panes have no Board lookup on this client. */
  private async refreshPaneBoard(paneRoute: string = this.openPane): Promise<void> {
    const request = ++this.paneBoardRequest;
    const member = paneRoute.length > 0 ? this.fleetMember(paneRoute) : undefined;
    const client = this.boardsClient;
    if (paneRoute.length === 0 || member === undefined || member.scope !== undefined || client === undefined) {
      this.paneBoard = undefined;
      this.paneBoardRouteKey = '';
      this.paneBoardClient = undefined;
      return;
    }

    const paneID = HerdrScope.local(paneRoute);
    const routeKey = `${member.id}/${paneID}`;
    if (routeKey !== this.paneBoardRouteKey || client !== this.paneBoardClient) {
      this.paneBoard = undefined;
      this.paneBoardRouteKey = routeKey;
      this.paneBoardClient = client;
    }
    try {
      const card = await client.byPane(paneID);
      if (request !== this.paneBoardRequest || this.openPane !== paneRoute || this.boardsClient !== client ||
        this.fleetMember(paneRoute)?.id !== member.id) return;
      this.paneBoard = card;
    } catch (_) {
      // Mobile keeps the last successful association if a refresh fails.
    }
  }

  private openBoardFromPane(paneID: string, boardID: string): void {
    const member = this.fleetMember(this.openPane);
    if (paneID.length === 0 || boardID.length === 0 || HerdrScope.local(this.openPane) !== paneID ||
      member === undefined || member.scope !== undefined || this.boardsClient === undefined) return;
    this.boardInitialID = boardID;
    this.showBoards = true;
  }

  private clearLaunch(): void {
    this.launchWorkspace = undefined;
    this.launchKind = '';
    this.launchCwd = '';
    this.launchWorktree = false;
  }

  /** The title of a tab's row: what `snapshot.title` says. */
  private tabTitle(tab: HerdrTab): string {
    return this.snapshot.title(tab);
  }

  /** Agents of a tab, as a short label ("claude", "codex · claude"). */
  private tabAgents(tab: HerdrTab): string {
    const names: string[] = [];
    for (const pane of this.snapshot.panesOf(tab)) {
      if (pane.agentPresent && names.indexOf(pane.agent) < 0) {
        names.push(pane.agent);
      }
    }
    return names.join(' · ');
  }

  /** A tab row's subtitle: its lead pane's status and workspace, else its name. */
  private tabSubtitle(tab: HerdrTab): string {
    const pane = this.snapshot.leadPane(tab);
    return pane !== undefined ? this.subtitleForPane(pane) : tab.displayName();
  }

  private isLater(tab: HerdrTab): boolean {
    return this.laterAll().has(tab.id);
  }

  private laterAll(): Map<string, number> {
    const fleet = this.herdrFleet();
    const synced = fleet.laterTabs();
    const merged = new Map<string, number>();
    synced.forEach((until: number, id: string) => {
      merged.set(id, until);
    });
    // The native clients keep phone-local Later only for computers that have
    // not added synced Later yet. A stale local mark must not outlive a host's
    // newer synced clear (or shadow a synced value) once that route supports it.
    this.localLaterUntil.forEach((until: number, id: string) => {
      if (fleet.keepsLater(id) || until <= Date.now()) return;
      const remote = merged.get(id);
      merged.set(id, remote !== undefined && remote > until ? remote : until);
    });
    return merged;
  }

  /** Shows the snooze deadline in the phone's local date and time format. */
  private laterTime(tab: HerdrTab): string {
    const until = this.laterAll().get(tab.id);
    return until !== undefined ? new Date(until).toLocaleString() : '';
  }

  /** Status text + agent + workspace for one pane, as a row's subtitle. */
  private subtitleForPane(pane: HerdrPane): string {
    const parts: string[] = [];
    if (pane.agentPresent) {
      parts.push(pane.agent);
    }
    parts.push(AgentStatusView.label(pane));
    const ws = this.snapshot.workspace(pane.workspaceID);
    if (ws !== undefined && ws.label.length > 0) {
      parts.push(ws.label);
    }
    return parts.join(' · ');
  }

  /** Opens a tab: its lead pane when it has one, else the first pane. */
  private isPlainTab(tab: HerdrTab): boolean {
    const panes = this.snapshot.panesOf(tab);
    return panes.length === 1 && panes[0].agent.length === 0;
  }

  private splitTerminal(tab: HerdrTab, side: TerminalSide): void {
    const client = this.clientForWorkspace(tab.workspaceID);
    const lead = this.snapshot.leadPane(tab) ?? this.snapshot.panesOf(tab)[0];
    if (client === undefined || lead === undefined) return;
    client.splitTerminal(lead.id, side).then((made: string | undefined) => {
      if (made !== undefined && made.length > 0) this.setOpenPane(made);
    }).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not open a terminal.';
    });
  }

  private closeTerminalTab(tab: HerdrTab): void {
    const client = this.clientForWorkspace(tab.workspaceID);
    const pane = this.snapshot.panesOf(tab)[0];
    if (client === undefined || pane === undefined || pane.agent.length > 0) return;
    client.closeTerminal(pane.id).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not close the terminal.';
    });
  }

  private openTab(tab: HerdrTab): void {
    const lead = this.snapshot.leadPane(tab);
    if (lead !== undefined) {
      this.setOpenPane(lead.id);
    }
  }

  @Builder
  private statusDot() {
    Text('●')
      .fontSize(9)
      .fontColor(this.secondary())
  }

  /** Settings: the sort toggle for the home page. */
  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  /** A font size scaled by Settings → Appearance → Text Size (Standard is 1x). */
  private fs(size: number): number {
    return Math.round(size * SettingsStore.textSizeScale() * 10) / 10;
  }

  /** Dark mode: the saved Appearance choice (System / Light / Dark) applied
   *  over the device's colour mode. */
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    const mode = this.themeMode;
    if (mode === 'dark') {
      return true;
    }
    if (mode === 'light') {
      return false;
    }
    return systemDark(context);
  }

  /** The pre-herdr view: installed CLIs and subagent tasks from `/api/agents`. */
  @Builder
  private legacyBody() {
    if (this.detail !== undefined) {
      this.detailView()
    } else if (this.loadingDetail) {
      Column() {
        LoadingProgress()
          .width(28)
          .height(28)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List() {
        if (this.info.running.length > 0) {
          ListItemGroup({ header: this.section('Running') }) {
            ForEach(this.info.running, (task: AgentTask) => {
              ListItem() {
                this.taskRow(task)
              }
            }, (task: AgentTask) => task.id)
          }
        }
        if (this.info.discovered.length > 0) {
          ListItemGroup({ header: this.section('Installed') }) {
            ForEach(this.info.discovered, (agent: DiscoveredAgent) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(agent.icon.length > 0 ? agent.icon : '•')
                    .fontSize(18)
                  Column({ space: 2 }) {
                    Text(agent.name)
                      .fontSize(this.fs(Tokens.textBody))
                      .fontColor(this.fg())
                    Text(agent.installed ? (agent.version ?? 'installed') : 'not installed')
                      .fontSize(this.fs(Tokens.textCaption))
                      .fontColor(this.secondary())
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
              }
            }, (agent: DiscoveredAgent) => agent.name)
          }
        }
        if (this.info.recent.length > 0) {
          ListItemGroup({ header: this.section('Recent') }) {
            ForEach(this.info.recent, (task: AgentTask) => {
              ListItem() {
                this.taskRow(task)
              }
            }, (task: AgentTask) => task.id)
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  /** One task: its prompt, status and transcript. */
  @Builder
  private detailView() {
    List() {
      ListItem() {
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(`Status: ${this.detail?.status ?? ''}`)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .layoutWeight(1)
            if (this.detail !== undefined && this.canResume(this.detail.status)) {
              Button('Resume')
                .fontSize(this.fs(Tokens.textCaption))
                .height(28)
                .borderRadius(8)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .onClick(() => {
                  this.resume();
                })
            }
          }
          .width('100%')
          if (this.detail !== undefined && this.detail.prompt.length > 0) {
            Text(this.detail.prompt)
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(this.fg())
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
      }
      ForEach(this.detail?.messages ?? [], (message: AgentTaskMessage) => {
        ListItem() {
          Column({ space: 2 }) {
            Text(message.role)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
            Text(message.content)
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(this.fg())
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
        }
      }, (message: AgentTaskMessage, index: number) => `${index}`)
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** Whether a task in this state can be resumed (not already running). */
  private canResume(status: string): boolean {
    return status !== 'running' && status !== 'created' && status !== 'resumed';
  }

  /** Resumes the open task and refreshes its detail. */
  private resume(): void {
    const task = this.detail;
    const run = this.onResumeTask;
    if (task === undefined || run === undefined) {
      return;
    }
    const id = task.id;
    run(id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const load = this.loadTask;
        if (load !== undefined) {
          load(id).then((detail: AgentTaskDetail | undefined) => {
            if (detail !== undefined) {
              this.detail = detail;
            }
          });
        }
      })
      .catch(() => {
      });
  }

  /** Opens one task's detail. */
  private openTask(task: AgentTask): void {
    const load = this.loadTask;
    if (load === undefined) {
      return;
    }
    this.loadingDetail = true;
    load(task.id)
      .then((detail: AgentTaskDetail | undefined) => {
        this.loadingDetail = false;
        if (detail !== undefined) {
          this.detail = detail;
        }
      })
      .catch(() => {
        this.loadingDetail = false;
      });
  }

  /** A workspace's header: its label and folder, as the home shows them. */
  @Builder
  private workspaceHeader(workspace: HerdrWorkspace) {
    Row({ space: Tokens.spaceXs }) {
      Column({ space: 0 }) {
        Text(workspace.title())
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .width('100%')
        if (workspace.shortFolder().length > 0) {
          Text(workspace.shortFolder())
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        if (this.herdrFleet().isMutedWorkspace(workspace) === true) {
          Text($r('app.string.agent_muted')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
        }
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
      Button('⋯').fontSize(20).width(34).height(34).fontColor(this.secondary())
        .backgroundColor(Color.Transparent).accessibilityText('Workspace options')
        .bindMenu(this.workspaceMenu(workspace))
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private workspaceMenu(workspace: HerdrWorkspace) {
    Menu() {
      MenuItem({ content: 'New Tab' }).onClick(() => { this.chooseNewTabInWorkspace(workspace); })
      MenuItem({ content: 'Rename Workspace' }).onClick(() => { this.beginRenameWorkspace(workspace); })
      MenuItem({ content: this.label('Folders…', '文件夹…') }).onClick(() => { this.openWorkspaceScreen('folders', workspace); })
      if (workspace.gitRepo) {
        MenuItem({ content: this.label('Worktree…', 'Worktree…') }).onClick(() => { this.openWorkspaceScreen('worktree', workspace); })
      }
      if (this.herdrFleet().isMutedWorkspace(workspace) === true) {
        MenuItem({ content: $r('app.string.agent_unmute_workspace') })
          .onClick(() => { this.muteWorkspace(workspace, false); })
      } else if (this.herdrFleet().isMutedWorkspace(workspace) === false) {
        MenuItem({ content: $r('app.string.agent_mute_workspace') })
          .onClick(() => { this.muteWorkspace(workspace, true); })
      }
      MenuItem({ content: 'Close Workspace' }).onClick(() => { this.confirmCloseWorkspace(workspace); })
    }
  }

  @Builder
  private section(title: ResourceStr) {
    Text(title)
      .fontSize(this.fs(Tokens.textCaption + 1))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.secondary())
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private taskRow(task: AgentTask) {
    Column({ space: 2 }) {
      Text(task.description.length > 0 ? task.description : task.id)
        .fontSize(this.fs(Tokens.textBody))
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(`${task.type.length > 0 ? task.type : 'task'} · ${task.status}`)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .onClick(() => {
      this.openTask(task);
    })
  }
}
