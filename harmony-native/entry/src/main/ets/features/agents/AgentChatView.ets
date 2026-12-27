import { HerdrClient } from '../../core/networking/HerdrClient';
import {
  AgentChatItem,
  AgentChatKind,
  AgentStatus,
  AgentStatuses,
  HerdrChatAnswer,
  HerdrChatPage,
  HerdrSnapshot
} from '../../core/herdr/HerdrModels';
import { BoardContextFold, ChatPageMerge } from '../../core/herdr/HerdrModel';
import { TerminalPaneView } from './TerminalPaneView';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * One herdr agent's chat: the pane's conversation read from
 * `/api/herdr/chat?pane=…&limit=…`, a composer that sends a prompt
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
  onBack: (() => void) | undefined = undefined;

  @State private items: AgentChatItem[] = [];
  @State private draft: string = '';
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private sending: boolean = false;
  @State private stopping: boolean = false;
  @State private status: string = 'idle';
  @State private title: string = '';
  @State private hasMore: boolean = false;
  @State private pageStart: number = 0;
  @State private pageEnd: number = 0;
  /** The error code of an answer with no page (`no_agent_session`, ...). */
  @State private unavailable: string = '';
  /** Whether the pane's terminal screen is shown instead of its chat. */
  @State private showTerminal: boolean = false;
  private unsubscribe: (() => void) | undefined = undefined;
  private refreshTimer: number = -1;
  private loadingOlder: boolean = false;
  private refreshing: boolean = false;

  aboutToAppear(): void {
    this.unsubscribe = this.herdr?.onSnapshot((snap: HerdrSnapshot) => {
      this.onSnapshot(snap);
    });
    this.loadLatest();
    this.scheduleRefresh();
  }

  /** Polls for new items every couple of seconds while the chat is open (the
   *  `/ws/herdr/chat` stream is not ported yet; a `since=` read is cheap). */
  private scheduleRefresh(): void {
    if (this.refreshTimer !== -1) {
      clearTimeout(this.refreshTimer);
    }
    this.refreshTimer = setTimeout(() => {
      this.refreshTimer = -1;
      this.refresh();
      this.scheduleRefresh();
    }, 2500);
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    if (this.refreshTimer !== -1) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  /** Another pane was opened in the same view. */
  onPaneChanged(): void {
    this.items = [];
    this.loading = true;
    this.unavailable = '';
    this.error = '';
    this.pageStart = 0;
    this.pageEnd = 0;
    this.loadLatest();
  }

  /** Reads the pane's title and status from the live snapshot. */
  private onSnapshot(snap: HerdrSnapshot): void {
    const pane = snap.pane(this.paneID);
    if (pane === undefined) {
      return;
    }
    this.title = snap.name(pane);
    this.status = pane.agentStatus;
    this.refresh();
  }

  /** Reads the latest page of the pane's chat. */
  private loadLatest(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0) {
      this.loading = false;
      return;
    }
    client.chat(paneID, 60)
      .then((answer: HerdrChatAnswer) => {
        if (this.paneID !== paneID) {
          return;
        }
        this.loading = false;
        this.unavailable = answer.errorCode;
        if (answer.page !== undefined) {
          const page: HerdrChatPage = answer.page;
          this.items = ChatPageMerge.replace(page.items);
          this.pageStart = page.start;
          this.pageEnd = page.end;
          this.hasMore = page.start > 0;
          this.error = '';
        }
      })
      .catch(() => {
        if (this.paneID !== paneID) {
          return;
        }
        this.loading = false;
        this.error = 'Could not load the chat.';
      });
  }

  /** Polls for what came after `pageEnd` while the view is open; a cheap
   *  `since=` read (the live chat stream is not ported yet). A pane with no
   *  transcript yet is re-read whole, so the first message shows. */
  private refresh(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || this.loadingOlder || this.refreshing) {
      return;
    }
    if (this.pageEnd <= 0) {
      if (this.items.length === 0) {
        this.loadLatest();
      }
      return;
    }
    this.refreshing = true;
    client.chatSince(paneID, this.pageEnd)
      .then((answer: HerdrChatAnswer) => {
        this.refreshing = false;
        if (this.paneID !== paneID || answer.page === undefined) {
          return;
        }
        const page: HerdrChatPage = answer.page;
        if (page.items.length > 0) {
          this.items = ChatPageMerge.upsert(this.items, page.items);
          this.pageEnd = Math.max(this.pageEnd, page.end);
        }
      })
      .catch(() => {
        this.refreshing = false;
      });
  }

  /** Loads the page before `pageStart` and prepends it. */
  private loadOlder(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || this.loadingOlder || this.pageStart <= 0) {
      return;
    }
    this.loadingOlder = true;
    client.chat(paneID, 60, this.pageStart)
      .then((answer: HerdrChatAnswer) => {
        this.loadingOlder = false;
        if (this.paneID !== paneID || answer.page === undefined) {
          return;
        }
        const page: HerdrChatPage = answer.page;
        this.items = ChatPageMerge.prepend(page.items, this.items);
        if (page.start < this.pageStart) {
          this.pageStart = page.start;
        } else {
          this.pageStart = 0;
        }
        this.hasMore = this.pageStart > 0;
      })
      .catch(() => {
        this.loadingOlder = false;
      });
  }

  build() {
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
      } else if (this.error.length > 0 && this.items.length === 0) {
        Column({ space: 8 }) {
          Text(this.error)
            .fontSize(Tokens.textBody)
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.items.length === 0) {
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
          ForEach(this.items, (item: AgentChatItem) => {
            ListItem() {
              this.bubble(item)
            }
          }, (item: AgentChatItem) => item.id)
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
      Button(this.showTerminal ? 'Chat' : 'Terminal')
        .fontSize(Tokens.textCaption)
        .height(30)
        .borderRadius(8)
        .fontColor(this.secondary())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.showTerminal = !this.showTerminal;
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

  /** One bubble: the person's words right-aligned, the agent's left. */
  @Builder
  private bubble(item: AgentChatItem) {
    Column({ space: 2 }) {
      if (item.kind === AgentChatKind.User) {
        Text(this.userText(item.text))
          .fontSize(Tokens.textBody)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .width('100%')
      } else if (item.kind === AgentChatKind.Tool) {
        Text(this.toolText(item))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
      } else if (item.kind === AgentChatKind.Notice) {
        Text(item.text)
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
      } else {
        Column({ space: 2 }) {
          if (item.kind === AgentChatKind.Thinking) {
            Text('Thinking')
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .width('100%')
          }
          Text(item.text)
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
    }
    .alignItems(item.kind === AgentChatKind.User ? HorizontalAlign.End : HorizontalAlign.Start)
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
    const text = this.draft.trim();
    if (client === undefined || paneID.length === 0 || text.length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    this.error = '';
    client.prompt(paneID, text)
      .then(() => {
        this.sending = false;
        this.draft = '';
        this.refresh();
      })
      .catch(() => {
        this.sending = false;
        this.error = 'Could not send the message.';
      });
  }

  /** Stops the agent's turn (Esc). */
  private stop(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || this.stopping) {
      return;
    }
    this.stopping = true;
    this.error = '';
    client.stop(paneID)
      .then(() => {
        this.stopping = false;
        this.refresh();
      })
      .catch(() => {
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
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}

