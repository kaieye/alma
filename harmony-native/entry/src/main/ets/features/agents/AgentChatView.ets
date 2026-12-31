import { HerdrClient, HerdrEvent } from '../../core/networking/HerdrClient';
import { HostTransport } from '../../core/networking/HostTransport';
import { WorkspaceClient } from '../../core/networking/WorkspaceClient';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import {
  AgentChatItem,
  AgentChatKind,
  AgentStatus,
  AgentStatuses,
  HerdrChatAnswer,
  HerdrSnapshot,
  Wire
} from '../../core/herdr/HerdrModels';
import { BoardContextFold } from '../../core/herdr/HerdrModel';
import { ChatFollow, ChatLoad, PaneChatFeed } from '../../core/herdr/PaneFeeds';
import { AgentDockLiveTools } from '../../core/herdr/AgentDockChanges';
import { TerminalPaneView } from './TerminalPaneView';
import { AgentDockView } from './AgentDockView';
import { Palette, Tokens } from '../../design/Tokens';

const CHAT_READ_ERROR = 'Could not load the chat.';

/**
 * One herdr agent's chat: the pane's conversation read from
 * `/api/herdr/chat` and followed over `/ws/herdr/chat`, a composer that sends a prompt
 * (`agent.prompt` over `/api/herdr/rpc`, with the paste fallback the clients
 * use), and a Stop button (`pane.send_keys` Esc).
 *
 * Behaviour reference: `android-native/.../agents/AgentPaneView.kt`,
 * `ios-native/Alma/Agents/AgentPaneView.swift`, with the page merge and the
 * `[Board context]` folding in `core/herdr/HerdrModel.ets`.
 */
@Component
export struct AgentChatView {
  /** The pane being shown; a change reloads the messages. */
  @Prop @Watch('onPaneChanged') paneID: string = '';
  herdr: HerdrClient | undefined = undefined;
  workspaceClient: WorkspaceClient | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  agentBack: ThreadHomeBack | undefined = undefined;
  @Prop terminalNotice: TerminalNotice = TerminalNotice.none();
  @Prop showDockGit: boolean = true;
  @Prop showDockTerminal: boolean = true;
  @Prop showDockOutputs: boolean = true;
  @Prop themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;

  @State private rows: AgentChatRow[] = [];
  @State private draft: string = '';
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private sending: boolean = false;
  @State private stopping: boolean = false;
  @State private status: string = 'idle';
  @State private title: string = '';
  @State private hasMore: boolean = false;
  /** The error code of an answer with no page (`no_agent_session`, ...). */
  @State private unavailable: string = '';
  /** Whether the pane's terminal screen is shown instead of its chat. */
  @State private showTerminal: boolean = false;
  @State private cwd: string = '';
  @State private dockTab: string = '';
  private dockBack: ThreadHomeBack = new ThreadHomeBack();
  private dockTools: AgentDockLiveTools = new AgentDockLiveTools();
  private feed: PaneChatFeed = new PaneChatFeed();
  private renderedItems: AgentChatItem[] | undefined = undefined;
  private rowByID: Map<string, AgentChatRow> = new Map<string, AgentChatRow>();
  private active: boolean = false;
  private epoch: number = 0;
  private readEpoch: number = 0;
  private observedSession: string = '';
  private unsubscribeSnapshot: (() => void) | undefined = undefined;
  private unsubscribeEvents: (() => void) | undefined = undefined;
  private closeStream: (() => void) | undefined = undefined;
  private retryTimer: number = -1;
  private silenceTimer: number = -1;
  private retryMs: number = 1000;
  private replaceRetryMs: number = 0;
  private sawTick: boolean = false;
  private loadingOlder: boolean = false;
  private loadingLatest: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    if (this.agentBack !== undefined) {
      this.agentBack.handle = () => this.agentGoBack();
    }
    const client = this.herdr;
    if (client !== undefined && !client.isClosed()) {
      this.unsubscribeSnapshot = client.onSnapshot((snap: HerdrSnapshot) => this.onSnapshot(snap));
      this.unsubscribeEvents = client.onEvent((event: HerdrEvent) => {
        if (event.type === 'disposed') {
          this.detach();
        }
      });
      this.onPaneChanged();
    }
  }

  aboutToDisappear(): void {
    if (this.agentBack !== undefined) {
      this.agentBack.handle = undefined;
    }
    this.detach();
  }

  private agentGoBack(): boolean {
    if (this.dockTab.length === 0) {
      return false;
    }
    if (this.dockBack.handle?.() !== true) {
      this.closeDock();
    }
    return true;
  }

  private detach(): void {
    this.active = false;
    this.closeDock();
    this.epoch += 1;
    this.unsubscribeSnapshot?.();
    this.unsubscribeSnapshot = undefined;
    this.unsubscribeEvents?.();
    this.unsubscribeEvents = undefined;
    this.pauseChat();
  }

  onPaneChanged(): void {
    if (!this.active) {
      return;
    }
    this.epoch += 1;
    this.pauseChat();
    this.closeDock();
    this.cwd = '';
    this.feed = new PaneChatFeed();
    this.publishChat();
    this.observedSession = '';
    this.title = '';
    this.status = 'idle';
    this.draft = '';
    this.sending = false;
    this.stopping = false;
    this.loading = true;
    this.unavailable = '';
    this.error = '';
    this.retryMs = 1000;
    this.replaceRetryMs = 0;
    const snap = this.herdr?.snapshot;
    if (snap !== undefined) {
      this.onSnapshot(snap);
    }
    this.loadLatest();
  }

  private current(epoch: number, client: HerdrClient, paneID: string): boolean {
    return this.active && epoch === this.epoch && client === this.herdr && !client.isClosed() && paneID === this.paneID;
  }

  private pauseChat(): void {
    this.readEpoch += 1;
    this.loadingLatest = false;
    this.loadingOlder = false;
    clearTimeout(this.retryTimer);
    this.retryTimer = -1;
    this.stopFollowing();
  }

  private stopFollowing(): void {
    clearTimeout(this.silenceTimer);
    this.silenceTimer = -1;
    this.closeStream?.();
    this.closeStream = undefined;
  }

  private onSnapshot(snap: HerdrSnapshot): void {
    const pane = snap.pane(this.paneID);
    if (pane === undefined) {
      this.closeDock();
      this.cwd = '';
      return;
    }
    if (pane.cwd !== this.cwd) {
      this.closeDock();
      this.cwd = pane.cwd;
    }
    this.title = snap.name(pane);
    const changed = this.status !== pane.agentStatus;
    this.status = pane.agentStatus;
    if (pane.sessionID.length > 0 && pane.sessionID !== this.observedSession) {
      const was = this.observedSession;
      this.observedSession = pane.sessionID;
      const held = this.feed.sessionID;
      if ((was.length > 0 || held.length > 0) && held !== pane.sessionID && !held.startsWith(pane.sessionID + '~')) {
        this.restartHistory();
        return;
      }
      this.nudge();
    } else if (changed) {
      this.nudge();
    }
  }

  private restartHistory(delay: number = 0): void {
    this.closeDock();
    this.stopFollowing();
    this.feed.restart();
    this.loadingLatest = false;
    this.scheduleLatest(delay);
  }

  private nudge(): void {
    if (this.closeStream === undefined && this.retryTimer !== -1) {
      this.scheduleLatest(400);
    }
  }

  private scheduleLatest(ms: number): void {
    clearTimeout(this.retryTimer);
    this.retryTimer = -1;
    if (!this.active || this.showTerminal || this.herdr?.isClosed() !== false) {
      return;
    }
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      this.loadLatest();
    }, ms);
  }

  private retryLatest(): void {
    this.scheduleLatest(this.retryMs);
    this.retryMs = Math.min(this.retryMs * 2, 5000);
  }

  /** Reload before redialing: fill a gap with `since`, or read a whole page
   *  after a rewind/session change. No REST read competes with a live socket. */
  private async loadLatest(): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) || paneID.length === 0 ||
      this.showTerminal || this.loadingLatest || this.closeStream !== undefined) {
      return;
    }
    const generation = this.feed.generation;
    const readEpoch = this.readEpoch;
    const since = this.feed.since();
    this.loadingLatest = true;
    let answer: HerdrChatAnswer;
    try {
      answer = since === undefined ? await client.chat(paneID) : await client.chatSince(paneID, since);
    } catch (_) {
      answer = new HerdrChatAnswer();
    }
    if (!this.current(epoch, client, paneID) || readEpoch !== this.readEpoch || generation !== this.feed.generation) {
      return;
    }
    this.loadingLatest = false;
    const oldSession = this.feed.sessionID;
    const result = this.feed.take(answer, since, Date.now());
    if (result === ChatLoad.Replace) {
      this.closeDock();
      this.loadLatest();
      return;
    }
    if (oldSession.length > 0 && oldSession !== this.feed.sessionID) {
      this.closeDock();
    }
    this.loading = false;
    this.publishChat();
    if (result !== ChatLoad.Retry && this.error === CHAT_READ_ERROR) {
      this.error = '';
    }
    if (result === ChatLoad.Ready) {
      this.unavailable = '';
      this.follow(client, paneID, epoch);
    } else if (result === ChatLoad.Unavailable) {
      this.unavailable = answer.errorCode;
      this.scheduleLatest(this.status === 'working' ? 2000 : 2500);
    } else {
      if (this.feed.items.length === 0) {
        this.error = CHAT_READ_ERROR;
      }
      this.retryLatest();
    }
  }

  private follow(client: HerdrClient, paneID: string, epoch: number): void {
    this.sawTick = false;
    const started = Date.now();
    this.closeStream = client.followChat(paneID, this.feed.end, (text: string) => {
      if (!this.current(epoch, client, paneID)) {
        return;
      }
      const event = Wire.parseObject(text);
      if (event === undefined) {
        return;
      }
      if (Wire.str(event, 'type') === 'tick') {
        this.sawTick = true;
      }
      if (Date.now() - started >= 2000) {
        this.replaceRetryMs = 0;
      }
      const result = this.feed.follow(event);
      if (result === ChatFollow.Replace) {
        const delay = this.replaceRetryMs;
        this.replaceRetryMs = Math.min(5000, Math.max(250, delay * 2));
        this.restartHistory(delay);
      } else if (result === ChatFollow.CatchUp) {
        this.stopFollowing();
        this.retryLatest();
      } else {
        this.retryMs = 1000;
        this.watchSilence();
        this.publishChat();
      }
    }, () => {
      if (this.current(epoch, client, paneID)) {
        this.stopFollowing();
        this.retryLatest();
      }
    });
    if (this.closeStream === undefined) {
      this.retryLatest();
      return;
    }
    this.watchSilence();
  }

  private watchSilence(): void {
    clearTimeout(this.silenceTimer);
    this.silenceTimer = setTimeout(() => {
      this.stopFollowing();
      this.retryLatest();
    }, this.sawTick ? 30000 : 90000);
  }

  private publishChat(): void {
    this.hasMore = this.feed.start > 0;
    if (this.renderedItems === this.feed.items) {
      return;
    }
    this.renderedItems = this.feed.items;
    if (this.dockTools.onChange !== undefined) {
      this.dockTools.update(this.feed.items);
    }
    const byID = new Map<string, AgentChatRow>();
    const rows: AgentChatRow[] = [];
    for (const item of this.feed.items) {
      const row = this.rowByID.get(item.id) ?? new AgentChatRow(item);
      if (row.item !== item) {
        row.item = item;
      }
      byID.set(item.id, row);
      rows.push(row);
    }
    this.rowByID = byID;
    this.rows = rows;
  }

  private openDock(tab: string): void {
    this.dockTools = new AgentDockLiveTools();
    this.dockTools.update(this.feed.items);
    this.dockTab = tab;
  }

  private closeDock(): void {
    this.dockTools.onChange = undefined;
    this.dockTab = '';
  }

  /** Loads the page before the first held row without replacing live rows. */
  private loadOlder(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) ||
      this.loadingOlder || this.feed.start <= 0) {
      return;
    }
    const generation = this.feed.generation;
    const readEpoch = this.readEpoch;
    this.loadingOlder = true;
    client.chat(paneID, 60, this.feed.start)
      .then((answer: HerdrChatAnswer) => {
        if (!this.current(epoch, client, paneID) || readEpoch !== this.readEpoch) {
          return;
        }
        this.loadingOlder = false;
        if (this.feed.prepend(answer, generation)) {
          this.publishChat();
        }
      })
      .catch(() => {
        if (this.current(epoch, client, paneID) && readEpoch === this.readEpoch) {
          this.loadingOlder = false;
        }
      });
  }

  build() {
    Column() {
      if (this.dockTab.length > 0) {
        AgentDockView({
          paneId: this.paneID,
          cwd: this.cwd,
          initialTab: this.dockTab,
          liveTools: this.dockTools,
          sessionID: this.feed.sessionID,
          herdr: this.herdr,
          client: this.workspaceClient,
          transport: this.transport,
          showGit: this.showDockGit,
          showTerminal: this.showDockTerminal,
          showOutputs: this.showDockOutputs,
          themeMode: this.themeMode,
          notice: this.terminalNotice,
          dark: this.dark(),
          back: this.dockBack,
          onClose: () => { this.closeDock(); }
        })
      } else {
        this.chatPage()
      }
    }.width('100%').height('100%')
  }

  @Builder
  private chatPage() {
    Column() {
      this.header()
      if (this.showTerminal) {
        TerminalPaneView({ paneID: this.paneID, herdr: this.herdr })
      } else if (this.loading) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.error.length > 0 && this.rows.length === 0) {
        Column({ space: 8 }) {
          Text(this.error)
            .fontSize(Tokens.textBody)
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.rows.length === 0) {
        Column({ space: 8 }) {
          Text(this.unavailable.length > 0 ? 'No conversation yet' : 'No messages yet')
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
          Text('Send a message to start.')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          if (this.hasMore) {
            ListItem() {
              Row() {
                Text('Load earlier')
                  .fontSize(Tokens.textCaption)
                  .fontColor(this.secondary())
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding({ top: 10, bottom: 10 })
              .onClick(() => {
                this.loadOlder();
              })
            }
          }
          ForEach(this.rows, (row: AgentChatRow) => {
            ListItem() {
              AgentChatBubble({ row: row, dark: this.dark() })
            }
          }, (row: AgentChatRow) => row.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      if (!this.showTerminal) {
        this.composer()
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
          this.onBack?.();
        })
      Column({ space: 0 }) {
        Text(this.title.length > 0 ? this.title : 'Chat')
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.statusLabel())
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .maxLines(1)
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.cwd.length > 0) {
        Button('Apps').fontSize(Tokens.textCaption).height(30).fontColor(this.secondary())
          .backgroundColor(Color.Transparent).bindMenu(this.dockApps)
      }
      Button(this.showTerminal ? 'Chat' : 'Terminal')
        .fontSize(Tokens.textCaption)
        .height(30)
        .borderRadius(8)
        .fontColor(this.secondary())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.showTerminal = !this.showTerminal;
          if (this.showTerminal) {
            this.pauseChat();
          } else {
            this.loadLatest();
          }
        })
      if (this.showStop()) {
        Button(this.stopping ? 'Stopping…' : 'Stop')
          .fontSize(Tokens.textCaption)
          .height(30)
          .borderRadius(8)
          .fontColor(this.dark() ? '#f28b82' : '#d64545')
          .backgroundColor(Color.Transparent)
          .enabled(!this.stopping)
          .onClick(() => {
            this.stop();
          })
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private dockApps() {
    Menu() {
      MenuItem({ content: 'Files' }).onClick(() => { this.openDock('files'); })
      MenuItem({ content: 'Changes' }).onClick(() => { this.openDock('changes'); })
      if (this.showDockGit && this.workspaceClient !== undefined) {
        MenuItem({ content: 'Git' }).onClick(() => { this.openDock('git'); })
      }
      if (this.showDockTerminal && this.transport !== undefined && this.workspaceClient !== undefined) {
        MenuItem({ content: 'Terminal' }).onClick(() => { this.openDock('terminal'); })
      }
    }
  }

  private statusLabel(): string {
    const status = this.status === 'blocked' ? AgentStatus.Blocked
      : this.status === 'working' ? AgentStatus.Working
        : this.status === 'done' ? AgentStatus.Done
          : this.status === 'idle' ? AgentStatus.Idle
            : AgentStatus.Unknown;
    return AgentStatuses.label(status);
  }

  private showStop(): boolean {
    return this.status === 'working' || this.status === 'blocked';
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? '#f28b82' : '#d64545')
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Row({ space: 8 }) {
        TextInput({ placeholder: 'Message the agent…', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .enabled(!this.sending)
          .onChange((value: string) => {
            this.draft = value;
          })
          .onSubmit(() => {
            this.send();
          })
        Button('Send')
          .fontSize(Tokens.textBody)
          .height(40)
          .borderRadius(10)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.sending && this.draft.trim().length > 0)
          .onClick(() => {
            this.send();
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
    }
    .width('100%')
  }

  /** Sends the draft: `agent.prompt` with the paste fallback. */
  private send(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    const text = this.draft.trim();
    if (client === undefined || !this.current(epoch, client, paneID) || paneID.length === 0 ||
      text.length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    this.error = '';
    client.prompt(paneID, text)
      .then(() => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.sending = false;
        this.draft = '';
        this.nudge();
      })
      .catch(() => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.sending = false;
        this.error = 'Could not send the message.';
      });
  }

  /** Stops the agent's turn (Esc). */
  private stop(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) || paneID.length === 0 || this.stopping) {
      return;
    }
    this.stopping = true;
    this.error = '';
    client.stop(paneID)
      .then(() => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.stopping = false;
        this.nudge();
      })
      .catch(() => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.stopping = false;
        this.error = 'Could not stop the agent.';
      });
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
  }

  private dark(): boolean {
    if (this.themeMode === 'dark' || this.themeMode === 'light') {
      return this.themeMode === 'dark';
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}

/** Keep the row identity while a stream updates its content in place. */
@Observed
class AgentChatRow {
  readonly id: string;
  item: AgentChatItem;

  constructor(item: AgentChatItem) {
    this.id = item.id;
    this.item = item;
  }
}

@Component
struct AgentChatBubble {
  @ObjectLink row: AgentChatRow;
  @Prop dark: boolean = false;

  /** One bubble: the person's words right-aligned, the agent's left. */
  build() {
    Column({ space: 2 }) {
      if (this.row.item.kind === AgentChatKind.User) {
        Text(this.userText(this.row.item.text))
          .fontSize(Tokens.textBody)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .width('100%')
      } else if (this.row.item.kind === AgentChatKind.Tool) {
        Text(this.toolText(this.row.item))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
      } else if (this.row.item.kind === AgentChatKind.Notice) {
        Text(this.row.item.text)
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
      } else {
        Column({ space: 2 }) {
          if (this.row.item.kind === AgentChatKind.Thinking) {
            Text('Thinking')
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .width('100%')
          }
          Text(this.row.item.text)
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
    }
    .alignItems(this.row.item.kind === AgentChatKind.User ? HorizontalAlign.End : HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 6, bottom: 6 })
  }

  /** The words before the `[Board context]` marker, as `docs/board.md` says. */
  private userText(text: string): string {
    return BoardContextFold.shown(text);
  }

  private toolText(item: AgentChatItem): string {
    const tool = item.tool;
    if (tool === undefined) {
      return item.text;
    }
    const summary = tool.summary.length > 0 ? ` — ${tool.summary}` : '';
    const done = tool.done ? '' : ' …';
    return `${tool.name}${summary}${done}`;
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }
}
