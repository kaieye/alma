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
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import { Dependencies } from '../../app/Dependencies';
import {
  AgentSort,
  AgentStatus,
  AgentStatuses,
  HerdrPane,
  HerdrSnapshot,
  HerdrTab,
  HerdrWorkspace
} from '../../core/herdr/HerdrModels';
import { AgentAttention, AgentStatusView, HomeOrder, NeedsYouRow, WorkspaceGroup } from '../../core/herdr/HerdrModel';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { common } from '@kit.AbilityKit';
import { AgentChatView } from './AgentChatView';
import { BoardsView } from '../boards/BoardsView';
import { BoardsClient } from '../../core/networking/BoardsClient';
import { LeadClient } from '../../core/networking/LeadClient';
import { LegionClient } from '../../core/networking/LegionClient';
import { LeadView } from '../lead/LeadView';
import { LegionView } from '../legion/LegionView';
import { Logger } from '../../platform/Logger';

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
  workspaceClient: WorkspaceClient | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  agentBack: ThreadHomeBack | undefined = undefined;
  @Prop terminalNotice: TerminalNotice = TerminalNotice.none();
  @Prop showGit: boolean = true;
  @Prop showTerminal: boolean = true;
  @Prop showOutputs: boolean = true;
  @Prop @Watch('initialPaneChanged') initialPaneID: string = '';
  onPaneRoute: ((paneID: string) => void) | undefined = undefined;
  /** Boards REST client for the connected host. */
  boardsClient: BoardsClient | undefined = undefined;
  leadClient: LeadClient | undefined = undefined;
  legionClient: LegionClient | undefined = undefined;
  onOpenThread: ((id: string) => void) | undefined = undefined;
  /** Whether the host's herdr answered `/api/herdr/info` (null while asking). */
  @Prop @Watch('onHerdrAvailableChanged') herdrAvailable: boolean | undefined = undefined;
  /** Whether herdr is running on the Mac. */
  @Prop herdrOnline: boolean = true;

  @State private snapshot: HerdrSnapshot = HerdrSnapshot.empty();
  @State private order: HomeOrder = new HomeOrder([], [], [], []);
  @State private sort: AgentSort = AgentSort.Status;
  /** Whether the home groups its rows under workspace headers (label, folder)
   *  instead of working/settled sections — the "By Workspace" layout the
   *  Android home offers. */
  @State private byWorkspace: boolean = false;
  @State private groups: WorkspaceGroup[] = [];
  @State private openPane: string = '';
  @State private showBoards: boolean = false;
  @State private showLead: boolean = false;
  @State private showLegion: boolean = false;
  @State private loading: boolean = true;
  /** Whether the socket has sent its first snapshot (before that the home
   *  shows the spinner, not "No agents yet"). */
  @State private sawSnapshot: boolean = false;
  @State private error: string = '';
  @State private detail: AgentTaskDetail | undefined = undefined;
  @State private loadingDetail: boolean = false;
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribePins: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    if (this.initialPaneID.length > 0) {
      this.setOpenPane(this.initialPaneID);
    }
    this.attachHerdr();
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribePins?.();
    this.unsubscribePins = undefined;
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
    // The shell may set the prop or the shared graph may already hold the
    // client; either way there is one owner (`Dependencies`).
    const client = this.herdrClient();
    if (client === undefined) {
      return;
    }
    this.snapshot = client.snapshot;
    this.sawSnapshot = client.live;
    this.rebuildOrder();
    this.loading = !client.live && !client.isOpen();
    this.unsubscribe = client.onSnapshot((snap: HerdrSnapshot) => {
      this.snapshot = snap;
      this.sawSnapshot = true;
      this.rebuildOrder();
      this.loading = false;
    });
    // A `pins` message from another phone moves a chat into Pinned.
    this.unsubscribePins = client.onEvent((event: HerdrEvent) => {
      if (event.type === 'pins') {
        this.rebuildOrder();
      } else if (event.type === 'disposed') {
        this.setOpenPane('');
        this.snapshot = HerdrSnapshot.empty();
        this.sawSnapshot = false;
        this.loading = true;
        this.rebuildOrder();
      }
    });
  }

  /** The herdr client the home and the chat view share. */
  private herdrClient(): HerdrClient | undefined {
    const client = this.herdr;
    return client !== undefined && !client.isClosed() ? client : Dependencies.shared().getHerdr();
  }

  private rebuildOrder(): void {
    const pinned = this.herdrClient()?.pins.tabs ?? [];
    this.order = AgentAttention.homeOrder(this.snapshot, this.sort, pinned);
    this.groups = AgentAttention.byWorkspace(this.snapshot, this.sort);
  }

  build() {
    Column() {
      if (!this.showBoards && !this.showLead && !this.showLegion &&
        (this.openPane.length === 0 || this.herdrClient() === undefined)) {
        this.header()
      }
      if (this.showLead) {
        LeadView({
          client: this.leadClient,
          themeMode: this.themeMode,
          onOpenThread: (id: string) => { this.onOpenThread?.(id); },
          onBack: () => { this.showLead = false; }
        })
      } else if (this.showLegion) {
        LegionView({
          client: this.legionClient,
          themeMode: this.themeMode,
          onBack: () => { this.showLegion = false; }
        })
      } else if (this.showBoards) {
        BoardsView({
          client: this.boardsClient,
          themeMode: this.themeMode,
          onBack: () => { this.showBoards = false; }
        })
      } else if (this.openPane.length > 0 && this.herdrClient() !== undefined) {
        AgentChatView({
          paneID: this.openPane,
          herdr: this.herdrClient(),
          workspaceClient: this.workspaceClient,
          transport: this.transport,
          terminalNotice: this.terminalNotice,
          agentBack: this.agentBack,
          showDockGit: this.showGit,
          showDockTerminal: this.showTerminal,
          showDockOutputs: this.showOutputs,
          themeMode: this.themeMode,
          onBack: () => {
            this.setOpenPane('');
          }
        })
      } else if (this.herdrAvailable === true) {
        this.herdrBody()
      } else {
        this.legacyBody()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Button('‹')
        .fontSize(22)
        .width(36)
        .height(36)
        .borderRadius(18)
        .fontColor(this.fg())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          if (this.openPane.length > 0) {
            this.setOpenPane('');
          } else if (this.detail !== undefined) {
            this.detail = undefined;
          } else {
            this.onClose?.();
          }
        })
      Text(this.headerTitle())
        .fontSize(this.fs(Tokens.textBody))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.boardsClient !== undefined && this.openPane.length === 0) {
        Button('Boards')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.showBoards = true; })
      }
      if (this.openPane.length === 0 && this.detail === undefined) {
        Button('Lead')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.showLead = true; })
        Button('Legion')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.showLegion = true; })
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 0 })

    // The herdr home's layout and sort controls sit on their own line so the
    // navigation row above (back, title, Boards/Lead/Legion) never crowds the
    // screen's width and clips a button.
    if (this.herdrAvailable === true && this.openPane.length === 0
      && !this.showBoards && !this.showLead && !this.showLegion) {
      Row({ space: 8 }) {
        Button(this.byWorkspace ? 'Sections' : 'Spaces')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.byWorkspace = !this.byWorkspace;
          })
        Button(this.sort === AgentSort.Status ? 'Needs You First' : 'As on Computer')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.sort = this.sort === AgentSort.Status ? AgentSort.Herdr : AgentSort.Status;
            this.rebuildOrder();
          })
        Blank()
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, bottom: 2 })
    }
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
    if (this.herdrAvailable === true) {
      return 'Agents';
    }
    return 'Agents';
  }

  /** The herdr Agents home. */
  @Builder
  private herdrBody() {
    if (this.herdrOnline === false) {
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
      List() {
        ForEach(this.groups, (group: WorkspaceGroup) => {
          ListItemGroup({ header: this.workspaceHeader(group.workspace) }) {
            ForEach(group.tabs, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, AgentAttention.isWorking(tab, this.snapshot))
              }
            }, (tab: HerdrTab) => `ws-${group.workspace.id}-${tab.id}`)
          }
        }, (group: WorkspaceGroup) => `group-${group.workspace.id}`)
      }
      .width('100%')
      .layoutWeight(1)
    } else {
      List() {
        if (this.order.needsYou.length > 0) {
          ListItemGroup({ header: this.section('Needs You') }) {
            ForEach(this.order.needsYou, (row: NeedsYouRow) => {
              ListItem() {
                this.needsYouRow(row)
              }
            }, (row: NeedsYouRow) => `needs-${row.tab.id}-${row.pane.id}`)
          }
        }
        if (this.order.pinned.length > 0) {
          ListItemGroup({ header: this.section('Pinned') }) {
            ForEach(this.order.pinned, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, AgentAttention.isWorking(tab, this.snapshot))
              }
            }, (tab: HerdrTab) => `pinned-${tab.id}`)
          }
        }
        if (this.order.working.length > 0) {
          ListItemGroup({ header: this.section('Working') }) {
            ForEach(this.order.working, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, true)
              }
            }, (tab: HerdrTab) => `working-${tab.id}`)
          }
        }
        if (this.order.settled.length > 0) {
          ListItemGroup({ header: this.section('Settled') }) {
            ForEach(this.order.settled, (tab: HerdrTab) => {
              ListItem() {
                this.tabRow(tab, false)
              }
            }, (tab: HerdrTab) => `settled-${tab.id}`)
          }
        }
        if (this.order.needsYou.length === 0 && this.order.working.length === 0 && this.order.settled.length === 0) {
          ListItem() {
            Column({ space: 4 }) {
              Text('No agents yet')
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.fg())
              Text('Start an agent in herdr on your computer and it shows here.')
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

  /** One Needs You row: the tab, the pane that asked, and its status. */
  @Builder
  private needsYouRow(row: NeedsYouRow) {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        this.dot(row.pane)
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
  }

  /** One chat row: its title, agent and status, and where it runs. */
  @Builder
  private tabRow(tab: HerdrTab, working: boolean) {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        if (working) {
          LoadingProgress()
            .width(14)
            .height(14)
        } else {
          this.statusDot(tab.agentStatus)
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
      }
      .width('100%')
      Row({ space: 6 }) {
        Text(this.tabSubtitle(tab))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .onClick(() => {
      this.openTab(tab);
    })
  }

  /** The title of a tab's row: what `snapshot.title` says. */
  private tabTitle(tab: HerdrTab): string {
    return this.snapshot.title(tab);
  }

  /** Agents of a tab, as a short label ("claude", "codex · claude"). */
  private tabAgents(tab: HerdrTab): string {
    const names: string[] = [];
    for (const pane of this.snapshot.panesOf(tab)) {
      if (pane.agent.length > 0 && names.indexOf(pane.agent) < 0) {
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

  /** Status text + agent + workspace for one pane, as a row's subtitle. */
  private subtitleForPane(pane: HerdrPane): string {
    const parts: string[] = [];
    if (pane.agent.length > 0) {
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
  private openTab(tab: HerdrTab): void {
    const lead = this.snapshot.leadPane(tab);
    if (lead !== undefined) {
      this.setOpenPane(lead.id);
    }
  }

  private initialPaneChanged(): void {
    if (this.openPane.length === 0 && this.initialPaneID.length > 0) {
      this.setOpenPane(this.initialPaneID);
    }
  }

  private setOpenPane(paneID: string): void {
    if (this.openPane === paneID) {
      return;
    }
    this.openPane = paneID;
    this.onPaneRoute?.(paneID);
  }

  /** A small colored dot for one pane's status. */
  @Builder
  private dot(pane: HerdrPane) {
    this.statusDot(pane.agentStatus);
  }

  @Builder
  private statusDot(status: AgentStatus) {
    Text('●')
      .fontSize(10)
      .fontColor(this.statusColor(status))
  }

  private statusColor(status: AgentStatus): string {
    switch (status) {
      case AgentStatus.Blocked:
        return this.dark() ? '#f6a35c' : '#d9822b';
      case AgentStatus.Working:
        return this.dark() ? '#6fb8ff' : '#2f7fd6';
      case AgentStatus.Done:
        return this.dark() ? '#7fd18b' : '#2f9e44';
      case AgentStatus.Idle:
        return this.secondary();
      default:
        return this.secondary();
    }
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
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private section(title: string) {
    Text(title)
      .fontSize(this.fs(Tokens.textCaption))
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
