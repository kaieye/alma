import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { media } from '@kit.MediaKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { ChatMessageDto, ThreadPage, ThreadSummary, ThreadWithMessages, ModelInfo, MessageAttachment, ContextUsage, ToolCallPart, UploadedImage, VoiceNote, VoiceSend, VoiceUploadResult } from '../../core/networking/AlmaApi';
import { ComposerMarks, ReplyTo, Cite, EXCERPT_MAX } from '../../core/chat/MessageReply';
import { OutboxEntry, SendAttempt, SendDecision } from '../../core/chat/SendOutbox';
import { ChatTextStream, StreamTextPart } from '../../core/chat/ChatTextStream';
import { PendingQuestion, UserQuestion, UserQuestionOption, QuestionAnswer, QuestionDraft } from '../../core/networking/HandoffQuestions';
import { PendingApproval } from '../../core/networking/HandoffApprovals';
import { ThreadSocket, ThreadEvent } from '../../core/networking/ThreadSocket';
import { ThreadLedger } from '../../core/ledger/ThreadLedger';
import { ChatMessage, ChatMessageMetadata } from '../../core/ledger/ChatModels';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { Logger } from '../../platform/Logger';
import { ImagePicker, PickedImage } from '../../platform/ImagePicker';
import { SpeechPrefs, SpeechReader, SpeechRecognizeSession } from '../../platform/Speech';
import { SpeechText } from '../../core/speech/SpeechText';
import { Haptics } from '../../platform/Haptics';
import { IconButton } from '../../design/Controls';
import { FloatingActionSurface, floatingEffects } from '../../design/Glass';
import { RemoteImage } from '../../design/RemoteImage';
import { MarkdownSplitter, MarkdownBlock, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { TableParser, MarkdownTable, TableAlign } from '../../core/markdown/TableParser';
import { ChatBrowser, chatWebUrl, openSystemBrowser } from './ChatBrowser';
import { ComposerDrafts } from './ComposerDrafts';
import { ChatOutboxStore } from './ChatOutboxStore';
import { ChatRows } from './ChatRows';
import { LeadChild, LeadLinkRef, LeadLinks, LeadOpen } from '../../core/lead/LeadModels';
import { LeadClient } from '../../core/networking/LeadClient';

class ChatSend {
  readonly entry: OutboxEntry;
  readonly attempt: SendAttempt = new SendAttempt();
  attachments: MessageAttachment[] = [];
  voice: VoiceSend | undefined;
  retry: boolean = false;

  constructor(entry: OutboxEntry) {
    this.entry = entry;
    this.voice = entry.voice;
  }
}

class SpeechReplyWait {
  readonly threadId: string;
  readonly knownAssistantIds: Set<string>;
  readonly since: number;

  constructor(threadId: string, knownAssistantIds: Set<string>) {
    this.threadId = threadId;
    this.knownAssistantIds = knownAssistantIds;
    this.since = Date.now();
  }
}

/**
 * One conversation: the messages, a composer, and the send path.
 *
 * Behaviour reference: `ios-native/Alma/Chat/ChatView.swift` and
 * `android-native/.../chat/ChatView.kt`. The ledger does the merging; this view
 * only renders what the ledger holds and asks it to fold in what arrives.
 *
 * Sending follows the protocol both clients use: insert an optimistic bubble
 * keyed by `optimistic-<uuid>`, send `generate_response` over `/ws/threads`, and
 * let the ledger merge the server's row into the bubble by its `optimisticId`
 * (postmortem/364 — the bubble must not float in twice).
 */
@Component
export struct ChatView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  /** The thread being shown; a change reloads the messages. */
  @Prop @Watch('onThreadChanged') thread: ThreadSummary | undefined = undefined;
  /** A Today result's message id, opened after its thread is loaded. */
  @Prop @Watch('onInitialMessageChanged') initialMessageId: string = '';
  onMessageJumped: ((messageId: string) => void) | undefined = undefined;
  /** A draft a compose link prefilled for this chat, applied once. */
  initialDraft: string | undefined = undefined;
  /** The active pairing's local ID, supplied by the shell. */
  draftHostId: string = '';
  /** Provided by the shell: the API, the socket, and the ledger. */
  api: ((id: string) => Promise<ThreadWithMessages | undefined>) | undefined = undefined;
  /** Loads an earlier active-path page, as Today can open a message outside the held tail. */
  onLoadEarlierPage: ((threadId: string, before: string, limit: number) => Promise<ThreadPage | undefined>) | undefined = undefined;
  /** Deletes one message on the host (supplied by the shell's API client). */
  onDeleteMessage: ((id: string) => Promise<boolean>) | undefined = undefined;
  /** Branches a new conversation at a message. */
  onBranchThread: ((threadId: string, messageId: string) => void) | undefined = undefined;
  /** Adds or removes one emoji reaction on a message. */
  onReact: ((messageId: string, emoji: string, add: boolean) => void) | undefined = undefined;
  socket: ThreadSocket | undefined = undefined;
  ledger: ThreadLedger | undefined = undefined;
  /** The models the host offers, for the composer's picker. */
  models: ModelInfo[] = [];
  /** Loads the context-window usage for this thread; the shell supplies it. */
  onLoadUsage: ((id: string, model: string) => Promise<ContextUsage | undefined>) | undefined = undefined;
  /** Uploads one image to the host (`POST /api/attachments/image`). */
  onUploadImage: ((data: Uint8Array, mediaType: string) => Promise<UploadedImage | undefined>) | undefined = undefined;
  /** Fetches an image's bytes behind the paired transport (AlmaApi.imageData). */
  onLoadImage: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  /** Uploads or loads a voice message through the paired host. */
  onUploadVoice: ((data: Uint8Array, mediaType: string) => Promise<VoiceUploadResult>) | undefined = undefined;
  onLoadVoice: ((src: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  /** Cleans up a hold-to-talk transcript through the paired host. */
  onPolishDictation: ((text: string) => Promise<string | undefined>) | undefined = undefined;
  /** Generates one sentence with the host voice (`POST /api/tts/generate`). */
  onGenerateTts: ((text: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  leadClient: LeadClient | undefined = undefined;
  onOpenLeadTarget: ((open: LeadOpen) => void) | undefined = undefined;
  /** Pending AskUserQuestion requests; the shell pushes them down. */
  @Prop pendingQuestions: PendingQuestion[] = [];
  /** Pending tool approvals; the shell pushes them down. */
  @Prop pendingApprovals: PendingApproval[] = [];
  /** Answers or skips a question through the host API. */
  onAnswerQuestion: ((requestId: string, action: string, answers: QuestionAnswer[] | undefined) => void) | undefined = undefined;
  /** Answers a tool approval (`deny`, `allow_always`, `allow_once`). */
  onAnswerApproval: ((requestId: string, action: string) => void) | undefined = undefined;
  /** "Run every tool without asking from now on": auto-approve on + allow once. */
  onApproveAllTools: ((request: PendingApproval) => void) | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  /** Opens this chat's project workspace (Files / Changes); the shell supplies it. */
  onOpenWorkspace: (() => void) | undefined = undefined;

  private messages: ChatMessageDto[] = [];
  /** Pages fetched before the live ledger tail, retained when socket state refreshes. */
  private earlierMessages: ChatMessageDto[] = [];
  private readonly chatRows: ChatRows = new ChatRows();
  @State private draft: string = '';
  @State private loading: boolean = true;
  @State private sending: boolean = false;
  @State private retryableSends: string[] = [];
  @State private retrying: string = '';
  @State private error: string = '';
  @State private generating: boolean = false;
  @State private highlightedMessageId: string = '';
  @State private leadLinks: LeadLinks | undefined = undefined;
  @State private showLeadPanel: boolean = false;
  @State private following: boolean = true;
  @State private unseenBelow: number = 0;
  @State private browserAddress: string = '';
  /** The model this chat sends with; empty means the host's default. */
  @State private model: string = '';
  /** The reasoning effort for the chosen reasoning model (empty: the host's). */
  @State private effort: string = '';
  /** How full the context is, when the host reports it. */
  @State private usage: ContextUsage | undefined = undefined;
  /** The image waiting to be sent with the next message, if any. */
  @State private pendingImage: PickedImage | undefined = undefined;
  /** Whether the pending image is being uploaded while sending. */
  @State private uploading: boolean = false;
  /** Keys of the tool call cards the reader expanded (`messageId#index`). */
  @State private expandedTools: string[] = [];
  /** Keys of the `<details>` blocks the reader expanded (`messageId#blockId`). */
  @State private openDetails: string[] = [];
  /** Dictation: whether the microphone is open, and the text so far. */
  @State private dictating: boolean = false;
  @State private voiceHolding: boolean = false;
  @State private voiceTarget: string = '';
  @State private voicePolishing: boolean = false;
  /** The message being read aloud, if any (its key for the speaker button). */
  @State private speakingId: string = '';
  /** In-progress answers for the question cards, keyed by requestId. */
  @State private questionDrafts: QuestionDraft[] = [];
  /** The request currently being sent (disables its buttons). */
  @State private sendingRequestId: string = '';
  /** The approval action being sent (for the picked style). */
  @State private pickedAction: string = '';
  /** The message an edit replaces, if any: the composer's strip names it. */
  @State private editingId: string = '';
  /** The reply (or quote) the next send carries: the composer's strip shows it. */
  @State private replying: ReplyTo | undefined = undefined;
  /** The draft the composer held before an edit took the field. */
  private draftBeforeEdit: string = '';

  /** The composer's reply/edit marks (`CommandMarks` in both phone models). */
  private readonly marks: ComposerMarks = new ComposerMarks();

  /** Unsubscribes from the thread socket when the view goes away. */
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribeConnected: (() => void) | undefined = undefined;
  /** Reads replies aloud (one engine reused while the chat is open). */
  private readonly reader: SpeechReader = new SpeechReader();
  /** The outgoing composer send whose new assistant reply may be read aloud. */
  private awaitingSpeechReply: SpeechReplyWait | undefined = undefined;
  private speechRevision: number = 0;
  /** The dictation session while the microphone is open. */
  private dictation: SpeechRecognizeSession | undefined = undefined;
  private voiceRecorder: VoiceNoteRecorder | undefined = undefined;
  private voiceStart: Promise<boolean> | undefined = undefined;
  private voiceTouchStartY: number = 0;
  private voiceTouchStartAt: number = 0;
  @State private voiceTranscript: string = '';
  private voiceCancelArea: Area | undefined = undefined;
  private voiceEditArea: Area | undefined = undefined;
  private voicePolishArea: Area | undefined = undefined;
  private voicePolishRevision: number = 0;
  private voiceHoldTriggered: boolean = false;
  /** The draft before dictation started, so partial text replaces its own tail. */
  private dictationBase: string = '';
  private readonly drafts: ComposerDrafts = new ComposerDrafts();
  private readonly outbox: ChatOutboxStore = new ChatOutboxStore();
  private readonly pendingSends: Map<string, ChatSend> = new Map();
  private sendWatch: number = -1;
  private readonly textStreams: Map<string, ChatTextStream> = new Map();
  private readonly streamGaps: Set<string> = new Set();
  private streamResyncTimer: number = -1;
  private streamResyncChecks: number = 0;
  private readonly messageScroller: Scroller = new Scroller();
  private activeThreadId: string | undefined = undefined;
  private navigation: number = 0;
  private pinTimer: number = -1;
  private userScrolling: boolean = false;
  private jumpingToEnd: boolean = false;
  private generationRevision: number = 0;
  private jumpedMessageId: string = '';
  private revealingMessageId: string = '';
  private leadPollTimer: number = -1;
  private leadRequest: number = 0;
  private floatingEffects: boolean = false;
  private zh: boolean = false;

  aboutToAppear(): void {
    this.floatingEffects = floatingEffects(this.getUIContext().getHostContext());
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.openComposer();
    this.restoreSends();
    this.load();
    this.loadLeadLinks();
    this.leadPollTimer = setInterval(() => this.loadLeadLinks(), 8000);
    // Subscribed once per mount and dropped on unmount: without the drop,
    // every re-entry into the chat adds another listener and each event is
    // handled twice (a streamed delta would append twice).
    this.unsubscribe = this.socket?.onEvent((event: ThreadEvent) => {
      this.onEvent(event);
    });
    this.unsubscribeConnected = this.socket?.onConnected(() => {
      if (!this.loading) {
        this.load(false);
      }
    });
  }

  aboutToDisappear(): void {
    this.navigation += 1;
    this.cancelPin();
    this.cancelSendWatch();
    this.resetStreams();
    this.drafts.flush();
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribeConnected?.();
    this.unsubscribeConnected = undefined;
    this.stopDictation();
    this.cancelVoiceHold();
    this.awaitingSpeechReply = undefined;
    this.reader.release();
    this.speakingId = '';
    this.speechRevision += 1;
    this.leadRequest++;
    if (this.leadPollTimer !== -1) {
      clearInterval(this.leadPollTimer);
      this.leadPollTimer = -1;
    }
  }

  /** A different thread was opened in the same view: load it. */
  onThreadChanged(): void {
    if (this.activeThreadId === this.thread?.id) {
      return;
    }
    this.navigation += 1;
    this.stopDictation();
    this.cancelVoiceHold();
    this.awaitingSpeechReply = undefined;
    this.reader.stop();
    this.speakingId = '';
    this.speechRevision += 1;
    this.cancelPin();
    this.cancelSendWatch();
    this.resetStreams();
    this.userScrolling = false;
    this.jumpingToEnd = false;
    this.resumeFollow();
    this.browserAddress = '';
    this.marks.cancelEdit();
    this.marks.cancelReply();
    this.editingId = '';
    this.replying = undefined;
    this.draftBeforeEdit = '';
    this.openComposer();
    this.earlierMessages = [];
    this.setMessages([]);
    this.jumpedMessageId = '';
    this.highlightedMessageId = '';
    this.leadLinks = undefined;
    this.loadLeadLinks();
    this.restoreSends();
    this.error = '';
    this.model = '';
    this.generating = false;
    this.sending = false;
    this.uploading = false;
    this.pendingImage = undefined;
    this.expandedTools = [];
    this.openDetails = [];
    this.load();
  }

  private setMessages(messages: ChatMessageDto[]): void {
    const combined: ChatMessageDto[] = [];
    const seen = new Set<string>();
    for (const message of this.earlierMessages.concat(messages)) {
      const key = message.sendKey();
      if (seen.has(key) || this.ledger?.isTombstoned(message.id) === true) {
        continue;
      }
      seen.add(key);
      combined.push(message);
    }
    this.messages = combined;
    this.chatRows.replace(combined);
  }

  private openComposer(): void {
    this.activeThreadId = this.thread?.id;
    this.draft = this.drafts.open(this.getUIContext().getHostContext(), this.draftHostId, this.activeThreadId ?? '');
    if (this.initialDraft !== undefined) {
      this.updateDraft(this.initialDraft);
      this.initialDraft = undefined;
    }
  }

  private updateDraft(text: string): void {
    if (text !== this.draft) {
      this.draft = text;
      this.drafts.save(text);
    }
  }

  private onInitialMessageChanged(): void {
    this.jumpToInitialMessage();
  }

  private loadLeadLinks(): void {
    const client = this.leadClient;
    const threadId = this.thread?.id;
    const request = ++this.leadRequest;
    if (client === undefined || threadId === undefined || threadId.startsWith('draft-')) {
      this.leadLinks = undefined;
      return;
    }
    client.links(`alma:${threadId}`).then((links: LeadLinks) => {
      if (request === this.leadRequest && this.thread?.id === threadId) {
        this.leadLinks = links;
      }
    }).catch(() => {
      if (request === this.leadRequest && this.thread?.id === threadId) {
        this.leadLinks = undefined;
      }
    });
  }

  private latestLeadHandoff(links: LeadLinks): LeadLinkRef | undefined {
    let latest: LeadLinkRef | undefined = undefined;
    for (const link of links.handoffTo) {
      if (latest === undefined || link.at >= latest.at) {
        latest = link;
      }
    }
    return latest;
  }

  private hasLatestLeadHandoff(): boolean {
    return this.leadLinks !== undefined && this.latestLeadHandoff(this.leadLinks) !== undefined;
  }

  private latestLeadHandoffTitle(): string {
    const links = this.leadLinks;
    if (links === undefined) {
      return '';
    }
    const target = this.latestLeadHandoff(links);
    if (target === undefined) {
      return '';
    }
    const place = target.open.computer.length > 0
      ? ` · ${target.agent} on ${target.open.computer}`
      : (target.agent.length > 0 ? ` · ${target.agent}` : '');
    return this.zh ? `已在 ${target.title} 继续${place}` : `Continued in ${target.title}${place}`;
  }

  private latestLeadHandoffOpen(): LeadOpen {
    const links = this.leadLinks;
    if (links === undefined) {
      return new LeadOpen();
    }
    return this.latestLeadHandoff(links)?.open ?? new LeadOpen();
  }

  build() {
    Column() {
      this.header()
      this.leadBanners()
      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Stack({ alignContent: Alignment.BottomEnd }) {
          List({ scroller: this.messageScroller, initialIndex: Math.max(0, this.messages.length - 1) }) {
            LazyForEach(this.chatRows, (row: ChatMessageDto) => {
              ListItem() {
                Column({ space: 4 }) {
                  Text(row.role === 'user' ? 'You' : 'Alma')
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                  this.messageBody(row)
                  if (this.retryableSends.includes(row.id)) {
                    Row({ space: Tokens.spaceSm }) {
                      Text(this.zh ? '消息未送达' : 'Message not delivered')
                        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
                      Button(this.zh ? '重试' : 'Retry')
                        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.accent())
                        .backgroundColor(Color.Transparent).height(36)
                        .enabled(this.retrying.length === 0 && !this.sending && !this.generating)
                        .onClick(() => { this.retrySend(row.id); })
                    }
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
                .backgroundColor(this.highlightedMessageId === row.id ? (this.dark() ? '#35353d' : '#f1f0e9') : Color.Transparent)
                .borderRadius(10)
                .gesture(LongPressGesture().onAction(() => {
                  this.messageActions(row);
                }))
              }
              .onAreaChange((before: Area, after: Area) => {
                if (before.height !== after.height) {
                  this.requestPin();
                }
              })
            }, (message: ChatMessageDto) => message.sendKey())
          }
          .width('100%')
          .height('100%')
          .contentEndOffset(Tokens.spaceSm)
          .edgeEffect(EdgeEffect.None)
          .onWillScroll((offset: number, state: ScrollState, source: ScrollSource) => {
            if (offset === 0 || source === ScrollSource.SCROLLER || source === ScrollSource.SCROLLER_ANIMATION
              || source === ScrollSource.EDGE_EFFECT) {
              return;
            }
            this.userScrolling = true;
            this.jumpingToEnd = false;
            if (offset < 0) {
              this.following = false;
            }
          })
          .onScrollStop(() => {
            this.userScrolling = false;
            if (this.jumpingToEnd || this.messageScroller.isAtEnd()) {
              this.resumeFollow();
            }
            this.jumpingToEnd = false;
            this.requestPin();
          })
          .onAreaChange((before: Area, after: Area) => {
            if (before.height !== after.height || before.width !== after.width) {
              this.requestPin();
            }
          })
          if (!this.following) {
            Row() {
              FloatingActionSurface({
                dark: this.dark(),
                effects: this.floatingEffects,
                label: this.endActionLabel(),
                actionId: 'chatScrollToBottom',
                onTap: () => { this.jumpToEnd(); }
              }) {
                Row({ space: 5 }) {
                  if (this.generating) {
                    Circle({ width: 6, height: 6 }).fill(this.secondary())
                  }
                  SymbolGlyph($r('sys.symbol.arrow_down'))
                    .fontSize(16)
                    .fontColor([this.fg()])
                  if (!this.generating && this.unseenBelow > 0) {
                    Text(`${this.unseenBelow}`)
                      .fontSize(this.fs(Tokens.textCaption))
                      .fontColor(this.fg())
                  }
                }
              }
            }
            .margin({ right: Tokens.spaceMd, bottom: Tokens.spaceSm })
            .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      if (this.visibleQuestions().length > 0 || this.visibleApprovals().length > 0) {
        this.handoffCards()
      }
      this.leadStrip()
      this.composer()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindContentCover(this.browserAddress.length > 0, this.browser(), {
      modalTransition: this.floatingEffects ? ModalTransition.DEFAULT : ModalTransition.NONE,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => {
        action.dismiss();
      },
      onDisappear: () => {
        this.browserAddress = '';
      }
    })
    .bindSheet($$this.showLeadPanel, this.leadPanel(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background
    })
  }

  @Builder
  private leadBanners() {
    if (this.leadLinks !== undefined) {
      Column({ space: Tokens.spaceXs }) {
        if (this.leadLinks.ledBy !== undefined) {
          this.leadBanner(this.zh ? `由 ${this.leadLinks.ledBy.title} 带领` : `Led by ${this.leadLinks.ledBy.title}`, this.leadLinks.ledBy.open)
        }
        if (this.leadLinks.handoffFrom !== undefined) {
          this.leadBanner(this.zh ? `接续自 ${this.leadLinks.handoffFrom.title}` : `Continued from ${this.leadLinks.handoffFrom.title}`, this.leadLinks.handoffFrom.open)
        }
        if (this.hasLatestLeadHandoff()) {
          this.leadBanner(this.latestLeadHandoffTitle(), this.latestLeadHandoffOpen())
        }
      }
      .width('100%').alignItems(HorizontalAlign.Center)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
    }
  }

  @Builder
  private leadBanner(title: string, open: LeadOpen) {
    Button(title)
      .width('100%').height(30).borderRadius(15)
      .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
      .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
      .onClick(() => { this.onOpenLeadTarget?.(open); })
  }

  @Builder
  private leadStrip() {
    if (this.leadLinks !== undefined) {
      if (this.leadLinks.shown().length > 0 || this.leadLinks.lead?.active === true) {
        Button(this.leadLinks.shown().length === 0 ? (this.zh ? 'Lead 模式' : 'Lead mode') : (this.zh
          ? `${this.leadLinks.shown().length} 个线程`
          : `${this.leadLinks.shown().length} ${this.leadLinks.shown().length === 1 ? 'thread' : 'threads'}`))
          .width('100%').height(38).borderRadius(19)
          .fontSize(this.fs(Tokens.textCaption)).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .onClick(() => { this.showLeadPanel = true; })
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
    }
  }

  @Builder
  private leadPanel() {
    Column() {
      Row() {
        Text(this.leadLinks?.lead?.title ?? (this.zh ? 'Lead' : 'Lead'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Button(this.zh ? '完成' : 'Done').height(34).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.showLeadPanel = false; })
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      if (this.leadLinks !== undefined && this.leadLinks.shown().length > 0) {
        List() {
          ForEach(this.leadLinks.shown(), (child: LeadChild) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                Column({ space: 3 }) {
                  Text(child.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).maxLines(1)
                  Text(child.state.replace('_', ' ')).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text('›').fontSize(20).fontColor(this.secondary())
              }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
                .onClick(() => {
                  this.showLeadPanel = false;
                  this.onOpenLeadTarget?.(child.open);
                })
            }
          }, (child: LeadChild) => child.ref)
        }.width('100%').layoutWeight(1)
      } else {
        Text(this.zh ? '还没有线程' : 'No threads yet.')
          .fontSize(Tokens.textBody).fontColor(this.secondary()).width('100%').padding(Tokens.spaceMd)
      }
    }
    .width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private browser() {
    ChatBrowser({
      address: this.browserAddress,
      dark: this.dark(),
      effects: this.floatingEffects,
      zh: this.zh,
      onClose: () => { this.browserAddress = ''; }
    })
  }

  private openLink(href: string): void {
    const address = chatWebUrl(href);
    if (address.length === 0) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    if (canIUse('SystemCapability.Web.Webview.Core')) {
      this.browserAddress = address;
    } else {
      openSystemBrowser(this.getUIContext().getHostContext() as common.UIAbilityContext | undefined, address)
        .catch(() => { this.error = this.zh ? '无法打开网页' : 'Could not open the web page'; });
    }
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_backward'),
        iconSize: 20,
        diameter: 36,
        tint: this.fg(),
        dark: this.dark(),
        label: 'Back',
        onTap: () => {
          this.onBack?.();
        }
      })
      Text(this.thread?.title !== undefined && this.thread.title.length > 0 ? this.thread.title : 'Untitled')
        .fontSize(this.fs(Tokens.textBody))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.models.length > 0) {
        // The model picker: what the composer sends with.
        Button(this.model.length > 0 ? this.model : 'Model')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.chooseModel();
          })
      }
      if (this.chosenModelReasoning()) {
        // The reasoning effort, only for a model that reasons.
        Button(this.effort.length > 0 ? this.effort : 'Effort')
          .fontSize(this.fs(Tokens.textCaption))
          .height(28)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.chooseEffort();
          })
      }
      Button('Files')
        .fontSize(Tokens.textCaption)
        .height(28)
        .borderRadius(8)
        .fontColor(this.secondary())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.onOpenWorkspace?.();
        })
      if (this.generating) {
        LoadingProgress()
          .width(16)
          .height(16)
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  private endActionLabel(): string {
    if (this.generating) {
      return this.zh ? '跟随实时回复' : 'Follow live reply';
    }
    if (this.unseenBelow > 0) {
      return this.zh ? `跳到 ${this.unseenBelow} 条新消息` : `Jump to ${this.unseenBelow} new`;
    }
    return this.zh ? '滚动到底部' : 'Scroll to bottom';
  }

  private jumpToEnd(): void {
    this.resumeFollow();
    Haptics.selection();
    if (this.floatingEffects && !this.messageScroller.isAtEnd()) {
      this.jumpingToEnd = true;
      this.messageScroller.scrollToIndex(this.messages.length - 1, true, ScrollAlign.END);
    } else {
      this.requestPin();
    }
  }

  private resumeFollow(): void {
    this.following = true;
    this.unseenBelow = 0;
  }

  /** Coalesce the row/viewport layout notifications into one trailing pin. */
  private requestPin(): void {
    if (!this.following || this.userScrolling || this.jumpingToEnd || this.pinTimer !== -1 || this.loading
      || this.messages.length === 0) {
      return;
    }
    this.pinTimer = setTimeout(() => {
      this.pinTimer = -1;
      if (this.following && !this.userScrolling && !this.jumpingToEnd && !this.loading && this.messages.length > 0
        && !this.messageScroller.isAtEnd()) {
        this.messageScroller.scrollEdge(Edge.Bottom);
      }
    }, 0);
  }

  private cancelPin(): void {
    if (this.pinTimer !== -1) {
      clearTimeout(this.pinTimer);
      this.pinTimer = -1;
    }
  }

  /**
   * The handoff cards for this thread: pending AskUserQuestion requests and
   * pending tool approvals. A request whose `threadId` is absent shows on
   * every thread, as both clients do.
   */
  @Builder
  private handoffCards() {
    Scroll() {
      Column({ space: 8 }) {
        ForEach(this.visibleQuestions(), (request: PendingQuestion) => {
          this.questionCard(request)
        }, (request: PendingQuestion) => `q-${request.requestId}`)
        ForEach(this.visibleApprovals(), (request: PendingApproval) => {
          this.approvalCard(request)
        }, (request: PendingApproval) => `a-${request.requestId}`)
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    }
    .width('100%')
    .constraintSize({ maxHeight: 360 })
  }

  /** AskUserQuestion card: options, custom answer, Submit and Skip. */
  @Builder
  private questionCard(request: PendingQuestion) {
    Column({ space: 8 }) {
      ForEach(request.questions, (question: UserQuestion, index: number) => {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            if (question.header.length > 0) {
              Text(question.header.toUpperCase())
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.accent())
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .borderRadius(10)
                .backgroundColor(this.inputColor())
            }
            Blank()
            if (request.questions.length > 1) {
              Text(`${question.id + 1}/${request.questions.length}`)
                .fontSize(10)
                .fontColor(this.secondary())
            }
          }
          .width('100%')
          Text(question.question)
            .fontSize(this.fs(Tokens.textBody))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.fg())
            .width('100%')
          ForEach(question.options, (option: UserQuestionOption) => {
            Row({ space: 8 }) {
              Text(this.selected(request, index, option.label) ? '✓' : '')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.selected(request, index, option.label) ? this.primaryFg() : this.secondary())
                .width(18)
                .height(18)
                .textAlign(TextAlign.Center)
                .borderRadius(question.multiSelect ? 5 : 9)
                .border({ width: 1.5, color: this.selected(request, index, option.label) ? this.accent() : this.secondary() })
                .backgroundColor(this.selected(request, index, option.label) ? this.accent() : Color.Transparent)
              Column({ space: 2 }) {
                Text(option.label)
                  .fontSize(this.fs(Tokens.textBody))
                  .fontWeight(this.selected(request, index, option.label) ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.fg())
                if (option.description !== undefined && option.description.length > 0) {
                  Text(option.description)
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .onClick(() => {
              this.toggleOption(request, index, question, option.label);
            })
          }, (option: UserQuestionOption) => option.label)
          if (question.allowCustomAnswer) {
            TextInput({ placeholder: 'Something else…', text: this.answerFor(request, index).custom })
              .width('100%')
              .height(38)
              .borderRadius(10)
              .backgroundColor(this.inputColor())
              .fontColor(this.fg())
              .placeholderColor(this.secondary())
              .type(question.isSecret ? InputType.Password : InputType.Normal)
              .onChange((value: string) => {
                this.setAnswer(request, index, this.answerFor(request, index).withCustom(value, question.multiSelect));
              })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }, (question: UserQuestion) => `${question.id}`)
      Row({ space: 8 }) {
        Button('Skip')
          .fontSize(this.fs(Tokens.textBody))
          .height(34)
          .borderRadius(17)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .enabled(this.sendingRequestId !== request.requestId)
          .onClick(() => {
            this.submitQuestion(request, false);
          })
        Blank()
        Button('Submit')
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .height(34)
          .borderRadius(17)
          .fontColor(this.primaryFg())
          .backgroundColor(this.questionComplete(request) ? this.accent() : this.disabledColor())
          .enabled(this.questionComplete(request) && this.sendingRequestId !== request.requestId)
          .onClick(() => {
            this.submitQuestion(request, true);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(Tokens.radiusCard)
    .backgroundColor(this.cardColor())
    .border({ width: 1, color: this.accentBorderColor() })
  }

  /** Tool approval card: Deny, Allow in Chat, Allow, and auto-approve link. */
  @Builder
  private approvalCard(request: PendingApproval) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(request.danger ? '!' : '?')
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Bold)
          .fontColor(request.danger ? this.danger() : this.waitingColor())
        Text(request.shownTitle())
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
      }
      .width('100%')
      if (request.asked() !== undefined) {
        Text(request.asked() ?? '')
          .fontSize(this.fs(Tokens.textCaption))
          .fontFamily('monospace')
          .fontColor(this.fg())
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
      }
      if (request.description !== undefined && request.description.length > 0) {
        Text(request.description)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
      }
      Row({ space: 8 }) {
        Button('Deny')
          .fontSize(this.fs(Tokens.textCaption))
          .fontWeight(FontWeight.Medium)
          .height(38)
          .layoutWeight(1)
          .borderRadius(19)
          .fontColor(this.fg())
          .backgroundColor(this.pickedAction === 'deny' ? this.pickedBtnColor() : this.inputColor())
          .enabled(this.sendingRequestId !== request.requestId)
          .onClick(() => {
            this.submitApproval(request, 'deny');
          })
        Button('Allow in Chat')
          .fontSize(this.fs(Tokens.textCaption))
          .fontWeight(FontWeight.Medium)
          .height(38)
          .layoutWeight(1)
          .borderRadius(19)
          .fontColor(this.fg())
          .backgroundColor(this.pickedAction === 'allow_always' ? this.pickedBtnColor() : this.inputColor())
          .enabled(this.sendingRequestId !== request.requestId)
          .onClick(() => {
            this.submitApproval(request, 'allow_always');
          })
        Button('Allow')
          .fontSize(this.fs(Tokens.textCaption))
          .fontWeight(FontWeight.Medium)
          .height(38)
          .layoutWeight(1)
          .borderRadius(19)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(this.sendingRequestId !== request.requestId)
          .onClick(() => {
            this.submitApproval(request, 'allow_once');
          })
      }
      .width('100%')
      Text('Run every tool without asking from now on')
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .width('100%')
        .textAlign(TextAlign.End)
        .onClick(() => {
          if (this.sendingRequestId === request.requestId) {
            return;
          }
          this.sendingRequestId = request.requestId;
          this.pickedAction = 'allow_all';
          this.onApproveAllTools?.(request);
          this.sendingRequestId = '';
          this.pickedAction = '';
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(Tokens.radiusCard)
    .backgroundColor(this.cardColor())
    .border({ width: 1, color: this.pickedAction.length > 0 ? this.secondary() : (request.danger ? this.danger() : this.waitingColor()) })
  }

  /** Pending questions for the open thread (no threadId -> always shown). */
  private visibleQuestions(): PendingQuestion[] {
    const id = this.thread?.id ?? '';
    const out: PendingQuestion[] = [];
    for (const q of this.pendingQuestions) {
      if (q.threadId === undefined || q.threadId.length === 0 || id.length === 0 || q.threadId === id) {
        out.push(q);
      }
    }
    return out;
  }

  /** Pending approvals for the open thread (no threadId -> always shown). */
  private visibleApprovals(): PendingApproval[] {
    const id = this.thread?.id ?? '';
    const out: PendingApproval[] = [];
    for (const a of this.pendingApprovals) {
      if (a.threadId === undefined || a.threadId.length === 0 || id.length === 0 || a.threadId === id) {
        out.push(a);
      }
    }
    return out;
  }

  /** The in-progress answer for one question of a request. */
  private answerFor(request: PendingQuestion, index: number): QuestionAnswer {
    for (const draft of this.questionDrafts) {
      if (draft.requestId === request.requestId) {
        if (index >= 0 && index < draft.answers.length) {
          return draft.answers[index];
        }
        return new QuestionAnswer();
      }
    }
    return new QuestionAnswer();
  }

  /** Stores one question's answer, replacing the array so the UI updates. */
  private setAnswer(request: PendingQuestion, index: number, answer: QuestionAnswer): void {
    const current: QuestionAnswer[] = [];
    for (let i = 0; i < request.questions.length; i++) {
      current.push(i === index ? answer : this.answerFor(request, i).copy());
    }
    const next: QuestionDraft[] = [];
    let replaced = false;
    for (const draft of this.questionDrafts) {
      if (draft.requestId === request.requestId) {
        const copy = new QuestionDraft();
        copy.requestId = draft.requestId;
        copy.answers = current;
        next.push(copy);
        replaced = true;
      } else {
        next.push(draft);
      }
    }
    if (!replaced) {
      const draft = new QuestionDraft();
      draft.requestId = request.requestId;
      draft.answers = current;
      next.push(draft);
    }
    this.questionDrafts = next;
  }

  private selected(request: PendingQuestion, index: number, label: string): boolean {
    return this.answerFor(request, index).selected.indexOf(label) >= 0;
  }

  private toggleOption(request: PendingQuestion, index: number, question: UserQuestion, label: string): void {
    this.setAnswer(request, index, this.answerFor(request, index).toggle(label, question.multiSelect));
  }

  private questionComplete(request: PendingQuestion): boolean {
    if (request.questions.length === 0) {
      return false;
    }
    for (let i = 0; i < request.questions.length; i++) {
      if (!this.answerFor(request, i).isAnswered()) {
        return false;
      }
    }
    return true;
  }

  /** Sends the answers (accept) or skips the request (decline, no answers). */
  private submitQuestion(request: PendingQuestion, accept: boolean): void {
    if (this.sendingRequestId === request.requestId) {
      return;
    }
    this.sendingRequestId = request.requestId;
    const answers: QuestionAnswer[] | undefined = accept ? this.collectedAnswers(request) : undefined;
    this.onAnswerQuestion?.(request.requestId, accept ? 'accept' : 'decline', answers);
    this.sendingRequestId = '';
    const remaining: QuestionDraft[] = [];
    for (const draft of this.questionDrafts) {
      if (draft.requestId !== request.requestId) {
        remaining.push(draft);
      }
    }
    this.questionDrafts = remaining;
  }

  private collectedAnswers(request: PendingQuestion): QuestionAnswer[] {
    const out: QuestionAnswer[] = [];
    for (let i = 0; i < request.questions.length; i++) {
      out.push(this.answerFor(request, i).copy());
    }
    return out;
  }

  private submitApproval(request: PendingApproval, action: string): void {
    if (this.sendingRequestId === request.requestId) {
      return;
    }
    this.sendingRequestId = request.requestId;
    this.pickedAction = action;
    this.onAnswerApproval?.(request.requestId, action);
    this.sendingRequestId = '';
    this.pickedAction = '';
  }

  private accent(): string {
    return this.dark() ? Palette.primaryDark : Palette.primary;
  }

  private accentBorderColor(): string {
    return this.dark() ? '#59c6c8ce' : '#5945474e';
  }

  private primaryFg(): string {
    return this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground;
  }

  private cardColor(): string {
    return this.dark() ? '#232327' : '#f9f9fb';
  }

  private disabledColor(): string {
    return this.dark() ? '#8b8b94' : '#d0d0d6';
  }

  private waitingColor(): string {
    return this.dark() ? '#cba887' : '#ae7d53';
  }

  private pickedBtnColor(): string {
    return this.dark() ? '#2d2d33' : '#e3e3e8';
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.danger())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      if (this.editingId.length > 0) {
        // An edit owns the field: the strip names the message it replaces and
        // a cancel puts the composer's earlier draft back (iOS `EditingStrip`).
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor([this.secondary()])
          Text('Editing your message')
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          IconButton({
            icon: $r('sys.symbol.xmark'),
            iconSize: 12,
            diameter: 26,
            tint: this.secondary(),
            dark: this.dark(),
            label: 'Cancel edit',
            onTap: () => {
              this.cancelEdit();
            }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 6, bottom: 6 })
        .backgroundColor(this.inputColor())
      } else if (this.replying !== undefined) {
        // A reply (or a quote) the next send carries: who it answers and the
        // passage, with a cancel (iOS `ReplyStrip` / Android's reply bar).
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(`Replying to ${this.replying.role === 'user' ? 'yourself' : 'Alma'}`)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
            Text(this.replying.cite !== undefined && this.replying.cite.text.length > 0
              ? this.replying.cite.text
              : this.replying.excerpt)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.fg())
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 8, top: 2, bottom: 2 })
          .border({ width: { left: 2 }, color: this.dark() ? Palette.primaryDark : Palette.primary })
          IconButton({
            icon: $r('sys.symbol.xmark'),
            iconSize: 12,
            diameter: 26,
            tint: this.secondary(),
            dark: this.dark(),
            label: 'Cancel reply',
            onTap: () => {
              this.cancelReply();
            }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 6, bottom: 6 })
        .backgroundColor(this.inputColor())
      }
      if (this.pendingImage !== undefined) {
        // The attached image waiting to go with the next message: a chip with
        // its name and a remove button, as the compositors on both phones have.
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.paperclip'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor([this.secondary()])
          Text(this.pendingImage.filename)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.fg())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          IconButton({
            icon: $r('sys.symbol.xmark'),
            iconSize: 12,
            diameter: 26,
            tint: this.secondary(),
            dark: this.dark(),
            label: 'Remove image',
            onTap: () => {
              this.pendingImage = undefined;
            }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 6, bottom: 6 })
        .backgroundColor(this.inputColor())
      }
      Row({ space: 8 }) {
        if (this.usage !== undefined) {
          // The context gauge: "48K · 12%", as the composer's ring shows it.
          Text(`${ContextUsage.brief(this.usage.totalTokens)} · ${this.usage.shown()}%`)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .padding({ left: Tokens.spaceMd })
        }
        // The field spans the whole row. Sharing it with four controls squeezed
        // it into a narrow column on a phone (the placeholder stacked into three
        // lines), so the actions sit on their own row underneath.
        TextArea({ placeholder: 'Message Alma…', text: this.draft })
          .id('chatComposer')
          .layoutWeight(1)
          .constraintSize({ minHeight: 40, maxHeight: 116 })
          .enterKeyType(EnterKeyType.NEW_LINE)
          .fontSize(this.fs(Tokens.textBody))
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .enabled(!this.sending && !this.voicePolishing)
          .onChange((value: string) => {
            this.updateDraft(value);
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      if (this.voiceHolding) {
        Column({ space: 8 }) {
          Text(this.voiceTarget === 'cancel'
            ? (this.zh ? '松开即可取消' : 'Release to cancel')
            : this.voiceTarget === 'edit'
            ? (this.zh ? '松开即可编辑' : 'Release to edit')
            : this.voiceTarget === 'polish'
            ? (this.zh ? '松开即可润色' : 'Release to polish')
            : this.voiceTranscript.length > 0
            ? `${this.zh ? '正在录音' : 'Recording'} · ${this.voiceTranscript}`
            : (this.zh ? '正在录音…松开即可发送' : 'Recording… release to send'))
            .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
            .width('100%')
          Row({ space: 8 }) {
            Button(this.zh ? '取消' : 'Cancel')
              .layoutWeight(1)
              .height(36)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.voiceTarget === 'cancel' ? Color.White : this.fg())
              .backgroundColor(this.voiceTarget === 'cancel' ? this.danger() : this.inputColor())
              .onAreaChange((_: Area, area: Area) => { this.voiceCancelArea = area; })
              .onClick(() => { this.finishVoiceHold('cancel'); })
            Button(this.zh ? '编辑' : 'Edit')
              .layoutWeight(1)
              .height(36)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.voiceTarget === 'edit' ? this.primaryFg() : this.fg())
              .backgroundColor(this.voiceTarget === 'edit' ? this.accent() : this.inputColor())
              .onAreaChange((_: Area, area: Area) => { this.voiceEditArea = area; })
              .onClick(() => { this.finishVoiceHold('edit'); })
            Button(this.zh ? '润色' : 'Polish')
              .layoutWeight(1)
              .height(36)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.voiceTarget === 'polish' ? this.primaryFg() : this.fg())
              .backgroundColor(this.voiceTarget === 'polish' ? this.accent() : this.inputColor())
              .onAreaChange((_: Area, area: Area) => { this.voicePolishArea = area; })
              .onClick(() => { this.finishVoiceHold('polish'); })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 4 })
      } else if (this.voicePolishing) {
        Row({ space: 8 }) {
          Text(this.zh ? '正在润色…' : 'Polishing…')
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .layoutWeight(1)
          Button(this.zh ? '使用原文' : 'Use original')
            .height(34)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.fg())
            .backgroundColor(this.inputColor())
            .onClick(() => { this.skipVoicePolish(); })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 4 })
      }
      Row({ space: 8 }) {
        IconButton({
          icon: this.dictating ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.mic'),
          iconSize: 18,
          diameter: 40,
          tint: this.dictating ? this.danger() : this.secondary(),
          dark: this.dark(),
          label: this.dictating ? 'Stop dictation' : (this.zh ? '语音输入，长按发送语音消息' : 'Dictate or hold to send a voice message'),
          onTap: () => {
            if (this.voiceHoldTriggered) {
              return;
            }
            if (SpeechPrefs.dictationEnabled && !this.sending) {
              this.toggleDictation();
            }
          }
        })
          .gesture(LongPressGesture({ duration: 250 }).onAction(() => { this.beginVoiceHold(); })
            .onActionEnd(() => { this.finishVoiceHold(); }))
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down && event.touches.length > 0) {
              this.voiceTouchStartY = event.touches[0].y;
              this.voiceTouchStartAt = Date.now();
              this.voiceTarget = '';
            } else if (event.type === TouchType.Move && this.voiceHolding && event.touches.length > 0) {
              const touch = event.touches[0];
              const target = this.voiceTargetAt(Number(touch.windowX), Number(touch.windowY));
              this.voiceTarget = target.length > 0 ? target
                : (touch.y - this.voiceTouchStartY <= -60 ? 'cancel' : '');
            } else if (event.type === TouchType.Cancel) {
              this.cancelVoiceHold();
            }
          })
        IconButton({
          icon: $r('sys.symbol.paperclip'),
          iconSize: 18,
          diameter: 40,
          tint: this.secondary(),
          dark: this.dark(),
          label: 'Attach image',
          onTap: () => {
            if (!this.sending && !this.uploading) {
              this.pickImage();
            }
          }
        })
        Blank()
        IconButton({
          icon: $r('sys.symbol.arrow_clockwise'),
          iconSize: 18,
          diameter: 40,
          tint: this.secondary(),
          dark: this.dark(),
          label: 'Regenerate',
          onTap: () => {
            if (!this.generating) {
              this.regenerate();
            }
          }
        })
        if (this.generating) {
          Button('Stop')
            .fontSize(this.fs(Tokens.textBody))
            .height(40)
            .borderRadius(10)
            .fontColor(this.danger())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.stopGenerating();
            })
        } else {
          Button('Send')
            .fontSize(this.fs(Tokens.textBody))
            .height(40)
            .borderRadius(10)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .enabled(!this.loading && !this.sending && !this.uploading
              && (this.draft.trim().length > 0 || this.pendingImage !== undefined))
            .onClick(() => {
              this.send();
            })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
    }
    .width('100%')
  }

  /** Opens the system photo picker and keeps the chosen image as a pending chip. */
  private pickImage(): void {
    const navigation = this.navigation;
    ImagePicker.pick()
      .then((picked: PickedImage | undefined) => {
        if (picked !== undefined && navigation === this.navigation) {
          this.pendingImage = picked;
        }
      })
      .catch(() => {
        Logger.warn('image pick failed');
      });
  }

  /**
   * Dictation: open the microphone and stream the recognized text into the
   * composer. Partial results replace the tail they came from, so the draft
   * reads naturally while the user talks; the final result stays in the box.
   */
  private toggleDictation(): void {
    if (this.dictating) {
      this.stopDictation();
      return;
    }
    this.stopSpeechForMicrophone();
    this.dictationBase = this.draft;
    const session = new SpeechRecognizeSession(
      (partial: string): void => {
        this.updateDraft(this.dictationBase.length > 0
          ? `${this.dictationBase} ${partial}`.trim()
          : partial);
      },
      (finalText: string): void => {
        this.updateDraft(this.dictationBase.length > 0
          ? `${this.dictationBase} ${finalText}`.trim()
          : finalText);
        this.dictating = false;
        this.dictation = undefined;
      },
      (message: string): void => {
        this.error = message;
        this.dictating = false;
        this.dictation = undefined;
      });
    this.dictation = session;
    this.dictating = true;
    const context = this.getUIContext().getHostContext();
    SpeechRecognizeSession.ensureMicrophone(context).then((allowed: boolean) => {
      if (!allowed) {
        this.dictating = false;
        this.dictation = undefined;
        this.error = 'Microphone access is off. Allow it in Settings to dictate.';
        return;
      }
      session.start('zh-CN').then((ok: boolean) => {
        if (!ok) {
          this.dictating = false;
          this.dictation = undefined;
          this.error = 'Speech recognition is unavailable on this device.';
        }
      });
    });
  }

  private stopDictation(): void {
    this.dictation?.cancel();
    this.dictation = undefined;
    this.dictating = false;
  }

  private beginVoiceHold(): void {
    if (this.sending || this.loading || this.voicePolishing || !SpeechPrefs.dictationEnabled) {
      return;
    }
    this.stopSpeechForMicrophone();
    const context = this.getUIContext().getHostContext();
    const recorder = new VoiceNoteRecorder(context as common.UIAbilityContext | undefined,
      (text: string) => { this.voiceTranscript = text; });
    this.stopDictation();
    this.getUIContext().getFocusController().clearFocus();
    this.voicePolishRevision += 1;
    this.voiceHoldTriggered = true;
    this.voiceHolding = true;
    this.voiceTarget = '';
    this.voiceCancelArea = undefined;
    this.voiceEditArea = undefined;
    this.voicePolishArea = undefined;
    this.voiceTranscript = '';
    this.voiceRecorder = recorder;
    this.voiceStart = recorder.start();
  }

  private voiceTargetAt(screenX: number, screenY: number): string {
    if (this.containsVoiceTarget(this.voiceCancelArea, screenX, screenY)) {
      return 'cancel';
    }
    if (this.containsVoiceTarget(this.voiceEditArea, screenX, screenY)) {
      return 'edit';
    }
    if (this.containsVoiceTarget(this.voicePolishArea, screenX, screenY)) {
      return 'polish';
    }
    return '';
  }

  private containsVoiceTarget(area: Area | undefined, screenX: number, screenY: number): boolean {
    if (area === undefined) {
      return false;
    }
    const x = Number(area.globalPosition.x);
    const y = Number(area.globalPosition.y);
    const width = Number(area.width);
    const height = Number(area.height);
    return screenX >= x && screenX <= x + width && screenY >= y && screenY <= y + height;
  }

  private finishVoiceHold(requestedTarget: string = ''): void {
    const recorder = this.voiceRecorder;
    const start = this.voiceStart;
    if (recorder === undefined || start === undefined) {
      return;
    }
    const navigation = this.navigation;
    const target = requestedTarget.length > 0 ? requestedTarget : this.voiceTarget;
    const cancelled = target === 'cancel';
    const tooShort = Date.now() - this.voiceTouchStartAt < 500 && target !== 'edit' && target !== 'polish';
    this.voiceRecorder = undefined;
    this.voiceStart = undefined;
    this.voiceHolding = false;
    this.voiceTarget = '';
    start.then(async (started: boolean) => {
      if (cancelled || tooShort) {
        await recorder.cancel();
        this.clearVoiceHoldClick();
        return;
      }
      if (!started) {
        this.error = recorder.errorMessage();
        await recorder.cancel();
        this.clearVoiceHoldClick();
        return;
      }
      const recording = await recorder.finish();
      this.clearVoiceHoldClick();
      if (recording === undefined) {
        this.error = recorder.errorMessage().length > 0 ? recorder.errorMessage()
          : (this.zh ? '没有录到语音。' : 'No voice was recorded.');
        return;
      }
      if (navigation !== this.navigation) {
        this.deleteVoiceFile(recording.path);
        return;
      }
      const words = recording.transcript.trim();
      if (target === 'edit' || target === 'polish') {
        this.deleteVoiceFile(recording.path);
        if (words.length === 0) {
          return;
        }
        if (target === 'edit') {
          this.placeVoiceWords(words);
        } else {
          this.polishVoiceWords(words, navigation);
        }
        return;
      }
      const before = this.draft.trim();
      const voiceOnly = before.length === 0 && this.pendingImage === undefined;
      const text = before.length === 0 ? words : (words.length === 0 ? before : `${before} ${words}`);
      this.updateDraft(text);
      if (voiceOnly) {
        this.send(new VoiceSend(recording.path, recording.durationMs, recording.waveform));
      } else {
        this.deleteVoiceFile(recording.path);
        this.send();
      }
    }).catch((error: Error) => {
      this.error = error.message;
      this.clearVoiceHoldClick();
    });
  }

  private cancelVoiceHold(): void {
    const recorder = this.voiceRecorder;
    this.voiceRecorder = undefined;
    this.voiceStart = undefined;
    this.voiceHolding = false;
    this.voiceTarget = '';
    this.voicePolishing = false;
    this.voicePolishRevision += 1;
    this.voiceHoldTriggered = false;
    if (recorder !== undefined) {
      recorder.cancel().catch(() => {});
    }
  }

  private placeVoiceWords(words: string): void {
    const text = words.trim();
    if (text.length === 0) {
      return;
    }
    const typed = this.draft.trim();
    const separator = this.draft.length > 0 && !/\s$/.test(this.draft) ? ' ' : '';
    this.updateDraft(typed.length === 0 ? text : `${this.draft}${separator}${text}`);
    try {
      this.getUIContext().getFocusController().requestFocus('chatComposer');
    } catch (e) {
      Logger.warn('could not focus the chat composer after voice dictation');
    }
  }

  private async polishVoiceWords(words: string, navigation: number): Promise<void> {
    const revision = this.voicePolishRevision + 1;
    this.voicePolishRevision = revision;
    this.voiceTranscript = words;
    this.voicePolishing = true;
    const polish = this.onPolishDictation;
    let timeoutId: number = -1;
    let polished: string | undefined = undefined;
    try {
      if (polish !== undefined) {
        polished = await Promise.race([
          polish(words),
          new Promise<string | undefined>((resolve: (value: string | undefined) => void) => {
            timeoutId = setTimeout(() => resolve(undefined), 20000);
          })
        ]);
      }
    } catch (e) {
      Logger.warn('voice dictation polish failed');
    }
    if (timeoutId !== -1) {
      clearTimeout(timeoutId);
    }
    if (revision !== this.voicePolishRevision || navigation !== this.navigation) {
      return;
    }
    this.voicePolishing = false;
    const cleaned = polished === undefined ? '' : polished.trim();
    this.placeVoiceWords(cleaned.length === 0 ? words : cleaned);
    if (cleaned.length === 0) {
      this.error = this.zh ? '没能润色，放入的是原话' : "Couldn't polish; these are your own words";
    }
  }

  private skipVoicePolish(): void {
    if (!this.voicePolishing) {
      return;
    }
    const words = this.voiceTranscript;
    this.voicePolishRevision += 1;
    this.voicePolishing = false;
    this.placeVoiceWords(words);
  }

  private clearVoiceHoldClick(): void {
    setTimeout(() => { this.voiceHoldTriggered = false; }, 250);
  }

  private deleteVoiceFile(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (e) {
      Logger.warn('could not remove an unused voice recording');
    }
  }

  /** Remembers the assistant rows already present before a composer send. */
  private expectSpeechReply(threadId: string): void {
    const known = new Set<string>();
    for (const message of this.messages) {
      if (message.role === 'assistant') {
        known.add(message.id);
      }
    }
    this.awaitingSpeechReply = new SpeechReplyWait(threadId, known);
  }

  /** Waits for the final streamed words before checking the reply ledger. */
  private scheduleExpectedReplyRead(): void {
    const wait = this.awaitingSpeechReply;
    const threadId = this.thread?.id;
    if (wait === undefined || threadId === undefined || wait.threadId !== threadId) {
      return;
    }
    const revision = this.generationRevision;
    setTimeout(() => {
      if (this.thread?.id !== threadId || revision !== this.generationRevision || this.generating) {
        return;
      }
      if (this.streamGaps.size > 0) {
        this.load(false, '', true);
        return;
      }
      this.readExpectedReply();
    }, 400);
  }

  /** Reads only assistant messages added after the current composer send. */
  private readExpectedReply(): void {
    const wait = this.awaitingSpeechReply;
    if (wait === undefined || wait.threadId !== this.thread?.id) {
      return;
    }
    if (Date.now() - wait.since >= 15 * 60 * 1000) {
      this.awaitingSpeechReply = undefined;
      return;
    }
    const replies = this.messages.filter((message: ChatMessageDto) =>
      message.role === 'assistant' && !wait.knownAssistantIds.has(message.id)
        && !message.id.startsWith('optimistic-') && !message.isSilentReply
        && !message.isHiddenRepeat && !message.isCompactionSummary
        && SpeechText.hasContent(message.text));
    if (replies.length === 0) {
      return;
    }
    this.awaitingSpeechReply = undefined;
    if (!SpeechPrefs.readReplies) {
      return;
    }
    const last = replies[replies.length - 1];
    this.speakText(last.sendKey(), replies.map((message: ChatMessageDto) => message.text).join('\n'));
  }

  /** Reads one message aloud; tapping again stops it. */
  private speakMessage(message: ChatMessageDto): void {
    this.speakText(message.sendKey(), message.text);
  }

  private speakText(key: string, text: string): void {
    if (this.dictating || this.voiceHolding) {
      return;
    }
    if (this.speakingId === key) {
      this.reader.stop();
      this.speakingId = '';
      this.speechRevision += 1;
      return;
    }
    this.speakingId = key;
    this.speechRevision += 1;
    const revision = this.speechRevision;
    VoiceNotePlayback.stop();
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.reader.speak(text, this.onGenerateTts, context).then((ok: boolean) => {
      if (revision !== this.speechRevision) {
        return;
      }
      this.speakingId = '';
      if (!ok) {
        this.error = 'Text to speech is unavailable on this device.';
      }
    });
  }

  private stopSpeechForMicrophone(): void {
    if (this.speakingId.length === 0) {
      return;
    }
    this.reader.stop();
    this.speakingId = '';
    this.speechRevision += 1;
  }

  /** Stops the running turn: `stop_generation` over the thread socket. */
  private stopGenerating(): void {
    const id = this.thread?.id;
    if (id === undefined) {
      return;
    }
    const ok = this.socket?.stopGeneration(id) ?? false;
    if (!ok) {
      this.error = 'Not connected to your computer — the turn was not stopped.';
    }
  }

  /** Long press: the message's actions (Copy, Delete). */
  private messageActions(message: ChatMessageDto): void {
    this.getUIContext().showActionSheet({
      title: message.role === 'user' ? 'Your message' : 'Alma\'s reply',
      message: 'Choose an action',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: this.messageSheets(message)
    });
  }

  /** The long-press menu's entries: Reply first, then Edit on a sent message. */
  private messageSheets(message: ChatMessageDto): SheetInfo[] {
    const sheets: SheetInfo[] = [];
    if (message.id.startsWith('optimistic-')) {
      sheets.push({ title: 'Copy', action: () => { this.copyMessage(message); } });
      return sheets;
    }
    sheets.push({
      title: 'Reply',
      action: () => {
        this.beginReply(message);
      }
    });
    // Edit applies only to a sent user message the host has stored, and never
    // while a turn is streaming (iOS `MessageRow.swift:552`).
    if (message.role === 'user' && !this.generating) {
      sheets.push({
        title: 'Edit',
        action: () => {
          this.beginEdit(message);
        }
      });
    }
    sheets.push({
      title: 'Copy',
      action: () => {
        this.copyMessage(message);
      }
    });
    sheets.push({
      title: this.speakingId === message.sendKey() ? 'Stop reading' : 'Read aloud',
      action: () => {
        this.speakMessage(message);
      }
    });
    sheets.push({
      title: '👍',
      action: () => {
        this.onReact?.(message.id, '👍', true);
      }
    });
    sheets.push({
      title: '❤️',
      action: () => {
        this.onReact?.(message.id, '❤️', true);
      }
    });
    sheets.push({
      title: '😂',
      action: () => {
        this.onReact?.(message.id, '😂', true);
      }
    });
    sheets.push({
      title: 'Branch from here',
      action: () => {
        const threadId = this.thread?.id;
        if (threadId !== undefined) {
          this.onBranchThread?.(threadId, message.id);
        }
      }
    });
    sheets.push({
      title: 'Delete',
      action: () => {
        this.deleteMessage(message);
      }
    });
    return sheets;
  }

  /** Deletes one message through the host. */
  private deleteMessage(message: ChatMessageDto): void {
    const del = this.onDeleteMessage;
    if (del === undefined) {
      return;
    }
    const navigation = this.navigation;
    del(message.id)
      .then((ok: boolean) => {
        if (!ok || navigation !== this.navigation) {
          return;
        }
        this.ledger?.addTombstone(message.id);
        this.setMessages(this.messages.filter((m: ChatMessageDto) => m.id !== message.id));
      })
      .catch(() => {
        Logger.warn('could not delete the message');
      });
  }

  /**
   * Replies to a message: the composer shows its quote strip and the send
   * carries `metadata.replyTo`. Not while an edit owns the field, as iOS does.
   */
  private beginReply(message: ChatMessageDto): void {
    const id = this.thread?.id ?? message.threadId;
    const text = message.text;
    if (!this.marks.beginReply(message.id, id, message.role, text)) {
      return;
    }
    this.replying = this.marks.replying;
    Haptics.light();
  }

  /**
   * Edits a message the reader sent: the composer takes its text back, and the
   * next send goes out as `replaceMessageId` with no optimistic id, so the
   * server's `message_added` replaces the row through the ledger's slot.
   * The edit keeps the reply the original carried.
   */
  private beginEdit(message: ChatMessageDto): void {
    if (message.id.length === 0 || message.id.startsWith('optimistic-')) {
      return;
    }
    if (!this.marks.isEditing()) {
      this.draftBeforeEdit = this.draft;
    }
    this.marks.beginEdit(message.id, message.text, message.replyTo);
    this.editingId = message.id;
    this.replying = undefined;
    this.updateDraft(message.text);
    Haptics.light();
  }

  /** Drops an edit: the field goes back to the draft it held before. */
  private cancelEdit(): void {
    this.marks.cancelEdit();
    this.editingId = '';
    this.replying = undefined;
    this.updateDraft(this.draftBeforeEdit);
    this.draftBeforeEdit = '';
  }

  /** Drops a reply: the next send carries nothing. */
  private cancelReply(): void {
    this.marks.cancelReply();
    this.replying = undefined;
  }

  /** Long press: copy the message's text to the system clipboard. */
  private copyMessage(message: ChatMessageDto): void {
    if (message.text.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, message.text);
    pasteboard.getSystemPasteboard().setData(data)
      .then(() => {
        this.error = '';
      })
      .catch(() => {
        Logger.warn('could not copy the message');
      });
  }

  /** Retries the last turn: `generate_response` with `regenerate: true`. */
  private regenerate(): void {
    const id = this.thread?.id;
    if (id === undefined || this.generating) {
      return;
    }
    const model = this.model.length > 0 ? this.model : this.thread?.model;
    const sent = this.socket?.regenerate(id, model) ?? false;
    if (!sent) {
      this.error = 'Not connected to your computer — could not regenerate.';
      return;
    }
    this.error = '';
    this.generating = true;
  }

  /** Reloads the context-window usage for the open thread. */
  private loadUsage(): void {
    const id = this.thread?.id;
    const load = this.onLoadUsage;
    if (id === undefined || load === undefined) {
      return;
    }
    const model = this.model.length > 0 ? this.model : (this.thread?.model ?? '');
    const navigation = this.navigation;
    load(id, model)
      .then((usage: ContextUsage | undefined) => {
        if (navigation === this.navigation) {
          this.usage = usage;
        }
      })
      .catch(() => {
      });
  }

  private load(initial: boolean = true, retryId: string = '', readReply: boolean = false): void {
    const id = this.thread?.id;
    if (id === undefined || this.api === undefined) {
      this.loading = false;
      return;
    }
    if (initial) {
      this.loading = true;
    }
    const navigation = this.navigation;
    const generationRevision = this.generationRevision;
    const requestSession = this.socket?.currentSession() ?? 0;
    const requestedAt = Date.now();
    const ledger = this.ledger;
    const ticket = ledger?.beginFetch();
    this.api(id)
      .then((result: ThreadWithMessages | undefined) => {
        if (navigation !== this.navigation) {
          return;
        }
        this.loading = false;
        if (result === undefined) {
          if (initial || retryId.length > 0) {
            this.error = 'Could not load the conversation.';
          }
          return;
        }
        if (ledger !== undefined && ticket !== undefined) {
          const live = this.toLedgerMessages(this.messages);
          const applied = ledger.applyFetch(ticket, live, this.toLedgerMessages(result.messages),
            result.activePath, live.map((m: ChatMessage) => m.id));
          if (applied === undefined) {
            return;
          }
          const values = this.messageValues();
          for (const dto of result.messages) {
            const prior = values.get(dto.id);
            const newerWatermark = dto.streamEpoch.length > 0 && dto.streamEpoch === prior?.streamEpoch
              && (dto.streamSeq ?? -1) > (prior?.streamSeq ?? -1);
            if (prior === undefined || newerWatermark || ledger.snapshotIsCurrent(dto.id, ticket.requestedAt)) {
              const finished = this.generationRevision === generationRevision && result.thread?.isGenerating === false;
              this.mergeStreamSnapshot(dto, finished);
              values.set(dto.id, dto);
            }
          }
          this.setMessages(this.fromLedgerMessages(applied.messages, values));
        } else if (this.messages.length === 0) {
          this.setMessages(result.messages);
        }
        if (this.generationRevision === generationRevision) {
          this.generating = result.thread?.isGenerating ?? false;
        }
        if (initial && result.thread?.model !== undefined && result.thread.model.length > 0) {
          this.model = result.thread.model;
        }
        if (initial) {
          this.loadUsage();
        }
        this.settleSends(id, result.messages, requestedAt, requestSession, retryId);
        if (readReply && this.generationRevision === generationRevision && !this.generating) {
          this.readExpectedReply();
        }
        this.jumpToInitialMessage();
        this.requestPin();
      })
      .catch((e: Error) => {
        if (navigation !== this.navigation) {
          return;
        }
        this.loading = false;
        if (initial || retryId.length > 0) {
          this.error = e.message;
        }
      })
      .finally(() => {
        if (navigation === this.navigation) {
          if (retryId === this.retrying) {
            this.retrying = '';
          }
          this.watchSends();
          this.scheduleStreamResync();
        }
      });
  }

  /** The model picker sheet. */
  private chooseModel(): void {
    const sheets: SheetInfo[] = [];
    sheets.push({
      title: 'Default',
      action: () => {
        this.model = '';
        this.effort = '';
      }
    });
    for (const m of this.models) {
      sheets.push({
        title: m.name,
        action: () => {
          this.model = m.id;
          if (!m.reasoning) {
            this.effort = '';
          }
        }
      });
    }
    this.getUIContext().showActionSheet({
      title: 'Model',
      message: 'Choose a model for this chat',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** Whether the chosen model is a reasoning model (shows the effort row). */
  private chosenModelReasoning(): boolean {
    for (const m of this.models) {
      if (m.id === this.model) {
        return m.reasoning;
      }
    }
    return false;
  }

  /** The reasoning effort picker: Low / Medium / High (the host's default when unset). */
  private chooseEffort(): void {
    const sheets: SheetInfo[] = [];
    for (const level of ['low', 'medium', 'high']) {
      sheets.push({
        title: this.effort === level ? `✓ ${level}` : level,
        action: () => {
          this.effort = level;
        }
      });
    }
    sheets.push({
      title: this.effort.length === 0 ? '✓ Default' : 'Default',
      action: () => {
        this.effort = '';
      }
    });
    this.getUIContext().showActionSheet({
      title: 'Reasoning effort',
      message: 'How hard the model thinks before it answers',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  private send(voice: VoiceSend | undefined = undefined): void {
    const unsent = this.draft;
    const text = unsent.trim();
    const image = this.pendingImage;
    const id = this.thread?.id;
    if ((text.length === 0 && image === undefined && voice === undefined) || id === undefined || this.sending || this.loading) {
      return;
    }
    this.stopDictation();
    this.resumeFollow();

    // An edit replaces an existing message: iOS sends no optimistic id for it
    // (`ThreadModel.swift:903`). The server's `message_added` truncates the old
    // tail through the ledger's slot, so a placeholder would double the slot.
    const replacing = this.marks.editingId;
    // An edit keeps the reply the original message carried; a reply typed now
    // still wins over it (`replyTo ?? editing?.replyTo`).
    const reply = replacing !== undefined
      ? (this.marks.replying ?? this.marks.editingReply)
      : this.marks.replying;
    const model = this.model.length > 0 ? this.model : (this.thread?.model ?? '');
    let delivery: ChatSend | undefined = undefined;
    if (replacing === undefined) {
      const entry = new OutboxEntry(`optimistic-${util.generateRandomUUID()}`, text, Date.now(), model, this.effort, reply, voice);
      delivery = new ChatSend(entry);
      this.pendingSends.set(entry.id, delivery);
      if ((text.length > 0 || voice !== undefined) && !this.persistSends()) {
        this.pendingSends.delete(entry.id);
        this.error = this.zh ? '无法在本机保存待发送消息。' : 'Could not save this message for delivery.';
        return;
      }
    }
    this.marks.cancelEdit();
    this.editingId = '';
    this.marks.cancelReply();
    this.replying = undefined;
    this.draftBeforeEdit = '';

    this.draft = '';
    this.pendingImage = undefined;
    this.error = '';
    this.sending = true;

    if (replacing !== undefined && replacing.length > 0) {
      // An edit lands as a sibling of the old message: the server's row takes
      // its place, so no bubble is added now.
      this.expectSpeechReply(id);
      const sent = this.socket?.sendMessage(id, unsent.trim(), undefined, model, [], this.effort, replacing, reply) ?? false;
      if (!sent) {
        // The edit has no bubble of its own: its words go back into the field,
        // still as the edit, instead of being gone (`ThreadModel.send`'s fail).
        this.sending = false;
        this.error = 'Not connected to your computer — the edit was not sent.';
        this.updateDraft(unsent);
        this.marks.beginEdit(replacing, unsent, reply);
        this.editingId = replacing;
        this.replying = reply;
        this.awaitingSpeechReply = undefined;
        return;
      }
      Haptics.medium();
      this.drafts.save('');
      this.drafts.flush();
      this.sending = false;
      this.generationRevision += 1;
      this.generating = true;
      return;
    }

    if (delivery === undefined) {
      this.awaitingSpeechReply = undefined;
      return;
    }
    const send = delivery;
    this.expectSpeechReply(id);
    this.drafts.save('');
    this.drafts.flush();
    const optimistic = this.optimisticRow(id, send.entry);
    if (image !== undefined) {
      // Show the picture in the bubble at once. The local bytes have no URL
      // ArkUI can draw, so an empty url falls back to the filename chip the
      // attachment renderer already draws for any non-previewable file.
      const attachment = new MessageAttachment();
      attachment.mediaType = image.mediaType;
      attachment.filename = image.filename;
      attachment.url = '';
      optimistic.attachments = [attachment];
    }
    this.setMessages(this.messages.concat([optimistic]));
    this.ledger?.markLiveWrite(send.entry.id);
    this.requestPin();
    if (image === undefined) {
      this.sending = false;
      this.writeSend(id, send, true);
      return;
    }
    // Upload the picture first, then send its URL as a `file` part (same order
    // as Android's `send`: `uploadInlineImages` then `generate_response`).
    const upload = this.onUploadImage;
    if (upload === undefined) {
      this.restorePhotoDraft(send, unsent, image);
      return;
    }
    const navigation = this.navigation;
    this.uploading = true;
    upload(image.data, image.mediaType)
      .then((uploaded: UploadedImage | undefined) => {
        if (navigation !== this.navigation) {
          return;
        }
        this.uploading = false;
        if (uploaded === undefined) {
          this.restorePhotoDraft(send, unsent, image);
          return;
        }
        const attachment = new MessageAttachment();
        attachment.mediaType = uploaded.mediaType.length > 0 ? uploaded.mediaType : image.mediaType;
        attachment.url = uploaded.url;
        attachment.filename = uploaded.filename.length > 0 ? uploaded.filename : image.filename;
        send.attachments = [attachment];
        this.sending = false;
        this.writeSend(id, send, true);
      })
      .catch(() => {
        if (navigation === this.navigation) {
          this.restorePhotoDraft(send, unsent, image);
        }
      });
  }

  private writeSend(threadId: string, send: ChatSend, haptic: boolean): void {
    const voice = send.voice;
    if (voice !== undefined && voice.url.length === 0) {
      const upload = this.onUploadVoice;
      const bytes = this.readVoiceFile(voice.localPath);
      if (upload === undefined || bytes === undefined) {
        this.failVoiceUpload(send, 'Could not read the voice recording.');
        return;
      }
      const navigation = this.navigation;
      this.uploading = true;
      upload(bytes, voice.mediaType).then((result: VoiceUploadResult) => {
        if (navigation !== this.navigation) {
          return;
        }
        this.uploading = false;
        if (result.unsupported) {
          if (send.entry.text.trim().length === 0) {
            this.failVoiceUpload(send, this.zh
              ? '这台电脑不支持语音消息，也没有可发送的识别文字。'
              : 'This computer cannot receive voice messages, and no transcript is available.');
            return;
          }
          send.voice = undefined;
          send.entry.voice = undefined;
          const row = this.messages.find((message: ChatMessageDto) => message.id === send.entry.id);
          if (row !== undefined) {
            row.voice = undefined;
            this.setMessages(this.messages.slice());
          }
          this.persistSends();
          this.writeMessage(threadId, send, haptic);
          return;
        }
        const uploaded = result.note;
        if (uploaded === undefined) {
          this.failVoiceUpload(send, result.error.length > 0 ? result.error : 'Could not upload the voice message.');
          return;
        }
        voice.url = uploaded.url;
        voice.mediaType = uploaded.mediaType;
        this.persistSends();
        this.writeMessage(threadId, send, haptic);
      }).catch(() => {
        if (navigation === this.navigation) {
          this.uploading = false;
          this.failVoiceUpload(send, 'Could not upload the voice message.');
        }
      });
      return;
    }
    this.writeMessage(threadId, send, haptic);
  }

  private writeMessage(threadId: string, send: ChatSend, haptic: boolean): void {
    const socket = this.socket;
    const session = socket?.currentSession() ?? 0;
    const entry = send.entry;
    if (session === 0 || socket === undefined ||
      !socket.sendMessage(threadId, entry.text, entry.id, entry.model, send.attachments, entry.effort, undefined, entry.reply,
        send.voice?.serverNote())) {
      send.retry = true;
      send.attempt.session = 0;
      send.attempt.checkAfter = 0;
      this.updateRetryableSends();
      return;
    }
    if (haptic) {
      Haptics.medium();
    }
    send.retry = false;
    send.attempt.wrote(session, Date.now());
    this.updateRetryableSends();
    this.generationRevision += 1;
    this.generating = true;
    this.watchSends();
  }

  private failVoiceUpload(send: ChatSend, message: string): void {
    this.uploading = false;
    this.error = message;
    send.retry = true;
    send.attempt.session = 0;
    send.attempt.checkAfter = 0;
    this.updateRetryableSends();
  }

  private readVoiceFile(path: string): Uint8Array | undefined {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      if (size <= 0) {
        return undefined;
      }
      const buffer = new ArrayBuffer(size);
      const count = fileIo.readSync(file.fd, buffer);
      return count > 0 ? new Uint8Array(buffer, 0, count) : undefined;
    } catch (e) {
      Logger.warn('could not read a voice recording');
      return undefined;
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          Logger.warn('could not close a voice recording');
        }
      }
    }
  }

  private restorePhotoDraft(send: ChatSend, unsent: string, image: PickedImage): void {
    this.sending = false;
    this.uploading = false;
    this.error = this.zh ? '无法将照片发到电脑。' : 'Could not send the photo to your computer.';
    this.updateDraft(unsent);
    this.drafts.flush();
    this.pendingImage = image;
    this.marks.replying = send.entry.reply;
    this.replying = send.entry.reply;
    this.acknowledgeSend(send.entry.id);
    this.ledger?.addTombstone(send.entry.id);
    this.setMessages(this.messages.filter((m: ChatMessageDto) => m.id !== send.entry.id));
  }

  private optimisticRow(threadId: string, entry: OutboxEntry): ChatMessageDto {
    const row = new ChatMessageDto();
    row.id = entry.id;
    row.threadId = threadId;
    row.role = 'user';
    row.text = entry.text;
    row.replyTo = entry.reply;
    row.voice = entry.voice?.localNote();
    return row;
  }

  private restoreSends(): void {
    this.pendingSends.clear();
    this.retrying = '';
    const threadId = this.activeThreadId ?? '';
    const entries = this.outbox.open(this.getUIContext().getHostContext(), this.draftHostId, threadId);
    const rows: ChatMessageDto[] = [];
    for (const entry of entries) {
      const send = new ChatSend(entry);
      send.retry = true;
      this.pendingSends.set(entry.id, send);
      rows.push(this.optimisticRow(threadId, entry));
      this.ledger?.markLiveWrite(entry.id);
    }
    this.setMessages(rows);
    this.updateRetryableSends();
  }

  private persistSends(): boolean {
    return this.outbox.save(Array.from(this.pendingSends.values()).map((send: ChatSend) => send.entry));
  }

  private updateRetryableSends(): void {
    this.retryableSends = Array.from(this.pendingSends.values()).filter((send: ChatSend) => send.retry)
      .map((send: ChatSend) => send.entry.id);
  }

  private acknowledgeSend(id: string): void {
    if (this.pendingSends.delete(id)) {
      this.persistSends();
      this.updateRetryableSends();
    }
  }

  private retrySend(id: string): void {
    if (this.retrying.length > 0 || this.sending || this.generating || !this.pendingSends.get(id)?.retry) {
      return;
    }
    if ((this.socket?.currentSession() ?? 0) === 0) {
      this.error = this.zh ? '尚未连接到电脑。' : 'Not connected to your computer.';
      return;
    }
    this.error = '';
    this.retrying = id;
    this.load(false, id);
  }

  private settleSends(threadId: string, snapshot: ChatMessageDto[], requestedAt: number, requestSession: number,
    retryId: string): void {
    for (const row of snapshot) {
      if (row.role === 'user' && row.optimisticId !== undefined) {
        this.acknowledgeSend(row.optimisticId);
      }
    }
    const session = this.socket?.currentSession() ?? 0;
    const now = Date.now();
    for (const send of this.pendingSends.values()) {
      if (send.retry) {
        if (send.entry.id === retryId && session > 0 && requestSession === session && !this.generating && !this.sending) {
          send.attempt.resends = 0;
          this.writeSend(threadId, send, true);
        }
        continue;
      }
      const decision = send.attempt.settle(requestedAt, requestSession, session, now);
      if (decision === SendDecision.ShowRetry) {
        send.retry = true;
      } else if (decision === SendDecision.Resend) {
        if (this.generating || this.sending) {
          send.attempt.checkAfter = now + SendAttempt.WATCH_MS;
        } else {
          send.attempt.resends += 1;
          this.writeSend(threadId, send, false);
        }
      }
    }
    this.updateRetryableSends();
  }

  private cancelSendWatch(): void {
    if (this.sendWatch !== -1) {
      clearTimeout(this.sendWatch);
      this.sendWatch = -1;
    }
  }

  private watchSends(): void {
    this.cancelSendWatch();
    if ((this.socket?.currentSession() ?? 0) === 0) {
      return;
    }
    let next = Number.POSITIVE_INFINITY;
    for (const send of this.pendingSends.values()) {
      if (!send.retry && send.attempt.checkAfter > 0) {
        next = Math.min(next, send.attempt.checkAfter);
      }
    }
    if (Number.isFinite(next)) {
      this.sendWatch = setTimeout(() => {
        this.sendWatch = -1;
        const now = Date.now();
        for (const send of this.pendingSends.values()) {
          if (send.attempt.checkAfter > 0 && send.attempt.checkAfter <= now) {
            send.attempt.checkAfter = now + SendAttempt.WATCH_MS;
          }
        }
        this.load(false);
      }, Math.max(50, next - Date.now()));
    }
  }

  private onEvent(event: ThreadEvent): void {
    const id = this.thread?.id;
    if (id === undefined) {
      return;
    }
    const eventThread = event.threadId();
    if (eventThread !== undefined && eventThread !== id) {
      return;
    }
    if (event.type === 'thread_generating') {
      const on = event.isGenerating();
      if (on !== undefined) {
        this.generationRevision += 1;
        this.generating = on;
      }
      return;
    }
    if (event.type === 'message_added' || event.type === 'message_updated' || event.type === 'message_streaming') {
      this.upsertFromEvent(event);
      if (!this.generating) {
        this.scheduleExpectedReplyRead();
      }
      return;
    }
    if (event.type === 'message_delta') {
      this.applyDelta(event);
      return;
    }
    if (event.type === 'generation_completed' || event.type === 'generation_error') {
      // The turn ended: stop the spinner. A `generation_error` also shows its
      // message, as the other clients do.
      this.generationRevision += 1;
      this.generating = false;
      if ((event.type === 'generation_completed' && event.raw['reason'] !== 'reset')
        || event.type === 'generation_error') {
        this.scheduleExpectedReplyRead();
      }
      if (event.type === 'generation_error') {
        const message = event.raw['error'];
        this.error = typeof message === 'string' ? message as string : 'The turn failed.';
      }
      return;
    }
    if (event.type === 'message_deleted' || event.type === 'message_rollback') {
      const messageId = event.messageId();
      if (messageId !== undefined) {
        this.ledger?.addTombstone(messageId);
        this.textStreams.delete(messageId);
        this.noteStreamGap(messageId, false);
        this.setMessages(this.messages.filter((m: ChatMessageDto) => m.id !== messageId));
      }
      return;
    }
  }

  /**
   * Fold a message_added/updated/streaming event into the list through the
   * ledger, so the optimistic bubble is claimed by `optimisticId` and the
   * slot is kept (postmortem/364). Hand-rolled matching here is what made the
   * sent bubble float in twice.
   */
  private upsertFromEvent(event: ThreadEvent): void {
    const raw = event.raw;
    const message = raw['message'];
    if (message === undefined || typeof message !== 'object') {
      return;
    }
    const id = event.messageId();
    if (id === undefined) {
      return;
    }
    // Reuse the wire parser so events carry the same tool parts, attachments
    // and reasoning the loaded thread rows do.
    const envelope: Record<string, Object> = {};
    envelope['id'] = id;
    const eventThreadId = event.threadId();
    if (eventThreadId !== undefined) {
      envelope['threadId'] = eventThreadId;
    }
    envelope['message'] = message;
    const metadata = raw['metadata'];
    if (metadata !== undefined && typeof metadata === 'object') {
      envelope['metadata'] = metadata;
    }
    const parsed = ChatMessageDto.from(envelope);
    const dto = parsed !== undefined ? parsed : new ChatMessageDto();
    dto.id = id;
    if (dto.threadId.length === 0) {
      dto.threadId = eventThreadId ?? this.thread?.id ?? '';
    }
    if (dto.role === 'user' && dto.optimisticId !== undefined) {
      this.acknowledgeSend(dto.optimisticId);
    }
    this.mergeStreamSnapshot(dto, false);

    const ledger = this.ledger;
    if (ledger === undefined) {
      // No ledger: the view cannot merge correctly, so do not pretend to.
      this.setMessages(this.messages.concat([dto]));
      this.requestPin();
      return;
    }
    const values = this.messageValues();
    const known = values.has(id) || values.has(dto.sendKey());
    values.set(id, dto);
    const live = this.toLedgerMessages(this.messages);
    ledger.markLiveWrite(id);
    const merged = ledger.merge(this.toChatMessage(dto), live);
    this.setMessages(this.fromLedgerMessages(merged, values));
    if (!this.following && !this.loading && !known && dto.role !== 'user' && event.type === 'message_added') {
      this.unseenBelow += 1;
    }
    this.requestPin();
  }

  /** Fold sequenced deltas into the visible text, with the host watermark as the base. */
  private applyDelta(event: ThreadEvent): void {
    const id = event.messageId();
    const deltas = event.raw['deltas'];
    if (id === undefined || !Array.isArray(deltas) || this.ledger?.isTombstoned(id)) {
      return;
    }
    const index = this.messages.findIndex((row: ChatMessageDto) => row.id === id);
    if (index < 0) {
      this.noteStreamGap(id, true);
      return;
    }
    const previous = this.messages[index];
    let stream = this.textStreams.get(id);
    if (stream === undefined) {
      stream = new ChatTextStream();
      stream.seed(previous.textParts, previous.streamEpoch, previous.streamSeq);
      this.textStreams.set(id, stream);
    }
    const changed = stream.apply(deltas as Object[]);
    this.noteStreamGap(id, stream.hasGap());
    if (changed) {
      const next = new ChatMessageDto();
      next.id = previous.id;
      next.threadId = previous.threadId;
      next.role = previous.role;
      next.slotId = previous.slotId;
      next.optimisticId = previous.optimisticId;
      next.depth = previous.depth;
      ChatView.copyParts(next, previous);
      this.paintStream(next, stream);
      const messages = this.messages.slice();
      messages[index] = next;
      this.ledger?.markLiveWrite(id);
      this.setMessages(messages);
      this.requestPin();
    }
  }

  private mergeStreamSnapshot(row: ChatMessageDto, finished: boolean): void {
    const stream = this.textStreams.get(row.id);
    if (stream === undefined) {
      this.noteStreamGap(row.id, false);
      return;
    }
    if (row.streamSeq !== undefined || (!finished && stream.watermark() === 0)) {
      stream.seed(row.textParts, row.streamEpoch, row.streamSeq);
    } else if (finished) {
      stream.finish(row.textParts);
    }
    this.paintStream(row, stream);
    this.noteStreamGap(row.id, stream.hasGap());
  }

  private paintStream(row: ChatMessageDto, stream: ChatTextStream): void {
    row.textParts = stream.textParts();
    row.streamSeq = stream.watermark();
    row.streamEpoch = stream.streamEpoch();
    const text: string[] = [];
    const reasoning: string[] = [];
    for (const part of row.textParts) {
      if (part.reasoning) {
        reasoning.push(part.text);
      } else {
        text.push(part.text);
      }
    }
    row.text = text.join('\n\n');
    row.reasoning = reasoning.join('\n\n');
  }

  private noteStreamGap(id: string, missing: boolean): void {
    if (missing) {
      this.streamGaps.add(id);
      this.scheduleStreamResync();
    } else if (this.streamGaps.delete(id) && this.streamGaps.size === 0) {
      this.streamResyncChecks = 0;
      if (this.streamResyncTimer !== -1) {
        clearTimeout(this.streamResyncTimer);
        this.streamResyncTimer = -1;
      }
    }
  }

  private scheduleStreamResync(): void {
    if (this.streamGaps.size === 0 || this.streamResyncTimer !== -1 || this.streamResyncChecks >= 4) {
      return;
    }
    this.streamResyncTimer = setTimeout(() => {
      this.streamResyncTimer = -1;
      this.streamResyncChecks += 1;
      this.load(false);
    }, 1500);
  }

  private resetStreams(): void {
    if (this.streamResyncTimer !== -1) {
      clearTimeout(this.streamResyncTimer);
      this.streamResyncTimer = -1;
    }
    this.textStreams.clear();
    this.streamGaps.clear();
    this.streamResyncChecks = 0;
  }

  /** The DTO list as ledger messages (metadata is what the rules read). */
  private toLedgerMessages(list: ChatMessageDto[]): ChatMessage[] {
    const out: ChatMessage[] = [];
    for (const dto of list) {
      out.push(this.toChatMessage(dto));
    }
    return out;
  }

  private toChatMessage(dto: ChatMessageDto): ChatMessage {
    const meta = new ChatMessageMetadata();
    meta.slotId = dto.slotId;
    meta.optimisticId = dto.optimisticId;
    meta.depth = dto.depth;
    return new ChatMessage(dto.id, dto.threadId, dto.role, meta);
  }

  private messageValues(): Map<string, ChatMessageDto> {
    const values = new Map<string, ChatMessageDto>();
    for (const dto of this.messages) {
      values.set(dto.id, dto);
      values.set(dto.sendKey(), dto);
    }
    return values;
  }

  private fromLedgerMessages(list: ChatMessage[], values: Map<string, ChatMessageDto>): ChatMessageDto[] {
    const out: ChatMessageDto[] = [];
    for (const m of list) {
      // Find the previous copy by the SEND, not the id: a server row that
      // claims an optimistic bubble has a new id, and looking it up by id
      // would lose the text the bubble already showed.
      const existing = values.get(m.id) ?? values.get(m.sendKey());
      if (existing !== undefined && existing.id === m.id && existing.slotId === m.metadata.slotId
        && existing.optimisticId === m.metadata.optimisticId && existing.depth === m.metadata.depth) {
        out.push(existing);
        continue;
      }
      const dto = new ChatMessageDto();
      dto.id = m.id;
      dto.threadId = m.threadId;
      dto.role = m.role;
      dto.slotId = m.metadata.slotId;
      dto.optimisticId = m.metadata.optimisticId;
      dto.depth = m.metadata.depth;
      dto.text = existing !== undefined ? existing.text : '';
      if (existing !== undefined) {
        ChatView.copyParts(dto, existing);
      }
      out.push(dto);
    }
    return out;
  }

  /**
   * The message this one answers, above its own text: an accent-bar row with
   * the original's first two lines, as both phones draw `ReplyQuote`.
   * Tapping it jumps back to that message while it is still in the list.
   */
  @Builder
  private replyQuote(reply: ReplyTo) {
    Column({ space: 2 }) {
      Text(reply.role === 'user' ? 'You' : 'Alma')
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
      Text(reply.cite !== undefined && reply.cite.text.length > 0 ? reply.cite.text : reply.excerpt)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .border({ width: { left: 2 }, color: this.dark() ? Palette.primaryDark : Palette.primary })
    .onClick(() => {
      this.jumpToMessage(reply.messageId);
    })
  }

  /** Scrolls back to a message the reader replied to, when it is still listed. */
  private jumpToMessage(messageId: string): void {
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === messageId || this.messages[i].sendKey() === messageId) {
        this.messageScroller.scrollToIndex(i);
        return;
      }
    }
  }

  private jumpToInitialMessage(): void {
    const messageId = this.initialMessageId;
    const threadId = this.thread?.id;
    if (messageId.length === 0 || threadId === undefined || this.loading || this.jumpedMessageId === messageId) {
      return;
    }
    let index = -1;
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === messageId || this.messages[i].sendKey() === messageId) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      this.revealInitialMessage(threadId, messageId);
      return;
    }
    this.jumpedMessageId = messageId;
    this.highlightedMessageId = messageId;
    this.following = false;
    this.unseenBelow = 0;
    setTimeout(() => {
      if (this.thread?.id === threadId && this.initialMessageId === messageId) {
        this.messageScroller.scrollToIndex(index);
        this.onMessageJumped?.(messageId);
      }
    }, 80);
  }

  private revealInitialMessage(threadId: string, messageId: string): void {
    const loadPage = this.onLoadEarlierPage;
    if (loadPage === undefined || this.revealingMessageId === messageId || this.messages.length === 0) {
      return;
    }
    const navigation = this.navigation;
    this.revealingMessageId = messageId;
    this.loadInitialMessagePages(loadPage, threadId, messageId, navigation)
      .finally(() => {
        if (navigation === this.navigation && this.revealingMessageId === messageId) {
          this.revealingMessageId = '';
        }
      });
  }

  private async loadInitialMessagePages(
    loadPage: (threadId: string, before: string, limit: number) => Promise<ThreadPage | undefined>,
    threadId: string,
    messageId: string,
    navigation: number
  ): Promise<void> {
    for (let pageIndex = 0; pageIndex < 15; pageIndex++) {
      if (navigation !== this.navigation || this.thread?.id !== threadId || this.initialMessageId !== messageId) {
        return;
      }
      const before = this.messages[0]?.id;
      if (before === undefined || before.length === 0) { return; }
      let page: ThreadPage | undefined;
      try {
        page = await loadPage(threadId, before, 200);
      } catch (e) {
        return;
      }
      if (page === undefined || page.messages.length === 0) { return; }

      const held = new Set<string>(this.messages.map((message: ChatMessageDto) => message.id));
      const earlier = page.messages.filter((message: ChatMessageDto) => !held.has(message.id));
      if (earlier.length === 0) { return; }
      this.earlierMessages = earlier.concat(this.earlierMessages);
      this.setMessages(this.messages);
      this.jumpToInitialMessage();
      if (this.jumpedMessageId === messageId || page.offset === undefined || page.offset <= 0) {
        return;
      }
    }
  }

  /**
   * The message text, split into prose and code blocks: a fence renders in a
   * monospace surface so a streaming code reply stays readable.
   */
  @Builder
  private messageBody(row: ChatMessageDto) {
    Column({ space: 6 }) {
      if (row.replyTo !== undefined) {
        this.replyQuote(row.replyTo);
      }
      if (row.voice !== undefined) {
        VoiceNoteCapsule({ note: row.voice, dark: this.dark(), onLoad: this.onLoadVoice });
      }
      if (row.attachments.length > 0) {
        ForEach(row.attachments, (attachment: MessageAttachment, index: number) => {
          // A file part: an image preview when it is one, else a file chip.
          if (attachment.mediaType.startsWith('image/') && attachment.url.length > 0) {
            RemoteImage({
              src: attachment.url,
              loadImage: this.onLoadImage
            })
          } else {
            Text(attachment.filename.length > 0 ? attachment.filename : (attachment.mediaType.length > 0 ? attachment.mediaType : 'file'))
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .width('100%')
              .padding(8)
              .borderRadius(6)
              .backgroundColor(this.inputColor())
          }
        }, (attachment: MessageAttachment, index: number) => `${index}`)
      }
      if (row.reasoning.length > 0) {
        // The model's thinking, dimmed and marked: the desktop shows it above
        // the answer so the reader can tell it from the reply.
        Text(`Thinking: ${row.reasoning}`)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .padding({ left: 8, top: 4, bottom: 4 })
          .border({ width: { left: 2 }, color: this.secondary() })
      }
      if (row.hasTool) {
        // Tool calls: one expandable card per tool part. A message from an
        // older host without the parts list keeps the one-line marker.
        if (row.tools.length > 0) {
          ForEach(row.tools, (tool: ToolCallPart, index: number) => {
            this.toolCard(row.sendKey(), tool, index)
          }, (tool: ToolCallPart, index: number) => `${index}`)
        } else {
          Text(`Used ${row.toolName.length > 0 ? row.toolName : 'a tool'}${row.toolState.length > 0 ? ` · ${row.toolState}` : ''}`)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
      }
      ForEach(MarkdownSplitter.split(row.text.length > 0 ? row.text : '…'), (block: MarkdownBlock) => {
        if (block.kind === BlockKind.Code) {
          Column({ space: 4 }) {
            if (block.language.length > 0) {
              // The fence's language, as the desktop's code block labels it.
              // A mermaid diagram has no native draw yet: it still shows its
              // source under a label that says what it is, rather than
              // pretending to be a picture.
              Text(block.language === 'mermaid' ? 'mermaid (source)' : block.language)
                .fontSize(10)
                .fontColor(this.secondary())
                .width('100%')
            }
            Text(block.text)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.fg())
              .fontFamily('monospace')
              .width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(8)
          .backgroundColor(this.inputColor())
        } else if (block.kind === BlockKind.Math) {
          // Display math: no native TeX renderer yet, so the LaTeX source is
          // shown in monospace under a clear label (as Android/iOS fall back
          // to the source when the math renderer cannot parse it).
          Column({ space: 4 }) {
            Text('math')
              .fontSize(10)
              .fontColor(this.secondary())
              .width('100%')
            Text(block.text)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.fg())
              .fontFamily('monospace')
              .width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(8)
          .backgroundColor(this.inputColor())
        } else if (block.kind === BlockKind.Details) {
          this.detailsBlock(row.sendKey(), block)
        } else if (block.kind === BlockKind.Footnotes) {
          this.footnotesBlock(block.text)
        } else if (block.kind === BlockKind.Table) {
          this.tableView(block.text)
        } else if (block.kind === BlockKind.List) {
          // A list: one line per item, inline marks inside each item.
          Column({ space: 2 }) {
            ForEach(block.text.split('\n'), (item: string, index: number) => {
              Row() {
                Text(this.listMarker(item))
                  .fontSize(this.fs(Tokens.textBody))
                  .fontColor(this.secondary())
                  .width(20)
                Column() {
                  this.inlineLine(item.replace(/^\s*(?:[-*+]|\d+[.)])\s+/, ''), Tokens.textBody, this.fg())
                }
                .layoutWeight(1)
              }
              .width('100%')
            }, (item: string, index: number) => `${index}`)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        } else {
          // Prose: inline marks per line, so bold/code read as the desktop's.
          this.proseLines(block.text)
        }
      }, (block: MarkdownBlock) => `${block.id}:${block.kind}:${block.language}:${block.summary}:${block.text}`)
    }
    .width('100%')
  }

  /** Prose lines with inline marks; `$…$` math shows its LaTeX monospace. */
  @Builder
  private proseLines(text: string) {
    Column({ space: 2 }) {
      ForEach(text.split('\n'), (line: string, index: number) => {
        this.inlineLine(line, Tokens.textBody, this.fg())
      }, (line: string, index: number) => `${index}`)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /** One Text lays out the complete line, so link labels wrap with their prose. */
  @Builder
  private inlineLine(line: string, size: number, color: string, weight: FontWeight = FontWeight.Normal) {
    Text() {
      ForEach(InlineMarkdown.parse(line), (span: InlineSpan) => {
        if (span.style === InlineStyle.Link && chatWebUrl(span.href).length > 0) {
          Span(span.text)
            .fontColor(this.dark() ? Palette.foreground2Dark : Palette.foreground2)
            .decoration({ type: TextDecorationType.Underline })
            .accessibilityText(span.text)
            .onClick(() => { this.openLink(span.href); })
        } else {
          Span(span.style === InlineStyle.Math ? `$${span.text}$` : span.text)
            .fontWeight(span.style === InlineStyle.Bold ? FontWeight.Bold : weight)
            .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
            .fontFamily(span.style === InlineStyle.Code || span.style === InlineStyle.Math ? 'monospace' : '')
        }
      }, (span: InlineSpan, index: number) => `${index}`)
    }
    .fontSize(this.fs(size))
    .fontColor(color)
    .fontWeight(weight)
    .width('100%')
  }

  /**
   * One tool call as an expandable card: the tool's name and state on a tap
   * row, and its input and output panels when open. Port of the intent of
   * Android's tool rows (`ActivitySegment.kt` part detail / `MessageRow.kt`'s
   * tool detail sheet); no JSON tree, plain monospace text.
   */
  @Builder
  private toolCard(messageId: string, tool: ToolCallPart, index: number) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.toolExpanded(messageId, index) ? '▾' : '▸')
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
        Text(this.toolTitle(tool))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.fg())
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding(8)
      .onClick(() => {
        this.toggleTool(messageId, index);
      })
      if (this.toolExpanded(messageId, index)) {
        if (tool.inputText.length > 0) {
          Text('Input')
            .fontSize(10)
            .fontColor(this.secondary())
            .width('100%')
          Text(tool.inputText)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.fg())
            .fontFamily('monospace')
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
        if (tool.outputText.length > 0) {
          Text('Output')
            .fontSize(10)
            .fontColor(this.secondary())
            .width('100%')
          Text(tool.outputText)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.fg())
            .fontFamily('monospace')
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
        if (tool.errorText.length > 0) {
          Text('Error')
            .fontSize(10)
            .fontColor(this.secondary())
            .width('100%')
          Text(tool.errorText)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.danger())
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
        if (tool.inputText.length === 0 && tool.outputText.length === 0 && tool.errorText.length === 0) {
          Text('No input or output yet.')
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .width('100%')
            .padding({ left: 8, bottom: 4 })
        }
      }
    }
    .width('100%')
    .padding(4)
    .borderRadius(6)
    .backgroundColor(this.inputColor())
  }

  private toolTitle(tool: ToolCallPart): string {
    const name = tool.toolName.length > 0 ? tool.toolName : 'tool';
    return tool.state.length > 0 ? `${name} · ${tool.state}` : name;
  }

  private toolExpanded(messageId: string, index: number): boolean {
    return this.expandedTools.indexOf(`${messageId}#${index}`) >= 0;
  }

  private toggleTool(messageId: string, index: number): void {
    const key = `${messageId}#${index}`;
    if (this.expandedTools.indexOf(key) >= 0) {
      this.expandedTools = this.expandedTools.filter((k: string) => k !== key);
    } else {
      this.expandedTools = this.expandedTools.concat([key]);
    }
  }

  /**
   * A `<details>` block: the summary row toggles the body, closed until
   * tapped, as both phones draw it (`DetailsBlockView`).
   */
  @Builder
  private detailsBlock(messageId: string, block: MarkdownBlock) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.detailsOpen(messageId, block.id) ? '▾' : '▸')
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
        Text(block.summary.length > 0 ? block.summary : 'Details')
          .fontSize(this.fs(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
      }
      .width('100%')
      .onClick(() => {
        this.toggleDetails(messageId, block.id);
      })
      if (this.detailsOpen(messageId, block.id) && block.text.length > 0) {
        Column({ space: 4 }) {
          this.proseLines(block.text)
        }
        .width('100%')
        .padding({ left: 18 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  private detailsOpen(messageId: string, blockId: number): boolean {
    return this.openDetails.indexOf(`${messageId}#${blockId}`) >= 0;
  }

  private toggleDetails(messageId: string, blockId: number): void {
    const key = `${messageId}#${blockId}`;
    if (this.openDetails.indexOf(key) >= 0) {
      this.openDetails = this.openDetails.filter((k: string) => k !== key);
    } else {
      this.openDetails = this.openDetails.concat([key]);
    }
  }

  /** The footnotes list, under a rule, in smaller type (`FootnotesView`). */
  @Builder
  private footnotesBlock(text: string) {
    Column({ space: 4 }) {
      Divider()
        .color(this.secondary())
        .strokeWidth(0.5)
      ForEach(text.split('\n'), (note: string, index: number) => {
        Row({ space: 6 }) {
          Text(this.footnoteNumber(note))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .width(22)
          Column() {
            this.inlineLine(this.footnoteBody(note), Tokens.textCaption, this.secondary())
          }
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (note: string, index: number) => `${index}`)
    }
    .width('100%')
  }

  /** "3" from "3. body" (the number part of a footnote line). */
  private footnoteNumber(note: string): string {
    const dot = note.indexOf('. ');
    return dot > 0 ? note.substring(0, dot) : '';
  }

  /** The note's body from "3. body". */
  private footnoteBody(note: string): string {
    const dot = note.indexOf('. ');
    return dot > 0 ? note.substring(dot + 2) : note;
  }

  /**
   * A GFM table: the header row, then one row per body line, in a scrolling
   * column so a wide table does not squeeze the message.
   */
  @Builder
  private tableView(raw: string) {
    Column({ space: 0 }) {
      ForEach(this.tableRows(raw), (row: string[], rowIndex: number) => {
        Row() {
          ForEach(row, (cell: string, cellIndex: number) => {
            Column() {
              this.inlineLine(cell, Tokens.textCaption, rowIndex === 0 ? this.fg() : this.secondary(),
                rowIndex === 0 ? FontWeight.Medium : FontWeight.Normal)
            }
            .layoutWeight(1)
            .padding(6)
            .border({ width: { bottom: 0.5 }, color: this.secondary() })
          }, (cell: string, cellIndex: number) => `${rowIndex}-${cellIndex}`)
        }
        .width('100%')
      }, (row: string[], rowIndex: number) => `${rowIndex}`)
    }
    .width('100%')
    .padding(6)
    .borderRadius(8)
    .backgroundColor(this.inputColor())
  }

  /** The table's rows (header first) from its raw block text. */
  private tableRows(raw: string): string[][] {
    const lines = raw.split('\n');
    if (!TableParser.startsAt(lines, 0)) {
      return [];
    }
    const parsed = TableParser.parse(lines, 0);
    const rows: string[][] = [];
    rows.push(parsed.table.header);
    for (const row of parsed.table.rows) {
      rows.push(row);
    }
    return rows;
  }

  /** The bullet or number shown before a list item. */
  private listMarker(item: string): string {
    const trimmed = item.replace(/^\s+/, '');
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || trimmed.startsWith('+ ')) {
      return '•';
    }
    const match = /^(\d+)[.)] /.exec(trimmed);
    if (match !== null) {
      return `${match[1]}.`;
    }
    return '•';
  }

  /** Carries the non-ledger parts (tools, attachments, reasoning) across a copy. */
  private static copyParts(target: ChatMessageDto, source: ChatMessageDto): void {
    target.createdAt = source.createdAt;
    target.replyTo = source.replyTo;
    target.voice = source.voice;
    target.textParts = source.textParts;
    target.streamSeq = source.streamSeq;
    target.streamEpoch = source.streamEpoch;
    target.reasoning = source.reasoning;
    target.toolName = source.toolName;
    target.hasTool = source.hasTool;
    target.toolState = source.toolState;
    target.tools = source.tools;
    target.attachments = source.attachments;
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private danger(): string {
    return this.dark() ? '#f28b82' : '#d64545';
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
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
}

export class VoiceRecording {
  readonly path: string;
  readonly transcript: string;
  readonly durationMs: number;
  readonly waveform: number[];

  constructor(path: string, transcript: string, durationMs: number, waveform: number[]) {
    this.path = path;
    this.transcript = transcript;
    this.durationMs = durationMs;
    this.waveform = waveform;
  }
}

/** Captures the same PCM stream used for on-device speech recognition. */
export class VoiceNoteRecorder {
  private static readonly RATE: number = 16000;
  private static readonly WAVE_WINDOW: number = 800;
  private readonly context: common.UIAbilityContext | undefined;
  private readonly onTranscript: (text: string) => void;
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private capturer: audio.AudioCapturer | undefined = undefined;
  private file: fileIo.File | undefined = undefined;
  private filePath: string = '';
  private pcmPath: string = '';
  private sessionId: string = '';
  private active: boolean = false;
  private samples: number = 0;
  private waveformLevels: number[] = [];
  private waveformEnergy: number = 0;
  private waveformSamples: number = 0;
  private transcript: string = '';
  private recognitionError: string = '';
  private recognitionDone: Promise<string> | undefined = undefined;
  private resolveRecognition: ((text: string) => void) | undefined = undefined;
  private asrCarry: Uint8Array = new Uint8Array(0);
  private readonly readListener: (data: ArrayBuffer) => void = (data: ArrayBuffer): void => {
    this.onAudio(data);
  };

  constructor(context: common.UIAbilityContext | undefined, onTranscript: (text: string) => void) {
    this.context = context;
    this.onTranscript = onTranscript;
  }

  async start(): Promise<boolean> {
    if (!(await SpeechRecognizeSession.ensureMicrophone(this.context))) {
      this.recognitionError = 'Microphone access is off. Allow it in Settings to dictate.';
      return false;
    }
    if (this.context === undefined) {
      this.recognitionError = 'Voice recording is unavailable in this preview.';
      return false;
    }
    try {
      const directory = `${this.context.filesDir}/voice-notes`;
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory, true);
      }
      this.filePath = `${directory}/voice-${util.generateRandomUUID()}.wav`;
      this.pcmPath = `${this.filePath}.pcm`;
      this.file = fileIo.openSync(this.pcmPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);

      this.sessionId = `alma-voice-${Date.now()}`;
      const params: speechRecognizer.CreateEngineParams = {
        language: 'zh-CN',
        online: 1,
        extraParams: {}
      };
      this.engine = await speechRecognizer.createEngine(params);
      this.recognitionDone = new Promise<string>((resolve: (text: string) => void) => {
        this.resolveRecognition = resolve;
      });
      this.engine.setListener({
        onStart: (): void => {},
        onEvent: (): void => {},
        onResult: (_id: string, result: speechRecognizer.SpeechRecognitionResult): void => {
          this.transcript = result.result;
          this.onTranscript(this.transcript);
        },
        onComplete: (): void => { this.resolveRecognition?.(this.transcript); },
        onError: (_id: string, code: number, message: string): void => {
          this.recognitionError = message.length > 0 ? message : `Speech error ${code}`;
          this.resolveRecognition?.(this.transcript);
        }
      });
      this.engine.startListening({
        sessionId: this.sessionId,
        audioInfo: { audioType: 'pcm', sampleRate: VoiceNoteRecorder.RATE, soundChannel: 1, sampleBit: 16 },
        extraParams: { recognitionMode: 1, locate: 'CN', recognizerMode: 'short' }
      });

      this.capturer = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: {
          source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
          capturerFlags: 0
        }
      });
      this.capturer.on('readData', this.readListener);
      this.active = true;
      await this.capturer.start();
      return true;
    } catch (e) {
      Logger.warn(`voice: recorder could not start ${JSON.stringify(e)}`);
      await this.releaseCapture();
      this.closeAndDelete();
      this.recognitionError = 'Speech recognition is unavailable on this device.';
      return false;
    }
  }

  async finish(): Promise<VoiceRecording | undefined> {
    if (this.file === undefined) {
      return undefined;
    }
    this.active = false;
    await this.releaseCapture();
    try {
      if (this.asrCarry.byteLength >= 640) {
        this.engine?.writeAudio(this.sessionId, this.asrCarry.slice(0, 640));
      }
      this.asrCarry = new Uint8Array(0);
      this.engine?.finish(this.sessionId);
    } catch (e) {
      Logger.warn('voice: recognition finish failed');
    }
    const transcript = await this.waitForRecognition();
    try {
      this.engine?.shutdown();
    } catch (e) {
      Logger.warn('voice: speech engine release failed');
    }
    this.engine = undefined;
    const recorded = this.samples * 2;
    this.closeFile();
    if (recorded <= 0 || !this.finalizeWav(recorded)) {
      this.closeAndDelete();
      return undefined;
    }
    this.removePcmFile();
    return new VoiceRecording(this.filePath, transcript.trim(),
      Math.floor(this.samples * 1000 / VoiceNoteRecorder.RATE), this.waveform());
  }

  async cancel(): Promise<void> {
    this.active = false;
    await this.releaseCapture();
    try {
      this.engine?.cancel(this.sessionId);
      this.engine?.shutdown();
    } catch (e) {
      Logger.warn('voice: cancel failed');
    }
    this.engine = undefined;
    this.closeAndDelete();
  }

  errorMessage(): string {
    return this.recognitionError;
  }

  private onAudio(data: ArrayBuffer): void {
    if (!this.active || this.file === undefined || data.byteLength === 0) {
      return;
    }
    try {
      const buffer = new Uint8Array(data);
      const written = fileIo.writeSync(this.file.fd, data);
      if (written !== data.byteLength) {
        throw new Error('Incomplete voice recording write');
      }
      this.samples += Math.floor(buffer.byteLength / 2);
      this.measure(buffer);
      this.recognize(buffer);
    } catch (e) {
      this.recognitionError = 'Voice recording stopped because audio could not be saved.';
      Logger.warn(`voice: capture write failed ${JSON.stringify(e)}`);
      this.active = false;
    }
  }

  private recognize(data: Uint8Array): void {
    const engine = this.engine;
    if (engine === undefined) {
      return;
    }
    const merged = new Uint8Array(this.asrCarry.byteLength + data.byteLength);
    merged.set(this.asrCarry);
    merged.set(data, this.asrCarry.byteLength);
    const chunkSize = 1280;
    const completeLength = Math.floor(merged.byteLength / chunkSize) * chunkSize;
    for (let offset = 0; offset < completeLength; offset += chunkSize) {
      engine.writeAudio(this.sessionId, merged.slice(offset, offset + chunkSize));
    }
    this.asrCarry = merged.slice(completeLength);
  }

  private measure(data: Uint8Array): void {
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    const completeLength = data.byteLength - (data.byteLength % 2);
    for (let offset = 0; offset < completeLength; offset += 2) {
      const sample = view.getInt16(offset, true) / 32768;
      this.waveformEnergy += sample * sample;
      this.waveformSamples += 1;
      if (this.waveformSamples === VoiceNoteRecorder.WAVE_WINDOW) {
        this.flushWaveform();
      }
    }
  }

  private flushWaveform(): void {
    const rms = Math.sqrt(this.waveformEnergy / Math.max(1, this.waveformSamples));
    const decibels = rms <= 0 ? -45 : 20 * Math.log10(rms);
    this.waveformLevels.push(Math.min(1, Math.max(0, (decibels + 45) / 35)));
    this.waveformEnergy = 0;
    this.waveformSamples = 0;
  }

  private waveform(): number[] {
    if (this.waveformSamples >= VoiceNoteRecorder.WAVE_WINDOW / 4) {
      this.flushWaveform();
    }
    if (this.waveformLevels.length <= 64) {
      return this.waveformLevels.slice();
    }
    const out: number[] = [];
    for (let index = 0; index < 64; index++) {
      const start = Math.floor(index * this.waveformLevels.length / 64);
      const end = Math.max(start + 1, Math.floor((index + 1) * this.waveformLevels.length / 64));
      let peak = 0;
      for (let i = start; i < Math.min(end, this.waveformLevels.length); i++) {
        peak = Math.max(peak, this.waveformLevels[i]);
      }
      out.push(peak);
    }
    const highest = Math.max(...out);
    return highest <= 0.02 ? out.map(() => 0) : out.map((level: number) => level / highest);
  }

  private async waitForRecognition(): Promise<string> {
    const result = this.recognitionDone;
    if (result === undefined) {
      return this.transcript;
    }
    let timer = -1;
    const fallback = new Promise<string>((resolve: (text: string) => void) => {
      timer = setTimeout(() => resolve(this.transcript), 2000);
    });
    const text = await Promise.race([result, fallback]);
    if (timer !== -1) {
      clearTimeout(timer);
    }
    return text;
  }

  private wavHeader(dataLength: number): ArrayBuffer {
    const header = new ArrayBuffer(44);
    const bytes = new Uint8Array(header);
    bytes.set([82, 73, 70, 70], 0);
    bytes.set([87, 65, 86, 69], 8);
    bytes.set([102, 109, 116, 32], 12);
    bytes.set([100, 97, 116, 97], 36);
    const view = new DataView(header);
    view.setUint32(4, dataLength + 36, true);
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, VoiceNoteRecorder.RATE, true);
    view.setUint32(28, VoiceNoteRecorder.RATE * 2, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    view.setUint32(40, dataLength, true);
    return header;
  }

  private finalizeWav(dataLength: number): boolean {
    let source: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(this.pcmPath, fileIo.OpenMode.READ_ONLY);
      target = fileIo.openSync(this.filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const header = this.wavHeader(dataLength);
      if (fileIo.writeSync(target.fd, header) !== header.byteLength) {
        throw new Error('Incomplete WAV header write');
      }
      let remaining = dataLength;
      while (remaining > 0) {
        const buffer = new ArrayBuffer(Math.min(64 * 1024, remaining));
        const read = fileIo.readSync(source.fd, buffer);
        if (read <= 0) {
          throw new Error('Incomplete PCM recording');
        }
        if (fileIo.writeSync(target.fd, read === buffer.byteLength ? buffer : buffer.slice(0, read)) !== read) {
          throw new Error('Incomplete WAV audio write');
        }
        remaining -= read;
      }
      fileIo.fsyncSync(target.fd);
      return true;
    } catch (e) {
      Logger.warn(`voice: WAV finalization failed ${JSON.stringify(e)}`);
      return false;
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (e) {
          Logger.warn('voice: PCM file close failed');
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (e) {
          Logger.warn('voice: WAV file close failed');
        }
      }
    }
  }

  private removePcmFile(): void {
    if (this.pcmPath.length === 0) {
      return;
    }
    try {
      if (fileIo.accessSync(this.pcmPath)) {
        fileIo.unlinkSync(this.pcmPath);
      }
    } catch (e) {
      Logger.warn('voice: PCM file cleanup failed');
    }
    this.pcmPath = '';
  }

  private async releaseCapture(): Promise<void> {
    const capturer = this.capturer;
    this.capturer = undefined;
    if (capturer === undefined) {
      return;
    }
    try {
      capturer.off('readData', this.readListener);
      if (capturer.state === audio.AudioState.STATE_RUNNING) {
        await capturer.stop();
      }
    } catch (e) {
      Logger.warn('voice: capture stop failed');
    }
    try {
      await capturer.release();
    } catch (e) {
      Logger.warn('voice: capture release failed');
    }
  }

  private closeFile(): void {
    const file = this.file;
    this.file = undefined;
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        Logger.warn('voice: file close failed');
      }
    }
  }

  private closeAndDelete(): void {
    this.closeFile();
    if (this.filePath.length > 0) {
      try {
        if (fileIo.accessSync(this.filePath)) {
          fileIo.unlinkSync(this.filePath);
        }
      } catch (e) {
        Logger.warn('voice: incomplete recording cleanup failed');
      }
      this.filePath = '';
    }
    this.removePcmFile();
  }
}

export class VoicePlaybackState {
  loading: boolean = false;
  playing: boolean = false;
  error: string = '';
  positionMs: number = 0;
  durationMs: number = 0;

  progress(): number {
    return this.durationMs <= 0 ? 0 : Math.min(1, Math.max(0, this.positionMs / this.durationMs));
  }
}

/** One clip plays at a time, matching the iOS and Android voice capsules. */
export class VoiceNotePlayback {
  private static player: media.AVPlayer | undefined = undefined;
  private static activeUrl: string = '';
  private static loading: boolean = false;
  private static playing: boolean = false;
  private static error: string = '';
  private static positionMs: number = 0;
  private static durationMs: number = 0;
  private static pendingSeekMs: number = -1;
  private static readonly listeners: Set<() => void> = new Set<() => void>();

  static subscribe(listener: () => void): () => void {
    VoiceNotePlayback.listeners.add(listener);
    return () => { VoiceNotePlayback.listeners.delete(listener); };
  }

  static state(url: string, durationMs: number = 0): VoicePlaybackState {
    const state = new VoicePlaybackState();
    state.durationMs = durationMs;
    if (VoiceNotePlayback.activeUrl === url) {
      state.loading = VoiceNotePlayback.loading;
      state.playing = VoiceNotePlayback.playing;
      state.error = VoiceNotePlayback.error;
      state.positionMs = VoiceNotePlayback.positionMs;
      state.durationMs = VoiceNotePlayback.durationMs > 0 ? VoiceNotePlayback.durationMs : durationMs;
    }
    return state;
  }

  static async toggle(note: VoiceNote, load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined): Promise<void> {
    if (VoiceNotePlayback.activeUrl === note.url && VoiceNotePlayback.error.length === 0) {
      if (VoiceNotePlayback.loading) {
        VoiceNotePlayback.stop();
      } else if (VoiceNotePlayback.playing) {
        try {
          VoiceNotePlayback.player?.pause();
          VoiceNotePlayback.playing = false;
          VoiceNotePlayback.changed();
        } catch (e) {
          VoiceNotePlayback.stop();
        }
      } else if (VoiceNotePlayback.player !== undefined) {
        try {
          if (VoiceNotePlayback.durationMs > 0 && VoiceNotePlayback.positionMs >= VoiceNotePlayback.durationMs) {
            VoiceNotePlayback.player.seek(0);
            VoiceNotePlayback.positionMs = 0;
          }
          await VoiceNotePlayback.player.play();
          VoiceNotePlayback.playing = true;
          VoiceNotePlayback.changed();
        } catch (e) {
          VoiceNotePlayback.stop();
        }
      }
      return;
    }

    await VoiceNotePlayback.start(note, load, context, 0);
  }

  static async seek(note: VoiceNote, load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined, fraction: number): Promise<void> {
    const duration = note.durationMs > 0 ? note.durationMs : VoiceNotePlayback.durationMs;
    if (duration <= 0) {
      return;
    }
    const target = Math.round(Math.min(1, Math.max(0, fraction)) * duration);
    if (VoiceNotePlayback.activeUrl === note.url && VoiceNotePlayback.error.length === 0) {
      if (VoiceNotePlayback.loading) {
        VoiceNotePlayback.pendingSeekMs = target;
        return;
      }
      const player = VoiceNotePlayback.player;
      if (player === undefined) {
        return;
      }
      try {
        player.seek(target);
        VoiceNotePlayback.positionMs = target;
        if (!VoiceNotePlayback.playing) {
          await player.play();
          VoiceNotePlayback.playing = true;
        }
        VoiceNotePlayback.changed();
      } catch (e) {
        Logger.warn('voice: seek failed');
      }
      return;
    }
    await VoiceNotePlayback.start(note, load, context, target);
  }

  static stop(): void {
    const player = VoiceNotePlayback.player;
    VoiceNotePlayback.player = undefined;
    VoiceNotePlayback.activeUrl = '';
    VoiceNotePlayback.loading = false;
    VoiceNotePlayback.playing = false;
    VoiceNotePlayback.error = '';
    VoiceNotePlayback.positionMs = 0;
    VoiceNotePlayback.durationMs = 0;
    VoiceNotePlayback.pendingSeekMs = -1;
    if (player !== undefined) {
      try {
        player.stop();
      } catch (e) {
        Logger.warn('voice: player stop failed');
      }
      player.release().catch(() => {});
    }
    VoiceNotePlayback.changed();
  }

  private static onPlayerState(player: media.AVPlayer, state: media.AVPlayerState): void {
    if (player !== VoiceNotePlayback.player) {
      return;
    }
    if (state === 'initialized') {
      player.prepare().catch(() => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.changed();
      });
    } else if (state === 'prepared') {
      if (VoiceNotePlayback.pendingSeekMs >= 0) {
        try {
          player.seek(VoiceNotePlayback.pendingSeekMs);
          VoiceNotePlayback.positionMs = VoiceNotePlayback.pendingSeekMs;
        } catch (e) {
          Logger.warn('voice: initial seek failed');
        }
        VoiceNotePlayback.pendingSeekMs = -1;
      }
      player.play().catch(() => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.changed();
      });
    } else if (state === 'playing') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = true;
      VoiceNotePlayback.changed();
    } else if (state === 'paused') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = false;
      VoiceNotePlayback.changed();
    } else if (state === 'completed') {
      VoiceNotePlayback.loading = false;
      VoiceNotePlayback.playing = false;
      VoiceNotePlayback.positionMs = VoiceNotePlayback.durationMs;
      VoiceNotePlayback.changed();
    }
  }

  private static async start(note: VoiceNote,
    load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined, positionMs: number): Promise<void> {
    VoiceNotePlayback.stop();
    VoiceNotePlayback.activeUrl = note.url;
    VoiceNotePlayback.durationMs = note.durationMs;
    VoiceNotePlayback.pendingSeekMs = positionMs;
    VoiceNotePlayback.loading = true;
    VoiceNotePlayback.changed();
    try {
      const path = await VoiceNotePlayback.pathFor(note, load, context);
      if (VoiceNotePlayback.activeUrl !== note.url) {
        return;
      }
      const player = await media.createAVPlayer();
      if (VoiceNotePlayback.activeUrl !== note.url) {
        await player.release();
        return;
      }
      VoiceNotePlayback.player = player;
      player.on('stateChange', (state: media.AVPlayerState): void => {
        VoiceNotePlayback.onPlayerState(player, state);
      });
      player.on('timeUpdate', (timeMs: number): void => {
        if (player !== VoiceNotePlayback.player) {
          return;
        }
        VoiceNotePlayback.positionMs = Math.max(0, timeMs);
        VoiceNotePlayback.changed();
      });
      player.on('error', (_error: Object): void => {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.playing = false;
        VoiceNotePlayback.changed();
      });
      player.url = `file://${path}`;
    } catch (e) {
      Logger.warn(`voice: playback could not start ${JSON.stringify(e)}`);
      if (VoiceNotePlayback.activeUrl === note.url) {
        VoiceNotePlayback.error = 'Could not play this voice message.';
        VoiceNotePlayback.loading = false;
        VoiceNotePlayback.playing = false;
        VoiceNotePlayback.changed();
      }
    }
  }

  private static async pathFor(note: VoiceNote,
    load: ((url: string) => Promise<Uint8Array | undefined>) | undefined,
    context: common.UIAbilityContext | undefined): Promise<string> {
    const local = VoiceNote.localPath(note.url);
    if (local !== undefined) {
      return local;
    }
    if (load === undefined || context === undefined) {
      throw new Error('Voice data is unavailable');
    }
    const data = await load(note.url);
    if (data === undefined || data.byteLength === 0) {
      throw new Error('Voice data is unavailable');
    }
    const folder = `${context.cacheDir}/voice-notes`;
    if (!fileIo.accessSync(folder)) {
      fileIo.mkdirSync(folder, true);
    }
    const extension = note.mediaType.includes('wav') ? 'wav' : 'm4a';
    const path = `${folder}/voice-${util.generateRandomUUID()}.${extension}`;
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      const copy = new Uint8Array(data.byteLength);
      copy.set(data);
      if (fileIo.writeSync(file.fd, copy.buffer) !== copy.byteLength) {
        throw new Error('Incomplete voice cache write');
      }
      fileIo.fsyncSync(file.fd);
    } finally {
      fileIo.closeSync(file);
    }
    return path;
  }

  private static changed(): void {
    for (const listener of VoiceNotePlayback.listeners) {
      listener();
    }
  }
}

@Component
export struct VoiceNoteCapsule {
  note: VoiceNote = new VoiceNote('', 'audio/mp4', 0, []);
  dark: boolean = false;
  onLoad: ((url: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  @State private refresh: number = 0;
  @State private waveformWidth: number = 0;
  private unsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.unsubscribe = VoiceNotePlayback.subscribe(() => { this.refresh += 1; });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button(this.playbackState().playing ? 'Ⅱ' : '▶')
          .width(36).height(36).borderRadius(18).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .onClick(() => {
            VoiceNotePlayback.toggle(this.note, this.onLoad,
              this.getUIContext().getHostContext() as common.UIAbilityContext | undefined);
          })
        Row({ space: 2 }) {
          ForEach(this.bars(), (level: number, index: number) => {
            Column()
              .width(2)
              .height(4 + level * 18)
              .borderRadius(2)
              .backgroundColor(index / Math.max(1, this.bars().length) <= this.playbackState().progress()
                ? (this.dark ? Palette.primaryDark : Palette.primary)
                : (this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground))
          }, (_level: number, index: number) => `${index}`)
        }
        .height(24)
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        .onAreaChange((_before: Area, after: Area) => { this.waveformWidth = Number(after.width); })
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture().onAction((event: GestureEvent) => { this.seek(event); }),
          PanGesture({ fingers: 1, distance: 1 })
            .onActionStart((event: GestureEvent) => { this.seek(event); })
            .onActionUpdate((event: GestureEvent) => { this.seek(event); })
            .onActionEnd((event: GestureEvent) => { this.seek(event); })
        ))
        Text(VoiceNote.clock(this.displayPositionMs()))
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        if (this.playbackState().loading) {
          LoadingProgress().width(14).height(14)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 44 })
      .padding({ left: 6, right: 8, top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(this.dark ? '#27272d' : '#f1f1f4')
      .accessibilityDescription(this.playbackState().error)
    }.width('100%')
  }

  private bars(): number[] {
    this.refresh;
    if (this.note.waveform.length > 0) {
      return this.note.waveform;
    }
    return new Array<number>(32).fill(0.12);
  }

  private playbackState(): VoicePlaybackState {
    this.refresh;
    return VoiceNotePlayback.state(this.note.url, this.note.durationMs);
  }

  private displayPositionMs(): number {
    const state = this.playbackState();
    return state.playing || state.positionMs > 0 ? state.positionMs : state.durationMs;
  }

  private seek(event: GestureEvent): void {
    if (this.waveformWidth <= 0 || event.fingerList.length === 0) {
      return;
    }
    const fraction = event.fingerList[0].localX / this.waveformWidth;
    VoiceNotePlayback.seek(this.note, this.onLoad,
      this.getUIContext().getHostContext() as common.UIAbilityContext | undefined, fraction);
  }
}
