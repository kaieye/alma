import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { AgentTaskDetail, AlmaApi, ChatMessageDto, MessageAttachment, SubagentTranscriptRow, ToolCallPart } from '../../core/networking/AlmaApi';
import { ActivityItem } from '../../core/chat/ActivityFolding';
import { ChatSubagentCall, ChatSubagentRowState, chatSubagentTasksToPoll } from '../../core/chat/ChatSubagents';
import { ChatPicture, ChatPictures } from '../../core/chat/ChatPictures';
import { MarkdownBlock, MarkdownSplitter, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { WorkspaceFileTransfer } from '../../core/workspace/WorkspaceFileTransfer';
import { RemoteImage } from '../../design/RemoteImage';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { resourceText } from '../../design/SafeText';
import { ChatBrowser, chatWebUrl, openSystemBrowser } from './ChatBrowser';
import { ChatFileCard, ChatVideoCard } from './ChatAttachmentCards';
import { ChatImageViewer } from './ChatImageViewer';

/** Ordinary chat's delegated Task / Agent calls, with their own transcript. */
@Component
export struct ChatSubagentSheet {
  @Prop @Watch('onTargetChanged') threadId: string = '';
  @Prop @Watch('onTargetChanged') api: AlmaApi | undefined = undefined;
  @Prop @Watch('onTargetChanged') selectedToolCallId: string = '';
  @Prop @Watch('onCallsChanged') calls: ChatSubagentCall[] = [];
  @Prop generating: boolean = false;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onDismiss: (() => void) | undefined = undefined;

  @State private detailToolCallId: string = '';
  @State private promptShown: boolean = false;
  @State private transcript: ChatMessageDto | undefined = undefined;
  @State private transcriptLoaded: boolean = false;
  @State private live: boolean = false;
  @State private liveTaskId: string = '';
  @State private task: AgentTaskDetail | undefined = undefined;
  @State private taskStates: AgentTaskDetail[] = [];
  @State private goneTaskIds: string[] = [];
  @State private resuming: boolean = false;
  @State private resumeError: string = '';
  @State private expandedTools: string[] = [];
  @State private browserAddress: string = '';
  @State private imageUrls: string[] = [];
  @State private selectedImageIndex: number = 0;
  @State private imageViewerShown: boolean = false;
  @State private videoViewerShown: boolean = false;
  @State private videoPath: string = '';
  @State private videoName: string = '';
  @State private attachmentError: string = '';

  private visible: boolean = false;
  private threadAtLoad: string = '';
  private selectedAtLoad: string = '';
  private apiAtLoad: AlmaApi | undefined = undefined;
  private detailEpoch: number = 0;
  private taskEpoch: number = 0;
  private detailTimer: number = -1;
  private taskTimer: number = -1;
  private taskPollBusy: boolean = false;
  private taskPollRequested: boolean = false;
  private attachmentRequest: number = 0;
  private readonly chatVideoController: VideoController = new VideoController();
  private readonly transcriptScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.visible = true;
    this.threadAtLoad = this.threadId;
    this.apiAtLoad = this.api;
    this.detailToolCallId = this.selectedToolCallId;
    this.selectedAtLoad = this.selectedToolCallId;
    this.resetDetail();
    this.refreshTasks(this.taskEpoch);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.detailEpoch++;
    this.taskEpoch++;
    this.clearDetailTimer();
    this.clearTaskTimer();
    this.attachmentRequest++;
    this.browserAddress = '';
    this.imageViewerShown = false;
    this.videoViewerShown = false;
    this.videoPath = '';
  }

  onTargetChanged(): void {
    if (!this.visible) return;
    const threadChanged = this.threadAtLoad !== this.threadId || this.apiAtLoad !== this.api;
    const selectionChanged = this.selectedAtLoad !== this.selectedToolCallId;
    if (!threadChanged && !selectionChanged) return;
    this.threadAtLoad = this.threadId;
    this.apiAtLoad = this.api;
    this.selectedAtLoad = this.selectedToolCallId;
    if (selectionChanged) this.detailToolCallId = this.selectedToolCallId;
    if (threadChanged) {
      this.detailToolCallId = this.selectedToolCallId;
      this.taskEpoch++;
      this.clearTaskTimer();
      this.taskPollRequested = false;
      this.taskStates = [];
      this.goneTaskIds = [];
    }
    this.resetDetail();
    this.refreshTasks(this.taskEpoch);
  }

  onCallsChanged(): void {
    if (!this.visible) return;
    this.taskPollRequested = true;
    this.refreshTasks(this.taskEpoch);
  }

  private callFor(id: string): ChatSubagentCall | undefined {
    return this.calls.find((call: ChatSubagentCall) => call.toolCallId === id);
  }

  private currentCall(): ChatSubagentCall | undefined { return this.callFor(this.detailToolCallId); }

  private rowSubtitle(call: ChatSubagentCall): string {
    return call.agentType ?? (call.interrupted ? this.label($r('app.string.chat_subagent_interrupted'), 'Interrupted') : '');
  }

  private callFailure(call: ChatSubagentCall): string {
    return (this.task?.error ?? '') || (call.error ?? '');
  }

  private resumeTaskId(call: ChatSubagentCall): string {
    return this.liveTaskId.length > 0 ? this.liveTaskId : (call.taskId ?? '');
  }

  private orderedCalls(): ChatSubagentCall[] {
    const rows = this.calls.slice();
    rows.reverse();
    return rows;
  }

  private taskFor(id: string): AgentTaskDetail | undefined {
    const task = this.taskStates.find((row: AgentTaskDetail) => row.id === id);
    return task !== undefined && task.status.length > 0 ? task : undefined;
  }

  private gone(id: string): boolean { return this.goneTaskIds.indexOf(id) >= 0; }

  private rowState(call: ChatSubagentCall): ChatSubagentRowState {
    const id = call.taskId;
    return call.rowState(this.generating, id === undefined ? undefined : this.taskFor(id), id === undefined ? false : this.gone(id));
  }

  private detailRunning(call: ChatSubagentCall): boolean {
    if (this.task !== undefined && this.task.status.length > 0) return ChatSubagentCall.RUNNING.has(this.task.status);
    if (this.live) return true;
    return call.initialRunning(this.generating);
  }

  private taskIdsToPoll(): string[] {
    return chatSubagentTasksToPoll(this.calls, this.taskStates, this.goneTaskIds);
  }

  private refreshTasks(epoch: number): void {
    if (!this.visible || this.api === undefined || epoch !== this.taskEpoch) return;
    if (this.taskPollBusy) {
      this.taskPollRequested = true;
      return;
    }
    this.clearTaskTimer();
    this.taskPollBusy = true;
    void this.pollTasks(epoch);
  }

  private async pollTasks(epoch: number): Promise<void> {
    const api = this.api;
    if (api === undefined || !this.visible || epoch !== this.taskEpoch) {
      this.taskPollBusy = false;
      return;
    }
    const ids = this.taskIdsToPoll();
    for (const id of ids) {
      if (!this.visible || epoch !== this.taskEpoch) break;
      try {
        const status = await api.subagentTaskDetail(id);
        if (!this.visible || epoch !== this.taskEpoch) break;
        if (status === undefined || status.status.length === 0) {
          if (this.goneTaskIds.indexOf(id) < 0) this.goneTaskIds = this.goneTaskIds.concat([id]);
          this.taskStates = this.taskStates.filter((row: AgentTaskDetail) => row.id !== id);
        } else {
          this.goneTaskIds = this.goneTaskIds.filter((value: string) => value !== id);
          this.taskStates = this.taskStates.filter((row: AgentTaskDetail) => row.id !== id).concat([status]);
        }
      } catch (_) {
        // As on iOS / Android, a transient registry error leaves the row live
        // and is retried on the next list poll.
      }
    }
    this.taskPollBusy = false;
    if (!this.visible) return;
    if (epoch !== this.taskEpoch) {
      const requested = this.taskPollRequested;
      this.taskPollRequested = false;
      if (requested) this.refreshTasks(this.taskEpoch);
      return;
    }
    const requested = this.taskPollRequested;
    this.taskPollRequested = false;
    if (requested) {
      this.taskTimer = setTimeout(() => {
        this.taskTimer = -1;
        this.refreshTasks(epoch);
      }, 0);
    } else if (this.taskIdsToPoll().length > 0) {
      this.taskTimer = setTimeout(() => {
        this.taskTimer = -1;
        this.refreshTasks(epoch);
      }, 3000);
    }
  }

  private clearTaskTimer(): void {
    if (this.taskTimer !== -1) clearTimeout(this.taskTimer);
    this.taskTimer = -1;
  }

  private resetDetail(): void {
    this.detailEpoch++;
    this.clearDetailTimer();
    this.attachmentRequest++;
    this.browserAddress = '';
    this.imageViewerShown = false;
    this.videoViewerShown = false;
    this.videoPath = '';
    this.attachmentError = '';
    this.transcript = undefined;
    this.transcriptLoaded = false;
    this.live = false;
    this.liveTaskId = '';
    this.task = undefined;
    this.promptShown = false;
    this.resuming = false;
    this.resumeError = '';
    if (this.detailToolCallId.length > 0) this.loadDetail(this.detailEpoch);
  }

  private async loadDetail(epoch: number): Promise<void> {
    const api = this.api;
    const call = this.currentCall();
    if (api === undefined || call === undefined || this.threadId.length === 0 || !this.currentDetail(epoch)) return;
    const previousTail = this.tailSignature();
    const shouldFollow = previousTail.length === 0 || this.transcriptScroller.isAtEnd();
    let snapshot: SubagentTranscriptRow | undefined = undefined;
    try {
      snapshot = (await api.liveSubagents(this.threadId)).find((row: SubagentTranscriptRow) => row.toolCallId === call.toolCallId);
    } catch (_) {
      snapshot = undefined;
    }
    if (!this.currentDetail(epoch)) return;
    if (snapshot !== undefined) {
      // The live route is a complete accumulator snapshot, not a delta.
      this.transcript = snapshot.message;
      if (snapshot.taskId !== undefined && snapshot.taskId.length > 0) this.liveTaskId = snapshot.taskId;
    } else if (this.live || !this.transcriptLoaded || !this.detailRunning(call)) {
      try {
        const stored = (await api.subagentMessages(this.threadId)).filter((row: SubagentTranscriptRow) => row.toolCallId === call.toolCallId);
        const row = stored.length > 0 ? stored[stored.length - 1] : undefined;
        if (row !== undefined) {
          this.transcript = row.message;
          if (row.taskId !== undefined && row.taskId.length > 0) this.liveTaskId = row.taskId;
        }
      } catch (_) {
        // The next live or stored read will retry, matching both phone clients.
      }
    }
    if (!this.currentDetail(epoch)) return;
    this.live = snapshot !== undefined;
    const taskId = this.liveTaskId.length > 0 ? this.liveTaskId : call.taskId;
    if (taskId !== undefined && taskId.length > 0 &&
      (!call.finished || ChatSubagentCall.RUNNING.has(call.snapshotStatus ?? '') ||
        ChatSubagentCall.RUNNING.has(this.task?.status ?? ''))) {
      try {
        this.task = await api.subagentTaskDetail(taskId);
      } catch (_) {
        // Transcript polling remains useful while the task registry is offline.
      }
    }
    if (!this.currentDetail(epoch)) return;
    this.transcriptLoaded = true;
    if (shouldFollow && this.tailSignature() !== previousTail) this.scrollToTail();
    const latest = this.currentCall();
    if (latest !== undefined && (this.detailRunning(latest) || this.resuming)) this.scheduleDetailPoll(epoch);
  }

  private currentDetail(epoch: number): boolean {
    return this.visible && epoch === this.detailEpoch && this.detailToolCallId.length > 0;
  }

  private scheduleDetailPoll(epoch: number): void {
    this.clearDetailTimer();
    if (!this.currentDetail(epoch)) return;
    this.detailTimer = setTimeout(() => {
      this.detailTimer = -1;
      void this.loadDetail(epoch);
    }, 1500);
  }

  private clearDetailTimer(): void {
    if (this.detailTimer !== -1) clearTimeout(this.detailTimer);
    this.detailTimer = -1;
  }

  private tailSignature(): string {
    const message = this.transcript;
    if (message === undefined) return '';
    const last = message.activityItems.length > 0 ? message.activityItems[message.activityItems.length - 1] : undefined;
    return `${message.id}|${last?.index ?? -1}|${last?.kind ?? ''}|${last?.text ?? ''}|${message.text}`;
  }

  private scrollToTail(): void {
    setTimeout(() => {
      if (this.visible) this.transcriptScroller.scrollEdge(Edge.Bottom);
    }, 0);
  }

  private async resume(taskId: string): Promise<void> {
    const api = this.api;
    if (api === undefined || this.resuming) return;
    const epoch = this.detailEpoch;
    this.resuming = true;
    this.resumeError = '';
    try {
      const resumed = await api.resumeAgentTaskState(taskId);
      if (!this.currentDetail(epoch)) return;
      if (resumed !== undefined) {
        if (resumed.id.length > 0) this.liveTaskId = resumed.id;
        if (resumed.status.length > 0) this.task = resumed;
      }
      if (!ChatSubagentCall.RUNNING.has(resumed?.status ?? '')) {
        await new Promise<void>((resolve: () => void) => {
          setTimeout(() => { resolve(); }, 2000);
        });
      }
      if (this.currentDetail(epoch)) await this.loadDetail(epoch);
    } catch (e) {
      if (this.currentDetail(epoch)) this.resumeError = e instanceof Error ? e.message : String(e);
    }
    if (this.currentDetail(epoch)) this.resuming = false;
  }

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private description(call: ChatSubagentCall): string {
    return call.description.length > 0 ? call.description : this.label($r('app.string.chat_subagent_fallback'), 'Subagent');
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        if (this.detailToolCallId.length > 0) {
          SymbolGlyph($r('sys.symbol.chevron_backward'))
            .fontSize(18)
            .fontColor([this.secondary()])
            .width(36)
            .height(36)
            .accessibilityText(this.label($r('app.string.chat_subagent_back'), 'Back'))
            .onClick(() => {
              this.detailToolCallId = '';
              this.detailEpoch++;
              this.clearDetailTimer();
              this.promptShown = false;
            })
        }
        Text(this.detailToolCallId.length > 0
          ? (this.currentCall()?.agentType ?? this.label($r('app.string.chat_subagent_fallback'), 'Subagent'))
          : this.label($r('app.string.chat_subagents_title'), 'Subagents'))
          .fontSize(Tokens.textHeadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(this.label($r('app.string.chat_subagent_close'), 'Done'))
          .height(40)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.onDismiss?.(); })
      }
      .width('100%')
      .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, top: Tokens.spaceSm })

      if (this.detailToolCallId.length > 0) {
        this.detailPage()
      } else {
        this.listPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    .bindContentCover(this.browserAddress.length > 0, this.browser(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.browserAddress = ''; }
    })
    .bindContentCover(this.imageViewerShown, this.imageViewer(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.imageViewerShown = false; }
    })
    .bindContentCover(this.videoViewerShown, this.videoViewer(), {
      modalTransition: ModalTransition.DEFAULT,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => {
        this.videoViewerShown = false;
        this.videoPath = '';
      }
    })
  }

  @Builder
  private listPage() {
    if (this.orderedCalls().length === 0) {
      Column({ space: Tokens.spaceSm }) {
        SymbolGlyph($r('sys.symbol.person_2'))
          .fontSize(32)
          .fontColor([this.secondary()])
        Text(this.label($r('app.string.chat_subagents_empty_title'), 'No Subagents'))
          .fontSize(Tokens.textHeadline)
          .fontColor(this.ink())
        Text(this.label($r('app.string.chat_subagents_empty_detail'), 'Agents this chat delegates to show up here.'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(Tokens.spaceLg)
    } else {
      Scroll() {
        Column({ space: 2 }) {
          ForEach(this.orderedCalls(), (call: ChatSubagentCall) => {
            this.callRow(call)
          }, (call: ChatSubagentCall) => call.toolCallId)
        }
        .width('100%')
        .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, bottom: Tokens.spaceLg })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  private callRow(call: ChatSubagentCall) {
    Row({ space: Tokens.spaceSm }) {
      this.rowGlyph(this.rowState(call))
      Column({ space: 2 }) {
        Text(this.description(call))
          .fontSize(Tokens.textBody)
          .fontColor(this.ink())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.rowSubtitle(call).length > 0) {
          Text(this.rowSubtitle(call))
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([this.secondary()])
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(12)
    .onClick(() => {
      this.detailToolCallId = call.toolCallId;
      this.resetDetail();
    })
  }

  @Builder
  private rowGlyph(state: ChatSubagentRowState) {
    if (state === ChatSubagentRowState.Running) {
      LoadingProgress().width(20).height(20)
    } else if (state === ChatSubagentRowState.Interrupted) {
      SymbolGlyph($r('sys.symbol.clock')).fontSize(20).fontColor([this.secondary()])
    } else if (state === ChatSubagentRowState.Failed) {
      SymbolGlyph($r('sys.symbol.exclamationmark_circle_fill')).fontSize(20).fontColor([this.danger()])
    } else if (state === ChatSubagentRowState.Done) {
      SymbolGlyph($r('sys.symbol.checkmark_circle')).fontSize(20).fontColor([this.secondary()])
    } else {
      SymbolGlyph($r('sys.symbol.stop_circle_fill')).fontSize(20).fontColor([this.secondary()])
    }
  }

  @Builder
  private detailPage() {
    if (this.currentCall() === undefined) {
      Column() {
        Text(this.label($r('app.string.chat_subagent_no_transcript'), 'No transcript'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      this.detailCallPage(this.currentCall()!)
    }
  }

  @Builder
  private detailCallPage(call: ChatSubagentCall) {
      Scroll(this.transcriptScroller) {
        Column({ space: Tokens.spaceMd }) {
          Column({ space: 6 }) {
            Text(this.description(call))
              .fontSize(Tokens.textHeadline)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.ink())
              .width('100%')
            this.statusLine(call)
          }
          this.resumeCard(call)
          if (call.prompt !== undefined && call.prompt.length > 0) this.promptDisclosure(call.prompt)
          this.transcriptBody(call)
          if (this.attachmentError.length > 0) {
            Text(this.attachmentError).fontSize(Tokens.textCaption).fontColor(this.danger()).width('100%')
          }
          if (this.callFailure(call).length > 0 && !this.detailRunning(call) && !call.interrupted) {
            Text(this.callFailure(call)).fontSize(Tokens.textCaption).fontColor(this.danger()).width('100%')
          }
        }
        .width('100%')
        .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, bottom: Tokens.spaceLg })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
  }

  @Builder
  private statusLine(call: ChatSubagentCall) {
    Row({ space: 6 }) {
      if (this.detailRunning(call)) {
        LoadingProgress().width(14).height(14)
        Text(this.label(this.live ? $r('app.string.chat_subagent_working') : $r('app.string.chat_subagent_running'),
          this.live ? 'Working' : 'Running'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
      } else if (call.interrupted) {
        SymbolGlyph($r('sys.symbol.clock')).fontSize(14).fontColor([this.secondary()])
        Text(this.label($r('app.string.chat_subagent_interrupted'), 'Interrupted'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
      } else if (call.stopped && (this.task?.status ?? 'failed') === 'failed') {
        SymbolGlyph($r('sys.symbol.stop_circle_fill')).fontSize(14).fontColor([this.secondary()])
        Text(this.label($r('app.string.chat_subagent_stopped'), 'Stopped'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
      } else if (call.tool.state === 'output-error' || (this.task?.status ?? call.snapshotStatus) === 'failed') {
        SymbolGlyph($r('sys.symbol.exclamationmark_circle_fill')).fontSize(14).fontColor([this.danger()])
        Text(this.label($r('app.string.chat_subagent_failed'), 'Failed'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.danger())
      } else if (call.finished) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(14).fontColor([this.secondary()])
        Text(this.label($r('app.string.chat_subagent_done'), 'Done'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
      } else {
        SymbolGlyph($r('sys.symbol.stop_circle_fill')).fontSize(14).fontColor([this.secondary()])
        Text(this.label($r('app.string.chat_subagent_stopped'), 'Stopped'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
      }
      if ((this.transcript?.tools.length ?? 0) > 0) {
        Text('·').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.toolCallCount(this.transcript?.tools.length ?? 0)).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      if (call.model !== undefined && call.model.length > 0) {
        Text('·').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(call.model).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  private toolCallCount(count: number): string {
    if (count === 1) return this.label($r('app.string.chat_subagent_tool_call_one'), '1 tool call');
    return this.label($r('app.string.chat_subagent_tool_call_many'), '{count} tool calls').replace('{count}', `${count}`);
  }

  @Builder
  private resumeCard(call: ChatSubagentCall) {
    if (call.canResume && !this.detailRunning(call) && this.resumeTaskId(call).length > 0) {
      Column({ space: Tokens.spaceSm }) {
        Text(this.label(call.stopped && !call.interrupted
          ? $r('app.string.chat_subagent_resume_stopped') : $r('app.string.chat_subagent_resume_interrupted'),
          call.stopped && !call.interrupted
            ? 'This agent stopped before it finished. Resume it from where it stopped; its answer goes back to the chat.'
            : 'The computer quit while this agent was working. Resume it from where it stopped; its answer goes back to the chat.'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
        Button() {
          Row({ space: 6 }) {
            if (this.resuming) LoadingProgress().width(16).height(16)
            else SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(15).fontColor([this.ink()])
            Text(this.label(this.resuming ? $r('app.string.chat_subagent_resuming') : $r('app.string.chat_subagent_resume'),
              this.resuming ? 'Resuming…' : 'Resume'))
              .fontSize(Tokens.textCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.ink())
          }
        }
        .height(38)
        .padding({ left: 14, right: 14 })
        .backgroundColor(this.cell())
        .borderRadius(20)
        .enabled(!this.resuming)
        .onClick(() => { void this.resume(this.resumeTaskId(call)); })
        if (this.resumeError.length > 0) {
          Text(this.resumeError).fontSize(Tokens.textCaption).fontColor(this.danger()).width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  private promptDisclosure(prompt: string) {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Text(this.label($r('app.string.chat_subagent_prompt'), 'Prompt'))
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .layoutWeight(1)
        SymbolGlyph(this.promptShown ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(13).fontColor([this.secondary()])
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      .onClick(() => { this.promptShown = !this.promptShown; })
      if (this.promptShown) this.markdown(prompt)
    }
    .width('100%')
  }

  @Builder
  private transcriptBody(call: ChatSubagentCall) {
    if (this.transcript !== undefined && this.hasTranscriptContent(this.transcript)) {
      this.loadedTranscriptBody(call, this.transcript!)
    } else if (!this.transcriptLoaded || this.detailRunning(call)) {
      Row({ space: Tokens.spaceSm }) {
        LoadingProgress().width(20).height(20)
        Text(this.label(this.transcriptLoaded ? $r('app.string.chat_subagent_starting') : $r('app.string.chat_subagent_loading'),
          this.transcriptLoaded ? 'Starting…' : 'Loading…'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      .width('100%')
      .padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    } else {
      this.emptyTranscriptBody(call)
    }
  }

  @Builder
  private loadedTranscriptBody(call: ChatSubagentCall, message: ChatMessageDto) {
      ForEach(this.transcriptItems(message), (item: ActivityItem) => {
        if (item.kind === 'text' || item.kind === 'completion-text') {
          this.markdown(item.text)
        } else if (item.kind === 'reasoning') {
          Column() {
            this.markdown(item.text)
          }
          .width('100%')
          .padding({ left: 8, top: 4, bottom: 4 })
          .border({ width: { left: 2 }, color: this.secondary() })
        } else if (item.kind === 'tool' || item.kind === 'tool-break') {
          if (this.toolForActivity(message, item) !== undefined) {
            this.toolCard(message.id, this.toolForActivity(message, item)!)
          }
        } else if (item.kind === 'attachment') {
          this.activityAttachment(message, item.index)
        }
      }, (item: ActivityItem) => `${item.index}:${item.kind}`)
      if (!this.detailRunning(call) && this.transcriptResult(call).length > 0 &&
        !message.text.includes(this.transcriptResult(call).substring(0, Math.min(this.transcriptResult(call).length, 200)))) {
        Text(this.label($r('app.string.chat_subagent_result'), 'Result'))
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary()).width('100%')
        this.markdown(this.transcriptResult(call))
      }
  }

  @Builder
  private emptyTranscriptBody(call: ChatSubagentCall) {
      if (this.transcriptResult(call).length > 0) {
        Text(this.label($r('app.string.chat_subagent_result'), 'Result'))
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary()).width('100%')
        this.markdown(this.transcriptResult(call))
      } else if (call.error === undefined) {
        Text(this.label($r('app.string.chat_subagent_no_transcript'), 'No transcript'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
  }

  private transcriptResult(call: ChatSubagentCall): string {
    return (this.task?.result ?? '') || (call.result ?? '');
  }

  private toolForActivity(message: ChatMessageDto, item: ActivityItem): ToolCallPart | undefined {
    return message.tools.find((row: ToolCallPart) => row.index === item.index);
  }

  private hasTranscriptContent(message: ChatMessageDto): boolean {
    return message.activityItems.length > 0 || message.tools.length > 0 || message.text.length > 0 ||
      message.reasoning.length > 0 || message.attachments.length > 0;
  }

  /** Resolve the original part index the same way ChatView does. */
  private attachmentPosition(message: ChatMessageDto, partIndex: number): number {
    for (let i = 0; i < message.attachments.length; i += 1) {
      if (message.attachments[i].index === partIndex ||
        (message.attachments[i].index < 0 && partIndex === 4000 + i)) return i;
    }
    return -1;
  }

  @Builder
  private activityAttachment(message: ChatMessageDto, partIndex: number) {
    if (this.attachmentPosition(message, partIndex) >= 0) {
      this.activityAttachmentAt(message, this.attachmentPosition(message, partIndex))
    }
  }

  @Builder
  private activityAttachmentAt(message: ChatMessageDto, position: number) {
      if (ChatPictures.at(message.attachments, position) !== undefined && ChatPictures.at(message.attachments, position)!.url.length > 0) {
        RemoteImage({
          src: ChatPictures.at(message.attachments, position)!.url,
          loadImage: (src: string) => this.imageData(src),
          onTap: () => { this.openImage(message, position); }
        })
      } else if (this.isVideoAttachment(message.attachments[position]) && message.attachments[position].url.length > 0) {
        ChatVideoCard({
          filename: this.attachmentName(message.attachments[position]),
          dark: this.dark,
          zh: this.zh,
          onTap: () => { void this.openVideo(message.attachments[position].url, this.attachmentName(message.attachments[position])); }
        })
      } else if (message.attachments[position].url.length > 0) {
        ChatFileCard({
          filename: this.attachmentName(message.attachments[position]),
          mediaType: message.attachments[position].mediaType,
          dark: this.dark,
          zh: this.zh,
          onTap: () => { void this.openFile(message.attachments[position].url,
            this.attachmentName(message.attachments[position]), message.attachments[position].mediaType); }
        })
      } else {
        Text(this.attachmentName(message.attachments[position]))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
  }

  private attachmentName(attachment: MessageAttachment): string {
    let name = attachment.filename.trim();
    if (name.length === 0 && attachment.url.length > 0 && !attachment.url.startsWith('data:')) {
      const path = attachment.url.split('?')[0].split('#')[0];
      name = path.substring(path.lastIndexOf('/') + 1);
    }
    if (name.length === 0 || name === '.' || name === '..' || name === '/') name = 'file';
    const dot = name.lastIndexOf('.');
    if (dot <= 0 || dot === name.length - 1) {
      const extension = this.mediaExtension(attachment.mediaType);
      if (extension.length > 0) name += `.${extension}`;
    }
    return name;
  }

  private mediaExtension(mediaType: string): string {
    switch (mediaType.toLowerCase()) {
      case 'video/mp4': return 'mp4';
      case 'video/quicktime': return 'mov';
      case 'video/x-m4v': return 'm4v';
      case 'audio/mpeg': return 'mp3';
      case 'audio/mp4':
      case 'audio/x-m4a': return 'm4a';
      case 'audio/wav':
      case 'audio/x-wav': return 'wav';
      case 'application/pdf': return 'pdf';
      case 'text/plain': return 'txt';
      case 'text/markdown': return 'md';
      case 'text/html': return 'html';
      case 'application/json': return 'json';
      case 'application/zip': return 'zip';
      default: return '';
    }
  }

  private isVideoAttachment(attachment: MessageAttachment): boolean {
    const mediaType = attachment.mediaType.toLowerCase();
    const rawName = attachment.filename.length > 0 ? attachment.filename : attachment.url;
    const source = rawName.startsWith('data:') ? '' : rawName.split('?')[0].split('#')[0];
    const basename = source.substring(source.lastIndexOf('/') + 1).toLowerCase();
    const dot = basename.lastIndexOf('.');
    const extension = dot > 0 && dot < basename.length - 1 ? basename.substring(dot + 1) : '';
    if (mediaType.startsWith('video/')) {
      return !mediaType.includes('webm') && extension !== 'webm' && extension !== 'mkv';
    }
    return extension === 'mp4' || extension === 'm4v' || extension === 'mov';
  }

  private async imageData(src: string): Promise<Uint8Array | undefined> {
    return this.api === undefined ? undefined : this.api.imageData(src);
  }

  private openImage(message: ChatMessageDto, attachmentIndex: number): void {
    const selected = ChatPictures.at(message.attachments, attachmentIndex);
    if (selected === undefined || selected.url.length === 0) return;
    this.attachmentRequest++;
    this.attachmentError = '';
    const pictures = ChatPictures.all(message.attachments).filter((picture: ChatPicture) => picture.url.length > 0);
    let selectedIndex = -1;
    for (let index = 0; index < pictures.length; index += 1) {
      if (pictures[index].url === selected.url) {
        selectedIndex = index;
        break;
      }
    }
    if (selectedIndex < 0) {
      selectedIndex = pictures.length;
      pictures.push(selected);
    }
    this.imageUrls = pictures.map((picture: ChatPicture) => picture.url);
    this.selectedImageIndex = selectedIndex;
    this.imageViewerShown = true;
  }

  private async openVideo(url: string, filename: string): Promise<void> {
    const api = this.api;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (api === undefined || context === undefined || url.length === 0) {
      this.attachmentError = this.label($r('app.string.chat_video_play_failed'), 'Could not play this video.');
      return;
    }
    const request = ++this.attachmentRequest;
    this.attachmentError = '';
    try {
      const bytes = await api.imageData(url);
      if (!this.visible || request !== this.attachmentRequest) return;
      if (bytes === undefined || bytes.length === 0) {
        throw new Error(this.label($r('app.string.chat_video_load_failed'), 'Could not load this video.'));
      }
      this.videoName = filename.length > 0 ? filename : 'video.mp4';
      this.videoPath = WorkspaceFileTransfer.cacheFile(context, this.videoName, bytes);
      this.videoViewerShown = true;
    } catch (e) {
      if (this.visible && request === this.attachmentRequest) {
        const failure = e as Error;
        this.attachmentError = failure.message || this.label($r('app.string.chat_video_play_failed'), 'Could not play this video.');
      }
    }
  }

  private async openFile(url: string, filename: string, mediaType: string): Promise<void> {
    const api = this.api;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (api === undefined || context === undefined || url.length === 0) {
      this.attachmentError = this.label($r('app.string.chat_file_open_failed'), 'Could not open this file.');
      return;
    }
    const request = ++this.attachmentRequest;
    this.attachmentError = '';
    try {
      const bytes = await api.imageData(url);
      if (!this.visible || request !== this.attachmentRequest) return;
      if (bytes === undefined || bytes.length === 0) {
        throw new Error(this.label($r('app.string.chat_file_open_failed'), 'Could not open this file.'));
      }
      const path = WorkspaceFileTransfer.cacheFile(context, filename, bytes);
      await context.startAbility({
        action: 'ohos.want.action.viewData',
        uri: fileUri.getUriFromPath(path),
        type: mediaType.length > 0 ? mediaType : undefined
      });
    } catch (e) {
      if (this.visible && request === this.attachmentRequest) {
        const failure = e as Error;
        this.attachmentError = failure.message || this.label($r('app.string.chat_file_open_failed'), 'Could not open this file.');
      }
    }
  }

  private openLink(href: string): void {
    const address = chatWebUrl(href);
    if (address.length === 0) return;
    this.attachmentRequest++;
    this.attachmentError = '';
    this.getUIContext().getFocusController().clearFocus();
    if (canIUse('SystemCapability.Web.Webview.Core')) {
      this.browserAddress = address;
    } else {
      openSystemBrowser(this.getUIContext().getHostContext() as common.UIAbilityContext | undefined, address)
        .catch(() => { this.attachmentError = this.zh ? '无法打开网页' : 'Could not open the web page'; });
    }
  }

  @Builder
  private browser() {
    ChatBrowser({
      address: this.browserAddress,
      dark: this.dark,
      effects: false,
      zh: this.zh,
      onClose: () => { this.browserAddress = ''; }
    })
  }

  @Builder
  private imageViewer() {
    ChatImageViewer({
      urls: this.imageUrls,
      selectedIndex: this.selectedImageIndex,
      dark: this.dark,
      zh: this.zh,
      loadImage: (src: string) => this.imageData(src),
      onClose: () => { this.imageViewerShown = false; }
    })
  }

  @Builder
  private videoViewer() {
    Stack({ alignContent: Alignment.TopStart }) {
      Video({ src: this.videoPath, controller: this.chatVideoController })
        .width('100%')
        .height('100%')
        .controls(true)
        .autoPlay(true)
        .objectFit(ImageFit.Contain)
        .onError(() => {
          this.attachmentError = this.label($r('app.string.chat_video_play_failed'), 'Could not play this video.');
        })
      Row({ space: Tokens.spaceSm }) {
        IconButton({ icon: $r('sys.symbol.xmark'), label: this.label($r('app.string.chat_video_close'), 'Close video'), dark: true,
          onTap: () => { this.videoViewerShown = false; } })
        Text(this.videoName)
          .fontSize(Tokens.textCaption)
          .fontColor('#ffffff')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm })
      .backgroundColor('#66000000')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }

  private transcriptItems(message: ChatMessageDto): ActivityItem[] {
    if (message.activityItems.length > 0) return message.activityItems;
    const items: ActivityItem[] = [];
    if (message.reasoning.length > 0) items.push(new ActivityItem(0, 'reasoning', message.reasoning));
    for (const tool of message.tools) items.push(new ActivityItem(tool.index, 'tool', '', tool.toolName, tool.state));
    if (message.text.length > 0) items.push(new ActivityItem(10000, 'text', message.text));
    return items.sort((a: ActivityItem, b: ActivityItem) => a.index - b.index);
  }

  @Builder
  private toolCard(messageId: string, tool: ToolCallPart) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.toolExpanded(messageId, tool) ? '▾' : '▸').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.toolTitle(tool))
          .fontSize(Tokens.textCaption).fontColor(this.ink()).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding(8)
      .onClick(() => { this.toggleTool(`${messageId}#${tool.index}`); })
      if (this.toolExpanded(messageId, tool)) {
        if (tool.inputText.length > 0) this.payload(this.label($r('app.string.chat_subagent_input'), 'Input'), tool.inputText, false)
        if (tool.outputText.length > 0) this.payload(this.label($r('app.string.chat_subagent_output'), 'Output'), tool.outputText, false)
        if (tool.errorText.length > 0) this.payload(this.label($r('app.string.chat_subagent_error'), 'Error'), tool.errorText, true)
        if (tool.inputText.length === 0 && tool.outputText.length === 0 && tool.errorText.length === 0) {
          Text(this.label($r('app.string.chat_subagent_empty_payload'), 'No input or output yet.'))
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').padding({ left: 8, bottom: 4 })
        }
      }
    }
    .width('100%')
    .padding(4)
    .borderRadius(6)
    .backgroundColor(this.cell())
  }

  private toolExpanded(messageId: string, tool: ToolCallPart): boolean {
    return this.expandedTools.indexOf(`${messageId}#${tool.index}`) >= 0;
  }

  @Builder
  private payload(label: string, value: string, error: boolean) {
    Column({ space: 4 }) {
      Text(label).fontSize(10).fontColor(this.secondary()).width('100%')
      Text(value).fontSize(Tokens.textCaption).fontColor(error ? this.danger() : this.ink())
        .fontFamily('monospace').width('100%').padding(8).borderRadius(6).backgroundColor(this.inputColor())
    }
    .width('100%')
  }

  private toolTitle(tool: ToolCallPart): string {
    const name = tool.toolName.length > 0 ? tool.toolName : this.label($r('app.string.chat_subagent_tool'), 'Tool');
    return tool.state.length > 0 ? `${name} · ${tool.state}` : name;
  }

  private toggleTool(key: string): void {
    this.expandedTools = this.expandedTools.indexOf(key) >= 0
      ? this.expandedTools.filter((value: string) => value !== key) : this.expandedTools.concat([key]);
  }

  @Builder
  private markdown(text: string) {
    ForEach(MarkdownSplitter.split(text), (block: MarkdownBlock) => {
      if (block.kind === BlockKind.Code || block.kind === BlockKind.Math) {
        Column({ space: 4 }) {
          if (block.language.length > 0) Text(block.language).fontSize(10).fontColor(this.secondary()).width('100%')
          Text(block.kind === BlockKind.Math ? block.text : block.text)
            .fontSize(Tokens.textCaption).fontColor(this.ink()).fontFamily('monospace').width('100%')
        }
        .width('100%')
        .padding(10)
        .borderRadius(8)
        .backgroundColor(this.inputColor())
      } else {
        Column({ space: 2 }) {
          ForEach(block.text.split('\n'), (line: string) => {
            this.inlineLine(line)
          }, (line: string, index: number) => `${block.id}:${index}`)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
    }, (block: MarkdownBlock) => `${block.id}:${block.kind}:${block.text}`)
  }

  @Builder
  private inlineLine(line: string) {
    Text() {
      ForEach(InlineMarkdown.parse(line), (span: InlineSpan) => {
        if (span.style === InlineStyle.Link && chatWebUrl(span.href).length > 0) {
          Span(span.text)
            .fontColor(this.dark ? Palette.foreground2Dark : Palette.foreground2)
            .decoration({ type: TextDecorationType.Underline })
            .accessibilityText(span.text)
            .onClick(() => { this.openLink(span.href); })
        } else {
          Span(span.style === InlineStyle.Math ? `${span.mathOpen}${span.text}${span.mathClose}` : span.text)
            .fontWeight(span.style === InlineStyle.Bold ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
            .fontFamily(span.style === InlineStyle.Code || span.style === InlineStyle.Math ? 'monospace' : '')
        }
      }, (span: InlineSpan, index: number) => `${index}`)
    }
    .fontSize(Tokens.textBody)
    .fontColor(this.ink())
    .width('100%')
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private danger(): string { return this.dark ? '#f28b82' : '#d64545'; }
  private inputColor(): string { return this.dark ? Palette.borderDark : '#f1f1f4'; }
  private cell(): string { return this.dark ? Palette.cardDark : Palette.card; }
}
