import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageDto, ThreadSummary, ThreadWithMessages, ModelInfo, MessageAttachment, ContextUsage, ToolCallPart, UploadedImage } from '../../core/networking/AlmaApi';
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
import { Haptics } from '../../platform/Haptics';
import { IconButton } from '../../design/Controls';
import { RemoteImage } from '../../design/RemoteImage';
import { MarkdownSplitter, MarkdownBlock, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { TableParser, MarkdownTable, TableAlign } from '../../core/markdown/TableParser';

/**
 * One conversation: the messages, a composer, and the send path.
 *
 * Behaviour reference: `ios-native/Alma/Chat/ChatView.swift` and
 * `android-native/.../chat/ChatView.kt`. The ledger does the merging; this view
 * only renders what the ledger holds and asks it to fold in what arrives.
 *
 * Sending follows the protocol both clients use: insert an optimistic bubble
 * keyed by `optimistic-<ms>`, send `generate_response` over `/ws/threads`, and
 * let the ledger merge the server's row into the bubble by its `optimisticId`
 * (postmortem/364 — the bubble must not float in twice).
 */
@Component
export struct ChatView {
  /** Mirrored from SettingsStore by the shell so a theme change repaints this screen. */
  themeMode: string = 'system';
  /** The thread being shown; a change reloads the messages. */
  @Prop @Watch('onThreadChanged') thread: ThreadSummary | undefined = undefined;
  /** A draft a compose link prefilled for this chat, applied once. */
  initialDraft: string | undefined = undefined;
  /** Provided by the shell: the API, the socket, and the ledger. */
  api: ((id: string) => Promise<ThreadWithMessages | undefined>) | undefined = undefined;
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

  @State private messages: ChatMessageDto[] = [];
  @State private draft: string = '';
  @State private loading: boolean = true;
  @State private sending: boolean = false;
  @State private error: string = '';
  @State private generating: boolean = false;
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
  /** The message being read aloud, if any (its key for the speaker button). */
  @State private speakingId: string = '';
  /** In-progress answers for the question cards, keyed by requestId. */
  @State private questionDrafts: QuestionDraft[] = [];
  /** The request currently being sent (disables its buttons). */
  @State private sendingRequestId: string = '';
  /** The approval action being sent (for the picked style). */
  @State private pickedAction: string = '';

  /** Unsubscribes from the thread socket when the view goes away. */
  private unsubscribe: (() => void) | undefined = undefined;
  /** Reads replies aloud (one engine reused while the chat is open). */
  private readonly reader: SpeechReader = new SpeechReader();
  /** The dictation session while the microphone is open. */
  private dictation: SpeechRecognizeSession | undefined = undefined;
  /** The draft before dictation started, so partial text replaces its own tail. */
  private dictationBase: string = '';

  aboutToAppear(): void {
    if (this.initialDraft !== undefined) {
      this.draft = this.initialDraft;
      this.initialDraft = undefined;
    }
    this.load();
    // Subscribed once per mount and dropped on unmount: without the drop,
    // every re-entry into the chat adds another listener and each event is
    // handled twice (a streamed delta would append twice).
    this.unsubscribe = this.socket?.onEvent((event: ThreadEvent) => {
      this.onEvent(event);
    });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.stopDictation();
    this.reader.release();
  }

  /** A different thread was opened in the same view: load it. */
  onThreadChanged(): void {
    this.messages = [];
    this.error = '';
    this.model = '';
    this.generating = false;
    this.pendingImage = undefined;
    this.expandedTools = [];
    this.openDetails = [];
    this.load();
  }

  build() {
    Column() {
      this.header()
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
        this.messageList()
      }
      if (this.visibleQuestions().length > 0 || this.visibleApprovals().length > 0) {
        this.handoffCards()
      }
      this.composer()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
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

  @Builder
  private messageList() {
    List() {
      ForEach(this.messages, (message: ChatMessageDto) => {
        ListItem() {
          Column({ space: 4 }) {
            Text(message.role === 'user' ? 'You' : 'Alma')
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
            this.messageBody(message)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
          .gesture(LongPressGesture().onAction(() => {
            this.messageActions(message);
          }))
        }
      }, (message: ChatMessageDto) => message.sendKey())
    }
    .width('100%')
    .layoutWeight(1)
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
        TextInput({ placeholder: 'Message Alma…', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .placeholderColor(this.secondary())
          .onChange((value: string) => {
            this.draft = value;
          })
        IconButton({
          icon: this.dictating ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.mic'),
          iconSize: 18,
          diameter: 40,
          tint: this.dictating ? this.danger() : this.secondary(),
          dark: this.dark(),
          label: this.dictating ? 'Stop dictation' : 'Dictate',
          onTap: () => {
            if (SpeechPrefs.dictationEnabled && !this.sending) {
              this.toggleDictation();
            }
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
            .enabled(!this.sending && !this.uploading && (this.draft.trim().length > 0 || this.pendingImage !== undefined))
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
    ImagePicker.pick()
      .then((picked: PickedImage | undefined) => {
        if (picked !== undefined) {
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
    this.dictationBase = this.draft;
    const session = new SpeechRecognizeSession(
      (partial: string): void => {
        this.draft = this.dictationBase.length > 0
          ? `${this.dictationBase} ${partial}`.trim()
          : partial;
      },
      (finalText: string): void => {
        this.draft = this.dictationBase.length > 0
          ? `${this.dictationBase} ${finalText}`.trim()
          : finalText;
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

  /** Reads the last Alma reply aloud (the speaker button / auto-read). */
  private readLastReply(): void {
    let last: ChatMessageDto | undefined = undefined;
    for (let i = this.messages.length - 1; i >= 0; i--) {
      if (this.messages[i].role !== 'user' && this.messages[i].text.length > 0) {
        last = this.messages[i];
        break;
      }
    }
    if (last === undefined) {
      return;
    }
    this.speakMessage(last);
  }

  /** Reads one message aloud; tapping again stops it. */
  private speakMessage(message: ChatMessageDto): void {
    const key = message.sendKey();
    if (this.speakingId === key) {
      this.reader.stop();
      this.speakingId = '';
      return;
    }
    this.speakingId = key;
    this.reader.speak(message.text).then((ok: boolean) => {
      if (!ok) {
        this.speakingId = '';
        this.error = 'Text to speech is unavailable on this device.';
      }
    });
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
      sheets: [
        {
          title: 'Copy',
          action: () => {
            this.copyMessage(message);
          }
        },
        {
          title: this.speakingId === message.sendKey() ? 'Stop reading' : 'Read aloud',
          action: () => {
            this.speakMessage(message);
          }
        },
        {
          title: '👍',
          action: () => {
            this.onReact?.(message.id, '👍', true);
          }
        },
        {
          title: '❤️',
          action: () => {
            this.onReact?.(message.id, '❤️', true);
          }
        },
        {
          title: '😂',
          action: () => {
            this.onReact?.(message.id, '😂', true);
          }
        },
        {
          title: 'Branch from here',
          action: () => {
            const threadId = this.thread?.id;
            if (threadId !== undefined) {
              this.onBranchThread?.(threadId, message.id);
            }
          }
        },
        {
          title: 'Delete',
          action: () => {
            this.deleteMessage(message);
          }
        }
      ]
    });
  }

  /** Deletes one message through the host. */
  private deleteMessage(message: ChatMessageDto): void {
    const del = this.onDeleteMessage;
    if (del === undefined) {
      return;
    }
    del(message.id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== message.id);
      })
      .catch(() => {
        Logger.warn('could not delete the message');
      });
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
    load(id, model)
      .then((usage: ContextUsage | undefined) => {
        this.usage = usage;
      })
      .catch(() => {
      });
  }

  private load(): void {
    const id = this.thread?.id;
    if (id === undefined || this.api === undefined) {
      this.loading = false;
      return;
    }
    this.loading = true;
    this.api(id)
      .then((result: ThreadWithMessages | undefined) => {
        this.loading = false;
        if (result === undefined) {
          this.error = 'Could not load the conversation.';
          return;
        }
        // Order by the server's active path when it sent one: the path is
        // what the desktop's ledger sorts by (`orderedByPath`), and a list
        // without it can drift from the desktop's row order.
        const ledger = this.ledger;
        if (ledger !== undefined && result.activePath.length > 0) {
          const sorted = ThreadLedger.orderedByPath(this.toLedgerMessages(result.messages), result.activePath);
          const byId = new Map<string, ChatMessageDto>();
          for (const dto of result.messages) {
            byId.set(dto.id, dto);
          }
          const ordered: ChatMessageDto[] = [];
          for (const m of sorted) {
            const dto = byId.get(m.id);
            if (dto !== undefined) {
              ordered.push(dto);
            }
          }
          this.messages = ordered;
        } else {
          this.messages = result.messages;
        }
        this.generating = result.thread?.isGenerating ?? false;
        if (result.thread?.model !== undefined && result.thread.model.length > 0) {
          this.model = result.thread.model;
        }
        this.loadUsage();
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message;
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

  private send(): void {
    const text = this.draft.trim();
    const image = this.pendingImage;
    const id = this.thread?.id;
    if ((text.length === 0 && image === undefined) || id === undefined || this.sending) {
      return;
    }
    this.draft = '';
    this.pendingImage = undefined;
    this.error = '';
    this.sending = true;

    // The optimistic bubble, keyed by the send so the server's row can claim it.
    const optimisticId = `optimistic-${Date.now()}`;
    const optimistic = new ChatMessageDto();
    optimistic.id = optimisticId;
    optimistic.threadId = id;
    optimistic.role = 'user';
    optimistic.text = text;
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
    this.messages = this.messages.concat([optimistic]);
    const ledger = this.ledger;
    if (ledger !== undefined) {
      ledger.markLiveWrite(optimisticId);
    }

    const model = this.model.length > 0 ? this.model : this.thread?.model;
    if (image === undefined) {
      this.sendNow(id, text, optimisticId, model, []);
      return;
    }
    // Upload the picture first, then send its URL as a `file` part (same order
    // as Android's `send`: `uploadInlineImages` then `generate_response`).
    const upload = this.onUploadImage;
    if (upload === undefined) {
      this.sendNow(id, text, optimisticId, model, []);
      return;
    }
    this.uploading = true;
    upload(image.data, image.mediaType)
      .then((uploaded: UploadedImage | undefined) => {
        this.uploading = false;
        if (uploaded === undefined) {
          this.sending = false;
          this.error = 'Couldn\'t send the photo to your computer.';
          this.draft = text;
          this.pendingImage = image;
          this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== optimisticId);
          return;
        }
        const attachment = new MessageAttachment();
        attachment.mediaType = uploaded.mediaType.length > 0 ? uploaded.mediaType : image.mediaType;
        attachment.url = uploaded.url;
        attachment.filename = uploaded.filename.length > 0 ? uploaded.filename : image.filename;
        this.sendNow(id, text, optimisticId, model, [attachment]);
      })
      .catch(() => {
        this.uploading = false;
        this.sending = false;
        this.error = 'Couldn\'t send the photo to your computer.';
        this.draft = text;
        this.pendingImage = image;
        this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== optimisticId);
      });
  }

  /** Sends the `generate_response` frame and unwinds the optimistic bubble on failure. */
  private sendNow(id: string, text: string, optimisticId: string, model: string | undefined, attachments: MessageAttachment[]): void {
    const sent = this.socket?.sendMessage(id, text, optimisticId, model, attachments, this.effort) ?? false;
    if (sent) {
      // A firmer tick on a real send, as the other clients' `.medium`.
      Haptics.medium();
    }
    this.sending = false;
    if (!sent) {
      this.error = 'Not connected to your computer — the message was not sent.';
      // Put the words back so the reader does not lose them, and take the
      // optimistic bubble back out: it never left the phone.
      if (text.length > 0) {
        this.draft = text;
      }
      this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== optimisticId);
      return;
    }
    this.generating = true;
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
        this.generating = on;
      }
      return;
    }
    if (event.type === 'message_added' || event.type === 'message_updated' || event.type === 'message_streaming') {
      this.upsertFromEvent(event);
      return;
    }
    if (event.type === 'message_delta') {
      this.applyDelta(event);
      return;
    }
    if (event.type === 'generation_completed' || event.type === 'generation_error') {
      // The turn ended: stop the spinner. A `generation_error` also shows its
      // message, as the other clients do.
      this.generating = false;
      if (event.type === 'generation_completed' && SpeechPrefs.readReplies) {
        this.readLastReply();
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
        this.messages = this.messages.filter((m: ChatMessageDto) => m.id !== messageId);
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

    const ledger = this.ledger;
    if (ledger === undefined) {
      // No ledger: the view cannot merge correctly, so do not pretend to.
      this.messages = this.messages.concat([dto]);
      return;
    }
    const live = this.toLedgerMessages(this.messages);
    ledger.markLiveWrite(id);
    const merged = ledger.merge(this.toChatMessage(dto), live);
    this.messages = this.fromLedgerMessages(merged);
  }

  /**
   * A streamed delta grows the message's text.
   *
   * The wire shape is `data.deltas: [{ type, seq, text?, ... }]`, not a
   * string: `text_append` carries the text and a `seq` the receiver tracks so
   * a gap can be noticed (`DeltaAccumulator.kt:111`). Only `text_append`
   * matters here; the richer deltas (tool calls, part updates) land with
   * their renderers.
   */
  private applyDelta(event: ThreadEvent): void {
    const id = event.messageId();
    if (id === undefined) {
      return;
    }
    const deltas = event.raw['deltas'];
    if (!Array.isArray(deltas)) {
      return;
    }
    let appended = '';
    for (const raw of deltas as Record<string, Object>[]) {
      const type = raw['type'];
      if (type !== 'text_append') {
        continue;
      }
      const text = raw['text'];
      if (typeof text === 'string') {
        appended += text as string;
      }
    }
    if (appended.length === 0) {
      return;
    }

    const list = this.messages.slice();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        const next = new ChatMessageDto();
        next.id = list[i].id;
        next.threadId = list[i].threadId;
        next.role = list[i].role;
        next.slotId = list[i].slotId;
        next.optimisticId = list[i].optimisticId;
        next.depth = list[i].depth;
        next.text = list[i].text + appended;
        ChatView.copyParts(next, list[i]);
        list[i] = next;
        break;
      }
    }
    this.messages = list;
    const ledger = this.ledger;
    if (ledger !== undefined) {
      ledger.markLiveWrite(id);
    }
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

  private fromLedgerMessages(list: ChatMessage[]): ChatMessageDto[] {
    const out: ChatMessageDto[] = [];
    for (const m of list) {
      // Find the previous copy by the SEND, not the id: a server row that
      // claims an optimistic bubble has a new id, and looking it up by id
      // would lose the text the bubble already showed.
      const existing = this.messages.find((d: ChatMessageDto) => d.id === m.sendKey())
        ?? this.messages.find((d: ChatMessageDto) => d.id === m.id);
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
   * The message text, split into prose and code blocks: a fence renders in a
   * monospace surface so a streaming code reply stays readable.
   */
  @Builder
  private messageBody(message: ChatMessageDto) {
    Column({ space: 6 }) {
      if (message.attachments.length > 0) {
        ForEach(message.attachments, (attachment: MessageAttachment, index: number) => {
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
      if (message.reasoning.length > 0) {
        // The model's thinking, dimmed and marked: the desktop shows it above
        // the answer so the reader can tell it from the reply.
        Text(`Thinking: ${message.reasoning}`)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .padding({ left: 8, top: 4, bottom: 4 })
          .border({ width: { left: 2 }, color: this.secondary() })
      }
      if (message.hasTool) {
        // Tool calls: one expandable card per tool part. A message from an
        // older host without the parts list keeps the one-line marker.
        if (message.tools.length > 0) {
          ForEach(message.tools, (tool: ToolCallPart, index: number) => {
            this.toolCard(message.id, tool, index)
          }, (tool: ToolCallPart, index: number) => `${index}`)
        } else {
          Text(`Used ${message.toolName.length > 0 ? message.toolName : 'a tool'}${message.toolState.length > 0 ? ` · ${message.toolState}` : ''}`)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
      }
      ForEach(MarkdownSplitter.split(message.text.length > 0 ? message.text : '…'), (block: MarkdownBlock) => {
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
          this.detailsBlock(message.id, block)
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
                Text(InlineMarkdown.plainText(item.replace(/^\s*(?:[-*+]|\d+[.)])\s+/, '')))
                  .fontSize(this.fs(Tokens.textBody))
                  .fontColor(this.fg())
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
      }, (block: MarkdownBlock) => `${block.id}`)
    }
    .width('100%')
  }

  /** Prose lines with inline marks; `$…$` math shows its LaTeX monospace. */
  @Builder
  private proseLines(text: string) {
    Column({ space: 2 }) {
      ForEach(text.split('\n'), (line: string, index: number) => {
        Row({ space: 0 }) {
          ForEach(InlineMarkdown.parse(line), (span: InlineSpan) => {
            Text(span.style === InlineStyle.Math ? `$${span.text}$` : span.text)
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(span.style === InlineStyle.Code || span.style === InlineStyle.Link || span.style === InlineStyle.Math ? this.secondary() : this.fg())
              .fontWeight(span.style === InlineStyle.Bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
              .fontFamily(span.style === InlineStyle.Code || span.style === InlineStyle.Math ? 'monospace' : '')
              .decoration({ type: span.style === InlineStyle.Link ? TextDecorationType.Underline : TextDecorationType.None })
          }, (span: InlineSpan, i: number) => `${index}-${i}`)
        }
        .width('100%')
      }, (line: string, index: number) => `${index}`)
    }
    .alignItems(HorizontalAlign.Start)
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
          Text(InlineMarkdown.plainText(this.footnoteBody(note)))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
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
            Text(cell)
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(rowIndex === 0 ? this.fg() : this.secondary())
              .fontWeight(rowIndex === 0 ? FontWeight.Medium : FontWeight.Normal)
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
