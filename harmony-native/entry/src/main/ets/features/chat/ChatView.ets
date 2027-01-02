import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import display from '@ohos.display';
import { resourceText } from '../../design/SafeText';
import { fileUri } from '@kit.CoreFileKit';
import { preferences, uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { Available, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { AlmaApi, ChatMessageDto, ThreadSummary, ThreadWithMessages, ModelInfo, MessageReactionDto, MessageAttachment, ContextUsage, ToolCallPart, UploadedImage } from '../../core/networking/AlmaApi';
import { VoiceNote, VoiceSend, VoiceWaveform } from '../../core/chat/VoiceNote';
import { ScheduledSend } from '../../core/chat/ScheduledSend';
import { ComposerMarks, ReplyTo, Cite, EXCERPT_MAX, selectedPassage } from '../../core/chat/MessageReply';
import { OutboxEntry, SendAttempt, SendDecision } from '../../core/chat/SendOutbox';
import { ChatTextStream, StreamTextPart } from '../../core/chat/ChatTextStream';
import { ActivityFoldChoice, ActivityFoldSettings, ActivityItem, ActivityPhase, ActivitySegment, ActivityTimeline, ActivityTimelineEntry, TurnFold, TurnFoldSegment } from '../../core/chat/ActivityFolding';
import { ChatSubagentCall } from '../../core/chat/ChatSubagents';
import { ChatPipActivity, ChatPipPreview } from '../../core/chat/ChatPip';
import { ToolGroupAlmaMessage, ToolGroupAlmaPart, ToolGroupAlmaSegment, ToolGroupSummaries, ToolGroupSummaryStore } from '../../core/chat/ToolGroupSummaries';
import { PendingQuestion, UserQuestion, UserQuestionOption, QuestionAnswer, QuestionDraft } from '../../core/networking/HandoffQuestions';
import { PendingApproval } from '../../core/networking/HandoffApprovals';
import { ThreadSocket, ThreadEvent } from '../../core/networking/ThreadSocket';
import { ThreadLedger } from '../../core/ledger/ThreadLedger';
import { ChatMessage, ChatMessageMetadata } from '../../core/ledger/ChatModels';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { AppSettings, Feature, PromptInfo } from '../../core/settings/AppSettings';
import { SideChat, SideTurn } from '../../core/chat/SideChat';
import { SideChatLaunch } from '../../core/chat/SideChatLaunch';
import { systemDark } from '../settings/SettingsTheme';
import { Logger } from '../../platform/Logger';
import { ImagePicker, PickedImage } from '../../platform/ImagePicker';
import { ClipboardImage } from '../../platform/ClipboardImage';
import { ChatFilePicker } from '../../platform/ChatFilePicker';
import { ChatVideoPicker } from '../../platform/ChatVideoPicker';
import { VoiceNoteHost, VoiceNoteFiles, VoiceNotePlayback } from '../../platform/VoiceNoteMedia';
import { VoiceNoteRecorder, VoiceRecording } from '../../platform/VoiceNoteRecorder';
import { SpeechPrefs, SpeechReader, SpeechRecognizeSession, SpeechReplyTracker } from '../../platform/Speech';
import { SpeechText } from '../../core/speech/SpeechText';
import { HoldToTalk, HoldToTalkAim, HoldToTalkAimCoyote, HoldToTalkFrame, HoldToTalkOutcome } from '../../core/chat/HoldToTalk';
import { Haptics } from '../../platform/Haptics';
import { ChatSubagentSheet } from './ChatSubagentSheet';
import { DoubleBubbleGlyph, IconButton } from '../../design/Controls';
import { FloatingActionSurface, floatingEffects, GlassIconButton, GlassSurface } from '../../design/Glass';
import { RemoteImage } from '../../design/RemoteImage';
import { ChatPicture, ChatPictures } from '../../core/chat/ChatPictures';
import { WorkspaceFileTransfer } from '../../core/workspace/WorkspaceFileTransfer';
import { MarkdownSplitter, MarkdownBlock, BlockKind } from '../../core/markdown/MarkdownSplitter';
import { InlineMarkdown, InlineSpan, InlineStyle } from '../../core/markdown/InlineMarkdown';
import { TableParser, MarkdownTable, TableAlign } from '../../core/markdown/TableParser';
import { ChatBrowser, chatWebUrl, openSystemBrowser } from './ChatBrowser';
import { ChatFileCard, ChatVideoCard } from './ChatAttachmentCards';
import { ChatImageViewer } from './ChatImageViewer';
import { ChatArtifactCard } from './ChatArtifactCard';
import { ChatLivePIP } from './ChatLivePIP';
import { SendRippleOverlay } from './SendRipple';
import { TouchRippleOverlay, TouchRippleSession } from './TouchRippleOverlay';
import { ComposerDrafts } from './ComposerDrafts';
import { ChatOutboxStore } from './ChatOutboxStore';
import { ChatRows } from './ChatRows';
import { VoiceCapsule } from './VoiceCapsule';
import { BotRoomBanner } from '../personal/BotRoomBanner';
import { BotsClient } from '../../core/networking/BotsClient';
import { BotRoom, PersonalBot } from '../../core/personal/PersonalModels';
import { BotAvatarView } from '../personal/BotAvatarView';
import { IncomingShare, SharedFile, sharedFileDataUrl } from '../../platform/ShareInbox';
import { NotificationReply, RemotePushRoute } from '../../platform/DeepLink';
import { LeadLinks, LeadOpen } from '../../core/lead/LeadModels';
import { LeadClient } from '../../core/networking/LeadClient';
import { LeadStrip, LeadBanners, LeadView } from '../lead/LeadView';
import { LegionClient } from '../../core/networking/LegionClient';
import { LegionChatBar } from '../legion/LegionChatBar';
import { ScheduledSendSheet, ScheduledSendStrip } from './ScheduledSendView';
import { LiveTranslation, LiveTranslationMode } from '../../core/chat/LiveTranslation';
import { BotIMLayout, BotIMRowLayout } from '../../core/chat/BotIMLayout';
import { SwipeReplyMetrics, SwipeReplyState, SwipeLockDecision } from '../../core/chat/SwipeReply';
import { ComposerHistory } from '../../core/chat/ComposerHistory';
import { QuickPhrases, QuickPhraseArc } from '../../core/chat/QuickPhrases';
import { PromptBlank } from '../../core/chat/PromptBlank';
import { PromptOptimizer } from '../../core/chat/PromptOptimizer';
import { ImageAnnotationResult, ImageEditHandoff, ImageEditInstruction } from '../../core/chat/ImageAnnotation';
import { ChatMermaidView } from './ChatMermaidView';
import { ChatMathCache, ChatMathInlineRasterizer, ChatMathRaster, ChatMathView } from './ChatMathView';
import { TurnRail, TurnRailMark } from './TurnRail';

const LEGACY_TEXT_ACTIVITY_INDEX = 10000;

class ChatSend {
  entry: OutboxEntry;
  readonly attempt: SendAttempt = new SendAttempt();
  attachments: MessageAttachment[] = [];
  retry: boolean = false;

  constructor(entry: OutboxEntry) {
    this.entry = entry;
  }
}

class InlineFadePiece {
  readonly text: string;
  readonly opacity: number;

  constructor(text: string, opacity: number) {
    this.text = text;
    this.opacity = opacity;
  }
}

/** One saved prompt scored for the composer's slash menu. */
class RankedPrompt {
  readonly prompt: PromptInfo;
  readonly score: number;
  readonly index: number;

  constructor(prompt: PromptInfo, score: number, index: number) {
    this.prompt = prompt;
    this.score = score;
    this.index = index;
  }
}

/** Keeps the first send intact while its draft thread is being created. */
class DraftSendPending {
  readonly scopeId: string;
  readonly send: ChatSend;
  readonly text: string;
  readonly image: PickedImage | undefined;
  readonly sharedFiles: SharedFile[];
  readonly sharedAttachments: MessageAttachment[];
  threadId: string = '';
  historySaved: boolean = false;

  constructor(scopeId: string, send: ChatSend, text: string, image: PickedImage | undefined,
    sharedFiles: SharedFile[], sharedAttachments: MessageAttachment[]) {
    this.scopeId = scopeId;
    this.send = send;
    this.text = text;
    this.image = image;
    this.sharedFiles = sharedFiles;
    this.sharedAttachments = sharedAttachments;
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
  /** A message a parent surface asked this chat to reveal after it loads. */
  @Prop @Watch('onRevealTargetChanged') revealMessageId: string = '';
  /** Reports whether a requested message was found in this thread. */
  onRevealMessageResult: ((messageId: string, found: boolean) => void) | undefined = undefined;
  /** Collaborative room attached to this thread, if any. */
  @Prop room: BotRoom | undefined = undefined;
  @Prop roomBots: PersonalBot[] = [];
  botsClient: BotsClient | undefined = undefined;
  onRoomUpdated: ((room: BotRoom) => void) | undefined = undefined;
  /** Personal home draws its own floating header above this conversation. */
  @Prop hideHeader: boolean = false;
  /** Draw the lightweight messenger presentation used by Alma's own chat. */
  @Prop personalMode: boolean = false;
  /** Creates Alma's first conversation only when its first message is sent. */
  onCreatePersonalThread: (() => Promise<ThreadSummary | undefined>) | undefined = undefined;
  /** Wait for the host to resolve an existing main thread before first send. */
  @Prop personalReady: boolean = true;
  /** Registers the thread created for the personal conversation with the shell. */
  onPersonalThreadCreated: ((thread: ThreadSummary) => void) | undefined = undefined;
  /** Extra scroll room under the personal home's floating top band. */
  @Prop contentTopInset: number = 0;
  /** A draft a compose link prefilled for this chat, applied once. */
  initialDraft: string | undefined = undefined;
  /** A side-chat question to send automatically as its first message. */
  initialSend: string | undefined = undefined;
  /** Text/files selected in the system share target, waiting for this chat. */
  @Prop @Watch('onIncomingShareChanged') incomingShare: IncomingShare | undefined = undefined;
  onIncomingShareConsumed: ((id: string) => void) | undefined = undefined;
  /** A system notification's inline reply, sent through the normal outbox. */
  @Prop @Watch('onNotificationReplyChanged') notificationReply: NotificationReply | undefined = undefined;
  onNotificationReplyConsumed: ((token: string) => void) | undefined = undefined;
  /** A launcher shortcut asks Alma's personal composer to start dictation. */
  @Prop @Watch('onVoiceRequestChanged') voiceRequest: string = '';
  onVoiceRequestHandled: ((token: string) => void) | undefined = undefined;
  /** The active pairing's local ID, supplied by the shell. */
  @Prop @Watch('onTranslationSettingsChanged') draftHostId: string = '';
  /** API and host language settings used for assistant prose translation. */
  @Prop @Watch('onTranslationSettingsChanged') translationHost: AlmaApi | undefined = undefined;
  @Prop @Watch('onTranslationSettingsChanged') translationSource: string = 'auto';
  @Prop @Watch('onTranslationSettingsChanged') translationTarget: string = 'zh-Hans';
  /** The paired host's folding preferences (`ui.toolCardDefaultExpand` and
   * `chat.autoCollapseReasoning`), also used in Agent chat on the phones. */
  @Prop hostSettings: AppSettings = new AppSettings();
  /** Provided by the shell: the API, the socket, and the ledger. */
  api: ((id: string) => Promise<ThreadWithMessages | undefined>) | undefined = undefined;
  /** Deletes one message on the host (supplied by the shell's API client). */
  onDeleteMessage: ((id: string) => Promise<boolean>) | undefined = undefined;
  /** Branches a new conversation at a message. */
  onBranchThread: ((threadId: string, messageId: string) => void) | undefined = undefined;
  /** Opens a side conversation beside this thread, optionally with a quote. */
  onOpenSideChat: ((launch: SideChatLaunch) => void) | undefined = undefined;
  /** This view is a side chat; its first send creates the thread lazily. */
  @Prop sideChat: SideChat | undefined = undefined;
  /** Stable local identity for an unsent side-chat draft. */
  @Prop @Watch('onThreadChanged') sideDraftId: string = '';
  onCreateSideThread: ((question: string) => Promise<ThreadSummary | undefined>) | undefined = undefined;
  /** Reads the agent session and builds the exact per-turn side-chat fields. */
  onPrepareSideTurn: ((side: SideChat) => Promise<SideTurn>) | undefined = undefined;
  /** The initial quote and question supplied by a message action or slash command. */
  @Prop @Watch('onInitialReplyChanged') initialReply: ReplyTo | undefined = undefined;
  /** A reference the parent chat should append after Bring Back. */
  @Prop @Watch('onSideChatReferenceChanged') sideChatReference: string = '';
  onSideChatReferenceConsumed: ((reference: string) => void) | undefined = undefined;
  /** The side-chat page uses these rows to build its transcript and Bring Back action. */
  onMessagesChanged: ((messages: ChatMessageDto[]) => void) | undefined = undefined;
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
  /** Uploads voice recordings and loads remote voice capsules on the paired host. */
  @Prop voiceHost: VoiceNoteHost | undefined = undefined;
  /** The host Settings → Features to Show value for Schedule a Send. */
  @Prop showScheduledSend: boolean = false;
  onSetScheduledSend: ((threadId: string, text: string, at: number) => Promise<ScheduledSend | undefined>) | undefined = undefined;
  onCancelScheduledSend: ((threadId: string) => Promise<boolean>) | undefined = undefined;
  /** Reads this chat's Lead state and starts or stops Lead mode. */
  @Prop leadClient: LeadClient | undefined = undefined;
  /** The current host's Legion operations, for this chat's `alma:<id>` ref. */
  @Prop legionClient: LegionClient | undefined = undefined;
  /** A tapped Legion question waiting for this chat's Legion strip to load. */
  @Prop legionOpenRequest: RemotePushRoute | undefined = undefined;
  onLegionOpenRequestConsumed: ((token: string) => void) | undefined = undefined;
  onOpenLeadThread: ((id: string) => void) | undefined = undefined;
  onOpenLeadRef: ((open: LeadOpen) => void) | undefined = undefined;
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
  /** Latest Workspace screen image/connection state supplied by the shell owner. */
  @Prop screenPipPreview: ChatPipPreview | undefined = undefined;
  /** Latest Workspace browser image/connection state supplied by the shell owner. */
  @Prop browserPipPreview: ChatPipPreview | undefined = undefined;
  /** Routes the screen PIP into Workspace's full-screen Screen tab. */
  onOpenScreenFullscreen: (() => void) | undefined = undefined;
  /** Routes the browser PIP into Workspace's Browser tab. */
  onOpenBrowserWorkspace: (() => void) | undefined = undefined;
  /** A workspace image edit handed back to this mounted chat's normal send path. */
  @Prop @Watch('onWorkspaceImageEditChanged') pendingWorkspaceImageEdit: ImageEditHandoff | undefined = undefined;
  onWorkspaceImageEditFinished: ((id: string, sent: boolean) => void) | undefined = undefined;

  private messages: ChatMessageDto[] = [];
  /** Mid-turn compactions drawn on their linked assistant replies. */
  private compactionsByReply: Map<string, ChatMessageDto> = new Map<string, ChatMessageDto>();
  private inlinedCompactionIds: Set<string> = new Set<string>();
  private readonly chatRows: ChatRows = new ChatRows();
  /** Every message the reader sent on this fully loaded thread. */
  @State private turnMarks: TurnRailMark[] = [];
  @State private turnRailCurrent: number = -1;
  private readonly turnMarkIndices: Map<string, number> = new Map<string, number>();
  private readonly turnMarkTops: Map<string, number> = new Map<string, number>();
  private readonly turnSourceTexts: Map<string, string> = new Map<string, string>();
  private messageViewportTop: number = 0;
  private messageViewportHeight: number = 0;
  @State private draft: string = '';
  @State private promptOptimizeRevision: number = 0;
  @State private slashRevision: number = 0;
  @State private savedPrompts: PromptInfo[] = [];
  @State private promptCatalogLoading: boolean = false;
  private promptCatalogLoaded: boolean = false;
  @State private slashOpen: boolean = false;
  private slashQuery: string = '';
  private slashStart: number = -1;
  private slashEnd: number = -1;
  private composerSelectionStart: number = 0;
  private composerSelectionEnd: number = 0;
  private readonly composerController: TextAreaController = new TextAreaController();
  private readonly promptOptimizer: PromptOptimizer = new PromptOptimizer();
  @State private loading: boolean = true;
  @State private sending: boolean = false;
  @State private personalCreating: boolean = false;
  @State private retryableSends: string[] = [];
  @State private retrying: string = '';
  @State private error: string = '';
  @State @Watch('onChatPipGeneratingChanged') private generating: boolean = false;
  @State private screenPipDismissed: boolean = false;
  @State private browserPipDismissed: boolean = false;
  @State private browserPipArmed: boolean = false;
  @State private translationRevision: number = 0;
  private readonly thoughtSettleText: Map<string, string> = new Map<string, string>();
  private readonly thoughtSettleTimer: Map<string, number> = new Map<string, number>();
  private botIMSource: ChatMessageDto[] | undefined = undefined;
  private botIMRoomMode: boolean = false;
  private botIMRowMap: Map<string, BotIMRowLayout> = new Map<string, BotIMRowLayout>();
  @State private summaryRevision: number = 0;
  /** Local reveal/shimmer clock; network snapshots continue to hold full text. */
  @State private presentationRevision: number = 0;
  /** Invalidates lines after a raster enters the bounded shared math cache. */
  @State private inlineMathRevision: number = 0;
  @State private following: boolean = true;
  @State private unseenBelow: number = 0;
  @State private browserAddress: string = '';
  /** The model this chat sends with; empty means the host's default. */
  @State private model: string = '';
  /** The reasoning effort for the chosen reasoning model (empty: the host's). */
  @State private effort: string = '';
  /** How full the context is, when the host reports it. */
  @State private usage: ContextUsage | undefined = undefined;
  @State private scheduledSend: ScheduledSend | undefined = undefined;
  @State private scheduleShown: boolean = false;
  /** The image waiting to be sent with the next message, if any. */
  @State private pendingImage: PickedImage | undefined = undefined;
  /** The current message image gallery, opened in a full-screen cover. */
  @State private imageUrls: string[] = [];
  @State private selectedImageIndex: number = 0;
  @State private imageViewerShown: boolean = false;
  /** A downloaded chat video playing in the native media surface. */
  @State private videoPath: string = '';
  @State private videoName: string = '';
  @State private videoViewerShown: boolean = false;
  private readonly chatVideoController: VideoController = new VideoController();
  private videoRequest: number = 0;
  /** Files shared from another app; the reader can add words before sending. */
  @State private pendingSharedFiles: SharedFile[] = [];
  /** Whether the pending image is being uploaded while sending. */
  @State private uploading: boolean = false;
  /** Keys of the tool call cards the reader expanded (`messageId#index`). */
  @State private expandedTools: string[] = [];
  /** Explicit segment and thought choices; nil means the host default wins. */
  @State private activityFoldChoices: ActivityFoldChoice[] = [];
  @State private thoughtFoldChoices: ActivityFoldChoice[] = [];
  /** Keys of the `<details>` blocks the reader expanded (`messageId#blockId`). */
  @State private openDetails: string[] = [];
  /** Dictation: whether the microphone is open, and the text so far. */
  @State private dictating: boolean = false;
  /** Whether the composer owns focus, so a clipboard long press stays Paste. */
  @State private composerFocused: boolean = false;
  @State private clipboardHasText: boolean = false;
  /** Voice-note capture and its last few live recorder samples. */
  @State private voiceRecording: boolean = false;
  @State private voiceStarting: boolean = false;
  @State private voiceFinishing: boolean = false;
  @State private voiceElapsedMs: number = 0;
  @State private voiceLevels: number[] = [];
  @State private voiceTranscript: string = '';
  @State private pendingVoice: VoiceSend | undefined = undefined;
  /** Long-press capture on the composer field (Android/iOS HoldToTalk). */
  @State private holdActive: boolean = false;
  @State private holdAim: HoldToTalkAim = HoldToTalkAim.None;
  @State private holdTouchDown: boolean = false;
  @State private voiceCaptureIsHold: boolean = false;
  @State private voiceCaptureFromMic: boolean = false;
  @State private holdPolishing: boolean = false;
  @State private leadLinks: LeadLinks | undefined = undefined;
  @State private leadSheetShown: boolean = false;
  @State private subagentSheetShown: boolean = false;
  @State private selectedSubagentToolCallId: string = '';
  @State private subagentCalls: ChatSubagentCall[] = [];
  private subagentCallsKey: string = '';
  @State private leadChanging: boolean = false;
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
  /** Message and visible text held by the native text selection sheet. */
  @State private quoteSelectionMessage: ChatMessageDto | undefined = undefined;
  @State private quoteSelectionText: string = '';
  @State private quoteSelectionStart: number = 0;
  @State private quoteSelectionEnd: number = 0;
  @State private selectTextMessage: ChatMessageDto | undefined = undefined;
  @State private translationModeShown: boolean = false;
  @State private compactionSummaryMessage: ChatMessageDto | undefined = undefined;
  /** The draft the composer held before an edit took the field. */
  private draftBeforeEdit: string = '';

  /** The composer's reply/edit marks (`CommandMarks` in both phone models). */
  private readonly marks: ComposerMarks = new ComposerMarks();

  /** Unsubscribes from the thread socket when the view goes away. */
  private unsubscribe: (() => void) | undefined = undefined;
  private unsubscribeConnected: (() => void) | undefined = undefined;
  private translationUnsubscribe: (() => void) | undefined = undefined;
  private summaryUnsubscribe: (() => void) | undefined = undefined;
  /** Reads replies aloud (one engine reused while the chat is open). */
  private readonly reader: SpeechReader = new SpeechReader();
  /** Tracks replies that arrive after a send, including after navigation away. */
  private readonly replyTracker: SpeechReplyTracker = SpeechReplyTracker.shared;
  /** Assistant ids already present when a send began, for Android TextPace's awaited-reply reveal. */
  private readonly revealReplyBaselines: Map<string, Set<string>> = new Map<string, Set<string>>();
  private replyReadTimer: number = -1;
  /** The dictation session while the microphone is open. */
  private dictation: SpeechRecognizeSession | undefined = undefined;
  private voiceRecorder: VoiceNoteRecorder | undefined = undefined;
  private voiceCaptureRevision: number = 0;
  private voiceMeterTimer: number = -1;
  private voiceCaptureBase: string = '';
  private clipboardUpdateListener: (() => void) | undefined = undefined;
  private holdTouchStartedAt: number = 0;
  private holdTouchStartY: number = 0;
  /** The finger that began this hold, and its last reported window position. */
  private holdTouchId: number = -1;
  private holdTouchLastX: number = 0;
  private holdTouchLastY: number = 0;
  private holdCancelFrame: HoldToTalkFrame | undefined = undefined;
  private holdEditFrame: HoldToTalkFrame | undefined = undefined;
  private holdPolishFrame: HoldToTalkFrame | undefined = undefined;
  private holdArcFrame: HoldToTalkFrame | undefined = undefined;
  private holdTimer: number = -1;
  private holdFinishRequested: boolean = false;
  private holdEndOutcome: HoldToTalkOutcome = HoldToTalkOutcome.Send;
  private holdSuppressHistoryUntil: number = 0;
  private readonly holdAimCoyote: HoldToTalkAimCoyote = new HoldToTalkAimCoyote();
  /** The draft before dictation started, so partial text replaces its own tail. */
  private dictationBase: string = '';
  private readonly drafts: ComposerDrafts = new ComposerDrafts();
  /** Up / down on an empty field brings back what this chat sent last. */
  private history: ComposerHistory | undefined = undefined;
  /** Hold Send, slide up to a phrase (QuickPhrases). */
  private quickPhrases: QuickPhrases | undefined = undefined;
  @State private quickOpen: boolean = false;
  @State private quickSelected: number = -1;
  private quickRise: number = 0;
  private readonly outbox: ChatOutboxStore = new ChatOutboxStore();
  private readonly pendingSends: Map<string, ChatSend> = new Map();
  private sendWatch: number = -1;
  private readonly textStreams: Map<string, ChatTextStream> = new Map();
  private presentationTimer: number = -1;
  private presentationTickAt: number = 0;
  private readonly streamGaps: Set<string> = new Set();
  private streamResyncTimer: number = -1;
  private streamResyncChecks: number = 0;
  private readonly messageScroller: Scroller = new Scroller();
  private activeThreadId: string | undefined = undefined;
  private scheduledSendRevision: number = 0;
  private handledRevealMessageId: string = '';
  private handledShareId: string = '';
  private handledNotificationReplyToken: string = '';
  private handledVoiceRequest: string = '';
  /** A personal thread created for the first send, before the shell prop lands. */
  @State private createdPersonalThread: ThreadSummary | undefined = undefined;
  /** A side-chat thread created for the first send, before the shell prop lands. */
  @State private createdSideThread: ThreadSummary | undefined = undefined;
  private pendingDraftSend: DraftSendPending | undefined = undefined;
  private sideFirstSendPending: DraftSendPending | undefined = undefined;
  private sideCopiedMessageIds: Set<string> = new Set<string>();
  @State private sideCreating: boolean = false;
  private navigation: number = 0;
  private pinTimer: number = -1;
  private leadPollTimer: number = -1;
  private leadRequest: number = 0;
  private leadEtag: string = '';
  private userScrolling: boolean = false;
  private jumpingToEnd: boolean = false;
  private generationRevision: number = 0;
  private floatingEffects: boolean = false;
  /** Android TextPace follows Reduce Motion; the Visual effects switch does not stop it. */
  private textRevealEnabled: boolean = false;
  @State private rippleEnabled: boolean = false;
  /** A newly accepted user send starts the light SendRipple fallback. */
  @State private sendRippleTick: number = 0;
  @State private sendRippleAt: number = 0;
  @State private sendRippleOriginX: number = 0;
  @State private sendRippleOriginY: number = 0;
  private composerTopX: number = 0;
  private composerTopY: number = 0;
  private readonly touchRippleSession: TouchRippleSession = new TouchRippleSession();
  private zh: boolean = false;
  private handledWorkspaceImageEditId: string = '';
  private appliedSideChatReference: string = '';
  private initialSideQuestionHandled: boolean = false;
  private appliedInitialReply: ReplyTo | undefined = undefined;

  aboutToAppear(): void {
    const host = this.getUIContext().getHostContext();
    this.textRevealEnabled = floatingEffects(host, true) && !SettingsStore.reduceMotionEnabled();
    this.floatingEffects = floatingEffects(host, SettingsStore.visualEffectsEnabled()) &&
      !SettingsStore.reduceMotionEnabled();
    this.rippleEnabled = this.floatingEffects && SettingsStore.chatWaterEnabled();
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.openComposer();
    this.listenForComposerClipboard();
    this.applySideChatReference();
    this.applyInitialReply();
    this.translationUnsubscribe = SettingsStore.onChange(() => {
      this.translationRevision++;
      this.ensureAutomaticTranslations();
      const host = this.getUIContext().getHostContext();
      this.textRevealEnabled = floatingEffects(host, true) && !SettingsStore.reduceMotionEnabled();
      this.floatingEffects = floatingEffects(host, SettingsStore.visualEffectsEnabled()) &&
        !SettingsStore.reduceMotionEnabled();
      this.rippleEnabled = this.floatingEffects && SettingsStore.chatWaterEnabled();
      this.syncChatPresentationTimer();
    });
    this.summaryUnsubscribe = ToolGroupSummaryStore.shared.onChange(() => {
      this.summaryRevision++;
    });
    this.scheduledSend = this.personalMode ? undefined : this.thread?.scheduledSend;
    this.takeIncomingShare();
    this.startVoiceShortcut();
    this.restoreSends();
    this.load();
    this.sendInitialSideQuestion();
    this.consumeWorkspaceImageEdit();
    this.startLeadPolling();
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
    this.trySendNotificationReply();
  }

  aboutToDisappear(): void {
    this.navigation += 1;
    this.cancelAllLiveThoughtTranslations();
    this.videoRequest += 1;
    this.cancelPin();
    this.cancelSendWatch();
    this.stopLeadPolling();
    this.resetStreams();
    this.drafts.flush();
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.unsubscribeConnected?.();
    this.unsubscribeConnected = undefined;
    this.translationUnsubscribe?.();
    this.translationUnsubscribe = undefined;
    this.summaryUnsubscribe?.();
    this.summaryUnsubscribe = undefined;
    this.stopDictation();
    this.stopListeningForComposerClipboard();
    this.stopVoiceCapture(true);
    this.promptOptimizer.cancel(false);
    this.cancelReplyReadTimer();
    const leavingThreadId = this.currentThreadId();
    if (leavingThreadId !== undefined) this.replyTracker.forgetReply(leavingThreadId);
    this.reader.release();
  }

  /** A different thread was opened in the same view: load it. */
  onThreadChanged(): void {
    if (this.sideChat !== undefined && this.thread === undefined) {
      this.createdSideThread = undefined;
    }
    const previousThreadId = this.activeThreadId;
    const nextThreadId = this.composerThreadId();
    if (previousThreadId === nextThreadId) {
      return;
    }
    this.screenPipDismissed = false;
    this.browserPipDismissed = false;
    this.browserPipArmed = false;
    this.cancelAllLiveThoughtTranslations();
    this.promptOptimizer.cancel(true);
    this.promptOptimizeRevision += 1;
    this.slashOpen = false;
    this.slashStart = -1;
    this.promptCatalogLoaded = false;
    this.savedPrompts = [];
    this.cancelReplyReadTimer();
    this.reader.stop();
    this.speakingId = '';
    if (previousThreadId !== undefined) this.replyTracker.forgetReply(previousThreadId);
    const carriedPersonalDraft = this.personalMode && this.activeThreadId === undefined ? this.draft : undefined;
    this.activeThreadId = nextThreadId;
    if (nextThreadId !== undefined && !nextThreadId.startsWith('draft-')) {
      const from = previousThreadId ?? this.draftOutboxId();
      if (from !== undefined && (from.startsWith('draft-') || from.startsWith('side-draft-'))) {
        if (ChatOutboxStore.rename(this.getUIContext().getHostContext(), this.draftHostId, from, nextThreadId)) {
          this.outbox.open(this.getUIContext().getHostContext(), this.draftHostId, nextThreadId);
        }
      }
    }
    this.navigation += 1;
    if (this.sideFirstSendPending !== undefined && this.sideFirstSendPending.threadId !== nextThreadId) {
      this.sideFirstSendPending = undefined;
    }
    if (this.pendingDraftSend !== undefined && this.pendingDraftSend.scopeId !== nextThreadId &&
      this.pendingDraftSend.threadId !== nextThreadId) {
      this.pendingDraftSend = undefined;
    }
    this.sideCopiedMessageIds = new Set<string>();
    this.videoRequest += 1;
    this.imageViewerShown = false;
    this.videoViewerShown = false;
    this.videoPath = '';
    this.scheduledSendRevision += 1;
    this.scheduledSend = this.personalMode ? undefined : this.thread?.scheduledSend;
    this.scheduleShown = false;
    this.stopDictation();
    this.stopVoiceCapture(true);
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
    this.applyInitialReply();
    this.pendingSharedFiles = [];
    this.takeIncomingShare();
    if (carriedPersonalDraft !== undefined && carriedPersonalDraft.length > 0) {
      this.updateDraft(carriedPersonalDraft);
    }
    this.setMessages([]);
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
    this.startVoiceShortcut();
    this.startLeadPolling();
  }

  onInitialReplyChanged(): void {
    this.applyInitialReply();
  }

  private applyInitialReply(): void {
    const reply = this.initialReply;
    if (reply === undefined || reply === this.appliedInitialReply) return;
    this.appliedInitialReply = reply;
    this.marks.replying = reply;
    this.replying = reply;
  }

  onIncomingShareChanged(): void {
    this.takeIncomingShare();
  }

  onNotificationReplyChanged(): void {
    this.trySendNotificationReply();
  }

  onVoiceRequestChanged(): void {
    this.startVoiceShortcut();
  }

  onWorkspaceImageEditChanged(): void {
    this.consumeWorkspaceImageEdit();
  }

  private consumeWorkspaceImageEdit(): void {
    const request = this.pendingWorkspaceImageEdit;
    if (request === undefined || request.id === this.handledWorkspaceImageEditId) return;
    this.handledWorkspaceImageEditId = request.id;
    this.sendImageEdit(request.result, false, request.threadId).then(() => {
      request.complete();
      this.onWorkspaceImageEditFinished?.(request.id, true);
    }).catch((e: Error) => {
      request.fail(e);
      this.onWorkspaceImageEditFinished?.(request.id, false);
      this.handledWorkspaceImageEditId = '';
    });
  }

  onTranslationSettingsChanged(): void {
    this.translationRevision++;
    this.ensureAutomaticTranslations();
  }

  private onChatPipGeneratingChanged(): void {
    if (!this.generating) return;
    this.screenPipDismissed = false;
    this.browserPipDismissed = false;
    this.browserPipArmed = false;
    this.syncChatPipActivity();
  }

  private syncChatPipActivity(): ChatPipActivity {
    const activity = ChatPipActivity.latest(this.messages, this.generating);
    if (activity.browser) this.browserPipArmed = true;
    return activity;
  }

  private showsScreenPIP(): boolean {
    return this.screenPipPreview !== undefined && !this.screenPipDismissed &&
      ChatPipActivity.latest(this.messages, this.generating).screen;
  }

  private showsBrowserPIP(): boolean {
    return this.browserPipPreview !== undefined && this.browserPipArmed &&
      !this.browserPipDismissed && !this.showsScreenPIP();
  }

  /** Moves the selected share into the matching chat composer once. */
  private takeIncomingShare(): void {
    const share = this.incomingShare;
    const threadId = this.currentThreadId();
    if (share === undefined || share.id === this.handledShareId || threadId === undefined ||
      share.targetThreadId !== threadId) {
      return;
    }
    this.handledShareId = share.id;
    if (share.expired()) {
      this.onIncomingShareConsumed?.(share.id);
      return;
    }
    if (share.text.length > 0) {
      this.updateDraft(this.draft.length === 0 ? share.text : `${this.draft}\n${share.text}`);
    }
    this.pendingSharedFiles = this.pendingSharedFiles.concat(share.files);
    this.onIncomingShareConsumed?.(share.id);
  }

  /** Sends a notification reply only after this chat's first load completes. */
  private trySendNotificationReply(): void {
    const reply = this.notificationReply;
    if (reply === undefined || reply.token === this.handledNotificationReplyToken ||
      reply.threadId !== this.currentThreadId() || this.loading || this.sending || this.editingId.length > 0) {
      return;
    }
    this.handledNotificationReplyToken = reply.token;
    const previousDraft = this.draft;
    const previousImage = this.pendingImage;
    const previousFiles = this.pendingSharedFiles;
    const previousReply = this.replying;
    this.pendingImage = undefined;
    this.pendingSharedFiles = [];
    this.cancelReply();
    this.updateDraft(reply.text);
    this.onNotificationReplyConsumed?.(reply.token);
    this.send();
    this.updateDraft(previousDraft);
    this.pendingImage = previousImage;
    this.pendingSharedFiles = previousFiles;
    this.marks.replying = previousReply;
    this.replying = previousReply;
  }

  /** Starts the same speech recognizer used by the composer's microphone. */
  private startVoiceShortcut(): void {
    const token = this.voiceRequest;
    if (token.length === 0 || token === this.handledVoiceRequest) {
      return;
    }
    this.handledVoiceRequest = token;
    this.onVoiceRequestHandled?.(token);
    if (!this.voiceInputShown()) {
      return;
    }
    if (!this.dictating) {
      this.toggleDictation();
    }
  }

  private voiceInputShown(): boolean {
    return Feature.shows(this.hostSettings.hiddenFeatures, Feature.VoiceInput.id);
  }

  /** A Today deep link can arrive after this chat has already loaded. */
  onRevealTargetChanged(): void {
    this.handledRevealMessageId = '';
    this.revealTargetMessage();
  }

  private setMessages(messages: ChatMessageDto[]): void {
    const visible = this.sideCopiedMessageIds.size === 0
      ? messages : messages.filter((message: ChatMessageDto) => !this.sideCopiedMessageIds.has(message.id));
    this.messages = visible;
    this.syncChatPipActivity();
    const assistantIds = new Set<string>();
    for (const message of visible) {
      if (message.role === 'assistant') assistantIds.add(message.id);
    }
    const compactionsByReply = new Map<string, ChatMessageDto>();
    const inlinedCompactionIds = new Set<string>();
    for (const message of visible) {
      const replyId = message.isCompactionIndicator ? message.liveTurnMessageId : undefined;
      if (replyId !== undefined && assistantIds.has(replyId)) {
        compactionsByReply.set(replyId, message);
        inlinedCompactionIds.add(message.id);
      }
    }
    this.compactionsByReply = compactionsByReply;
    this.inlinedCompactionIds = inlinedCompactionIds;
    const subagents: ChatSubagentCall[] = [];
    for (const message of visible) {
      for (const tool of message.tools) {
        if (ChatSubagentCall.isSubagent(tool)) subagents.push(new ChatSubagentCall(tool));
      }
    }
    const subagentsKey = JSON.stringify(subagents.map((call: ChatSubagentCall) => [
      call.toolCallId, call.tool.toolName, call.tool.state, call.tool.inputText, call.tool.outputText,
      call.tool.errorText, call.isBackground, call.isAsyncLaunch
    ]));
    if (subagentsKey !== this.subagentCallsKey) {
      this.subagentCallsKey = subagentsKey;
      this.subagentCalls = subagents;
    }
    this.updateTurnMarks(visible);
    this.chatRows.replace(visible);
    this.onMessagesChanged?.(visible.slice());
    this.ensureAutomaticTranslations();
    this.syncChatPresentationTimer();
  }

  /** The Harmony thread endpoint already returns the full active path. */
  private updateTurnMarks(messages: ChatMessageDto[]): void {
    const next: TurnRailMark[] = [];
    const nextTexts: Map<string, string> = new Map<string, string>();
    const previousMarks: Map<string, TurnRailMark> = new Map<string, TurnRailMark>();
    for (const mark of this.turnMarks) previousMarks.set(mark.id, mark);
    if (!this.personalMode && this.sideChat === undefined) {
      for (const message of messages) {
        if (message.role === 'user' && message.id.length > 0) {
          const sourceText = message.text;
          nextTexts.set(message.id, sourceText);
          const cached = previousMarks.get(message.id);
          const mark = cached !== undefined && this.turnSourceTexts.get(message.id) === sourceText
            ? cached : TurnRailMark.of(message.id, sourceText, this.zh);
          next.push(mark);
        }
      }
    }
    this.turnSourceTexts.clear();
    nextTexts.forEach((text: string, id: string) => {
      this.turnSourceTexts.set(id, text);
    });
    let same = next.length === this.turnMarks.length;
    if (same) {
      for (let i = 0; i < next.length; i++) {
        if (next[i].id !== this.turnMarks[i].id || next[i].text !== this.turnMarks[i].text) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    this.turnMarks = next;
    this.turnMarkIndices.clear();
    for (let i = 0; i < next.length; i++) this.turnMarkIndices.set(next[i].id, i);
    for (const id of this.turnMarkTops.keys()) {
      if (!this.turnMarkIndices.has(id)) this.turnMarkTops.delete(id);
    }
    this.updateTurnRailCurrent();
  }

  /** A message row supplies its top in the List's coordinate space. */
  private reportTurnRow(row: ChatMessageDto, area: Area): void {
    if (!this.turnMarkIndices.has(row.id)) return;
    const top = Number(area.globalPosition.y) - this.messageViewportTop;
    if (!Number.isFinite(top)) return;
    this.turnMarkTops.set(row.id, top);
    this.updateTurnRailCurrent();
  }

  private updateTurnRailCurrent(): void {
    const marks = this.turnMarks;
    if (marks.length < 2) {
      if (this.turnRailCurrent !== -1) this.turnRailCurrent = -1;
      return;
    }
    if (this.messageScroller.isAtEnd() || this.messageViewportHeight <= 0) {
      const last = marks.length - 1;
      if (this.turnRailCurrent !== last) this.turnRailCurrent = last;
      return;
    }
    const line = this.messageViewportHeight * 0.4;
    let firstPlaced: number = -1;
    let found: number = -1;
    for (let i = 0; i < marks.length; i++) {
      const top = this.turnMarkTops.get(marks[i].id);
      if (top === undefined) continue;
      if (firstPlaced < 0) firstPlaced = i;
      if (top <= line) found = i;
      else break;
    }
    const next = found >= 0 ? found : (firstPlaced >= 0 ? Math.max(0, firstPlaced - 1) : marks.length - 1);
    if (this.turnRailCurrent !== next) this.turnRailCurrent = next;
  }

  private jumpToTurnMark(messageId: string): void {
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === messageId || this.messages[i].sendKey() === messageId) {
        this.following = false;
        this.messageScroller.scrollToIndex(i, this.floatingEffects, ScrollAlign.START);
        return;
      }
    }
  }

  private rememberSideCopies(activePath: string[]): void {
    this.sideCopiedMessageIds = new Set<string>();
    const base = this.sideChat?.record.base ?? 0;
    for (let i = 0; i < Math.min(base, activePath.length); i++) {
      this.sideCopiedMessageIds.add(activePath[i]);
    }
  }

  private sideChatOffered(): boolean {
    return this.sideChat === undefined && !this.personalMode && this.room === undefined &&
      this.currentThreadId() !== undefined && this.messages.length > 0 &&
      Feature.shows(this.hostSettings.hiddenFeatures, 'sideChat');
  }

  private openSideChat(question?: string, reply?: ReplyTo): boolean {
    const parent = this.thread ?? this.createdPersonalThread;
    const open = this.onOpenSideChat;
    if (!this.sideChatOffered() || parent === undefined || open === undefined) return false;
    let lastMessageId: string | undefined = undefined;
    for (let i = this.messages.length - 1; i >= 0; i--) {
      const message = this.messages[i];
      if (message.id.length > 0 && !message.id.startsWith('optimistic-')) {
        lastMessageId = message.id;
        break;
      }
    }
    open(new SideChatLaunch(parent, lastMessageId, question, reply, undefined, this.draftHostId));
    return true;
  }

  private openSelectedPassageInSideChat(): void {
    const message = this.quoteSelectionMessage;
    const passage = this.selectedQuotePassage();
    if (message === undefined || passage.length === 0) return;
    const id = this.currentThreadId() ?? message.threadId;
    const reply = ReplyTo.build(message.id, id, message.role, message.text);
    const cite = Cite.build(message.id, id, passage);
    if (reply === undefined || cite === undefined) return;
    reply.cite = cite;
    this.quoteSelectionMessage = undefined;
    this.openSideChat(undefined, reply);
  }

  private openComposer(): void {
    this.activeThreadId = this.composerThreadId();
    this.draft = this.drafts.open(this.getUIContext().getHostContext(), this.draftHostId, this.activeThreadId ?? '');
    this.openHistory();
    if (this.initialDraft !== undefined) {
      this.updateDraft(this.initialDraft);
      this.initialDraft = undefined;
    }
  }

  /** The per-chat history store, opened once the host context is available. */
  private openHistory(): void {
    if (this.history !== undefined) {
      return;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'alma.composer' });
      this.history = new ComposerHistory(store);
    } catch (e) {
      Logger.warn('composer history unavailable');
    }
  }

  /** Like the phone clients, inspect only clipboard types; never read text until Paste is chosen. */
  private listenForComposerClipboard(): void {
    const systemPasteboard = pasteboard.getSystemPasteboard();
    this.clipboardUpdateListener = (): void => { this.refreshComposerClipboard(); };
    try {
      systemPasteboard.on('update', this.clipboardUpdateListener);
    } catch (_) {
      this.clipboardUpdateListener = undefined;
    }
    this.refreshComposerClipboard();
  }

  private stopListeningForComposerClipboard(): void {
    const listener = this.clipboardUpdateListener;
    if (listener !== undefined) {
      try {
        pasteboard.getSystemPasteboard().off('update', listener);
      } catch (_) {
      }
    }
    this.clipboardUpdateListener = undefined;
    this.clipboardHasText = false;
  }

  private refreshComposerClipboard(): void {
    pasteboard.getSystemPasteboard().getMimeTypes().then((types: string[]) => {
      this.clipboardHasText = types.includes(pasteboard.MIMETYPE_TEXT_PLAIN);
    }).catch(() => {
      // A private pasteboard may withhold its types until a user asks to paste.
      this.clipboardHasText = false;
    });
  }

  /** One quick vertical swipe on the field: up is older, down newer. */
  private historyStep(older: boolean): void {
    this.openHistory();
    const history = this.history;
    if (history === undefined) {
      return;
    }
    const box = this.activeThreadId ?? '';
    const next = history.step(box, older, this.draft);
    if (next !== undefined) {
      this.draft = next;
      this.drafts.save(next);
    }
  }

  private openQuickPhrases(): void {
    if (this.quickPhrases === undefined) {
      const context = this.getUIContext().getHostContext();
      if (context === undefined) {
        return;
      }
      try {
        this.quickPhrases = new QuickPhrases(preferences.getPreferencesSync(context, { name: 'alma.composer' }));
      } catch (e) {
        Logger.warn('quick phrases unavailable');
        return;
      }
    }
    this.quickSelected = -1;
    this.quickRise = 0;
    this.quickOpen = true;
  }

  private quickPhraseList(): string[] {
    const store = this.quickPhrases;
    if (store === undefined) {
      return [];
    }
    const zh = this.zh;
    return store.phrases(QuickPhrases.defaults((english: string) => zh ? this.quickPhraseChinese(english) : english))
      .slice(0, QuickPhrases.LIMIT);
  }

  /** The Chinese wording both phones ship for the six starting phrases. */
  private quickPhraseChinese(english: string): string {
    switch (english) {
      case 'Continue': return '继续';
      case 'OK, go ahead': return '好，开始吧';
      case 'Commit and push': return '提交并推送';
      case 'Explain that again, simpler': return '再简单解释一遍';
      case "Stop, don't change anything yet": return '停下，先别改';
      case 'Thanks!': return '谢谢！';
      default: return english;
    }
  }

  private updateQuickRise(rise: number): void {
    if (!this.quickOpen) {
      return;
    }
    this.quickRise = Math.max(0, rise);
    this.quickSelected = QuickPhrases.index(this.quickRise, this.quickPhraseList().length) ?? -1;
  }

  private finishQuickPhrase(): void {
    if (!this.quickOpen) {
      return;
    }
    const list = this.quickPhraseList();
    const index = QuickPhrases.index(this.quickRise, list.length);
    const store = this.quickPhrases;
    const phrase = index === undefined ? '' : (list[index] ?? '');
    this.quickOpen = false;
    this.quickSelected = -1;
    this.quickRise = 0;
    if (phrase.length === 0) {
      return;
    }
    if (store !== undefined && store.sendsRightAway()) {
      this.updateDraft(phrase);
      this.send();
      return;
    }
    this.updateDraft(phrase);
  }

  private currentThreadId(): string | undefined {
    return this.thread?.id ?? this.createdPersonalThread?.id ?? this.createdSideThread?.id;
  }

  private isBotMessenger(): boolean {
    return !this.personalMode && (this.room !== undefined || this.thread?.botDmId !== undefined);
  }

  private botDmProfile(): PersonalBot | undefined {
    const botId = this.thread?.botDmId;
    return botId === undefined ? undefined : this.roomBots.find((bot: PersonalBot) => bot.id === botId);
  }

  private botIMLayoutFor(row: ChatMessageDto): BotIMRowLayout | undefined {
    const roomMode = this.room !== undefined;
    if (this.botIMSource !== this.messages || this.botIMRoomMode !== roomMode) {
      this.botIMSource = this.messages;
      this.botIMRoomMode = roomMode;
      this.botIMRowMap.clear();
      for (const layout of BotIMLayout.rows(this.messages, roomMode)) {
        this.botIMRowMap.set(layout.sendKey, layout);
      }
    }
    return this.botIMRowMap.get(row.sendKey());
  }

  private screenHeightPixels(): number {
    try {
      return Number(display.getDefaultDisplaySync().height);
    } catch (_) {
      return 0;
    }
  }

  /** Stable local scope used while a personal or side thread has no server id. */
  private draftOutboxId(): string | undefined {
    if (this.sideChat !== undefined) {
      return this.sideDraftId.length > 0 ? this.sideDraftId
        : `side-draft-${encodeURIComponent(this.draftHostId)}-${encodeURIComponent(this.sideChat.record.parent)}`;
    }
    return this.personalMode ? 'draft-personal' : undefined;
  }

  private composerThreadId(): string | undefined {
    return this.currentThreadId() ?? (this.sideChat !== undefined && this.sideDraftId.length > 0 ? this.sideDraftId : undefined);
  }

  private updateDraft(text: string): void {
    if (text !== this.draft) {
      this.draft = text;
      this.drafts.save(text);
      this.promptOptimizer.syncDraft(text);
      this.promptOptimizeRevision += 1;
      try {
        const caret = this.composerController.getCaretOffset().index;
        this.composerSelectionStart = caret;
        this.composerSelectionEnd = caret;
      } catch (_) {
        this.composerSelectionStart = text.length;
        this.composerSelectionEnd = text.length;
      }
      this.updateComposerSlash(text);
    }
  }

  private onComposerSelectionChanged(start: number, end: number): void {
    this.composerSelectionStart = start;
    this.composerSelectionEnd = end;
    this.updateComposerSlash(this.draft);
  }

  /** `/query` at the current caret opens the phone-style saved prompt list. */
  private updateComposerSlash(text: string): void {
    if (this.personalMode || this.composerSelectionStart !== this.composerSelectionEnd) {
      if (this.slashOpen) this.slashOpen = false;
      this.slashRevision += 1;
      return;
    }
    const caret = Math.max(0, Math.min(this.composerSelectionEnd, text.length));
    const head = text.substring(0, caret);
    if (head.length === 0 || /[\r\n\u2028\u2029\u0085\u000b\u000c]$/.test(head)) {
      if (this.slashOpen) this.slashOpen = false;
      this.slashRevision += 1;
      return;
    }
    let start = head.length - 1;
    while (start >= 0 && !/\s/.test(head.charAt(start))) start -= 1;
    start += 1;
    const run = head.substring(start);
    if (run.charAt(0) !== '/') {
      if (this.slashOpen) this.slashOpen = false;
      this.slashRevision += 1;
      return;
    }
    this.slashStart = start;
    this.slashEnd = caret;
    this.slashQuery = run.substring(1);
    this.slashOpen = true;
    this.slashRevision += 1;
    this.loadSavedPrompts();
  }

  private loadSavedPrompts(): void {
    if (this.promptCatalogLoaded || this.promptCatalogLoading) return;
    const api = this.translationHost;
    if (api === undefined) return;
    const navigation = this.navigation;
    this.promptCatalogLoading = true;
    api.prompts().then((prompts: PromptInfo[]) => {
      if (navigation !== this.navigation) return;
      this.savedPrompts = prompts;
      this.promptCatalogLoaded = true;
      this.promptCatalogLoading = false;
      this.slashRevision += 1;
    }).catch(() => {
      if (navigation !== this.navigation) return;
      this.promptCatalogLoaded = true;
      this.promptCatalogLoading = false;
      this.savedPrompts = [];
      this.slashRevision += 1;
    });
  }

  private matchedSavedPrompts(): PromptInfo[] {
    if (this.slashRevision < 0) return [];
    const query = this.slashQuery.toLowerCase();
    const ranked: RankedPrompt[] = [];
    for (let i = 0; i < this.savedPrompts.length; i++) {
      const prompt = this.savedPrompts[i];
      const name = prompt.name.toLowerCase();
      const body = prompt.content.toLowerCase();
      const score = query.length === 0 || name.startsWith(query) ? 0 : name.indexOf(query) >= 0 ? 1 : body.indexOf(query) >= 0 ? 2 : 3;
      if (score < 3) ranked.push(new RankedPrompt(prompt, score, i));
    }
    ranked.sort((a: RankedPrompt, b: RankedPrompt) => a.score - b.score || a.index - b.index);
    return ranked.map((row: RankedPrompt) => row.prompt);
  }

  private sideCommandSuggested(): boolean {
    if (!this.slashOpen || !this.sideChatOffered()) return false;
    const query = this.slashQuery.toLowerCase();
    return 'side'.startsWith(query) || 'btw'.startsWith(query);
  }

  private pickSavedPrompt(prompt: PromptInfo): void {
    if (this.slashStart < 0 || this.slashEnd < this.slashStart) return;
    const picked = PromptBlank.pick(prompt.content, this.draft, this.slashStart, this.slashEnd);
    this.updateDraft(picked.text);
    this.slashOpen = false;
    this.slashRevision += 1;
    if (picked.sendNow) {
      this.send();
      return;
    }
    if (picked.blank !== undefined) {
      this.composerSelectionStart = picked.blank.start;
      this.composerSelectionEnd = picked.blank.end;
      setTimeout(() => {
        if (this.draft === picked.text) {
          this.getUIContext().getFocusController().requestFocus(this.composerFocusId());
          try { this.composerController.setTextSelection(picked.blank!.start, picked.blank!.end); } catch (_) {}
        }
      }, 0);
    }
    this.slashRevision += 1;
  }

  private composerFocusId(): string {
    const identity = this.sideDraftId.length > 0 ? this.sideDraftId : (this.currentThreadId() ?? 'new');
    return `chat-composer-${identity}`;
  }

  private pickSideSuggestion(): void {
    if (this.slashStart < 0 || this.slashEnd < this.slashStart) return;
    const head = this.draft.substring(0, this.slashStart);
    const tail = this.draft.substring(this.slashEnd);
    const question = PromptBlank.join(head, tail).trim();
    if (!this.openSideChat(question, this.replying)) return;
    this.promptOptimizer.cancel(true);
    this.promptOptimizeRevision += 1;
    this.slashOpen = false;
    this.updateDraft('');
    this.marks.cancelReply();
    this.replying = undefined;
    this.slashRevision += 1;
  }

  private async togglePromptOptimize(): Promise<void> {
    if (this.personalMode) return;
    if (this.promptOptimizer.isOptimizing) {
      this.promptOptimizer.cancel(false);
      this.promptOptimizeRevision += 1;
      return;
    }
    const api = this.translationHost;
    if (api === undefined) {
      this.error = this.resourceText($r('app.string.chat_prompt_optimize_failed'), 'Failed to optimize prompt.');
      return;
    }
    const model = this.model.length > 0 ? this.model : (this.thread?.model ?? '');
    const threadId = this.currentThreadId();
    this.error = '';
    const run = this.promptOptimizer.toggleOptimize(this.draft,
      (prompt: string) => api.optimizePrompt(prompt, model.length > 0 ? model : undefined, threadId, 'chat'),
      () => this.draft,
      (optimized: string) => { this.updateDraft(optimized); });
    this.promptOptimizeRevision += 1;
    await run;
    this.promptOptimizeRevision += 1;
    if (this.promptOptimizer.errorMessage.length > 0) {
      this.error = this.promptOptimizer.errorMessage === 'Failed to optimize prompt'
        ? this.resourceText($r('app.string.chat_prompt_optimize_failed'), 'Failed to optimize prompt.')
        : this.promptOptimizer.errorMessage;
    }
  }

  private undoPromptOptimize(): void {
    const original = this.promptOptimizer.popUndo();
    if (original === undefined) return;
    this.updateDraft(original);
    this.promptOptimizeRevision += 1;
  }

  onSideChatReferenceChanged(): void {
    this.applySideChatReference();
  }

  private applySideChatReference(): void {
    const reference = this.sideChatReference;
    if (reference.length === 0 || reference === this.appliedSideChatReference) return;
    this.appliedSideChatReference = reference;
    this.updateDraft(`${this.draft}${reference}`);
    this.onSideChatReferenceConsumed?.(reference);
  }

  private sendInitialSideQuestion(): void {
    if (this.initialSideQuestionHandled || this.initialSend === undefined || this.initialSend.trim().length === 0) return;
    this.initialSideQuestionHandled = true;
    this.updateDraft(this.initialSend);
    this.initialSend = undefined;
    this.send();
  }

  build() {
    Column() {
      if (!this.hideHeader) {
        this.header()
      }
      if (this.room !== undefined && !this.personalMode) {
        BotRoomBanner({
          room: this.room,
          bots: this.roomBots,
          client: this.botsClient,
          dark: this.dark(),
          zh: this.zh,
          onRoomUpdated: (room: BotRoom) => { this.onRoomUpdated?.(room); }
        })
      }
      if (!this.personalMode && this.hasLeadBanners()) {
        LeadBanners({
          links: this.leadLinks,
          themeMode: this.themeMode,
          onOpenThread: (id: string) => { this.onOpenLeadThread?.(id); },
          onOpenRef: (open: LeadOpen) => { this.onOpenLeadRef?.(open); }
        })
      }
      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ top: this.personalMode || this.hideHeader ? this.contentTopInset : 0 })
      } else {
        Stack({ alignContent: Alignment.BottomEnd }) {
          List({ scroller: this.messageScroller, initialIndex: Math.max(0, this.messages.length - 1) }) {
            LazyForEach(this.chatRows, (row: ChatMessageDto) => {
              ListItem() {
                if (!this.hiddenCompactionRow(row) &&
                  (!this.isBotMessenger() || this.botIMLayoutFor(row) !== undefined)) {
                  SwipeReplyRow({
                    swipeEnabled: this.canSwipeReply(row),
                    onReply: () => { this.beginReply(row); }
                  }) {
                Column({ space: 4 }) {
                  if (!this.personalMode && !this.isBotMessenger() &&
                    !row.isCompactionSummary && !row.isCompactionIndicator) {
                    Text(row.role === 'user' ? 'You' : 'Alma')
                      .fontSize(this.fs(Tokens.textCaption))
                      .fontColor(this.secondary())
                  }
                  if (this.isBotMessenger()) {
                    this.botIMMessage(row, this.botIMLayoutFor(row)!)
                  } else if (this.personalMode) {
                    Row() {
                      if (row.role === 'user') {
                        Blank()
                        Column() {
                          this.messageBody(row)
                        }
                        .width('82%')
                        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                        .borderRadius(Tokens.radiusPill)
                        .backgroundColor(this.personalBubbleColor())
                      } else {
                        Column() {
                          this.messageBody(row)
                        }
                        .width('88%')
                        Blank()
                      }
                    }
                    .width('100%')
                  } else {
                    this.messageBody(row)
                  }
                  if (row.reactions.length > 0) this.reactionChips(row)
                  if (!this.hiddenCompactionRow(row) && this.retryableSends.includes(row.id)) {
                    Row({ space: Tokens.spaceSm }) {
                      Text(this.resourceText($r('app.string.chat_message_not_delivered'), 'Message not delivered'))
                        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
                      Button(this.resourceText($r('app.string.chat_send_retry'), 'Retry'))
                        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.accent())
                        .backgroundColor(Color.Transparent).height(36)
                        .enabled(this.retrying.length === 0 && !this.sending && !this.generating)
                        .onClick(() => { this.retrySend(row.id); })
                    }
                  }
                }
                .alignItems((this.personalMode || this.isBotMessenger()) && row.role === 'user'
                  ? HorizontalAlign.End : HorizontalAlign.Start)
                .width('100%')
                .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd,
                  top: this.hiddenCompactionRow(row) || this.isBotMessenger() ? 0 : Tokens.spaceSm,
                  bottom: this.hiddenCompactionRow(row) || this.isBotMessenger() ? 0 : Tokens.spaceSm })
                .gesture(LongPressGesture().onAction(() => {
                  this.messageActions(row);
                }))
                  }
                }
              }
              .onAreaChange((before: Area, after: Area) => {
                this.reportTurnRow(row, after);
                if (before.height !== after.height) {
                  this.requestPin();
                }
              })
            }, (message: ChatMessageDto) => message.sendKey())
          }
          .width('100%')
          .height('100%')
          .padding({ top: this.contentTopInset })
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
            this.updateTurnRailCurrent();
            this.requestPin();
          })
          .onAreaChange((before: Area, after: Area) => {
            this.messageViewportTop = Number(after.globalPosition.y);
            this.messageViewportHeight = Number(after.height);
            this.updateTurnRailCurrent();
            if (before.height !== after.height || before.width !== after.width) {
              this.requestPin();
            }
          })
          .onTouch((event: TouchEvent) => {
            if (this.rippleEnabled) {
              this.touchRippleSession.touch(event);
            }
          })
          SendRippleOverlay({
            sendTick: this.sendRippleTick,
            sentAt: this.sendRippleAt,
            originX: this.sendRippleOriginX,
            originY: this.sendRippleOriginY,
            rippleEnabled: this.rippleEnabled,
            dark: this.dark()
          })
          TouchRippleOverlay({
            session: this.touchRippleSession,
            active: this.rippleEnabled
          })
          if (this.turnMarks.length > 1 && !this.personalMode && this.sideChat === undefined) {
            TurnRail({
              marks: this.turnMarks,
              current: this.turnRailCurrent,
              dark: this.dark(),
              zh: this.zh,
              onJump: (id: string) => { this.jumpToTurnMark(id); }
            })
              .width('100%')
              .height('100%')
          }
          if (this.messages.length === 0 && this.error.length === 0) {
            Column({ space: 8 }) {
              DoubleBubbleGlyph({ diameter: 24, color: this.secondary() })
              Text(this.zh ? '向你的电脑问任何事。' : 'Ask your computer anything.')
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.secondary())
            }
            .width('100%')
            .height('100%')
            .padding({ top: this.contentTopInset })
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .offset({ y: -18 })
            .hitTestBehavior(HitTestMode.None)
          }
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
          if (this.showsScreenPIP()) {
            ChatLivePIP({
              preview: this.screenPipPreview!,
              label: this.resourceText($r('app.string.chat_pip_computer_screen'), 'Computer screen'),
              closeLabel: this.resourceText($r('app.string.chat_pip_hide_screen'), 'Hide screen'),
              dark: this.dark(),
              fallbackAspect: 16 / 9,
              onOpen: () => { this.onOpenScreenFullscreen?.(); },
              onClose: () => { this.screenPipDismissed = true; }
            })
          } else if (this.showsBrowserPIP()) {
            ChatLivePIP({
              preview: this.browserPipPreview!,
              label: this.resourceText($r('app.string.chat_pip_browser_page'), 'Browser page'),
              closeLabel: this.resourceText($r('app.string.chat_pip_hide_browser'), 'Hide browser'),
              dark: this.dark(),
              fallbackAspect: 4 / 3,
              onOpen: () => { this.onOpenBrowserWorkspace?.(); },
              onClose: () => { this.browserPipDismissed = true; }
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      if (this.visibleQuestions().length > 0 || this.visibleApprovals().length > 0) {
        this.handoffCards()
      }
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
    .bindContentCover(this.imageViewerShown, this.imageViewer(), {
      modalTransition: this.floatingEffects ? ModalTransition.DEFAULT : ModalTransition.NONE,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => { this.imageViewerShown = false; }
    })
    .bindContentCover(this.videoViewerShown, this.videoViewer(), {
      modalTransition: this.floatingEffects ? ModalTransition.DEFAULT : ModalTransition.NONE,
      enableSafeArea: true,
      onWillDismiss: (action: DismissContentCoverAction) => { action.dismiss(); },
      onDisappear: () => {
        this.videoViewerShown = false;
        this.videoPath = '';
      }
    })
    .bindSheet(this.quoteSelectionMessage !== undefined, this.quoteSelectionSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => {
        this.quoteSelectionMessage = undefined;
        this.quoteSelectionText = '';
        this.quoteSelectionStart = 0;
        this.quoteSelectionEnd = 0;
      }
    })
    .bindSheet(this.selectTextMessage !== undefined, this.selectTextSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.selectTextMessage = undefined; }
    })
    .bindSheet(this.translationModeShown, this.translationModeSheet(), {
      detents: [SheetSize.MEDIUM],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.translationModeShown = false; }
    })
    .bindSheet(this.compactionSummaryMessage !== undefined, this.compactionSummarySheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.compactionSummaryMessage = undefined; }
    })
    .bindSheet(this.scheduleShown, this.scheduledSendSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.scheduleShown = false; }
    })
    .bindSheet(this.leadSheetShown, this.leadSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.leadSheetShown = false; }
    })
    .bindSheet(this.subagentSheetShown, this.subagentSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: false,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => {
        this.subagentSheetShown = false;
        this.selectedSubagentToolCallId = '';
      }
    })
  }

  @Builder
  private quoteSelectionSheet() {
    Column({ space: Tokens.spaceMd }) {
      Text(this.zh ? '选择要引用的内容' : 'Select text to quote')
        .fontSize(this.fs(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .width('100%')
      Text(this.zh ? '拖动选择手柄来选取一段文字。' : 'Drag the selection handles to choose a passage.')
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .width('100%')
      Scroll() {
        Text(this.quoteSelectionText)
          .fontSize(this.fs(Tokens.textBody))
          .fontColor(this.fg())
          .width('100%')
          .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
          .onTextSelectionChange((start: number, end: number) => {
            this.quoteSelectionStart = start;
            this.quoteSelectionEnd = end;
          })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
      Row({ space: Tokens.spaceSm }) {
        Button(this.zh ? '全部复制' : 'Copy All')
          .height(42)
          .borderRadius(21)
          .fontColor(this.fg())
          .backgroundColor(this.inputColor())
          .onClick(() => { this.copyQuoteSelectionText(); })
        Blank()
        Button(this.zh ? '引用所选内容' : 'Quote Selection')
          .height(42)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          .borderRadius(21)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(this.selectedQuotePassage().length > 0 && this.quoteSelectionMessage !== undefined)
          .onClick(() => { this.quoteSelectedPassage(); })
        if (this.sideChatOffered()) {
          Button(this.resourceText($r('app.string.chat_ask_in_side_chat'), this.zh ? '在旁聊中提问' : 'Ask in Side Chat'))
            .height(42)
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
            .borderRadius(21)
            .fontColor(this.fg())
            .backgroundColor(this.inputColor())
            .enabled(this.selectedQuotePassage().length > 0 && this.quoteSelectionMessage !== undefined)
            .onClick(() => { this.openSelectedPassageInSideChat(); })
        }
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(Tokens.spaceLg)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private selectTextSheet() {
    if (this.selectTextMessage !== undefined) {
      Column({ space: Tokens.spaceMd }) {
        Text(this.resourceText($r('app.string.chat_select_text'), 'Select Text'))
          .fontSize(this.fs(Tokens.textHeadline))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .width('100%')
        Scroll() {
          Text(this.selectTextMessage!.text)
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.fg())
            .width('100%')
            .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
      }
      .width('100%')
      .height('100%')
      .padding(Tokens.spaceLg)
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    }
  }

  @Builder
  private translationModeSheet() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.resourceText($r('app.string.chat_live_translation'), 'Live translation'))
        .fontSize(this.fs(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .width('100%')
      ForEach([LiveTranslationMode.Off, LiveTranslationMode.Translation,
        LiveTranslationMode.Bilingual, LiveTranslationMode.OnDemand], (mode: LiveTranslationMode) => {
        Row({ space: 8 }) {
          Text(this.translationModeLabel(mode))
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.fg())
            .layoutWeight(1)
          if (this.translationModeSelected(mode)) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([this.accent()])
          }
        }
        .width('100%')
        .height(42)
        .padding({ left: 10, right: 10 })
        .borderRadius(10)
        .backgroundColor(this.translationModeSelected(mode) ? this.inputColor() : Color.Transparent)
        .onClick(() => { this.chooseTranslationMode(mode); })
      }, (mode: LiveTranslationMode) => mode)
    }
    .width('100%')
    .padding(Tokens.spaceLg)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private translationModeLabel(mode: LiveTranslationMode): string {
    if (mode === LiveTranslationMode.Off) return this.resourceText($r('app.string.live_translation_off'), 'Off');
    if (mode === LiveTranslationMode.Translation) return this.resourceText($r('app.string.live_translation_translation'), 'Translation');
    if (mode === LiveTranslationMode.Bilingual) return this.resourceText($r('app.string.live_translation_bilingual'), 'Bilingual');
    return this.resourceText($r('app.string.live_translation_on_demand'), 'On demand');
  }

  private translationModeSelected(mode: LiveTranslationMode): boolean {
    return SettingsStore.liveTranslationModeKey() === mode;
  }

  private chooseTranslationMode(mode: LiveTranslationMode): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setLiveTranslationMode(context, mode).catch(() => {
        Logger.warn('could not save live translation mode');
      });
    }
    this.translationModeShown = false;
  }

  private selectedQuotePassage(): string {
    return selectedPassage(this.quoteSelectionText, this.quoteSelectionStart, this.quoteSelectionEnd);
  }

  private quoteSelectedPassage(): void {
    const message = this.quoteSelectionMessage;
    const passage = this.selectedQuotePassage();
    if (message === undefined || passage.length === 0) {
      return;
    }
    const threadId = this.currentThreadId() ?? message.threadId;
    if (this.marks.beginQuote(message.id, threadId, message.role, message.text, passage)) {
      this.replying = this.marks.replying;
      Haptics.light();
      this.quoteSelectionMessage = undefined;
    }
  }

  private copyQuoteSelectionText(): void {
    if (this.quoteSelectionText.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.quoteSelectionText);
    pasteboard.getSystemPasteboard().setData(data).catch(() => {
      Logger.warn('could not copy selected message text');
    });
  }

  /** Plain visible text for selection, with Markdown marks removed. */
  private selectableMessageText(text: string): string {
    const blockText = MarkdownSplitter.plainText(text);
    const lines = blockText.split('\n');
    const visible: string[] = [];
    for (const line of lines) {
      visible.push(InlineMarkdown.plainText(line));
    }
    return visible.join('\n');
  }

  private openQuoteSelection(message: ChatMessageDto): void {
    if (message.id.length === 0 || message.id.startsWith('optimistic-') || message.text.trim().length === 0) {
      return;
    }
    this.quoteSelectionMessage = message;
    this.quoteSelectionText = this.selectableMessageText(message.text);
    this.quoteSelectionStart = 0;
    this.quoteSelectionEnd = 0;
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
      GlassIconButton({
        icon: $r('sys.symbol.chevron_backward'),
        iconSize: 20,
        diameter: 40,
        tint: this.fg(),
        dark: this.dark(),
        label: 'Back',
        onTap: () => {
          this.onBack?.();
        }
      })
      if (this.botDmProfile() !== undefined) {
        BotAvatarView({
          avatar: this.botDmProfile()!.avatar,
          name: this.botDmProfile()!.name,
          color: this.botDmProfile()!.color,
          diameter: 32,
          dark: this.dark(),
          client: this.botsClient,
          fallbackBg: this.dark() ? Palette.pillDark : Palette.pill,
          ink: this.fg(),
          secondaryInk: this.secondary()
        })
      }
      Text(this.botDmProfile()?.name ??
        (this.thread?.title !== undefined && this.thread.title.length > 0 ? this.thread.title : 'Untitled'))
        .fontSize(this.fs(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (!this.personalMode && this.subagentCalls.length > 0) {
        GlassIconButton({
          icon: $r('sys.symbol.person_2'),
          iconSize: 18,
          diameter: 40,
          tint: this.secondary(),
          dark: this.dark(),
          label: this.activityString($r('app.string.chat_subagents_title'), 'Subagents'),
          onTap: () => {
            this.selectedSubagentToolCallId = '';
            this.subagentSheetShown = true;
          }
        })
      }
      if (!this.personalMode) {
        GlassIconButton({
          icon: $r('sys.symbol.folder'),
          iconSize: 18,
          diameter: 40,
          tint: this.secondary(),
          dark: this.dark(),
          label: 'Workspace files',
          onTap: () => { this.onOpenWorkspace?.(); }
        })
      }
      if (this.sideChatOffered()) {
        GlassIconButton({
          icon: $r('sys.symbol.plus'),
          iconSize: 18,
          diameter: 40,
          tint: this.secondary(),
          dark: this.dark(),
          label: this.resourceText($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat'),
          onTap: () => { this.openSideChat(); }
        })
      }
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
    const id = this.currentThreadId() ?? '';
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
    const id = this.currentThreadId() ?? '';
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

  private resourceText(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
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

  private composerFill(): string {
    return this.floatingEffects ? GlassSurface.barFill(this.dark()) : this.cardColor();
  }

  private composerBlur(): number {
    return this.floatingEffects ? GlassSurface.barBlur(this.dark()) : 0;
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
  private composerSuggestions() {
    if (this.slashRevision >= 0 && this.slashOpen) {
      Scroll() {
        Column({ space: 2 }) {
          if (this.sideCommandSuggested()) {
            Button() {
              Row({ space: 9 }) {
                SymbolGlyph($r('sys.symbol.message_badge_plus_fill'))
                  .fontSize(18)
                  .fontColor([this.accent()])
                Column({ space: 2 }) {
                  Text('/side')
                    .fontSize(this.fs(Tokens.textBody))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.fg())
                  Text(this.resourceText($r('app.string.chat_side_command_hint'),
                    'Ask beside this chat; /btw is an alias.'))
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            }
            .width('100%')
            .height(52)
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.pickSideSuggestion(); })
          }
          ForEach(this.matchedSavedPrompts(), (prompt: PromptInfo) => {
            Button() {
              Column({ space: 2 }) {
                Text(prompt.name)
                  .fontSize(this.fs(Tokens.textBody))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.fg())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                if (prompt.content.length > 0) {
                  Text(prompt.content)
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            }
            .width('100%')
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.pickSavedPrompt(prompt); })
          }, (prompt: PromptInfo) => prompt.id)
          if (this.promptCatalogLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(16).height(16)
              Text(this.resourceText($r('app.string.chat_prompts_loading'), 'Loading saved prompts…'))
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.secondary())
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding(12)
          }
          if (!this.promptCatalogLoading && !this.sideCommandSuggested() && this.matchedSavedPrompts().length === 0) {
            Text(this.resourceText($r('app.string.chat_prompts_empty'), 'No saved prompts match this command.'))
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(12)
          }
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: 260 })
      .scrollBar(BarState.Auto)
      .borderRadius(12)
      .backgroundColor(this.inputColor())
      .border({ width: 0.8, color: this.dark() ? Palette.borderDark : Palette.border })
      .padding({ top: 4, bottom: 4 })
    }
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (!this.personalMode && this.leadReference().length > 0 && this.legionClient !== undefined) {
        LegionChatBar({
          client: this.legionClient,
          reference: this.leadReference(),
          dark: this.dark(),
          zh: this.zh,
          openRequest: this.legionOpenRequest,
          onOpenRequestConsumed: (token: string) => { this.onLegionOpenRequestConsumed?.(token); },
          onOpenRef: (open: LeadOpen) => { this.onOpenLeadRef?.(open); }
        })
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      if (this.showsLeadStrip()) {
        LeadStrip({
          links: this.leadLinks,
          themeMode: this.themeMode,
          onOpen: () => { this.leadSheetShown = true; }
        })
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      if (!this.personalMode && this.scheduledSend !== undefined) {
        ScheduledSendStrip({
          send: this.scheduledSend,
          dark: this.dark(),
          zh: this.zh,
          onEdit: () => { this.openScheduledSend(); },
          onSendNow: () => { this.saveScheduledSend(this.scheduledSend?.text ?? '', Date.now()); },
          onCancel: () => { this.cancelScheduledSend(); }
        })
      }
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.danger())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      if (this.holdActive || this.voiceRecording || this.voiceStarting || this.voiceFinishing || this.holdPolishing) {
        this.voiceRecorderPanel()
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
      ForEach(this.pendingSharedFiles, (file: SharedFile, index: number) => {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.paperclip'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor([this.secondary()])
          Text(file.filename)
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
            label: 'Remove attachment',
            onTap: () => {
              this.pendingSharedFiles = this.pendingSharedFiles.filter((_: SharedFile, at: number) => at !== index);
            }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 6, bottom: 6 })
        .backgroundColor(this.inputColor())
      }, (file: SharedFile, index: number) => `${index}:${file.filename}`)
      if (this.pendingVoice !== undefined) {
        Row({ space: 8 }) {
          VoiceCapsule({ note: this.pendingVoice.local, host: this.voiceHost, dark: this.dark(), zh: this.zh })
          IconButton({
            icon: $r('sys.symbol.xmark'),
            iconSize: 12,
            diameter: 26,
            tint: this.secondary(),
            dark: this.dark(),
            label: this.zh ? '移除语音' : 'Remove voice message',
            onTap: () => { this.discardPendingVoice(); }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 6, bottom: 6 })
        .backgroundColor(this.inputColor())
      }
      // The iOS composer keeps the message field and its tools in one soft
      // card. Let the tools scroll when a narrow phone cannot fit every chip;
      // Send / Stop stays pinned where it is easy to reach.
      if (this.personalMode) {
        this.personalComposerBar()
      } else {
        Column({ space: 6 }) {
          if (this.quickOpen) {
            QuickPhraseArc({
              phrases: this.quickPhraseList(),
              selectedIndex: this.quickSelected,
              dark: this.dark(),
              open: true
            })
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          }
          if (this.slashRevision >= 0 && this.slashOpen) {
            this.composerSuggestions()
          }
          Row() {
            TextArea({ placeholder: this.draft.length === 0
              ? this.resourceText($r('app.string.chat_hold_to_talk'), 'Hold to talk') : 'Message Alma…',
              text: this.draft, controller: this.composerController })
              .id(this.composerFocusId())
              .layoutWeight(1)
              .constraintSize({ minHeight: 44, maxHeight: 116 })
              .enterKeyType(EnterKeyType.NEW_LINE)
              .fontSize(this.fs(Tokens.textBody))
              .borderRadius(16)
              .backgroundColor(Color.Transparent)
              .fontColor(this.fg())
              .placeholderColor(this.secondary())
              .enabled(!this.sending && (!this.voiceRecording && !this.voiceStarting && !this.voiceFinishing || this.holdTouchDown))
              .onFocus(() => {
                this.composerFocused = true;
                this.refreshComposerClipboard();
              })
              .onBlur(() => { this.composerFocused = false; })
              .onChange((value: string) => {
                this.updateDraft(value);
              })
              .onTextSelectionChange((start: number, end: number) => {
                this.onComposerSelectionChanged(start, end);
              })
              .onTouch((event: TouchEvent) => { this.holdTouch(event); })
              .gesture(
                PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: ComposerHistory.SWIPE_MIN_DISTANCE })
                  .onActionEnd((event: GestureEvent) => {
                    const dy = Number(event.offsetY);
                    if (Math.abs(dy) >= ComposerHistory.SWIPE_MIN_DISTANCE && Date.now() > this.holdSuppressHistoryUntil) {
                      this.historyStep(dy < 0);
                    }
                  })
              )
            if (this.promptOptimizeRevision >= 0 && !this.personalMode &&
              (this.promptOptimizer.isOptimizing || (this.draft.trim().length > 0 &&
                Feature.shows(this.hostSettings.hiddenFeatures, Feature.PromptOptimize.id)))) {
              Button(this.promptOptimizer.isOptimizing
                ? this.resourceText($r('app.string.chat_prompt_optimizing'), 'Optimizing…')
                : this.resourceText($r('app.string.chat_prompt_optimize'), 'Optimize'))
                .height(32)
                .padding({ left: 8, right: 8 })
                .borderRadius(16)
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.promptOptimizer.isOptimizing ? this.accent() : this.secondary())
                .backgroundColor(this.inputColor())
                .onClick(() => { this.togglePromptOptimize(); })
            }
            if (this.promptOptimizeRevision >= 0 && !this.personalMode && this.promptOptimizer.canUndo) {
              Button(this.resourceText($r('app.string.chat_prompt_optimize_undo'), 'Undo'))
                .height(32)
                .padding({ left: 8, right: 8 })
                .borderRadius(16)
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.secondary())
                .backgroundColor(this.inputColor())
                .onClick(() => { this.undoPromptOptimize(); })
            }
            if (this.draft.length === 0 && SpeechPrefs.dictationEnabled() && this.voiceInputShown()) {
              Button() {
                SymbolGlyph(this.dictating ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.mic'))
                  .fontSize(18)
                  .fontColor([this.dictating ? this.danger() : this.secondary()])
              }
              .width(36)
              .height(36)
              .borderRadius(18)
              .backgroundColor(Color.Transparent)
              .accessibilityText(this.resourceText(
                this.dictating ? $r('app.string.chat_stop_dictation') : $r('app.string.chat_dictate'),
                this.dictating ? 'Stop dictation' : 'Dictate'))
              .onTouch((event: TouchEvent) => { this.holdTouch(event, true); })
              .onClick(() => {
                if (Date.now() < this.holdSuppressHistoryUntil) return;
                if (this.dictating || (SpeechPrefs.dictationEnabled() && !this.sending && this.voiceInputShown())) this.toggleDictation();
              })
            }
          }
          .width('100%')

          Row({ space: 6 }) {
            Scroll() {
              Row({ space: 4 }) {
                IconButton({
                  icon: this.voiceRecording || this.voiceStarting || this.voiceFinishing
                    ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.waveform'),
                  iconSize: 18,
                  diameter: 36,
                  tint: this.voiceRecording ? this.danger() : this.secondary(),
                  dark: this.dark(),
                  label: this.voiceRecording
                    ? (this.zh ? '完成录音' : 'Finish voice message')
                    : (this.zh ? '录制语音' : 'Record voice message'),
                  onTap: () => { this.toggleVoiceCapture(); }
                })
                IconButton({
                  icon: $r('sys.symbol.paperclip'),
                  iconSize: 18,
                  diameter: 36,
                  tint: this.secondary(),
                  dark: this.dark(),
                  label: this.zh ? '添加附件' : 'Add attachment',
                  onTap: () => {
                    if (!this.sending && !this.uploading) {
                      this.chooseAttachment();
                    }
                  }
                })
                if (this.showScheduledSend) {
                  IconButton({
                    icon: $r('sys.symbol.clock'),
                    iconSize: 18,
                    diameter: 36,
                    tint: this.secondary(),
                    dark: this.dark(),
                    interactive: !this.loading && !this.sending && this.currentThreadId() !== undefined,
                    label: this.zh ? '计划发送' : 'Schedule a Send',
                    onTap: () => { this.openScheduledSend(); }
                  })
                }
                IconButton({
                  text: 'Lead',
                  iconSize: 18,
                  diameter: 36,
                  tint: this.leadLinks?.lead?.active === true ? this.accent() : this.secondary(),
                  dark: this.dark(),
                  label: this.zh ? '切换 Lead 模式' : 'Toggle Lead mode',
                  onTap: () => { this.toggleLeadMode(); }
                })
                if (this.models.length > 0) {
                  Button() {
                    Text(this.modelButtonTitle())
                      .fontSize(this.fs(Tokens.textCaption))
                      .fontColor(this.secondary())
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .height(32)
                  .padding({ left: 9, right: 9 })
                  .borderRadius(16)
                  .backgroundColor(this.inputColor())
                  .constraintSize({ maxWidth: 112 })
                  .onClick(() => { this.chooseModel(); })
                }
                if (this.chosenModelReasoning()) {
                  Button(this.effort.length > 0 ? this.effort : 'Effort')
                    .fontSize(this.fs(Tokens.textCaption))
                    .height(32)
                    .padding({ left: 8, right: 8 })
                    .borderRadius(16)
                    .fontColor(this.secondary())
                    .backgroundColor(this.inputColor())
                    .onClick(() => { this.chooseEffort(); })
                }
                if (this.usage !== undefined) {
                  Text(`${ContextUsage.brief(this.usage.totalTokens)} · ${this.usage.shown()}%`)
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                    .padding({ left: 5, right: 5 })
                }
                IconButton({
                  icon: $r('sys.symbol.arrow_clockwise'),
                  iconSize: 18,
                  diameter: 36,
                  tint: this.secondary(),
                  dark: this.dark(),
                  label: 'Regenerate',
                  onTap: () => {
                    if (!this.generating) {
                      this.regenerate();
                    }
                  }
                })
              }
              .height(40)
            }
            .height(40)
            .layoutWeight(1)
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)

            if (this.generating) {
              Button('Stop')
                .fontSize(this.fs(Tokens.textBody))
                .height(40)
                .padding({ left: 14, right: 14 })
                .borderRadius(20)
                .fontColor(this.danger())
                .backgroundColor(this.inputColor())
                .onClick(() => {
                  this.stopGenerating();
                })
            } else {
              Button('Send')
                .fontSize(this.fs(Tokens.textBody))
                .height(40)
                .padding({ left: 15, right: 15 })
                .borderRadius(20)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .enabled(!this.loading && !this.sending && !this.uploading
                  && (this.draft.trim().length > 0 || this.pendingImage !== undefined ||
                    this.pendingSharedFiles.length > 0 || this.pendingVoice !== undefined))
                .onClick(() => {
                  this.send();
                })
                .gesture(
                  LongPressGesture({ duration: 320 })
                    .onAction(() => {
                      this.openQuickPhrases();
                    })
                )
                .parallelGesture(
                  PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 8 })
                    .onActionUpdate((event: GestureEvent) => {
                      this.updateQuickRise(-Number(event.offsetY));
                    })
                    .onActionEnd(() => {
                      this.finishQuickPhrase();
                    })
                    .onActionCancel(() => {
                      this.quickOpen = false;
                      this.quickSelected = -1;
                    })
                )
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(8)
        .borderRadius(22)
      .backgroundColor(this.composerFill())
      .backdropBlur(this.composerBlur())
        .border({ width: 0.8, color: this.dark() ? Palette.borderDark : Palette.border })
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
    }
    .width('100%')
    .onAreaChange((_before: Area, after: Area) => {
      this.composerTopX = Number(after.globalPosition.x) + Number(after.width) / 2;
      this.composerTopY = Number(after.globalPosition.y);
    })
  }

  private canSendPersonalDraft(): boolean {
    return !this.loading && !this.sending && !this.personalCreating && !this.uploading
      && (this.currentThreadId() !== undefined || this.personalReady)
      && (this.draft.trim().length > 0 || this.pendingImage !== undefined ||
        this.pendingSharedFiles.length > 0 || this.pendingVoice !== undefined);
  }

  @Builder
  private leadSheet() {
    LeadView({
      client: this.leadClient,
      themeMode: this.themeMode,
      initialRef: this.leadReference(),
      initialLinks: this.leadLinks,
      onBack: () => { this.leadSheetShown = false; },
      onOpenThread: (id: string) => {
        this.leadSheetShown = false;
        this.onOpenLeadThread?.(id);
      },
      onOpenRef: (open: LeadOpen) => {
        this.leadSheetShown = false;
        this.onOpenLeadRef?.(open);
      }
    })
  }

  @Builder
  private subagentSheet() {
    ChatSubagentSheet({
      threadId: this.currentThreadId() ?? '',
      api: this.translationHost,
      selectedToolCallId: this.selectedSubagentToolCallId,
      calls: this.subagentCalls,
      generating: this.generating,
      dark: this.dark(),
      zh: this.zh,
      onDismiss: () => {
        this.subagentSheetShown = false;
        this.selectedSubagentToolCallId = '';
      }
    })
  }

  @Builder
  private imageViewer() {
    ChatImageViewer({
      urls: this.imageUrls,
      selectedIndex: this.selectedImageIndex,
      dark: this.dark(),
      zh: this.zh,
      loadImage: this.onLoadImage,
      onAnnotate: async (result: ImageAnnotationResult) => { await this.sendImageEdit(result); },
      onClose: () => { this.imageViewerShown = false; }
    })
  }

  /** Upload the flattened annotation and send the mobile clients' edit card as a new message. */
  private async sendImageEdit(result: ImageAnnotationResult, closeViewer: boolean = true,
    expectedThreadId: string | undefined = undefined): Promise<void> {
    const threadId = this.currentThreadId();
    if (threadId === undefined || (expectedThreadId !== undefined && threadId !== expectedThreadId) ||
      this.sending || this.loading || this.personalCreating || this.uploading ||
      this.voiceRecording || this.voiceFinishing) {
      throw new Error(this.resourceText($r('app.string.chat_image_edit_wait'), 'Wait for the current message to finish sending.'));
    }
    const upload = this.onUploadImage;
    if (upload === undefined) {
      throw new Error(this.resourceText($r('app.string.chat_image_edit_not_connected'), 'Not connected to the computer.'));
    }
    const navigation = this.navigation;
    this.uploading = true;
    try {
      const uploaded = await upload(result.data, result.mediaType);
      if (uploaded === undefined) {
        throw new Error(this.resourceText($r('app.string.chat_image_edit_upload_failed'), 'Could not send the annotated image to the computer.'));
      }
      if (navigation !== this.navigation || this.currentThreadId() !== threadId || this.sending || this.loading ||
        this.personalCreating || this.voiceRecording || this.voiceFinishing) {
        throw new Error(this.resourceText($r('app.string.chat_image_edit_wait'), 'Wait for the current message to finish sending.'));
      }
      const attachment = new MessageAttachment();
      attachment.mediaType = uploaded.mediaType.length > 0 ? uploaded.mediaType : result.mediaType;
      attachment.url = uploaded.url;
      attachment.filename = uploaded.filename.length > 0 ? uploaded.filename : result.filename();
      const text = ImageEditInstruction.build(result.marks, result.note, uploaded.filePath, i18n.System.getSystemLanguage());
      this.send(undefined, text, [attachment]);
      if (closeViewer) this.imageViewerShown = false;
    } finally {
      this.uploading = false;
    }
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
        .onError(() => { this.error = this.resourceText($r('app.string.chat_video_play_failed'), 'Could not play this video.'); })
      Row({ space: Tokens.spaceSm }) {
        IconButton({ icon: $r('sys.symbol.xmark'), label: this.resourceText($r('app.string.chat_video_close'), 'Close video'), dark: true,
          onTap: () => { this.videoViewerShown = false; } })
        Text(this.videoName)
          .fontSize(this.fs(Tokens.textCaption))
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

  @Builder
  private compactionSummarySheet() {
    Column({ space: Tokens.spaceMd }) {
      Text(this.resourceText($r('app.string.chat_compaction_summary_title'), 'Compacted context'))
        .fontSize(this.fs(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .width('100%')
      Scroll() {
        if (this.compactionSummaryMessage !== undefined) {
          this.messageTextPart(this.compactionSummaryMessage,
            this.compactionSummaryMessage.compactionSummary ?? '', -1)
        }
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(Tokens.spaceLg)
  }

  @Builder
  private scheduledSendSheet() {
    ScheduledSendSheet({
      current: this.scheduledSend,
      dark: this.dark(),
      zh: this.zh,
      schedule: (text: string, at: number) => this.saveScheduledSend(text, at),
      cancel: () => this.cancelScheduledSend(),
      onDismiss: () => { this.scheduleShown = false; }
    })
  }

  private openScheduledSend(): void {
    if (this.personalMode || this.currentThreadId() === undefined) {
      return;
    }
    this.error = '';
    this.scheduleShown = true;
  }

  /** Optimistically apply the host's one scheduled send and roll back on failure. */
  private saveScheduledSend(text: string, at: number): Promise<boolean> {
    const id = this.currentThreadId();
    const save = this.onSetScheduledSend;
    if (id === undefined || save === undefined || text.trim().length === 0) {
      this.error = this.zh ? '无法安排发送，请重试。' : 'Could not schedule the send. Try again.';
      return Promise.resolve(false);
    }
    const before = this.scheduledSend;
    const revision = ++this.scheduledSendRevision;
    const navigation = this.navigation;
    const normalizedText = text.trim();
    this.scheduledSend = new ScheduledSend(normalizedText, at);
    this.error = '';
    return save(id, normalizedText, at).then((scheduled: ScheduledSend | undefined) => {
      if (navigation !== this.navigation) {
        return false;
      }
      if (scheduled === undefined) {
        if (revision === this.scheduledSendRevision) {
          this.scheduledSend = before;
        }
        this.error = this.zh ? '无法安排发送，请重试。' : 'Could not schedule the send. Try again.';
        return false;
      }
      if (revision === this.scheduledSendRevision) {
        this.scheduledSend = scheduled;
      }
      return true;
    }).catch((error: Error) => {
      if (navigation === this.navigation && revision === this.scheduledSendRevision) {
        this.scheduledSend = before;
        this.error = error.message.length > 0
          ? error.message
          : (this.zh ? '无法安排发送，请重试。' : 'Could not schedule the send. Try again.');
      }
      return false;
    });
  }

  /** Optimistically clear the host's send and restore it if DELETE fails. */
  private cancelScheduledSend(): Promise<boolean> {
    const id = this.currentThreadId();
    const cancel = this.onCancelScheduledSend;
    if (id === undefined || cancel === undefined) {
      return Promise.resolve(false);
    }
    const before = this.scheduledSend;
    const revision = ++this.scheduledSendRevision;
    const navigation = this.navigation;
    this.scheduledSend = undefined;
    this.error = '';
    return cancel(id).then((ok: boolean) => {
      if (navigation !== this.navigation) {
        return false;
      }
      if (!ok) {
        if (revision === this.scheduledSendRevision) {
          this.scheduledSend = before;
        }
        this.error = this.zh ? '无法取消计划发送，请重试。' : 'Could not cancel the scheduled send. Try again.';
      }
      return ok;
    }).catch((error: Error) => {
      if (navigation === this.navigation && revision === this.scheduledSendRevision) {
        this.scheduledSend = before;
        this.error = error.message.length > 0
          ? error.message
          : (this.zh ? '无法取消计划发送，请重试。' : 'Could not cancel the scheduled send. Try again.');
      }
      return false;
    });
  }

  private leadReference(): string {
    const id = this.currentThreadId();
    return !this.personalMode && id !== undefined && id.length > 0 ? `alma:${id}` : '';
  }

  private showsLeadStrip(): boolean {
    const links = this.leadLinks;
    return !this.personalMode && links !== undefined &&
      (links.shown().length > 0 || links.lead?.active === true);
  }

  private hasLeadBanners(): boolean {
    const links = this.leadLinks;
    return links !== undefined && (links.ledBy !== undefined || links.handoffFrom !== undefined ||
      links.handoffTo.length > 0);
  }

  private startLeadPolling(): void {
    this.stopLeadPolling();
    this.leadLinks = undefined;
    this.leadEtag = '';
    const ref = this.leadReference();
    if (ref.length === 0 || this.leadClient === undefined) {
      return;
    }
    this.loadLeadLinks(ref);
    this.leadPollTimer = setInterval(() => {
      this.loadLeadLinks(ref);
    }, 2000);
  }

  private stopLeadPolling(): void {
    this.leadRequest += 1;
    if (this.leadPollTimer >= 0) {
      clearInterval(this.leadPollTimer);
      this.leadPollTimer = -1;
    }
  }

  private loadLeadLinks(ref: string): void {
    const client = this.leadClient;
    if (client === undefined || ref.length === 0 || this.leadReference() !== ref) {
      return;
    }
    const request = ++this.leadRequest;
    const etag = this.leadEtag;
    client.linksSince(ref, etag).then((links: LeadLinks | undefined) => {
      if (request !== this.leadRequest || this.leadReference() !== ref || links === undefined) {
        return;
      }
      this.leadLinks = links;
      this.leadEtag = links.etag;
    }).catch(() => {
      // Older hosts may not have Lead. Keep the chat usable and retry on the
      // next poll, like the two phone clients do when an older computer answers.
    });
  }

  private toggleLeadMode(): void {
    const client = this.leadClient;
    const ref = this.leadReference();
    if (client === undefined || ref.length === 0 || this.leadChanging) {
      return;
    }
    const active = this.leadLinks?.lead?.active === true;
    this.leadChanging = true;
    this.error = '';
    const action = active ? client.stop(ref) : client.start(ref);
    action.then(() => {
      this.leadChanging = false;
      this.leadEtag = '';
      this.loadLeadLinks(ref);
    }).catch((error: Error) => {
      this.leadChanging = false;
      this.error = error.message;
    });
  }

  @Builder
  private personalComposerBar() {
    Column() {
      Row({ space: 4 }) {
        Button() {
          Text('+')
            .fontSize(27)
            .fontWeight(FontWeight.Lighter)
            .fontColor(this.fg())
        }
        .width(36)
        .height(36)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Attach image')
        .onClick(() => {
          if (!this.sending && !this.personalCreating && !this.uploading) {
            this.pickImage();
          }
        })
        TextArea({ placeholder: this.resourceText($r('app.string.chat_hold_to_talk'), 'Hold to talk'), text: this.draft })
          .layoutWeight(1)
          .constraintSize({ minHeight: 40, maxHeight: 116 })
          .enterKeyType(EnterKeyType.NEW_LINE)
          .fontSize(this.fs(Tokens.textBody))
          .borderRadius(16)
          .backgroundColor(Color.Transparent)
          .fontColor(this.fg())
          .placeholderColor(this.dark() ? '#77777f' : '#b8b8bd')
          .enabled(!this.sending && !this.personalCreating &&
            (!this.voiceRecording && !this.voiceStarting && !this.voiceFinishing || this.holdTouchDown))
          .onFocus(() => {
            this.composerFocused = true;
            this.refreshComposerClipboard();
          })
          .onBlur(() => { this.composerFocused = false; })
          .onChange((value: string) => {
            this.updateDraft(value);
          })
          .onTouch((event: TouchEvent) => { this.holdTouch(event); })
        if (this.voiceInputShown()) {
          Button() {
            SymbolGlyph(this.dictating ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.mic'))
              .fontSize(20)
              .fontColor([this.dictating ? this.danger() : this.primaryFg()])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.dictating ? this.inputColor() : this.accent())
          .accessibilityText(this.resourceText(
            this.dictating ? $r('app.string.chat_stop_dictation') : $r('app.string.chat_dictate'),
            this.dictating ? 'Stop dictation' : 'Dictate'))
          .onTouch((event: TouchEvent) => { this.holdTouch(event, true); })
          .onClick(() => {
            if (Date.now() < this.holdSuppressHistoryUntil) return;
            if (this.dictating || (SpeechPrefs.dictationEnabled() && !this.sending && !this.personalCreating && this.voiceInputShown())) {
              this.toggleDictation();
            }
          })
        }
        if (this.generating) {
          Button('Stop')
            .fontSize(this.fs(Tokens.textCaption))
            .height(36)
            .padding({ left: 12, right: 12 })
            .borderRadius(18)
            .fontColor(this.danger())
            .backgroundColor(this.inputColor())
            .onClick(() => { this.stopGenerating(); })
        } else {
          Button() {
            SymbolGlyph($r('sys.symbol.arrow_up'))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor([this.canSendPersonalDraft() ? this.primaryFg() : (this.dark() ? '#77777f' : '#a1a1a8')])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.canSendPersonalDraft() ? this.accent() : (this.dark() ? '#303035' : '#efeff1'))
          .enabled(this.canSendPersonalDraft())
          .accessibilityText('Send')
          .onClick(() => { this.send(); })
        }
      }
      .width('100%')
      .padding(7)
      .borderRadius(26)
      .backgroundColor(this.composerFill())
      .backdropBlur(this.composerBlur())
      .border({ width: 0.8, color: this.dark() ? Palette.borderDark : Palette.border })
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
  }

  @Builder
  private voiceRecorderPanel() {
    Column({ space: 7 }) {
      Row({ space: 8 }) {
        Text(this.holdPolishing ? this.resourceText($r('app.string.chat_hold_polishing'), 'Polishing…')
          : (this.voiceFinishing ? (this.zh ? '正在处理语音…' : 'Finishing voice message…')
            : (this.voiceStarting ? (this.zh ? '正在打开麦克风…' : 'Opening microphone…')
              : (this.holdActive && this.holdAim === HoldToTalkAim.None
                ? this.resourceText($r('app.string.chat_hold_release_send'), 'Release to send')
                : (this.voiceTranscript.length > 0 ? this.voiceTranscript : (this.zh ? '正在聆听…' : 'Listening…'))))))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.fg())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(VoiceNote.clock(this.voiceElapsedMs))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .fontFamily('monospace')
        IconButton({
          icon: $r('sys.symbol.xmark'),
          iconSize: 12,
          diameter: 26,
          tint: this.secondary(),
          dark: this.dark(),
          label: this.zh ? '取消录音' : 'Cancel recording',
          onTap: () => { this.stopVoiceCapture(true); }
        })
      }
      if (this.holdActive && this.voiceCaptureIsHold) {
        Row({ space: 5 }) {
          Text(this.resourceText($r('app.string.chat_hold_cancel'), 'Cancel'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.holdAim === HoldToTalkAim.Cancel || this.holdAim === HoldToTalkAim.SlideCancel
              ? this.primaryFg() : this.secondary())
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .padding({ top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.holdAim === HoldToTalkAim.Cancel || this.holdAim === HoldToTalkAim.SlideCancel
              ? this.accent() : this.inputColor())
            .onAreaChange((_before: Area, after: Area) => { this.holdCancelFrame = this.holdFrame(after); })
          Text(this.resourceText($r('app.string.chat_hold_edit'), 'Edit'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.holdAim === HoldToTalkAim.Edit ? this.primaryFg() : this.secondary())
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .padding({ top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.holdAim === HoldToTalkAim.Edit ? this.accent() : this.inputColor())
            .onAreaChange((_before: Area, after: Area) => { this.holdEditFrame = this.holdFrame(after); })
          Text(this.resourceText($r('app.string.chat_hold_polish'), 'Polish'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.holdAim === HoldToTalkAim.Polish ? this.primaryFg() : this.secondary())
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .padding({ top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.holdAim === HoldToTalkAim.Polish ? this.accent() : this.inputColor())
            .onAreaChange((_before: Area, after: Area) => { this.holdPolishFrame = this.holdFrame(after); })
        }
        .width('100%')
      }
      Row({ space: 3 }) {
        ForEach(this.recordingBars(), (height: number, index: number) => {
          Rect()
            .width(3)
            .height(height)
            .borderRadius(2)
            .fill(this.voiceRecording ? this.accent() : this.secondary())
            .opacity(this.voiceRecording ? 1 : 0.55)
        }, (_height: number, index: number) => `${index}`)
      }
      .height(26)
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(14)
    .backgroundColor(this.cardColor())
    // This panel is Harmony's visible release surface; model its bounds as
    // the source clients' ellipse so the same slide-cancel exception applies.
    .onAreaChange((_before: Area, after: Area) => { this.holdArcFrame = this.holdFrame(after); })
  }

  private recordingBars(): number[] {
    const values = this.voiceLevels.length > 0 ? this.voiceLevels : [0.12, 0.24, 0.18, 0.3, 0.14, 0.2];
    return VoiceWaveform.resample(values, 42).map((value: number, index: number) => {
      const pulse = this.voiceRecording ? ((index + Math.floor(this.voiceElapsedMs / 120)) % 5) * 1.2 : 0;
      return Math.max(4, 4 + value * 20 + pulse);
    });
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

  /** Picks and compresses one video, matching the phone composers' 15 MB file part. */
  private pickVideo(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      return;
    }
    const navigation = this.navigation;
    ChatVideoPicker.pick(context).then((video: SharedFile | undefined) => {
      if (video !== undefined && navigation === this.navigation) {
        this.pendingSharedFiles = this.pendingSharedFiles.concat([video]);
        this.error = '';
      }
    }).catch((e: Object) => {
      if (navigation !== this.navigation) {
        return;
      }
      const failure = e as Error;
      this.error = failure.message || (this.zh ? '无法读取视频。' : 'Could not read the video.');
    });
  }

  /** Opens a message image in the ordered image gallery for this conversation. */
  private openImage(row: ChatMessageDto, attachmentIndex: number): void {
    const selected = ChatPictures.at(row.attachments, attachmentIndex);
    if (selected === undefined || selected.url.length === 0) {
      return;
    }
    const urls: string[] = [];
    let selectedIndex = -1;
    for (const message of this.messages) {
      for (let index = 0; index < message.attachments.length; index += 1) {
        const picture = ChatPictures.at(message.attachments, index);
        if (picture === undefined || picture.url.length === 0 ||
          (picture.firstIndex >= 0 && picture.firstIndex !== index)) {
          continue;
        }
        if (message.id === row.id && picture.url === selected.url &&
          (index === attachmentIndex || picture.parts.includes(row.attachments[attachmentIndex].url))) {
          selectedIndex = urls.length;
        }
        urls.push(picture.url);
      }
    }
    if (selectedIndex < 0) {
      selectedIndex = urls.length;
      urls.push(selected.url);
    }
    this.imageUrls = urls;
    this.selectedImageIndex = selectedIndex;
    this.imageViewerShown = true;
  }

  private isVideoAttachment(attachment: MessageAttachment): boolean {
    const mediaType = attachment.mediaType.toLowerCase();
    const filename = attachment.filename.toLowerCase();
    if (mediaType.startsWith('video/')) {
      return !mediaType.includes('webm') && !filename.endsWith('.webm') && !filename.endsWith('.mkv');
    }
    return filename.endsWith('.mp4') || filename.endsWith('.m4v') || filename.endsWith('.mov');
  }

  /** Downloads a computer-hosted clip into app cache before local playback. */
  private openVideo(url: string, filename: string): void {
    const load = this.onLoadImage;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (load === undefined || context === undefined || url.length === 0) {
      this.error = this.resourceText($r('app.string.chat_video_play_failed'), 'Could not play this video.');
      return;
    }
    const request = ++this.videoRequest;
    this.error = '';
    load(url).then((bytes: Uint8Array | undefined) => {
      if (request !== this.videoRequest) {
        return;
      }
      if (bytes === undefined || bytes.length === 0) {
        throw new Error(this.resourceText($r('app.string.chat_video_load_failed'), 'Could not load this video.'));
      }
      this.videoName = filename.length > 0 ? filename : 'video.mp4';
      this.videoPath = WorkspaceFileTransfer.cacheFile(context, this.videoName, bytes);
      this.videoViewerShown = true;
    }).catch((e: Object) => {
      if (request === this.videoRequest) {
        const failure = e as Error;
        this.error = failure.message || this.resourceText($r('app.string.chat_video_play_failed'), 'Could not play this video.');
      }
    });
  }

  /** Copies an attachment locally and hands its URI to the system file viewer. */
  private openFile(url: string, filename: string, mediaType: string): void {
    const load = this.onLoadImage;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (load === undefined || context === undefined || url.length === 0) {
      this.error = this.resourceText($r('app.string.chat_file_open_failed'), 'Could not open this file.');
      return;
    }
    const navigation = this.navigation;
    load(url).then((bytes: Uint8Array | undefined) => {
      if (navigation !== this.navigation) {
        return;
      }
      if (bytes === undefined || bytes.length === 0) {
        throw new Error(this.resourceText($r('app.string.chat_file_open_failed'), 'Could not open this file.'));
      }
      const path = WorkspaceFileTransfer.cacheFile(context, filename, bytes);
      return context.startAbility({
        action: 'ohos.want.action.viewData',
        uri: fileUri.getUriFromPath(path),
        type: mediaType.length > 0 ? mediaType : undefined
      });
    }).catch((e: Object) => {
      if (navigation === this.navigation) {
        const failure = e as Error;
        this.error = failure.message || this.resourceText($r('app.string.chat_file_open_failed'), 'Could not open this file.');
      }
    });
  }

  /**
   * Dictation: open the microphone and stream the recognized text into the
   * composer. Partial results replace the tail they came from, so the draft
   * reads naturally while the user talks; the final result stays in the box.
   */
  private toggleDictation(): void {
    if (this.dictating) {
      this.finishDictation();
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.composerFocused = false;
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
      session.start('zh-CN', context).then((ok: boolean) => {
        if (!ok) {
          this.dictating = false;
          this.dictation = undefined;
          this.error = 'Speech recognition is unavailable on this device.';
        }
      });
    });
  }

  /** Captures a new image with the system camera picker. */
  private takePhoto(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const navigation = this.navigation;
    ImagePicker.capture(context as common.Context)
      .then((picked: PickedImage | undefined) => {
        if (picked !== undefined && navigation === this.navigation) {
          this.pendingImage = picked;
          this.error = '';
        }
      })
      .catch(() => {
        if (navigation === this.navigation) {
          this.error = this.zh ? '无法打开相机。' : 'Could not open the camera.';
        }
      });
  }

  /** The paperclip offers photo selection, clipboard paste, and file selection. */
  private chooseAttachment(): void {
    const manager = this.getUIContext().getHostContext()?.resourceManager;
    this.getUIContext().showActionSheet({
      title: resourceText(manager, $r('app.string.chat_attach_title'), 'Add attachment'),
      message: '',
      autoCancel: true,
      confirm: {
        value: resourceText(manager, $r('app.string.share_cancel'), 'Cancel'),
        action: () => {}
      },
      sheets: [
        {
          title: resourceText(manager, $r('app.string.chat_attach_image'), 'Choose image'),
          action: () => { this.pickImage(); }
        },
        {
          title: resourceText(manager, $r('app.string.chat_attach_video'), 'Choose video'),
          action: () => { this.pickVideo(); }
        },
        {
          title: this.zh ? '拍照' : 'Take Photo',
          action: () => { this.takePhoto(); }
        },
        {
          title: resourceText(manager, $r('app.string.chat_attach_paste_image'), 'Paste image'),
          action: () => { this.pasteImage(); }
        },
        {
          title: resourceText(manager, $r('app.string.chat_attach_file'), 'Choose file'),
          action: () => { this.pickFiles(); }
        }
      ]
    });
  }

  /** Converts the user's clipboard image into the same pending attachment as the photo picker. */
  private pasteImage(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const navigation = this.navigation;
    ClipboardImage.read(context as common.Context).then((picked: PickedImage | undefined) => {
      if (navigation !== this.navigation) {
        return;
      }
      if (picked === undefined) {
        this.error = resourceText(this.getUIContext().getHostContext()?.resourceManager, $r('app.string.chat_attach_paste_unavailable'), 'No image is available on the clipboard.');
        return;
      }
      this.pendingImage = picked;
      this.error = '';
    }).catch(() => {
      if (navigation === this.navigation) {
        this.error = resourceText(this.getUIContext().getHostContext()?.resourceManager, $r('app.string.chat_attach_paste_failed'), 'Could not paste the image from the clipboard.');
      }
    });
  }

  /** Copies document picker bytes before Harmony's temporary URI grant expires. */
  private pickFiles(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const navigation = this.navigation;
    ChatFilePicker.pick(context as common.UIAbilityContext)
      .then((files: SharedFile[]) => {
        if (navigation === this.navigation && files.length > 0) {
          this.pendingSharedFiles = this.pendingSharedFiles.concat(files);
        }
      })
      .catch((e: Error) => {
        if (navigation === this.navigation) {
          Logger.warn(`chat file picker failed: ${e.message}`);
          this.error = this.zh ? '无法选择文件。' : 'Could not choose files.';
        }
      });
  }

  private stopDictation(): void {
    this.dictation?.cancel();
    this.dictation = undefined;
    this.dictating = false;
  }

  /** Stops listening but keeps the recognizer's settled final words. */
  private finishDictation(): void {
    const session = this.dictation;
    if (session === undefined) {
      this.dictating = false;
      return;
    }
    session.finish().then((text: string) => {
      if (this.dictation !== session) return;
      if (text.length > 0) {
        this.updateDraft(this.dictationBase.length > 0
          ? `${this.dictationBase} ${text}`.trim()
          : text);
      }
      this.dictating = false;
      this.dictation = undefined;
    });
  }

  private holdFrame(area: Area): HoldToTalkFrame {
    return {
      x: Number(area.globalPosition.x),
      y: Number(area.globalPosition.y),
      width: Number(area.width),
      height: Number(area.height)
    };
  }

  private holdTouch(event: TouchEvent, fromMic: boolean = false): void {
    if (!this.voiceInputShown()) return;
    if (event.type === TouchType.Down) {
      // A non-empty focused field keeps its native selection gestures. With
      // clipboard text, its native long press is Paste; the separate mic at
      // the field edge remains the hold-to-talk target (Android/iOS).
      if (!fromMic && (this.draft.trim().length > 0 || (this.composerFocused && this.clipboardHasText))) return;
      if (this.sending || this.personalCreating || this.voiceRecording || this.voiceStarting || this.voiceFinishing ||
        this.pendingVoice !== undefined || this.editingId.length > 0 || this.uploading || this.dictating) return;
      const finger = event.changedTouches[0] ?? event.touches[0];
      if (finger === undefined) return;
      this.holdTouchDown = true;
      this.holdTouchId = finger.id;
      this.holdTouchLastX = Number(finger.windowX);
      this.holdTouchLastY = Number(finger.windowY);
      this.holdTouchStartY = Number(finger.windowY);
      this.holdTouchStartedAt = Date.now();
      this.holdAim = HoldToTalkAim.None;
      this.holdAimCoyote.reset();
      this.holdFinishRequested = false;
      this.holdTimer = setTimeout(() => {
        this.holdTimer = -1;
        if (!this.holdTouchDown) return;
        this.holdTouchStartedAt = Date.now();
        this.holdActive = true;
        this.startVoiceCapture(true, fromMic);
      }, HoldToTalk.HOLD_AFTER_MS);
      return;
    }
    if (event.type === TouchType.Move && this.holdTouchDown) {
      const finger = event.touches.find((touch) => touch.id === this.holdTouchId);
      if (finger === undefined) return;
      const x = Number(finger.windowX);
      const y = Number(finger.windowY);
      this.holdTouchLastX = x;
      this.holdTouchLastY = y;
      if (!this.holdActive) return;
      const aim = HoldToTalk.aim(x, y, y - this.holdTouchStartY,
        this.holdCancelFrame, this.holdEditFrame, this.holdPolishFrame, this.holdArcFrame);
      this.holdAimCoyote.record(aim);
      this.holdAim = aim;
      return;
    }
    if (event.type !== TouchType.Up && event.type !== TouchType.Cancel) return;
    if (!this.holdTouchDown) return;
    if (this.holdTimer !== -1) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
    const wasHolding = this.holdActive && this.voiceCaptureIsHold;
    let aim = this.holdAim;
    if (event.type === TouchType.Up && wasHolding) {
      // TouchUp removes the released finger from `touches`. Its final sample
      // is in `changedTouches`; if this frame omitted it, keep the last move
      // from the same finger instead of classifying a different touch.
      const finger = event.changedTouches.find((touch) => touch.id === this.holdTouchId);
      const x = finger === undefined ? this.holdTouchLastX : Number(finger.windowX);
      const y = finger === undefined ? this.holdTouchLastY : Number(finger.windowY);
      aim = HoldToTalk.aim(x, y, y - this.holdTouchStartY,
        this.holdCancelFrame, this.holdEditFrame, this.holdPolishFrame, this.holdArcFrame);
      this.holdAimCoyote.record(aim);
    }
    const outcome = event.type === TouchType.Cancel ? HoldToTalkOutcome.Cancel
      : HoldToTalk.outcome(wasHolding, Date.now() - this.holdTouchStartedAt,
        this.holdAimCoyote.resolve(aim));
    this.holdTouchDown = false;
    this.holdTouchId = -1;
    if (!wasHolding) {
      this.resetHoldState();
      return;
    }
    this.holdSuppressHistoryUntil = Date.now() + 200;
    this.holdEndOutcome = outcome;
    this.holdActive = false;
    this.holdAim = HoldToTalkAim.None;
    this.holdAimCoyote.reset();
    if (this.voiceStarting) {
      this.holdFinishRequested = true;
      return;
    }
    this.finishHeldVoiceCapture(outcome);
  }

  private toggleVoiceCapture(): void {
    if (this.voiceRecording) {
      this.finishVoiceCapture();
      return;
    }
    if (this.voiceStarting || this.voiceFinishing) {
      return;
    }
    if (this.pendingVoice !== undefined || this.editingId.length > 0 || this.sending || this.uploading) {
      return;
    }
    this.startVoiceCapture(false);
  }

  private startVoiceCapture(held: boolean, fromMic: boolean = false): void {
    if (this.voiceStarting || this.voiceFinishing || this.pendingVoice !== undefined || this.editingId.length > 0 ||
      this.sending || this.uploading) {
      if (held) this.resetHoldState();
      return;
    }
    if (held) {
      // Android ComposerView.beginHold and iOS ComposerView.beginHold both
      // dismiss the keyboard before listening, so the hold panel has room.
      this.getUIContext().getFocusController().clearFocus();
      this.composerFocused = false;
    }
    this.stopDictation();
    this.error = '';
    this.voiceCaptureBase = this.draft;
    this.voiceTranscript = '';
    this.voiceElapsedMs = 0;
    this.voiceLevels = [];
    this.voiceCaptureIsHold = held;
    this.voiceCaptureFromMic = held && fromMic;
    this.voiceStarting = true;
    this.voiceCaptureRevision += 1;
    const revision = this.voiceCaptureRevision;
    const navigation = this.navigation;
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      this.voiceStarting = false;
      this.error = this.zh ? '无法打开麦克风。' : 'Could not open the microphone.';
      if (held) this.resetHoldState();
      return;
    }
    const recorder = VoiceNoteRecorder.start(context,
      (text: string): void => {
        if (navigation === this.navigation) this.voiceTranscript = text;
      },
      (text: string): void => {
        if (navigation === this.navigation) this.voiceTranscript = text;
      },
      (message: string): void => {
        if (navigation === this.navigation) {
          this.error = message;
          this.stopVoiceCapture(true);
        }
      }, this.zh ? 'zh-CN' : 'en-US');
    recorder.then((value: VoiceNoteRecorder | undefined) => {
      if (navigation !== this.navigation || revision !== this.voiceCaptureRevision || !this.voiceStarting) {
        value?.cancel().catch(() => {});
        return;
      }
      this.voiceStarting = false;
      if (value === undefined) {
        if (held) this.resetHoldState();
        return;
      }
      this.voiceRecorder = value;
      this.voiceRecording = true;
      this.voiceMeterTimer = setInterval(() => {
        const active = this.voiceRecorder;
        if (!this.voiceRecording || active === undefined) return;
        this.voiceElapsedMs = active.elapsedMs();
        this.voiceLevels = active.waveform();
      }, 120);
      if (held && this.holdFinishRequested) this.finishHeldVoiceCapture(this.holdEndOutcome);
    }).catch((e: Error) => {
      if (navigation === this.navigation) {
        this.voiceStarting = false;
        this.error = e.message;
        if (held) this.resetHoldState();
      }
    });
  }

  private finishVoiceCapture(): void {
    const recorder = this.voiceRecorder;
    if (recorder === undefined || this.voiceFinishing) return;
    this.voiceRecording = false;
    this.voiceFinishing = true;
    this.clearVoiceMeter();
    const navigation = this.navigation;
    const revision = this.voiceCaptureRevision;
    this.voiceRecorder = undefined;
    recorder.finish().then((recording: VoiceRecording | undefined) => {
      this.voiceFinishing = false;
      if (navigation !== this.navigation || revision !== this.voiceCaptureRevision) {
        if (recording !== undefined) VoiceNoteFiles.discard(recording.send.localPath);
        return;
      }
      if (recording === undefined) {
        this.error = this.zh ? '录音太短，请再试一次。' : 'That recording was too short. Try again.';
        return;
      }
      this.pendingVoice = recording.send;
      this.voiceTranscript = recording.text;
      const spoken = recording.text.trim();
      if (spoken.length > 0) {
        const base = this.voiceCaptureBase;
        this.updateDraft(base.trim().length === 0 ? spoken : `${base}${base.endsWith(' ') ? '' : ' '}${spoken}`);
      }
      this.voiceElapsedMs = recording.send.durationMs;
      this.voiceLevels = recording.send.waveform;
    }).catch((e: Error) => {
      this.voiceFinishing = false;
      this.error = e.message;
    });
  }

  private finishHeldVoiceCapture(outcome: HoldToTalkOutcome): void {
    this.holdFinishRequested = false;
    if (outcome === HoldToTalkOutcome.Cancel || outcome === HoldToTalkOutcome.TooShort) {
      this.stopVoiceCapture(true);
      return;
    }
    const recorder = this.voiceRecorder;
    if (recorder === undefined || this.voiceFinishing) {
      this.resetHoldState();
      return;
    }
    this.voiceRecording = false;
    this.voiceFinishing = true;
    this.clearVoiceMeter();
    const navigation = this.navigation;
    const revision = this.voiceCaptureRevision;
    const base = this.voiceCaptureBase;
    const fromMic = this.voiceCaptureFromMic;
    this.voiceRecorder = undefined;
    recorder.finish().then((recording: VoiceRecording | undefined) => {
      this.voiceFinishing = false;
      if (navigation !== this.navigation || revision !== this.voiceCaptureRevision) {
        if (recording !== undefined) VoiceNoteFiles.discard(recording.send.localPath);
        return;
      }
      if (recording === undefined) {
        this.error = this.resourceText($r('app.string.chat_hold_too_short'), 'That recording was too short. Try again.');
        this.resetHoldState();
        return;
      }
      const spoken = recording.text.trim();
      this.voiceTranscript = recording.text;
      this.voiceElapsedMs = recording.send.durationMs;
      this.voiceLevels = recording.send.waveform;
      if (spoken.length === 0) {
        VoiceNoteFiles.discard(recording.send.localPath);
        this.resetHoldState();
        return;
      }
      if (outcome === HoldToTalkOutcome.Edit) {
        VoiceNoteFiles.discard(recording.send.localPath);
        this.updateDraft(this.draftWithTranscript(base, spoken));
        this.resetHoldState();
        return;
      }
      if (outcome === HoldToTalkOutcome.Polish) {
        VoiceNoteFiles.discard(recording.send.localPath);
        this.holdPolishing = true;
        this.polishHeldTranscript(spoken, base, navigation, revision);
        return;
      }
      if (fromMic && base.trim().length > 0) {
        // With text already in the field, the phone clients' floating mic
        // hold adds words for review; it does not send the draft.
        VoiceNoteFiles.discard(recording.send.localPath);
        this.updateDraft(this.draftWithTranscript(base, spoken));
        this.resetHoldState();
        return;
      }
      const sendVoice = this.personalMode && base.trim().length === 0 &&
        this.pendingImage === undefined && this.pendingSharedFiles.length === 0 && this.editingId.length === 0;
      if (sendVoice) {
        this.pendingVoice = recording.send;
      } else {
        VoiceNoteFiles.discard(recording.send.localPath);
      }
      this.updateDraft(this.draftWithTranscript(base, spoken));
      this.resetHoldState();
      this.send();
    }).catch((e: Error) => {
      if (navigation === this.navigation && revision === this.voiceCaptureRevision) {
        this.voiceFinishing = false;
        this.error = e.message;
        this.resetHoldState();
      }
    });
  }

  private async polishHeldTranscript(words: string, base: string, navigation: number, revision: number): Promise<void> {
    const host = this.voiceHost;
    let polished: string | undefined = undefined;
    if (host?.polishDictation !== undefined) {
      let timeout = -1;
      try {
        const request = host.polishDictation(words).catch((): string | undefined => undefined);
        const expired = new Promise<string | undefined>((resolve: (value: string | undefined) => void) => {
          timeout = setTimeout(() => { resolve(undefined); }, 20000);
        });
        polished = await Promise.race([request, expired]);
      } finally {
        if (timeout !== -1) clearTimeout(timeout);
      }
    }
    if (navigation !== this.navigation || revision !== this.voiceCaptureRevision || !this.holdPolishing) return;
    const cleaned = polished?.trim() ?? '';
    this.updateDraft(this.draftWithTranscript(base, cleaned.length > 0 ? cleaned : words));
    if (cleaned.length === 0) {
      this.error = this.resourceText($r('app.string.chat_hold_polish_failed'),
        'Could not polish speech. The original words were added.');
    }
    this.resetHoldState();
  }

  private draftWithTranscript(base: string, words: string): string {
    if (base.trim().length === 0) return words;
    return `${base}${base.endsWith(' ') ? '' : ' '}${words}`;
  }

  private resetHoldState(): void {
    if (this.holdTimer !== -1) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
    this.holdTouchDown = false;
    this.holdTouchId = -1;
    this.holdActive = false;
    this.holdAim = HoldToTalkAim.None;
    this.holdFinishRequested = false;
    this.holdPolishing = false;
    this.voiceCaptureIsHold = false;
    this.voiceCaptureFromMic = false;
    this.holdAimCoyote.reset();
    this.holdCancelFrame = undefined;
    this.holdEditFrame = undefined;
    this.holdPolishFrame = undefined;
    this.holdArcFrame = undefined;
  }

  private stopVoiceCapture(discard: boolean): void {
    this.voiceCaptureRevision += 1;
    if (this.voiceStarting) {
      this.voiceStarting = false;
    }
    this.voiceRecording = false;
    this.voiceFinishing = false;
    this.clearVoiceMeter();
    const recorder = this.voiceRecorder;
    this.voiceRecorder = undefined;
    if (recorder !== undefined) {
      recorder.cancel().catch(() => {});
    }
    if (discard) {
      this.voiceTranscript = '';
      this.voiceElapsedMs = 0;
      this.voiceLevels = [];
    }
    this.resetHoldState();
  }

  private clearVoiceMeter(): void {
    if (this.voiceMeterTimer !== -1) {
      clearInterval(this.voiceMeterTimer);
      this.voiceMeterTimer = -1;
    }
  }

  private discardPendingVoice(): void {
    const voice = this.pendingVoice;
    this.pendingVoice = undefined;
    if (voice !== undefined) VoiceNoteFiles.discard(voice.localPath);
    this.voiceTranscript = '';
    this.voiceElapsedMs = 0;
    this.voiceLevels = [];
  }

  /**
   * Reads only assistant messages added since this thread's last send,
   * matching iOS/Android `VoiceOut.turnEnded`. The settle window also covers
   * the host sending the last message row just after turn completion.
   */
  private scheduleTrackedReplyRead(threadId: string): void {
    if (!this.replyTracker.isAwaitingReply(threadId)) return;
    this.cancelReplyReadTimer();
    const navigation = this.navigation;
    this.replyReadTimer = setTimeout(() => {
      this.replyReadTimer = -1;
      if (navigation !== this.navigation || this.currentThreadId() !== threadId || this.generating) return;
      const reply = this.replyTracker.turnEnded(threadId, this.messages);
      if (reply === undefined) return;
      this.revealReplyBaselines.delete(threadId);
      if (!SpeechPrefs.readReplies()) return;
      this.startSpeech(reply.id, reply.text);
    }, 400);
  }

  private cancelReplyReadTimer(): void {
    if (this.replyReadTimer !== -1) {
      clearTimeout(this.replyReadTimer);
      this.replyReadTimer = -1;
    }
  }

  /** Reads one message aloud; tapping again stops it. */
  private speakMessage(message: ChatMessageDto): void {
    const key = message.sendKey();
    if (this.speakingId === key) {
      this.reader.stop();
      this.speakingId = '';
      return;
    }
    this.startSpeech(key, message.text);
  }

  private startSpeech(key: string, text: string): void {
    this.speakingId = key;
    const context = this.getUIContext().getHostContext();
    const host = this.voiceHost;
    const voiceAudio = host?.voiceAudio === undefined ? undefined : (text: string): Promise<Uint8Array | undefined> => host.voiceAudio!(text);
    this.reader.speak(text, context as common.Context | undefined, voiceAudio, SpeechPrefs.phoneFirst()).then((ok: boolean) => {
      if (this.speakingId !== key) return;
      this.speakingId = '';
      if (!ok) {
        this.error = 'Text to speech is unavailable on this device.';
      }
    });
  }

  /** The personal messenger puts Read Aloud on the last finished text bubble. */
  private personalSpeakerPart(row: ChatMessageDto, partIndex: number): boolean {
    if (!this.personalMode || row.role !== 'assistant' || row.isHiddenRepeat || this.isLiveMessage(row) ||
      !SpeechText.hasContent(row.text)) return false;
    let lastTextIndex = -1;
    for (const entry of this.activityTimeline(row)) {
      if (entry.kind === 'text' && SpeechText.hasContent(entry.text)) lastTextIndex = entry.index;
    }
    return lastTextIndex >= 0 && lastTextIndex === partIndex;
  }

  private hiddenCompactionRow(row: ChatMessageDto): boolean {
    return row.isCompactionSummary || (row.isCompactionIndicator && this.inlinedCompactionIds.has(row.id));
  }

  /** Stops the running turn: `stop_generation` over the thread socket. */
  private stopGenerating(): void {
    const id = this.currentThreadId();
    if (id === undefined) {
      return;
    }
    const ok = this.socket?.stopGeneration(id) ?? false;
    if (!ok) {
      this.error = 'Not connected to your computer — the turn was not stopped.';
    }
  }

  /** Long press: the message's actions. */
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
    const links = this.messageLinks(message.text);
    for (const link of links) {
      const suffix = links.length > 1 ? ` · ${this.messageLinkLabel(link)}` : '';
      sheets.push({
        title: `${this.resourceText($r('app.string.chat_open_in_browser'), 'Open in Browser')}${suffix}`,
        action: () => { this.openLink(link); }
      });
      if (this.translationHost !== undefined) {
        sheets.push({
          title: `${this.resourceText($r('app.string.chat_open_on_computer'), 'Open on Computer')}${suffix}`,
          action: () => { this.openLinkOnComputer(link); }
        });
      }
      sheets.push({
        title: `${this.resourceText($r('app.string.chat_copy_link'), 'Copy Link')}${suffix}`,
        action: () => {
          const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, link);
          pasteboard.getSystemPasteboard().setData(data).catch(() => { Logger.warn('could not copy the link'); });
        }
      });
    }
    sheets.push({
      title: 'Reply',
      action: () => {
        this.beginReply(message);
      }
    });
    if (message.text.trim().length > 0 && (message.role === 'user' || message.role === 'assistant')) {
      sheets.push({
        title: this.zh ? '选择引用内容' : 'Select Text to Quote',
        action: () => { this.openQuoteSelection(message); }
      });
    }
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
    if (message.text.length > 0) {
      sheets.push({
        title: this.resourceText($r('app.string.chat_select_text'), 'Select Text'),
        action: () => { this.selectTextMessage = message; }
      });
      sheets.push({
        title: this.resourceText($r('app.string.chat_share_text'), 'Share'),
        action: () => { this.shareText(message.text); }
      });
    }
    sheets.push({
      title: this.resourceText($r('app.string.chat_live_translation'), 'Live translation'),
      action: () => { this.translationModeShown = true; }
    });
    sheets.push({
      title: this.resourceText(
        this.speakingId === message.sendKey() ? $r('app.string.chat_stop_reading') : $r('app.string.chat_read_aloud'),
        this.speakingId === message.sendKey() ? 'Stop reading' : 'Read aloud'),
      action: () => {
        this.speakMessage(message);
      }
    });
    const quickReactions: string[] = ['👍', '❤️', '😂', '🎉', '🔥', '👀'];
    for (const emoji of quickReactions) {
      sheets.push({
        title: `${emoji}${this.hasReaction(message, emoji) ? ' ✓' : ''}`,
        action: () => { this.toggleReaction(message, emoji); }
      });
    }
    sheets.push({
      title: 'Branch from here',
      action: () => {
        const threadId = this.currentThreadId();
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

  private messageLinks(text: string): string[] {
    const pattern = /https?:\/\/[^\s<>"'`，。！？；：、（）【】《》「」『』“”‘’]+/gi;
    const found: string[] = [];
    const seen = new Set<string>();
    let match = pattern.exec(text);
    while (match !== null && found.length < 4) {
      let address = match[0];
      while (address.length > 0) {
        const last = address.charAt(address.length - 1);
        if ('.,;:!?*_~'.indexOf(last) >= 0) {
          address = address.substring(0, address.length - 1);
        } else if (last === ')' && (address.match(/\(/g)?.length ?? 0) < (address.match(/\)/g)?.length ?? 0)) {
          address = address.substring(0, address.length - 1);
        } else if (last === ']' && address.indexOf('[') < 0) {
          address = address.substring(0, address.length - 1);
        } else {
          break;
        }
      }
      const normalized = chatWebUrl(address);
      if (normalized.length > 0 && !seen.has(normalized)) {
        seen.add(normalized);
        found.push(normalized);
      }
      match = pattern.exec(text);
    }
    return found;
  }

  private messageLinkLabel(address: string): string {
    const withoutScheme = address.replace(/^https?:\/\//i, '').replace(/^www\./i, '');
    const label = withoutScheme.split(/[?#]/, 1)[0];
    return label.length > 0 ? label : withoutScheme;
  }

  private openLinkOnComputer(address: string): void {
    const host = this.translationHost;
    if (host === undefined) return;
    host.openUrlOnComputer(address).then((opened: boolean | undefined) => {
      if (opened !== true) {
        this.getUIContext().getPromptAction().showToast({
          message: this.resourceText($r('app.string.chat_open_on_computer_failed'),
            'Could not open the link on the computer.')
        });
      }
    }).catch(() => {
      this.getUIContext().getPromptAction().showToast({
        message: this.resourceText($r('app.string.chat_open_on_computer_failed'),
          'Could not open the link on the computer.')
      });
    });
  }

  private shareText(text: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined || text.length === 0) return;
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: text
      });
      new systemShare.ShareController(data).show(context, {}).catch(() => {
        this.getUIContext().getPromptAction().showToast({
          message: this.resourceText($r('app.string.chat_share_text_failed'), 'Could not share this text.')
        });
      });
    } catch (_) {
      try {
        this.getUIContext().getPromptAction().showToast({
          message: this.resourceText($r('app.string.chat_share_text_failed'), 'Could not share this text.')
        });
      } catch (_) {
      }
    }
  }

  private shareLink(address: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined || address.length === 0) return;
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.HYPERLINK,
        content: address
      });
      new systemShare.ShareController(data).show(context, {}).catch(() => {
        this.getUIContext().getPromptAction().showToast({
          message: this.resourceText($r('app.string.chat_artifact_share_failed'), 'Could not share this card.')
        });
      });
    } catch (_) {
      try {
        this.getUIContext().getPromptAction().showToast({
          message: this.resourceText($r('app.string.chat_artifact_share_failed'), 'Could not share this card.')
        });
      } catch (_) {
      }
    }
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
  /** The two clients' swipe-reply gate (`SwipeReplyMetrics.canReply`). */
  private canSwipeReply(message: ChatMessageDto): boolean {
    return SwipeReplyMetrics.canReply(
      this.currentThreadId() !== undefined || message.threadId.length > 0,
      message.id.startsWith('optimistic-'),
      this.generating && message.role === 'assistant',
      this.editingId.length > 0,
      message.role,
      message.text
    );
  }

  private beginReply(message: ChatMessageDto): void {
    const id = this.currentThreadId() ?? message.threadId;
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
    const id = this.currentThreadId();
    if (id === undefined || this.generating) {
      return;
    }
    const model = this.model.length > 0 ? this.model : this.thread?.model;
    const side = this.sideChat;
    const prepare = this.onPrepareSideTurn;
    const turn = side === undefined ? Promise.resolve(undefined) :
      (prepare === undefined ? Promise.resolve(side.turn()) : prepare(side));
    const navigation = this.navigation;
    this.sending = side !== undefined;
    turn.then((sideTurn: SideTurn | undefined) => {
      if (navigation !== this.navigation) return;
      this.sending = false;
      const sent = this.socket?.regenerate(id, model, sideTurn) ?? false;
      if (!sent) {
        this.error = 'Not connected to your computer — could not regenerate.';
        return;
      }
      this.error = '';
      this.generating = true;
    }).catch(() => {
      if (navigation !== this.navigation) return;
      this.sending = false;
      const sent = this.socket?.regenerate(id, model, side?.turn()) ?? false;
      if (!sent) {
        this.error = 'Not connected to your computer — could not regenerate.';
        return;
      }
      this.error = '';
      this.generating = true;
    });
  }

  /** Reloads the context-window usage for the open thread. */
  private loadUsage(): void {
    const id = this.currentThreadId();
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
    const id = this.currentThreadId();
    if (id === undefined || this.api === undefined) {
      this.loading = false;
      this.finishRevealTarget(false);
      return;
    }
    if (initial) {
      this.loading = true;
    }
    const navigation = this.navigation;
    const scheduledRevision = this.scheduledSendRevision;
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
            this.error = this.resourceText($r('app.string.chat_conversation_load_failed'),
              'Could not load the conversation.');
          }
          const pending = this.sideFirstSendPending;
          if (pending !== undefined && pending.threadId === id) {
            this.markDraftSendRetry(pending, this.error.length > 0 ? this.error
              : this.resourceText($r('app.string.chat_conversation_load_failed'), 'Could not load the conversation.'));
          }
          this.finishRevealTarget(false);
          return;
        }
        this.rememberSideCopies(result.activePath);
        if (!this.personalMode && scheduledRevision === this.scheduledSendRevision) {
          this.scheduledSend = result.thread?.scheduledSend;
        }
        if (ledger !== undefined && ticket !== undefined) {
          const live = this.toLedgerMessages(this.messages);
          const applied = ledger.applyFetch(ticket, live, this.toLedgerMessages(result.messages),
            result.activePath, live.map((m: ChatMessage) => m.id));
          if (applied === undefined) {
            return;
          }
          const values = this.messageValues();
          const liveTailId = result.thread?.isGenerating === true
            ? result.messages[result.messages.length - 1]?.id : undefined;
          for (const dto of result.messages) {
            const prior = values.get(dto.id);
            const newerWatermark = dto.streamEpoch.length > 0 && dto.streamEpoch === prior?.streamEpoch
              && (dto.streamSeq ?? -1) > (prior?.streamSeq ?? -1);
            if (prior === undefined || newerWatermark || ledger.snapshotIsCurrent(dto.id, ticket.requestedAt)) {
              const finished = this.generationRevision === generationRevision && result.thread?.isGenerating === false;
              this.mergeStreamSnapshot(dto, finished, this.shouldRevealAssistantSnapshot(dto, dto.id === liveTailId));
              values.set(dto.id, dto);
            }
          }
          this.setMessages(this.fromLedgerMessages(applied.messages, values));
        } else if (this.messages.length === 0) {
          this.setMessages(result.messages);
        }
        // Refreshed snapshots can include summaries generated before this client connected.
        this.scheduleToolGroupSummaries();
        if (this.generationRevision === generationRevision) {
          this.generating = result.thread?.isGenerating ?? false;
          this.syncChatPresentationTimer();
          if (!this.generating) this.ensureAutomaticTranslations();
        }
        if (initial && result.thread?.model !== undefined && result.thread.model.length > 0) {
          this.model = result.thread.model;
        }
        if (initial) {
          this.loadUsage();
        }
        this.settleSends(id, result.messages, requestedAt, requestSession, retryId);
        const currentId = this.currentThreadId();
        if ((readReply || (currentId !== undefined && this.replyTracker.isAwaitingReply(currentId))) &&
          currentId !== undefined && this.generationRevision === generationRevision && !this.generating) {
          this.scheduleTrackedReplyRead(currentId);
        }
        this.requestPin();
        this.revealTargetMessage();
        this.takeIncomingShare();
        this.trySendNotificationReply();
        const firstSideSend = this.sideFirstSendPending;
        if (firstSideSend !== undefined && firstSideSend.threadId === id && !this.loading) {
          if (retryId === firstSideSend.send.entry.id) {
            // settleSends already retried the existing optimistic send after
            // this branch snapshot. Keep its ChatSend in pendingSends, where
            // later retry/ack handling owns it.
            if (!firstSideSend.send.retry || this.sending || this.uploading) {
              this.sideFirstSendPending = undefined;
              if (this.pendingDraftSend === firstSideSend) this.pendingDraftSend = undefined;
            }
          } else {
            this.dispatchPendingDraftSend(firstSideSend, id);
          }
        }
      })
      .catch((e: Error) => {
        if (navigation !== this.navigation) {
          return;
        }
        this.loading = false;
        if (initial || retryId.length > 0) {
          this.error = e.message;
        }
        const pending = this.sideFirstSendPending;
        if (pending !== undefined && pending.threadId === id) {
          this.markDraftSendRetry(pending, this.error.length > 0 ? this.error : e.message);
        }
        this.finishRevealTarget(false);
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

  /** Scrolls to a requested message after the server snapshot is reconciled. */
  private revealTargetMessage(): void {
    const messageId = this.revealMessageId;
    if (messageId.length === 0 || this.loading || this.handledRevealMessageId === messageId) {
      return;
    }
    for (let i = 0; i < this.messages.length; i++) {
      if (this.messages[i].id === messageId || this.messages[i].sendKey() === messageId) {
        this.messageScroller.scrollToIndex(i, this.floatingEffects, ScrollAlign.CENTER);
        this.finishRevealTarget(true);
        return;
      }
    }
    this.finishRevealTarget(false);
  }

  private finishRevealTarget(found: boolean): void {
    const messageId = this.revealMessageId;
    if (messageId.length === 0 || this.handledRevealMessageId === messageId) {
      return;
    }
    this.handledRevealMessageId = messageId;
    this.onRevealMessageResult?.(messageId, found);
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

  /** Keep the model face short enough for the composer's tools row. */
  private modelButtonTitle(): string {
    const id = this.model.length > 0 ? this.model : (this.thread?.model ?? '');
    for (const model of this.models) {
      if (model.id === id) {
        return model.name;
      }
    }
    if (id.length === 0) {
      return 'Model';
    }
    const slash = id.lastIndexOf('/');
    const colon = id.lastIndexOf(':');
    const cut = Math.max(slash, colon);
    return cut >= 0 && cut + 1 < id.length ? id.substring(cut + 1) : id;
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

  private send(voiceOverride?: VoiceSend, textOverride?: string, preparedAttachments: MessageAttachment[] = []): void {
    const detached = textOverride !== undefined;
    const unsent = textOverride ?? this.draft;
    const text = unsent.trim();
    const image = detached ? undefined : this.pendingImage;
    const voice = detached ? undefined : (voiceOverride ?? this.pendingVoice);
    const sharedFiles = detached ? [] : this.pendingSharedFiles;
    const sharedAttachments: MessageAttachment[] = [];
    try {
      for (const file of sharedFiles) {
        const attachment = new MessageAttachment();
        attachment.mediaType = file.mediaType;
        attachment.filename = file.filename;
        attachment.url = sharedFileDataUrl(file);
        sharedAttachments.push(attachment);
      }
      for (const attachment of preparedAttachments) sharedAttachments.push(attachment);
    } catch (e) {
      if (!detached) this.error = this.zh ? '无法准备共享的附件。' : 'Could not prepare the shared attachments.';
      return;
    }
    const id = this.currentThreadId();
    const draftScopeId = id === undefined ? this.draftOutboxId() : undefined;
    if ((text.length === 0 && image === undefined && sharedAttachments.length === 0 && voice === undefined) ||
      this.sending || this.loading || this.personalCreating || this.sideCreating || this.voiceRecording || this.voiceFinishing) {
      return;
    }
    if (id === undefined && (draftScopeId === undefined || (this.personalMode && !this.personalReady))) return;
    if (!detached && this.sideChat === undefined && image === undefined && voice === undefined &&
      sharedAttachments.length === 0 && this.editingId.length === 0 && this.onOpenSideChat !== undefined) {
      const question = SideChat.command(text);
      if (question !== undefined && this.openSideChat(question, this.replying)) {
        this.promptOptimizer.cancel(true);
        this.promptOptimizeRevision += 1;
        this.updateDraft('');
        this.marks.cancelReply();
        this.replying = undefined;
        return;
      }
    }
    if (!detached) {
      this.promptOptimizer.cancel(true);
      this.promptOptimizeRevision += 1;
    }
    this.stopDictation();
    this.resumeFollow();

    // An edit replaces an existing message: iOS sends no optimistic id for it
    // (`ThreadModel.swift:903`). The server's `message_added` truncates the old
    // tail through the ledger's slot, so a placeholder would double the slot.
    const replacing = detached ? undefined : this.marks.editingId;
    // An edit keeps the reply the original message carried; a reply typed now
    // still wins over it (`replyTo ?? editing?.replyTo`).
    const reply = detached ? undefined : replacing !== undefined
      ? (this.marks.replying ?? this.marks.editingReply)
      : this.marks.replying;
    const model = this.model.length > 0 ? this.model : (this.thread?.model ?? this.createdPersonalThread?.model ?? '');
    let delivery: ChatSend | undefined = undefined;
    if (replacing === undefined) {
      const entry = new OutboxEntry(`optimistic-${util.generateRandomUUID()}`, text, Date.now(), model, this.effort, reply, voice);
      delivery = new ChatSend(entry);
      this.pendingSends.set(entry.id, delivery);
      if (id === undefined && draftScopeId !== undefined) {
        this.outbox.open(this.getUIContext().getHostContext(), this.draftHostId, draftScopeId);
      }
      if ((text.length > 0 || voice !== undefined) && !this.persistSends()) {
        this.pendingSends.delete(entry.id);
        this.error = this.resourceText($r('app.string.chat_outbox_save_failed'),
          'Could not save this message for delivery.');
        return;
      }
      if (voice !== undefined && this.pendingVoice !== undefined) this.pendingVoice = undefined;
    }
    if (!detached) {
      this.marks.cancelEdit();
      this.editingId = '';
      this.marks.cancelReply();
      this.replying = undefined;
      this.draftBeforeEdit = '';
    }

    // The field's history keeps what this chat sent, oldest first (Android
    // `ComposerHistory.add`). A lazy chat records against its draft id and
    // moves that box when the server thread is created.
    const historyThreadId = id ?? draftScopeId;
    if (!detached && historyThreadId !== undefined) this.openHistory();
    let historySaved = false;
    if (!detached && historyThreadId !== undefined && replacing === undefined && text.length > 0 && this.history !== undefined) {
      historySaved = true;
      this.history.add(this.activeThreadId ?? historyThreadId, text).catch(() => {
        Logger.warn('could not record composer history');
      });
    }
    if (!detached) {
      this.draft = '';
      this.pendingImage = undefined;
      this.pendingSharedFiles = [];
      this.error = '';
    }
    if (id !== undefined) {
      this.replyTracker.expectReply(id, this.messages);
      this.watchReplyText(id);
    }
    this.sending = true;

    if (replacing !== undefined && replacing.length > 0) {
      // An edit lands as a sibling of the old message: the server's row takes
      // its place, so no bubble is added now.
      const sent = id !== undefined
        ? (this.socket?.sendMessage(id, unsent.trim(), undefined, model, sharedAttachments, this.effort, replacing, reply) ?? false)
        : false;
      if (!sent) {
        // The edit has no bubble of its own: its words go back into the field,
        // still as the edit, instead of being gone (`ThreadModel.send`'s fail).
        this.sending = false;
        this.error = 'Not connected to your computer — the edit was not sent.';
        this.updateDraft(unsent);
        this.pendingImage = image;
        this.pendingSharedFiles = sharedFiles;
        this.marks.beginEdit(replacing, unsent, reply);
        this.editingId = replacing;
        this.replying = reply;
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
      return;
    }
    const send = delivery;
    if (!detached) {
      this.drafts.save('');
      this.drafts.flush();
    }
    const sendThreadId = id ?? draftScopeId ?? '';
    const optimistic = this.optimisticRow(sendThreadId, send.entry);
    if (image !== undefined || sharedAttachments.length > 0) {
      // Show the picture in the bubble at once. The local bytes have no URL
      // ArkUI can draw, so an empty url falls back to the filename chip the
      // attachment renderer already draws for any non-previewable file.
      const attachment = new MessageAttachment();
      if (image !== undefined) {
        attachment.mediaType = image.mediaType;
        attachment.filename = image.filename;
        attachment.url = '';
        optimistic.attachments = [attachment].concat(sharedAttachments);
      } else {
        optimistic.attachments = sharedAttachments;
      }
    }
    this.setMessages(this.messages.concat([optimistic]));
    this.noteSendRipple();
    this.ledger?.markLiveWrite(send.entry.id);
    this.requestPin();
    send.attachments = sharedAttachments;
    if (id === undefined) {
      const pending = new DraftSendPending(sendThreadId, send, unsent, image, sharedFiles, sharedAttachments);
      pending.historySaved = historySaved;
      this.pendingDraftSend = pending;
      if (this.sideChat !== undefined) {
        this.createSideConversation(pending);
      } else {
        this.createPersonalConversation(pending);
      }
      return;
    }
    this.dispatchSend(id, send, unsent, image, sharedFiles, sharedAttachments);
  }

  private dispatchSend(threadId: string, send: ChatSend, unsent: string, image: PickedImage | undefined,
    sharedFiles: SharedFile[], sharedAttachments: MessageAttachment[]): void {
    if (image === undefined) {
      this.sending = false;
      send.attachments = sharedAttachments;
      this.writeSend(threadId, send, true);
      return;
    }
    // Upload the picture first, then send its URL as a `file` part (same order
    // as Android's `send`: `uploadInlineImages` then `generate_response`).
    const upload = this.onUploadImage;
    if (upload === undefined) {
      this.restorePhotoDraft(send, unsent, image, sharedFiles);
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
          this.restorePhotoDraft(send, unsent, image, sharedFiles);
          return;
        }
        const attachment = new MessageAttachment();
        attachment.mediaType = uploaded.mediaType.length > 0 ? uploaded.mediaType : image.mediaType;
        attachment.url = uploaded.url;
        attachment.filename = uploaded.filename.length > 0 ? uploaded.filename : image.filename;
        send.attachments = [attachment].concat(sharedAttachments);
        this.sending = false;
        this.writeSend(threadId, send, true);
      })
      .catch(() => {
        if (navigation === this.navigation) {
          this.restorePhotoDraft(send, unsent, image, sharedFiles);
        }
      });
  }

  private moveDraftSend(pending: DraftSendPending, threadId: string): boolean {
    pending.threadId = threadId;
    const rows: ChatMessageDto[] = [];
    for (const row of this.messages) {
      if (row.id === pending.send.entry.id || row.threadId === pending.scopeId) row.threadId = threadId;
      rows.push(row);
    }
    this.setMessages(rows);
    const context = this.getUIContext().getHostContext();
    if (!ChatOutboxStore.rename(context, this.draftHostId, pending.scopeId, threadId)) return false;
    const moved = this.outbox.open(context, this.draftHostId, threadId);
    for (const entry of moved) {
      const send = this.pendingSends.get(entry.id);
      if (send !== undefined) send.entry = entry;
    }
    this.openHistory();
    this.history?.rename(pending.scopeId, threadId).catch(() => {
      Logger.warn('could not move composer history');
    });
    return true;
  }

  private recordDraftSendHistory(pending: DraftSendPending, threadId: string): void {
    if (pending.historySaved || pending.send.entry.text.trim().length === 0) return;
    this.activeThreadId = threadId;
    this.openHistory();
    const history = this.history;
    if (history === undefined) return;
    pending.historySaved = true;
    history.add(threadId, pending.send.entry.text).catch(() => {
      Logger.warn('could not record composer history');
    });
  }

  private markDraftSendRetry(pending: DraftSendPending, message: string): void {
    this.pendingDraftSend = pending;
    pending.send.retry = true;
    pending.send.attempt.session = 0;
    pending.send.attempt.checkAfter = 0;
    if (this.retrying === pending.send.entry.id) this.retrying = '';
    this.personalCreating = false;
    this.sideCreating = false;
    this.sending = false;
    this.uploading = false;
    this.error = message;
    this.persistSends();
    this.updateRetryableSends();
  }

  private dispatchPendingDraftSend(pending: DraftSendPending, threadId: string): void {
    this.recordDraftSendHistory(pending, threadId);
    pending.send.retry = false;
    this.retrying = '';
    this.pendingDraftSend = undefined;
    if (this.sideFirstSendPending === pending) this.sideFirstSendPending = undefined;
    this.updateRetryableSends();
    this.dispatchSend(threadId, pending.send, pending.text, pending.image, pending.sharedFiles, pending.sharedAttachments);
  }

  private completePersonalCreation(pending: DraftSendPending, thread: ThreadSummary): void {
    const draft = this.draft;
    this.createdPersonalThread = thread;
    this.activeThreadId = thread.id;
    if (!this.moveDraftSend(pending, thread.id)) {
      this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_outbox_save_failed'),
        'Could not save this message for delivery.'));
      return;
    }
    this.drafts.open(this.getUIContext().getHostContext(), this.draftHostId, thread.id);
    this.drafts.save(draft);
    this.onPersonalThreadCreated?.(thread);
    this.personalCreating = false;
    this.error = '';
    this.dispatchPendingDraftSend(pending, thread.id);
  }

  /** Creates the personal thread on the first send, leaving a fresh home empty. */
  private createPersonalConversation(pending: DraftSendPending): void {
    const existing = this.createdPersonalThread;
    if (pending.threadId.length > 0 && existing?.id === pending.threadId) {
      this.completePersonalCreation(pending, existing);
      return;
    }
    const create = this.onCreatePersonalThread;
    if (create === undefined || this.personalCreating) {
      this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_alma_conversation_start_failed'),
        'Could not start a conversation with Alma.'));
      return;
    }
    this.pendingDraftSend = pending;
    this.error = '';
    this.personalCreating = true;
    const navigation = this.navigation;
    create().then((thread: ThreadSummary | undefined) => {
      if (navigation !== this.navigation) {
        this.personalCreating = false;
        if (thread !== undefined && thread.id.length > 0) {
          ChatOutboxStore.rename(this.getUIContext().getHostContext(), this.draftHostId, pending.scopeId, thread.id);
        }
        return;
      }
      if (thread === undefined || thread.id.length === 0) {
        this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_alma_conversation_create_failed'),
          "Couldn't create the chat"));
        return;
      }
      this.completePersonalCreation(pending, thread);
    }).catch((e: Error) => {
      if (navigation === this.navigation) this.markDraftSendRetry(pending, e.message);
    });
  }

  private completeSideCreation(pending: DraftSendPending, thread: ThreadSummary): void {
    const draft = this.draft;
    this.createdSideThread = thread;
    this.activeThreadId = thread.id;
    if (!this.moveDraftSend(pending, thread.id)) {
      this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_outbox_save_failed'),
        'Could not save this message for delivery.'));
      return;
    }
    this.drafts.save('');
    this.drafts.flush();
    this.drafts.open(this.getUIContext().getHostContext(), this.draftHostId, thread.id);
    this.drafts.save(draft);
    this.pendingDraftSend = pending;
    this.sideFirstSendPending = pending;
    this.sideCreating = false;
    this.error = '';
    this.recordDraftSendHistory(pending, thread.id);
    this.load(false);
  }

  /** Creates a side thread only for the first send, then reloads its branch before sending. */
  private createSideConversation(pending: DraftSendPending): void {
    const existing = this.createdSideThread;
    if (pending.threadId.length > 0 && existing?.id === pending.threadId) {
      this.completeSideCreation(pending, existing);
      return;
    }
    const create = this.onCreateSideThread;
    if (create === undefined || this.sideCreating) {
      this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_side_chat_create_retry'),
        'Could not create the side chat. Try again.'));
      return;
    }
    this.pendingDraftSend = pending;
    this.error = '';
    this.sideCreating = true;
    const navigation = this.navigation;
    const draft = this.draft;
    create(pending.text).then((thread: ThreadSummary | undefined) => {
      if (navigation !== this.navigation) {
        this.sideCreating = false;
        if (thread !== undefined && thread.id.length > 0) {
          ChatOutboxStore.rename(this.getUIContext().getHostContext(), this.draftHostId, pending.scopeId, thread.id);
        }
        return;
      }
      this.sideCreating = false;
      if (thread === undefined || thread.id.length === 0) {
        this.markDraftSendRetry(pending, this.resourceText($r('app.string.chat_side_chat_create_retry'),
          'Could not create the side chat. Try again.'));
        return;
      }
      this.draft = draft;
      this.completeSideCreation(pending, thread);
    }).catch((e: Error) => {
      if (navigation === this.navigation) this.markDraftSendRetry(pending, e.message);
    });
  }

  private writeSend(threadId: string, send: ChatSend, haptic: boolean): void {
    const voice = send.entry.voice;
    if (voice !== undefined && (voice.url === undefined || voice.url.length === 0)) {
      this.uploadVoiceBeforeSend(threadId, send, voice, haptic);
      return;
    }
    this.writePreparedSend(threadId, send, haptic);
  }

  private uploadVoiceBeforeSend(threadId: string, send: ChatSend, voice: VoiceSend, haptic: boolean): void {
    const host = this.voiceHost;
    const bytes = VoiceNoteFiles.read(voice.localPath);
    if (host === undefined || bytes === undefined || bytes.length === 0) {
      this.failVoiceUpload(send, this.zh ? '无法读取语音录音，请重试。' : 'Could not read the voice recording. Try again.');
      return;
    }
    this.uploading = true;
    const navigation = this.navigation;
    const filename = voice.localPath.split('/').pop() ?? 'voice.m4a';
    const retryDelays = [500, 2000];
    const upload = async (): Promise<void> => {
      let status = 0;
      let uploaded: VoiceNote | undefined = undefined;
      for (let attempt = 0; attempt <= retryDelays.length; attempt++) {
        if (navigation !== this.navigation || this.pendingSends.get(send.entry.id) !== send) return;
        try {
          const result = await host.uploadVoiceNote(bytes, voice.mediaType, filename);
          status = result.status;
          uploaded = result.note;
          // Direct transport reports a dropped request as status 0; the relay
          // rejects on tunnel close. Both phones retry the upload on either
          // kind of tunnel drop with the same 500 ms / 2 s backoff.
          if (status === 0 && attempt < retryDelays.length) {
            await this.waitForVoiceUploadRetry(retryDelays[attempt]);
            continue;
          }
          break;
        } catch (e) {
          if (attempt < retryDelays.length && this.isVoiceTunnelDrop(e as Error)) {
            await this.waitForVoiceUploadRetry(retryDelays[attempt]);
            continue;
          }
          if (navigation === this.navigation && this.pendingSends.get(send.entry.id) === send) {
            this.failVoiceUpload(send, this.zh ? '无法将语音发到电脑，请重试。' : 'Could not send the voice message. Try again.');
          }
          return;
        }
      }
      if (navigation !== this.navigation || this.pendingSends.get(send.entry.id) !== send) return;
      this.uploading = false;
      if (status === 404) {
        if (send.entry.text.trim().length === 0) {
          this.failVoiceUpload(send, this.zh
            ? '这台电脑版本较旧，无法接收语音消息。请先说出文字或更新 Alma。'
            : 'This Alma version cannot receive voice messages. Add a transcript or update Alma.');
          return;
        }
        send.entry = new OutboxEntry(send.entry.id, send.entry.text, send.entry.at, send.entry.model,
          send.entry.effort, send.entry.reply);
        this.persistSends();
        VoiceNoteFiles.discard(voice.localPath);
        this.patchOptimisticVoice(send.entry.id, undefined);
        this.sending = false;
        this.writePreparedSend(threadId, send, haptic);
        return;
      }
      if (uploaded === undefined || uploaded.url.length === 0) {
        this.failVoiceUpload(send, this.zh ? '无法将语音发到电脑，请重试。' : 'Could not send the voice message. Try again.');
        return;
      }
      const serverVoice = new VoiceSend(voice.localPath, voice.durationMs, voice.waveform, uploaded.url, uploaded.mediaType);
      send.entry = new OutboxEntry(send.entry.id, send.entry.text, send.entry.at, send.entry.model,
        send.entry.effort, send.entry.reply, serverVoice);
      this.persistSends();
      VoiceNotePlayback.shared.seed(uploaded.url, voice.localPath);
      this.patchOptimisticVoice(send.entry.id, serverVoice.server);
      this.sending = false;
      this.writePreparedSend(threadId, send, haptic);
    };
    upload();
  }

  private waitForVoiceUploadRetry(delayMs: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => { resolve(); }, delayMs);
    });
  }

  private isVoiceTunnelDrop(error: Error): boolean {
    const message = error.message.toLowerCase();
    return message.indexOf('tunnel') >= 0 || message.indexOf('timed out') >= 0 ||
      message.indexOf('timeout') >= 0 || message.indexOf('disconnect') >= 0 ||
      message.indexOf('connection') >= 0 || message.indexOf('network') >= 0 ||
      message.indexOf('socket') >= 0 || message.indexOf('unreachable') >= 0 ||
      message.indexOf('econnreset') >= 0 || message.indexOf('econnrefused') >= 0 ||
      message.indexOf('broken pipe') >= 0;
  }

  private failVoiceUpload(send: ChatSend, message: string): void {
    this.uploading = false;
    this.sending = false;
    send.retry = true;
    send.attempt.session = 0;
    send.attempt.checkAfter = 0;
    this.error = message;
    this.persistSends();
    this.updateRetryableSends();
  }

  private writePreparedSend(threadId: string, send: ChatSend, haptic: boolean): void {
    const side = this.sideChat;
    if (side !== undefined) {
      const navigation = this.navigation;
      const prepare = this.onPrepareSideTurn;
      this.sending = true;
      const turn = prepare === undefined ? Promise.resolve(side.turn()) : prepare(side);
      turn.then((value: SideTurn) => {
        if (navigation !== this.navigation || this.pendingSends.get(send.entry.id) !== send) return;
        this.sending = false;
        this.writePreparedSendWithTurn(threadId, send, haptic, value);
      }).catch(() => {
        if (navigation !== this.navigation || this.pendingSends.get(send.entry.id) !== send) return;
        this.sending = false;
        this.writePreparedSendWithTurn(threadId, send, haptic, side.turn());
      });
      return;
    }
    this.writePreparedSendWithTurn(threadId, send, haptic, undefined);
  }

  private writePreparedSendWithTurn(threadId: string, send: ChatSend, haptic: boolean, sideTurn: SideTurn | undefined): void {
    const socket = this.socket;
    const session = socket?.currentSession() ?? 0;
    const entry = send.entry;
    if (session === 0 || socket === undefined ||
      !socket.sendMessage(threadId, entry.text, entry.id, entry.model, send.attachments, entry.effort, undefined,
        entry.reply, entry.voice?.server, sideTurn)) {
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

  /** The phones fire the wave when a new optimistic user row is accepted. */
  private noteSendRipple(): void {
    if (!this.rippleEnabled) {
      return;
    }
    this.sendRippleOriginX = this.composerTopX;
    this.sendRippleOriginY = this.composerTopY;
    this.sendRippleAt = Date.now();
    this.sendRippleTick++;
  }

  private restorePhotoDraft(send: ChatSend, unsent: string, image: PickedImage, sharedFiles: SharedFile[] = []): void {
    this.sending = false;
    this.uploading = false;
    this.error = this.zh ? '无法将照片发到电脑。' : 'Could not send the photo to your computer.';
    this.updateDraft(unsent);
    this.drafts.flush();
    this.pendingImage = image;
    this.pendingSharedFiles = sharedFiles;
    if (send.entry.voice !== undefined) this.pendingVoice = send.entry.voice;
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
    row.voice = entry.voice?.local;
    return row;
  }

  private patchOptimisticVoice(id: string, voice: VoiceNote | undefined): void {
    for (const row of this.messages) {
      if (row.id === id) {
        row.voice = voice;
        this.setMessages(this.messages.slice());
        return;
      }
    }
  }

  private restoreSends(): void {
    const retained = new Map<string, ChatSend>();
    for (const item of this.pendingSends.entries()) retained.set(item[0], item[1]);
    this.pendingSends.clear();
    this.retrying = '';
    const threadId = this.currentThreadId() ?? this.draftOutboxId() ?? '';
    const entries = this.outbox.open(this.getUIContext().getHostContext(), this.draftHostId, threadId);
    const rows: ChatMessageDto[] = [];
    for (const entry of entries) {
      let send = retained.get(entry.id);
      if (send === undefined) {
        send = new ChatSend(entry);
        send.retry = true;
      } else {
        // Keep in-memory attachments and the attempt object across a thread
        // rebind; only the durable entry is refreshed from its new scope.
        send.entry = entry;
      }
      this.pendingSends.set(entry.id, send);
      rows.push(this.optimisticRow(threadId, entry));
      this.ledger?.markLiveWrite(entry.id);
    }
    const pending = this.pendingDraftSend;
    if (pending !== undefined && (pending.scopeId === threadId || pending.threadId === threadId) &&
      !this.pendingSends.has(pending.send.entry.id)) {
      this.pendingSends.set(pending.send.entry.id, pending.send);
      rows.push(this.optimisticRow(threadId, pending.send.entry));
      this.ledger?.markLiveWrite(pending.send.entry.id);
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
    const send = this.pendingSends.get(id);
    if (this.pendingSends.delete(id)) {
      if (send?.entry.voice !== undefined && this.pendingVoice?.localPath !== send.entry.voice.localPath) {
        VoiceNoteFiles.discard(send.entry.voice.localPath);
      }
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
    const send = this.pendingSends.get(id);
    if (send === undefined) {
      this.retrying = '';
      return;
    }
    let pending = this.pendingDraftSend;
    if (pending !== undefined && pending.send.entry.id !== id) pending = undefined;
    if (pending === undefined && this.currentThreadId() === undefined) {
      const scopeId = this.draftOutboxId();
      if (scopeId === undefined) {
        this.retrying = '';
        return;
      }
      pending = new DraftSendPending(scopeId, send, send.entry.text, undefined, [], []);
      this.pendingDraftSend = pending;
    }
    if (pending !== undefined && this.currentThreadId() === undefined) {
      if (this.sideChat !== undefined) this.createSideConversation(pending);
      else this.createPersonalConversation(pending);
      return;
    }
    if (pending !== undefined && pending.threadId.length > 0 && pending.threadId === this.currentThreadId()) {
      if (this.sideFirstSendPending === pending) {
        this.load(false);
      } else if (this.sideChat !== undefined) {
        const thread = this.createdSideThread;
        if (thread !== undefined) this.completeSideCreation(pending, thread);
        else this.load(false, id);
      } else if (this.personalMode) {
        const thread = this.createdPersonalThread;
        if (thread !== undefined) this.completePersonalCreation(pending, thread);
      } else {
        this.load(false, id);
      }
      return;
    }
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
    const id = this.currentThreadId();
    if (id === undefined) {
      return;
    }
    const eventThread = event.threadId();
    if (eventThread !== undefined && eventThread !== id) {
      return;
    }
    if (event.type === 'tool_group_summary') {
      ToolGroupSummaryStore.shared.applyThreadEvent(event.type, event.raw);
      return;
    }
    if (event.type === 'thread_updated') {
      const updated = ThreadSummary.from(event.raw);
      if (updated?.id === id) {
        const next = this.personalMode ? undefined : updated.scheduledSend;
        const before = this.scheduledSend;
        const changed = (before === undefined) !== (next === undefined) ||
          (before !== undefined && next !== undefined && (before.text !== next.text || before.at !== next.at));
        if (changed) {
          this.scheduledSendRevision += 1;
          this.scheduledSend = next;
        }
      }
      return;
    }
    if (event.type === 'thread_generating') {
      const on = event.isGenerating();
      if (on !== undefined) {
        this.generationRevision += 1;
        this.generating = on;
        this.syncChatPresentationTimer();
        if (!on) this.ensureAutomaticTranslations();
      }
      return;
    }
    if (event.type === 'message_added' || event.type === 'message_updated' || event.type === 'message_streaming') {
      this.upsertFromEvent(event);
      const threadId = this.currentThreadId();
      if (threadId !== undefined) this.scheduleTrackedReplyRead(threadId);
      return;
    }
    if (event.type === 'message_delta') {
      this.applyDelta(event);
      const threadId = this.currentThreadId();
      if (threadId !== undefined) this.scheduleTrackedReplyRead(threadId);
      return;
    }
    if (event.type === 'generation_completed' || event.type === 'generation_error') {
      // The turn ended: stop the spinner. A `generation_error` also shows its
      // message, as the other clients do.
      this.generationRevision += 1;
      this.generating = false;
      this.syncChatPresentationTimer();
      this.ensureAutomaticTranslations();
      if (event.type === 'generation_completed' && event.raw['reason'] !== 'reset') {
        this.scheduleToolGroupSummaries();
        if (this.streamGaps.size > 0) {
          const threadId = this.currentThreadId();
          this.load(false, '', threadId !== undefined && this.replyTracker.isAwaitingReply(threadId));
        } else {
          const threadId = this.currentThreadId();
          if (threadId !== undefined) this.scheduleTrackedReplyRead(threadId);
        }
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
      dto.threadId = eventThreadId ?? this.currentThreadId() ?? '';
    }
    if (dto.role === 'user' && dto.optimisticId !== undefined) {
      this.acknowledgeSend(dto.optimisticId);
    }
    const values = this.messageValues();
    const alreadyVisible = values.has(id) || values.has(dto.sendKey());
    this.mergeStreamSnapshot(dto, false, this.shouldRevealAssistantSnapshot(dto,
      event.type === 'message_streaming' || (this.generating && !alreadyVisible)));

    const ledger = this.ledger;
    if (ledger === undefined) {
      // No ledger: the view cannot merge correctly, so do not pretend to.
      this.setMessages(this.messages.concat([dto]));
      this.requestPin();
      return;
    }
    const known = alreadyVisible;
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

  private mergeStreamSnapshot(row: ChatMessageDto, finished: boolean, revealFreshReply: boolean = false): void {
    let stream = this.textStreams.get(row.id);
    if (stream === undefined) {
      if (!revealFreshReply || row.role !== 'assistant') {
        this.noteStreamGap(row.id, false);
        return;
      }
      stream = new ChatTextStream();
      this.textStreams.set(row.id, stream);
      stream.seed(row.textParts, row.streamEpoch, row.streamSeq);
    }
    if (row.streamSeq !== undefined || (!finished && stream.watermark() === 0)) {
      stream.seed(row.textParts, row.streamEpoch, row.streamSeq);
    } else if (finished) {
      stream.finish(row.textParts);
    }
    this.paintStream(row, stream);
    this.noteStreamGap(row.id, stream.hasGap());
  }

  /** Mirrors MessageRow's live and awaited-reply `TextPace.watch` checks. */
  private shouldRevealAssistantSnapshot(row: ChatMessageDto, liveTail: boolean): boolean {
    if (row.role !== 'assistant') return false;
    if (liveTail) return true;
    const threadId = row.threadId.length > 0 ? row.threadId : this.currentThreadId() ?? '';
    if (threadId.length === 0 || !this.replyTracker.isAwaitingReply(threadId)) return false;
    const baseline = this.revealReplyBaselines.get(threadId);
    return baseline !== undefined && !baseline.has(row.id);
  }

  private watchReplyText(threadId: string): void {
    const baseline = new Set<string>();
    for (const row of this.messages) {
      if (row.role === 'assistant') baseline.add(row.id);
    }
    this.revealReplyBaselines.set(threadId, baseline);
    while (this.revealReplyBaselines.size > 64) {
      for (const first of this.revealReplyBaselines.keys()) {
        this.revealReplyBaselines.delete(first);
        break;
      }
    }
  }

  private paintStream(row: ChatMessageDto, stream: ChatTextStream): void {
    row.textParts = stream.textParts();
    row.streamSeq = stream.watermark();
    row.streamEpoch = stream.streamEpoch();
    const reasoning: string[] = [];
    for (const part of row.textParts) {
      if (part.reasoning) {
        reasoning.push(part.text);
      }
    }
    const previewParts: ActivityItem[] = [];
    for (const part of row.textParts) {
      if (!part.reasoning && part.text.length > 0) previewParts.push(new ActivityItem(part.index, 'text', part.text));
    }
    for (const item of row.activityItems) {
      if (item.kind === 'completion-text' && item.text.length > 0) previewParts.push(item);
    }
    row.text = previewParts.sort((a: ActivityItem, b: ActivityItem) => a.index - b.index)
      .map((item: ActivityItem) => item.text).join('\n\n');
    row.reasoning = reasoning.join('\n\n');
    const kept: ActivityItem[] = row.activityItems.filter((item: ActivityItem) =>
      item.kind === 'tool' || item.kind === 'tool-break' || item.kind === 'attachment' || item.kind === 'completion-text' || item.kind === 'break');
    const activity: ActivityItem[] = kept.slice();
    for (const part of row.textParts) {
      if (part.reasoning) {
        const previous = row.activityItems.find((item: ActivityItem) => item.kind === 'reasoning' && item.index === part.index);
        activity.push(new ActivityItem(part.index, 'reasoning', part.text, '', previous?.state ?? '', previous?.reasoningDuration));
      } else if (part.text.length > 0) {
        activity.push(new ActivityItem(part.index, 'text', part.text));
      }
    }
    row.activityItems = activity.sort((a: ActivityItem, b: ActivityItem) => a.index - b.index);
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
    this.stopChatPresentationTimer();
    if (this.streamResyncTimer !== -1) {
      clearTimeout(this.streamResyncTimer);
      this.streamResyncTimer = -1;
    }
    this.textStreams.clear();
    this.streamGaps.clear();
    this.streamResyncChecks = 0;
  }

  /**
   * Paces streamed prose at Android's 30 fps write cadence. The state change
   * is display-only: ChatTextStream and the ledger retain the complete host
   * text for reconciliation and subsequent deltas.
   */
  private syncChatPresentationTimer(): void {
    if (!this.textRevealEnabled) {
      for (const stream of this.textStreams.values()) stream.revealAll();
      this.stopChatPresentationTimer();
      return;
    }
    let pendingText = false;
    const now = Date.now();
    for (const stream of this.textStreams.values()) {
      if (stream.hasRevealBacklog() || stream.hasFadeBacklog(now)) {
        pendingText = true;
        break;
      }
    }
    if (!pendingText) {
      this.stopChatPresentationTimer();
      return;
    }
    if (this.presentationTimer !== -1) return;
    this.presentationTickAt = Date.now();
    this.presentationTimer = setInterval(() => {
      if (!this.textRevealEnabled) {
        this.syncChatPresentationTimer();
        return;
      }
      const now = Date.now();
      const elapsed = Math.max(0, Math.min(100, now - this.presentationTickAt));
      this.presentationTickAt = now;
      let changed = false;
      for (const stream of this.textStreams.values()) {
        changed = stream.advanceReveal(elapsed, now) || changed;
        if (stream.takeFirstRevealHaptic() && !this.personalMode) Haptics.medium();
        if (stream.hasFadeBacklog(now)) changed = true;
      }
      if (changed) {
        this.presentationRevision += 1;
        if (this.following) this.requestPin();
      }
      let hasMoreText = false;
      for (const stream of this.textStreams.values()) {
        if (stream.hasRevealBacklog() || stream.hasFadeBacklog(now)) {
          hasMoreText = true;
          break;
        }
      }
      if (!hasMoreText) this.stopChatPresentationTimer();
    }, 33);
  }

  private stopChatPresentationTimer(): void {
    if (this.presentationTimer !== -1) {
      clearInterval(this.presentationTimer);
      this.presentationTimer = -1;
    }
    this.presentationTickAt = 0;
  }

  private displayedAssistantText(row: ChatMessageDto, partIndex: number, text: string): string {
    if (this.presentationRevision < 0 || row.role !== 'assistant' || !this.textRevealEnabled) return text;
    return this.textStreams.get(row.id)?.textForDisplay(partIndex, text) ?? text;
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
        // A server row can claim the optimistic send key while its message id
        // changes. Carry the user's pending content across that swap, but keep
        // compaction metadata tied to the actual message id that supplied it.
        ChatView.copyParts(dto, existing, existing.id === m.id);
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

  /**
   * The message text, split into prose and code blocks: a fence renders in a
   * monospace surface so a streaming code reply stays readable.
   */
  @Builder
  private reactionChips(row: ChatMessageDto) {
    if (row.reactions.length > 0) {
      Row({ space: 5 }) {
        ForEach(row.reactions, (reaction: MessageReactionDto) => {
          Button(reaction.emoji)
            .height(28)
            .padding({ left: 8, right: 8 })
            .borderRadius(14)
            .fontSize(this.fs(Tokens.textBody))
            .backgroundColor(this.dark() ? '#2b2b31' : '#f0f0f4')
            .border({ width: 1, color: this.dark() ? Palette.borderDark : Palette.border })
            .onClick(() => { this.onReact?.(row.id, reaction.emoji, false); })
        }, (reaction: MessageReactionDto) => reaction.emoji)
      }
      .width('100%')
      .justifyContent(row.role === 'user' ? FlexAlign.End : FlexAlign.Start)
    }
  }

  private hasReaction(row: ChatMessageDto, emoji: string): boolean {
    return row.reactions.some((reaction: MessageReactionDto) => reaction.emoji === emoji);
  }

  private toggleReaction(row: ChatMessageDto, emoji: string): void {
    this.onReact?.(row.id, emoji, !this.hasReaction(row, emoji));
  }

  @Builder
  private messageBody(row: ChatMessageDto) {
    if (row.isCompactionSummary) {
      Blank().height(0)
    } else if (row.isCompactionIndicator) {
      if (!this.inlinedCompactionIds.has(row.id)) this.compactionSeam(row)
    } else {
      this.messageBodyContent(row, this.compactionsByReply.get(row.id), this.activityTimeline(row),
        this.compactionCut(row))
    }
  }

  @Builder
  private messageBodyContent(row: ChatMessageDto, compaction: ChatMessageDto | undefined,
    timeline: ActivityTimelineEntry[], cut: number | undefined) {
    Column({ space: 6 }) {
      if (row.replyTo !== undefined) {
        this.replyQuote(row.replyTo);
      }
      if (row.voice !== undefined) {
        VoiceCapsule({ note: row.voice, host: this.voiceHost, dark: this.dark(), zh: this.zh })
      }
      if (timeline.length > 0) {
        ForEach(timeline, (entry: ActivityTimelineEntry, entryIndex: number) => {
          if (entryIndex === this.compactionSeamAt(timeline, cut) && compaction !== undefined) {
            this.compactionSeam(compaction);
          }
          this.animatedTimelineEntry(row, entry, entryIndex)
        }, (entry: ActivityTimelineEntry) => `${entry.kind}:${entry.index}`)
        if (compaction !== undefined && this.compactionSeamAt(timeline, cut) < 0) this.compactionSeam(compaction)
      } else if (row.reasoning.length > 0 || row.hasTool || row.text.length > 0) {
        // Older host snapshots without indexed parts keep their existing
        // summary and code rendering path.
        if (row.reasoning.length > 0) {
          this.reasoningFallback(row)
        }
        if (row.tools.length > 0) {
          ForEach(row.tools, (tool: ToolCallPart, index: number) => {
            if (tool.toolName !== 'AttemptCompletion') this.toolCard(row.sendKey(), tool, index)
          }, (tool: ToolCallPart, index: number) => `${index}`)
        } else if (row.hasTool && row.toolName !== 'AttemptCompletion') {
          Text(`Used ${row.toolName.length > 0 ? row.toolName : 'a tool'}${row.toolState.length > 0 ? ` · ${row.toolState}` : ''}`)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .width('100%')
            .padding(8)
            .borderRadius(6)
            .backgroundColor(this.inputColor())
        }
        if (row.text.length > 0) this.messageTextPart(row, row.text, -1)
        if (compaction !== undefined) this.compactionSeam(compaction)
      } else if (compaction !== undefined) {
        this.compactionSeam(compaction)
      }
      if (row.role === 'user') this.turnFoldControl(row)
    }
    .width('100%')
  }

  @Builder
  private botIMMessage(row: ChatMessageDto, layout: BotIMRowLayout) {
    Column({ space: 3 }) {
      if (layout.stamp !== undefined) {
        Text(layout.stamp)
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ bottom: 8 })
      }
      Row() {
        if (layout.self) {
          Blank().layoutWeight(1)
        } else if (layout.room) {
          if (layout.groupHead && this.botIMAuthorName(layout).length > 0) {
            BotAvatarView({
              avatar: this.botIMAuthorAvatar(layout),
              name: this.botIMAuthorName(layout),
              color: this.botIMAuthorColor(layout),
              diameter: 24,
              dark: this.dark(),
              client: this.botsClient,
              fallbackBg: this.dark() ? Palette.pillDark : Palette.pill,
              ink: this.fg(),
              secondaryInk: this.secondary()
            })
          } else {
            Blank().width(24).height(1)
          }
          Blank().width(8).height(1)
        }
        Column({ space: 4 }) {
          if (layout.room && layout.groupHead && this.botIMAuthorName(layout).length > 0) {
            Row({ space: 6 }) {
              Text(this.botIMAuthorName(layout))
                .fontSize(this.fs(Tokens.textCaption))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.secondary())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (layout.ran !== undefined) {
                Text(layout.ran)
                  .fontSize(this.fs(Tokens.textCaption))
                  .fontColor(this.secondary())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .width('100%')
          }
          this.botIMContent(row, layout.visibleText)
        }
        .width(layout.room && !layout.self ? '76%' : '86%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius({
          topLeft: Tokens.radiusCard,
          topRight: Tokens.radiusCard,
          bottomLeft: layout.groupTail && !layout.self && layout.room ? 4 : Tokens.radiusCard,
          bottomRight: layout.groupTail && (layout.self || !layout.room) ? 4 : Tokens.radiusCard
        })
        .backgroundColor(layout.self ? this.personalBubbleColor() : this.inputColor())
        if (!layout.self) {
          Blank().layoutWeight(1)
        }
      }
      .width('100%')
      .padding({ top: layout.gap })
      ForEach(row.tools, (tool: ToolCallPart) => {
        if (tool.widgetHTML.length > 0) {
          Row() {
            if (layout.self || (layout.room && !layout.self)) Blank().layoutWeight(1)
            if (layout.room && !layout.self) Blank().width(32).height(1)
            Column() {
              this.activityToolCard(row, tool.index)
            }
            .width(layout.room && !layout.self ? '76%' : '86%')
            .padding({ top: 4 })
            if (!layout.self) Blank().layoutWeight(1)
          }
          .width('100%')
        }
      }, (tool: ToolCallPart, index: number) => `${tool.toolCallId}:${index}`)
      if (row.reactions.length > 0) this.reactionChips(row)
    }
    .width('100%')
    .alignItems(layout.self ? HorizontalAlign.End : HorizontalAlign.Start)
  }

  @Builder
  private botIMContent(row: ChatMessageDto, visibleText: string) {
    Column({ space: 6 }) {
      if (row.replyTo !== undefined) this.replyQuote(row.replyTo)
      if (row.voice !== undefined) {
        VoiceCapsule({ note: row.voice, host: this.voiceHost, dark: this.dark(), zh: this.zh })
      }
      ForEach(row.attachments, (attachment: MessageAttachment) => {
        this.activityAttachment(row, attachment.index)
      }, (attachment: MessageAttachment, index: number) => `${attachment.index}:${index}`)
      if (visibleText.length > 0) this.messageTextPart(row, visibleText, -1)
    }
    .width('100%')
  }

  private botIMAuthorName(layout: BotIMRowLayout): string {
    if (layout.authorName.length > 0) return layout.authorName;
    const author = this.roomBots.find((bot: PersonalBot) => bot.id === layout.authorId);
    return author?.name ?? '';
  }

  private botIMAuthorAvatar(layout: BotIMRowLayout): string {
    if (layout.authorAvatar.length > 0) return layout.authorAvatar;
    const author = this.roomBots.find((bot: PersonalBot) => bot.id === layout.authorId);
    return author?.avatar ?? '';
  }

  private botIMAuthorColor(layout: BotIMRowLayout): string {
    if (layout.authorColor.length > 0) return layout.authorColor;
    const author = this.roomBots.find((bot: PersonalBot) => bot.id === layout.authorId);
    return author?.color ?? '';
  }

  private compactionSeamAt(timeline: ActivityTimelineEntry[], cut: number | undefined): number {
    return cut === undefined ? -1 : timeline.findIndex((entry: ActivityTimelineEntry) => entry.index >= cut);
  }

  @Builder
  private messageTimelineEntry(row: ChatMessageDto, entry: ActivityTimelineEntry) {
    if (entry.kind === 'text') {
      this.messageTextPart(row, entry.text, entry.index);
    } else if (entry.kind === 'activity' && entry.segment !== undefined) {
      this.activitySegment(row, entry.segment);
    } else if (entry.kind === 'tool') {
      this.activityToolCard(row, entry.index);
    } else if (entry.kind === 'attachment') {
      this.activityAttachment(row, entry.index);
    }
  }

  @Builder
  private animatedTimelineEntry(row: ChatMessageDto, entry: ActivityTimelineEntry, entryIndex: number) {
    if (this.isPersonalTimelineText(row, entry) || this.hasAssistantTimelineMotion(row)) {
      ChatEntryMotion({
        motionKey: `${row.sendKey()}/entry:${entry.kind}:${entry.index}`,
        eligible: this.timelineEntryMotionEligible(row, entry, entryIndex),
        effectsEnabled: this.floatingEffects,
        personal: this.isPersonalTimelineText(row, entry),
      }) {
        this.messageTimelineEntry(row, entry)
      }
    } else {
      this.messageTimelineEntry(row, entry)
    }
  }

  private isPersonalTimelineText(row: ChatMessageDto, entry: ActivityTimelineEntry): boolean {
    return this.personalMode && row.role === 'assistant' && entry.kind === 'text';
  }

  private hasAssistantTimelineMotion(row: ChatMessageDto): boolean {
    return !this.personalMode && row.role === 'assistant';
  }

  private timelineEntryMotionEligible(row: ChatMessageDto, entry: ActivityTimelineEntry, entryIndex: number): boolean {
    const personalGroup = this.isPersonalTimelineText(row, entry);
    const timeline = this.activityTimeline(row);
    const streamingTail = this.hasAssistantTimelineMotion(row) && this.isLiveMessage(row) &&
      entryIndex === timeline.length - 1;
    const entryIsSafe = !personalGroup || this.personalEntryMotionSafe(entry);
    return entryIsSafe && (personalGroup ? this.isLiveMessage(row) : streamingTail);
  }

  private personalEntryMotionSafe(entry: ActivityTimelineEntry): boolean {
    if (entry.kind !== 'text') return false;
    return !this.markdownBlocks(entry.text).some((block: MarkdownBlock) =>
      block.kind === BlockKind.Code && block.language.trim().toLowerCase() === 'mermaid');
  }

  /** The raw part boundary for a linked mid-turn compaction; zero opens the reply. */
  private compactionCut(row: ChatMessageDto): number | undefined {
    if (this.compactionsByReply.get(row.id) === undefined) return undefined;
    const cut = row.compactedPartsBefore;
    if (cut === undefined || !Number.isInteger(cut) || cut <= 0) return 0;
    return Math.min(cut, row.wirePartCount);
  }

  private activityTimeline(row: ChatMessageDto): ActivityTimelineEntry[] {
    let items = row.activityItems;
    if (items.length === 0) {
      items = [];
      if (row.textParts.length > 0) {
        for (const part of row.textParts) {
          if (part.reasoning) {
            items.push(new ActivityItem(part.index, 'reasoning', part.text));
          } else if (part.text.length > 0) {
            items.push(new ActivityItem(part.index, 'text', part.text));
          }
        }
      } else {
        if (row.reasoning.length > 0) items.push(new ActivityItem(0, 'reasoning', row.reasoning));
        if (row.text.length > 0) items.push(new ActivityItem(LEGACY_TEXT_ACTIVITY_INDEX, 'text', row.text));
      }
      for (let i = 0; i < row.attachments.length; i++) {
        const attachment = row.attachments[i];
        items.push(new ActivityItem(attachment.index >= 0 ? attachment.index : 4000 + i, 'attachment'));
      }
      for (let i = 0; i < row.tools.length; i++) {
        const tool = row.tools[i];
        if (tool.toolName !== 'AttemptCompletion') {
          items.push(new ActivityItem(tool.index >= 0 ? tool.index : 5000 + i, 'tool', '', tool.toolName, tool.state,
            undefined, tool.toolCallId));
        }
      }
    }
    return ActivityTimeline.build(items, this.compactionCut(row));
  }

  @Builder
  private compactionSeam(message: ChatMessageDto) {
    Row({ space: 8 }) {
      Blank().layoutWeight(1).height(1).backgroundColor(this.secondary())
      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.archivebox'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor([this.secondary()])
          Text(this.resourceText($r('app.string.chat_context_compacted'), 'Context compacted'))
            .fontSize(this.fs(Tokens.textCaption))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.secondary())
          if (this.compactionDetail(message).length > 0) {
            Text(this.compactionDetail(message))
              .fontSize(this.fs(Tokens.textCaption))
              .fontColor(this.secondary())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
      }
      .backgroundColor(this.inputColor())
      .borderRadius(Tokens.radiusPill)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .enabled((message.compactionSummary ?? '').length > 0)
      .onClick(() => {
        if ((message.compactionSummary ?? '').length > 0) this.compactionSummaryMessage = message;
      })
      Blank().layoutWeight(1).height(1).backgroundColor(this.secondary())
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
  }

  private compactionDetail(message: ChatMessageDto): string {
    const bits: string[] = [];
    const count = message.compactedMessageCount;
    if (count !== undefined && count > 0) {
      if (count === 1) {
        bits.push(this.resourceText($r('app.string.chat_compaction_one_message'), '1 message'));
      } else {
        bits.push(this.resourceText($r('app.string.chat_compaction_messages'), '%d messages').replace('%d', `${count}`));
      }
    }
    const original = message.originalTokens;
    const compacted = message.compactedTokens;
    if (original !== undefined && compacted !== undefined && original > compacted) {
      bits.push(this.resourceText($r('app.string.chat_compaction_saved'), '%s saved')
        .replace('%s', this.compactionTokenCount(original - compacted)));
    }
    return bits.join(' · ');
  }

  /** 3,882,723 → "3.9M tokens"; 1,657 → "1.7K tokens". */
  private compactionTokenCount(count: number): string {
    let formatted: string;
    if (count >= 1000000) {
      formatted = (count / 1000000).toFixed(1).replace(/\.0$/, '') + 'M';
    } else if (count >= 1000) {
      formatted = (count / 1000).toFixed(1).replace(/\.0$/, '') + 'K';
    } else {
      formatted = `${count}`;
    }
    return this.resourceText($r('app.string.chat_compaction_tokens'), '%s tokens').replace('%s', formatted);
  }

  private activitySettings(row?: ChatMessageDto): ActivityFoldSettings {
    return new ActivityFoldSettings(this.hostSettings.toolCardDefaultExpand,
      this.hostSettings.autoCollapseReasoning || (row !== undefined && row.botAuthored));
  }

  private activitySegmentId(row: ChatMessageDto, segment: ActivitySegment): string {
    return `${row.sendKey()}/a${segment.index}`;
  }

  private activityChoice(id: string): boolean | undefined {
    const choice = this.activityFoldChoices.find((entry: ActivityFoldChoice) => entry.id === id);
    return choice?.open;
  }

  private setActivityChoice(id: string, open: boolean): void {
    const next = this.activityFoldChoices.filter((entry: ActivityFoldChoice) => entry.id !== id);
    next.push(new ActivityFoldChoice(id, open));
    this.activityFoldChoices = next;
  }

  private activityOpen(row: ChatMessageDto, segment: ActivitySegment): boolean {
    if (segment.waitsOnApproval) return true;
    const choice = this.activityChoice(this.activitySegmentId(row, segment));
    return choice !== undefined ? choice : this.activitySettings(row).opensRun(this.isLiveMessage(row), segment.thinkingOnly);
  }

  private toggleActivity(row: ChatMessageDto, segment: ActivitySegment): void {
    const id = this.activitySegmentId(row, segment);
    const open = !this.activityOpen(row, segment);
    this.getUIContext().animateTo({
      duration: this.floatingEffects ? 220 : 0,
      // Android Motion.spring(0.22, 1.0): unit mass, critical damping.
      curve: curves.springCurve(0, 1, 815.67, 57.12)
    }, () => {
      this.setActivityChoice(id, open);
      this.ensureAutomaticTranslations();
    });
  }

  private thoughtChoice(id: string): boolean | undefined {
    const choice = this.thoughtFoldChoices.find((entry: ActivityFoldChoice) => entry.id === id);
    return choice?.open;
  }

  private toggleThought(id: string, currentlyOpen: boolean): void {
    const next = this.thoughtFoldChoices.filter((entry: ActivityFoldChoice) => entry.id !== id);
    next.push(new ActivityFoldChoice(id, !currentlyOpen));
    this.getUIContext().animateTo({
      duration: this.floatingEffects ? 220 : 0,
      // Motion.spring(0.22, 1.0): unit mass, critical damping.
      curve: curves.springCurve(0, 1, 815.67, 57.12)
    }, () => {
      this.thoughtFoldChoices = next;
      this.ensureAutomaticTranslations();
    });
  }

  private isLiveMessage(row: ChatMessageDto): boolean {
    if (!this.generating || row.role !== 'assistant' || row.isPostedWhole || this.messages.length === 0) return false;
    return this.messages[this.messages.length - 1].sendKey() === row.sendKey();
  }

  private activityToolPosition(row: ChatMessageDto, partIndex: number): number {
    for (let i = 0; i < row.tools.length; i++) {
      if (row.tools[i].index === partIndex || (row.tools[i].index < 0 && partIndex === 5000 + i)) return i;
    }
    return -1;
  }

  private activityAttachmentPosition(row: ChatMessageDto, partIndex: number): number {
    for (let i = 0; i < row.attachments.length; i++) {
      if (row.attachments[i].index === partIndex || (row.attachments[i].index < 0 && partIndex === 4000 + i)) return i;
    }
    return -1;
  }

  private phaseSeconds(row: ChatMessageDto, phase: ActivityPhase, phases: ActivityPhase[]): number | undefined {
    if (phase.thinkingSeconds !== undefined) return phase.thinkingSeconds;
    return phases.filter((item: ActivityPhase) => item.kind === 'thinking').length === 1
      ? row.reasoningDuration : undefined;
  }

  private phaseVerb(kind: string, live: boolean, seconds?: number): string {
    if (kind === 'thinking') {
      if (live) return this.activityString($r('app.string.chat_activity_thinking'), 'Thinking');
      const thought = this.activityString($r('app.string.chat_activity_thought'), 'Thought');
      if (seconds === undefined || seconds <= 0) return thought;
      return this.activityTemplate($r('app.string.chat_activity_thought_for'), 'Thought for {duration}', this.formatReasoningDuration(seconds), 'duration');
    }
    if (kind === 'exploring') return live
      ? this.activityString($r('app.string.chat_activity_exploring'), 'Exploring')
      : this.activityString($r('app.string.chat_activity_explored'), 'Explored');
    if (kind === 'making') return live
      ? this.activityString($r('app.string.chat_activity_making'), 'Making')
      : this.activityString($r('app.string.chat_activity_made'), 'Made');
    if (kind === 'running') return live
      ? this.activityString($r('app.string.chat_activity_running'), 'Running')
      : this.activityString($r('app.string.chat_activity_ran'), 'Ran');
    if (kind === 'generic') return live
      ? this.activityString($r('app.string.chat_activity_using'), 'Using')
      : this.activityString($r('app.string.chat_activity_used'), 'Used');
    return live
      ? this.activityString($r('app.string.chat_activity_working'), 'Working')
      : this.activityString($r('app.string.chat_activity_worked'), 'Worked');
  }

  private phaseRest(phase: ActivityPhase): string {
    const count = phase.items.length;
    if (phase.kind === 'exploring') {
      const reads = phase.items.filter((item: ActivityItem) => item.toolName === 'Read').length;
      return reads === count
        ? this.activityCount(count, $r('app.string.chat_activity_file_one'), $r('app.string.chat_activity_file_many'), '1 file', '{count} files')
        : this.activityCount(count, $r('app.string.chat_activity_place_one'), $r('app.string.chat_activity_place_many'), '1 place', '{count} places');
    }
    if (phase.kind === 'making') {
      const creates = phase.items.filter((item: ActivityItem) => item.toolName === 'Write').length;
      const edits = count - creates;
      const pieces: string[] = [];
      if (creates > 0) pieces.push(this.activityCount(creates, $r('app.string.chat_activity_create_one'), $r('app.string.chat_activity_create_many'), '1 create', '{count} creates'));
      if (edits > 0) pieces.push(this.activityCount(edits, $r('app.string.chat_activity_edit_one'), $r('app.string.chat_activity_edit_many'), '1 edit', '{count} edits'));
      return pieces.join(this.activityString($r('app.string.chat_activity_separator'), ', '));
    }
    if (phase.kind === 'running') {
      return this.activityCount(count, $r('app.string.chat_activity_command_one'), $r('app.string.chat_activity_command_many'), '1 command', '{count} commands');
    }
    if (phase.kind === 'generic') {
      const name = count > 0 ? phase.items[0].toolName : '';
      const sameName = name.length > 0 && phase.items.every((item: ActivityItem) => item.toolName === name);
      const spokenName = this.activitySpokenToolName(name);
      return sameName ? (count === 1 ? spokenName : `${spokenName} ×${count}`)
        : this.activityCount(count, $r('app.string.chat_activity_step_one'), $r('app.string.chat_activity_step_many'), '1 step', '{count} steps');
    }
    return '';
  }

  private phaseLabel(phase: ActivityPhase, live: boolean, seconds?: number): string {
    const verb = this.phaseVerb(phase.kind, live, seconds);
    const rest = this.phaseRest(phase);
    return rest.length > 0 ? `${verb} ${rest}` : verb;
  }

  private activitySummary(row: ChatMessageDto, segment: ActivitySegment, live: boolean): string {
    if (segment.phases.length === 0) return '';
    if (live) {
      const phase = segment.phases[segment.phases.length - 1];
      const phaseLive = phase.kind === 'thinking' || !phase.settled;
      return this.phaseLabel(phase, phaseLive, this.phaseSeconds(row, phase, segment.phases));
    }
    if (segment.thinkingOnly) {
      const phase = segment.phases[0];
      return this.phaseLabel(phase, false, this.phaseSeconds(row, phase, segment.phases));
    }
    const summary = ToolGroupSummaryStore.shared.summary(this.activitySummaryKey(segment), this.hostSettings.language);
    if (summary !== undefined) return summary;
    return this.activityCount(segment.units, $r('app.string.chat_activity_tool_used_one'), $r('app.string.chat_activity_tool_used_many'), '1 tool used', '{count} tools used');
  }

  private activitySummaryKey(segment: ActivitySegment): string {
    const parts: ToolGroupAlmaPart[] = [];
    for (const phase of segment.phases) {
      for (const item of phase.items) {
        parts.push(new ToolGroupAlmaPart(item.kind, item.state, item.toolCallId));
      }
    }
    return ToolGroupSummaries.almaKey(new ToolGroupAlmaSegment(parts));
  }

  /** As both phone clients do, ask the paired host to summarize settled
   *  activity after a completed turn. Older hosts simply return 404. */
  private scheduleToolGroupSummaries(): void {
    const backend = this.translationHost;
    const threadId = this.currentThreadId();
    if (backend === undefined || threadId === undefined || threadId.length === 0) return;
    const messages: ToolGroupAlmaMessage[] = [];
    for (const row of this.messages) {
      const segments: ToolGroupAlmaSegment[] = [];
      // Reuse the timeline's legacy snapshot fallback here too. Those rows
      // synthesize the same ordered items for display when `activityItems`
      // are absent; summary generation must see the same settled tool runs.
      for (const entry of this.activityTimeline(row)) {
        if (entry.kind !== 'activity' || entry.segment === undefined) continue;
        const segment = entry.segment;
        const parts: ToolGroupAlmaPart[] = [];
        for (const phase of segment.phases) {
          for (const item of phase.items) {
            parts.push(new ToolGroupAlmaPart(item.kind, item.state, item.toolCallId));
          }
        }
        segments.push(new ToolGroupAlmaSegment(parts));
      }
      messages.push(new ToolGroupAlmaMessage(row.id, row.role, segments));
    }
    void ToolGroupSummaryStore.shared.resolveAlma(backend, threadId, messages);
  }

  private formatReasoningDuration(seconds: number): string {
    if (seconds < 60) return `${Math.round(seconds)}s`;
    return `${Math.floor(seconds / 60)}m ${Math.floor(seconds % 60)}s`;
  }

  private activitySpokenToolName(name: string): string {
    if (/\s/.test(name)) return name.substring(0, 160).trim().replace(/\s+/g, ' ');
    return name.replace(/[_-]+/g, ' ');
  }

  private activityCount(count: number, one: Resource, many: Resource, oneFallback: string, manyFallback: string): string {
    const fallback = count === 1 ? oneFallback : manyFallback;
    return this.activityTemplate(count === 1 ? one : many, fallback, `${count}`, 'count');
  }

  private activityTemplate(resource: Resource, fallback: string, value: string, key: string): string {
    return this.activityString(resource, fallback).replace(`{${key}}`, value);
  }

  private activityString(resource: Resource, fallback: string): string {
    try {
      return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
    } catch (_) {
      return fallback;
    }
  }

  private activityIcon(kind: string): string {
    if (kind === 'thinking') return '◉';
    if (kind === 'exploring') return '⌕';
    if (kind === 'making') return '✎';
    if (kind === 'running') return '›_';
    return '⚙';
  }

  private activitySegmentOpen(row: ChatMessageDto, segment: ActivitySegment): boolean {
    return this.activityOpen(row, segment);
  }
  private activitySegmentAllThinking(segment: ActivitySegment): boolean { return segment.thinkingOnly; }
  private activityPhaseLive(segmentLive: boolean, segment: ActivitySegment, phaseIndex: number): boolean {
    return segmentLive && phaseIndex === segment.phases.length - 1;
  }
  private activityThoughtId(row: ChatMessageDto, segment: ActivitySegment, phase: ActivityPhase): string {
    return `${this.activitySegmentId(row, segment)}#${phase.id}`;
  }
  private activityThoughtOpen(row: ChatMessageDto, segment: ActivitySegment, phase: ActivityPhase): boolean {
    const foldThoughts = this.activitySettings(row).foldsThinkingPhases(segment.thinkingOnly);
    const choice = this.thoughtChoice(this.activityThoughtId(row, segment, phase));
    return !foldThoughts || (choice !== undefined && choice);
  }
  private activityThought(row: ChatMessageDto, segment: ActivitySegment, phase: ActivityPhase): string {
    return phase.items.map((item: ActivityItem) => item.text)
      .filter((text: string) => text.length > 0).join('\n\n');
  }

  @Builder
  private activitySegment(row: ChatMessageDto, segment: ActivitySegment) {
    // The phone clients mark only the final grouped part live, while holding
    // every activity rail open until the assistant message finishes. Earlier
    // activity groups in the same streamed message therefore keep their past
    // tense summary and do not carry the live avatar treatment.
    Row({ space: 8 }) {
      Row({ space: this.activityStacked(segment) ? -7 : 0 }) {
        if (this.activityHiddenCount(segment) > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Text(`+${this.activityHiddenCount(segment)}`)
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.secondary())
              .maxLines(1)
              .padding({ left: 7, right: 14 })
              .height(24)
              .borderRadius(12)
              .backgroundColor(this.activityChipColor())
              .border({ width: 1, color: this.activityHairlineColor() })
          }
          .height(28)
          .borderRadius(14)
          .backgroundColor(this.activityPageColor())
        }
        ForEach(this.activityVisiblePhases(segment), (phase: ActivityPhase, index: number) => {
          Stack({ alignContent: Alignment.Center }) {
            Text(this.activityIcon(phase.kind))
              .fontSize(11)
              .fontColor(this.activityPhaseAlive(this.activitySegmentLive(row, segment), segment, index) ? this.fg() : this.secondary())
              .width(24)
              .height(24)
              .textAlign(TextAlign.Center)
              .borderRadius(12)
              .backgroundColor(this.activityPhaseAlive(this.activitySegmentLive(row, segment), segment, index)
                ? (this.dark() ? '#2d2d33' : '#e9e9ee') : this.activityChipColor())
              .border({ width: 1, color: this.activityPhaseAlive(this.activitySegmentLive(row, segment), segment, index)
                ? this.secondary() : this.activityHairlineColor() })
          }
          .width(this.activityStacked(segment) ? 28 : 24)
          .height(this.activityStacked(segment) ? 28 : 24)
          .borderRadius(this.activityStacked(segment) ? 14 : 12)
          .backgroundColor(this.activityPageColor())
        }, (phase: ActivityPhase) => `${phase.id}`)
      }
      // Read the revision here so a generated or pushed summary invalidates this header.
      if (this.summaryRevision >= 0) {
        ActivitySummaryText({
          text: this.activitySummary(row, segment, this.activitySegmentLive(row, segment)),
          active: this.activitySegmentLive(row, segment) && this.floatingEffects,
          baseColor: this.fg(),
          highlightColor: this.dark() ? '#ffffffff' : '#66666d',
          fontSize: this.fs(Tokens.textBody)
        })
      }
      Text(this.activitySegmentOpen(row, segment) ? '⌄' : '›')
        .fontSize(14)
        .fontColor(this.secondary())
    }
    .width('100%')
    .height(34)
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4 })
    .accessibilityText(this.activitySegmentOpen(row, segment)
      ? this.activityString($r('app.string.chat_activity_collapse'), 'Collapse activity')
      : this.activityString($r('app.string.chat_activity_expand'), 'Expand activity'))
    .onClick(() => { this.toggleActivity(row, segment); })
    if (this.activitySegmentOpen(row, segment)) {
      Row() {
        Rect()
          .width(1)
          .layoutWeight(0)
          .fill(this.dark() ? Palette.borderDark : Palette.border)
        Column({ space: 4 }) {
          ForEach(segment.phases, (phase: ActivityPhase, phaseIndex: number) => {
            if (phase.kind === 'thinking') {
              if (this.activitySettings(row).foldsThinkingPhases(this.activitySegmentAllThinking(segment))) {
                Row({ space: 6 }) {
                  Text(this.phaseLabel(phase, this.activityPhaseLive(this.activitySegmentLive(row, segment), segment, phaseIndex),
                    this.phaseSeconds(row, phase, segment.phases)))
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                    .layoutWeight(1)
                  Text(this.activityThoughtOpen(row, segment, phase) ? '⌄' : '›').fontSize(12).fontColor(this.secondary())
                }
                .width('100%')
                .height(30)
                .onClick(() => { this.toggleThought(this.activityThoughtId(row, segment, phase),
                  this.activityThoughtOpen(row, segment, phase)); })
              } else if (!this.activitySegmentAllThinking(segment) &&
                !this.activityPhaseLive(this.activitySegmentLive(row, segment), segment, phaseIndex)) {
                Text(this.phaseLabel(phase, false, this.phaseSeconds(row, phase, segment.phases)))
                  .fontSize(this.fs(Tokens.textCaption))
                  .fontColor(this.secondary())
                  .width('100%')
              }
              if (this.activityThoughtOpen(row, segment, phase) &&
                this.activityThought(row, segment, phase).length > 0) {
                this.activityThoughtParagraph(this.activityThought(row, segment, phase))
              }
            } else {
              ForEach(phase.items, (item: ActivityItem) => {
                this.activityToolCard(row, item.index)
              }, (item: ActivityItem) => `${item.index}`)
            }
          }, (phase: ActivityPhase) => `${phase.id}`)
        }
        .layoutWeight(1)
        .padding({ left: 12, top: 4, bottom: 4 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
  }

  private activityHiddenCount(segment: ActivitySegment): number {
    return Math.max(0, segment.phases.length - 8);
  }

  private activityVisiblePhases(segment: ActivitySegment): ActivityPhase[] {
    return segment.phases.slice(this.activityHiddenCount(segment));
  }

  private activityStacked(segment: ActivitySegment): boolean {
    return segment.phases.length > 1;
  }

  private activitySegmentLive(row: ChatMessageDto, segment: ActivitySegment): boolean {
    if (!this.isLiveMessage(row)) return false;
    const timeline = this.activityTimeline(row);
    if (timeline.length === 0) return false;
    const last = timeline[timeline.length - 1];
    return last.kind === 'activity' && last.segment !== undefined && last.segment.index === segment.index;
  }

  private activityPhaseAlive(segmentLive: boolean, segment: ActivitySegment, index: number): boolean {
    return segmentLive && index === this.activityVisiblePhases(segment).length - 1;
  }

  private activityPageColor(): string {
    return this.dark() ? Palette.backgroundDark : Palette.background;
  }

  private activityChipColor(): string {
    return this.dark() ? '#36363d' : '#ffffff';
  }

  private activityHairlineColor(): string {
    return this.dark() ? Palette.borderDark : Palette.border;
  }

  private activityAttachmentAt(row: ChatMessageDto, partIndex: number): MessageAttachment | undefined {
    const position = this.activityAttachmentPosition(row, partIndex);
    return position >= 0 && position < row.attachments.length ? row.attachments[position] : undefined;
  }

  private activityPictureAt(row: ChatMessageDto, partIndex: number): ChatPicture | undefined {
    const position = this.activityAttachmentPosition(row, partIndex);
    return position >= 0 && position < row.attachments.length ? ChatPictures.at(row.attachments, position) : undefined;
  }

  private activityAttachmentPositionFor(row: ChatMessageDto, partIndex: number): number {
    return this.activityAttachmentPosition(row, partIndex);
  }

  /** Chat rows request the same screen-height server preview as both phones;
   *  the full-screen viewer still uses onLoadImage for the original. */
  private loadChatRowImage(src: string): Promise<Uint8Array | undefined> {
    const fallback = this.onLoadImage;
    const host = this.translationHost;
    const tall = this.screenHeightPixels();
    if (host === undefined || tall <= 0) {
      return fallback === undefined ? Promise.resolve(undefined) : fallback(src);
    }
    return host.chatImageData(src, tall).then(async (bytes: Uint8Array | undefined) => {
      if (bytes !== undefined && bytes.length > 0) return bytes;
      return fallback === undefined ? undefined : await fallback(src);
    }).catch(async () => fallback === undefined ? undefined : await fallback(src));
  }

  @Builder
  private activityAttachment(row: ChatMessageDto, partIndex: number) {
    if (this.activityAttachmentAt(row, partIndex) !== undefined) {
      if (this.activityPictureAt(row, partIndex) !== undefined &&
        this.activityPictureAt(row, partIndex)!.url.length > 0) {
        RemoteImage({
          src: this.activityPictureAt(row, partIndex)!.url,
          loadImage: (src: string) => this.loadChatRowImage(src),
          onTap: () => { this.openImage(row, this.activityAttachmentPositionFor(row, partIndex)); }
        })
      } else if (this.isVideoAttachment(this.activityAttachmentAt(row, partIndex)!) &&
        this.activityAttachmentAt(row, partIndex)!.url.length > 0) {
        ChatVideoCard({
          filename: this.activityAttachmentAt(row, partIndex)!.filename,
          dark: this.dark(),
          zh: this.zh,
          onTap: () => {
            this.openVideo(this.activityAttachmentAt(row, partIndex)!.url,
              this.activityAttachmentAt(row, partIndex)!.filename);
          }
        })
      } else if (this.activityAttachmentAt(row, partIndex)!.url.length > 0) {
        ChatFileCard({
          filename: this.activityAttachmentAt(row, partIndex)!.filename,
          mediaType: this.activityAttachmentAt(row, partIndex)!.mediaType,
          dark: this.dark(),
          zh: this.zh,
          onTap: () => {
            this.openFile(this.activityAttachmentAt(row, partIndex)!.url,
              this.activityAttachmentAt(row, partIndex)!.filename,
              this.activityAttachmentAt(row, partIndex)!.mediaType);
          }
        })
      } else {
        Text(this.attachmentName(this.activityAttachmentAt(row, partIndex)!))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
          .width('100%')
          .padding(8)
          .borderRadius(6)
          .backgroundColor(this.inputColor())
      }
    }
  }

  private attachmentName(attachment: MessageAttachment): string {
    return attachment.filename.length > 0 ? attachment.filename
      : (attachment.mediaType.length > 0 ? attachment.mediaType : 'file');
  }

  @Builder
  private activityToolCard(row: ChatMessageDto, partIndex: number) {
    if (this.activityToolPosition(row, partIndex) >= 0 &&
      this.activityToolPosition(row, partIndex) < row.tools.length) {
      if (row.tools[this.activityToolPosition(row, partIndex)].widgetHTML.length > 0) {
        ChatArtifactCard({
          tool: row.tools[this.activityToolPosition(row, partIndex)],
          api: this.translationHost,
          dark: this.dark(),
          onShareUrl: (address: string) => { this.shareLink(address); },
          onShareFailure: () => {
            this.getUIContext().getPromptAction().showToast({
              message: this.resourceText($r('app.string.chat_artifact_share_failed'), 'Could not share this card.')
            });
          }
        })
      } else {
        this.toolCard(row.sendKey(), row.tools[this.activityToolPosition(row, partIndex)],
          this.activityToolPosition(row, partIndex))
      }
    }
  }

  private turnFoldOpen(row: ChatMessageDto): boolean {
    return TurnFold.anyOpen(this.turnSegments(row), this.activityFoldChoices, this.activitySettings());
  }

  private turnFoldLabel(row: ChatMessageDto): string {
    return this.turnFoldOpen(row)
      ? this.activityString($r('app.string.chat_activity_collapse_all'), 'Collapse all')
      : this.activityString($r('app.string.chat_activity_expand_all'), 'Expand all');
  }

  @Builder
  private turnFoldControl(row: ChatMessageDto) {
    if (TurnFold.shows(this.turnSegments(row))) {
      Row({ space: 4 }) {
        Text(this.turnFoldOpen(row) ? '⌄⌃' : '⌃⌄')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.secondary())
        Text(this.turnFoldLabel(row))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
      }
      .height(34)
      .padding({ left: 8, right: 8 })
      .alignSelf(ItemAlign.End)
      .accessibilityText(this.turnFoldLabel(row))
      .onClick(() => {
        this.activityFoldChoices = TurnFold.toggled(this.turnSegments(row), this.activityFoldChoices,
          this.activitySettings());
        Haptics.selection();
      })
    }
  }

  private turnSegments(userRow: ChatMessageDto): TurnFoldSegment[] {
    const at = this.messages.findIndex((row: ChatMessageDto) => row.sendKey() === userRow.sendKey());
    if (at < 0) return [];
    const segments: TurnFoldSegment[] = [];
    for (let i = at + 1; i < this.messages.length; i++) {
      const row = this.messages[i];
      if (row.role === 'user') break;
      if (row.role !== 'assistant') continue;
      const live = !row.botAuthored && this.isLiveMessage(row);
      for (const entry of this.activityTimeline(row)) {
        if (entry.kind === 'activity' && entry.segment !== undefined) {
          segments.push(new TurnFoldSegment(this.activitySegmentId(row, entry.segment), entry.segment, live,
            row.botAuthored));
        }
      }
    }
    return segments;
  }

  @Builder
  private reasoningFallback(row: ChatMessageDto) {
    Text(`Thinking: ${row.reasoning}`)
      .fontSize(this.fs(Tokens.textCaption))
      .fontColor(this.secondary())
      .width('100%')
      .padding({ left: 8, top: 4, bottom: 4 })
      .border({ width: { left: 2 }, color: this.secondary() })
  }

  private displayedMessageTextPart(row: ChatMessageDto, text: string, partIndex: number): string {
    return this.displayedAssistantText(row, partIndex, text);
  }

  private isLiveFinalAt(row: ChatMessageDto, partIndex: number, blockIndex: number, text: string): boolean {
    return this.isLiveFinalBlock(row, partIndex, blockIndex, this.markdownBlocks(text).length);
  }

  @Builder
  private messageTextPart(row: ChatMessageDto, text: string, partIndex: number) {
    if (this.displayedMessageTextPart(row, text, partIndex).length > 0) {
      if (this.personalSpeakerPart(row, partIndex)) {
        Column({ space: 1 }) {
          this.messageTextBlocks(row, this.displayedMessageTextPart(row, text, partIndex), partIndex)
          Row() {
            Blank().layoutWeight(1)
            IconButton({
              icon: this.speakingId === row.sendKey() ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.speaker_wave_2'),
              iconSize: 15,
              diameter: 28,
              tint: this.speakingId === row.sendKey() ? this.accent() : this.secondary(),
              dark: this.dark(),
              label: this.resourceText(
                this.speakingId === row.sendKey() ? $r('app.string.chat_stop_reading') : $r('app.string.chat_read_aloud'),
                this.speakingId === row.sendKey() ? 'Stop reading' : 'Read aloud'),
              onTap: () => { this.speakMessage(row); }
            })
          }
          .width('100%')
          .height(28)
        }
        .width('100%')
      } else {
        this.messageTextBlocks(row, this.displayedMessageTextPart(row, text, partIndex), partIndex)
      }
    }
  }

  @Builder
  private messageTextBlocks(row: ChatMessageDto, displayed: string, partIndex: number) {
    ForEach(this.markdownBlocks(displayed), (block: MarkdownBlock, blockIndex: number) => {
      if (block.kind === BlockKind.Code) {
        if (block.language.trim().toLowerCase() === 'mermaid' &&
          !this.isLiveFinalAt(row, partIndex, blockIndex, displayed)) {
          ChatMermaidView({ code: block.text, dark: this.dark() })
        } else {
          Column({ space: 4 }) {
            if (block.language.length > 0) {
              Text(block.language)
                .fontSize(10)
                .fontColor(this.secondary())
                .width('100%')
            }
            this.streamedCodeText(block.text, this.fg(), row, partIndex,
              this.markdownBlockOffsetAt(displayed, blockIndex))
          }
          .width('100%')
          .padding(10)
          .borderRadius(8)
          .backgroundColor(this.inputColor())
        }
      } else if (block.kind === BlockKind.Math) {
        if (!this.isLiveFinalAt(row, partIndex, blockIndex, displayed)) {
          ChatMathView({ latex: block.text, color: this.fg(), dark: this.dark() })
        } else {
          Text(block.text)
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
            .fontFamily('monospace')
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(this.inputColor())
        }
      } else if (block.kind === BlockKind.Details) {
        this.detailsBlock(row.sendKey(), block, row, partIndex, this.markdownBlockOffsetAt(displayed, blockIndex))
      } else if (block.kind === BlockKind.Footnotes) {
        this.footnotesBlock(block.text, row, partIndex, displayed)
      } else if (block.kind === BlockKind.Table) {
        this.tableView(block.text)
      } else if (block.kind === BlockKind.Prose && row.role === 'assistant') {
        this.assistantProse(block, this.isLiveFinalAt(row, partIndex, blockIndex, displayed), row, partIndex,
          this.markdownBlockOffsetAt(displayed, blockIndex))
      } else if (block.kind === BlockKind.List) {
        Column({ space: 2 }) {
          ForEach(block.text.split('\n'), (item: string, index: number) => {
            Row() {
              Text(this.listMarker(item))
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.secondary())
                .width(20)
              Column() {
                this.inlineLine(this.listItemText(item), Tokens.textBody, this.fg(), FontWeight.Normal, row, partIndex,
                  this.markdownBlockOffsetAt(displayed, blockIndex) + this.lineStart(block.text, index) +
                    item.length - this.listItemText(item).length)
              }
              .layoutWeight(1)
            }
            .width('100%')
          }, (item: string, index: number) => `${index}`)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      } else {
        this.proseLines(block.text)
      }
    }, (block: MarkdownBlock) => `${partIndex}:${block.id}:${block.kind}:${block.language}:${block.summary}:${block.text}`)
  }

  private markdownBlockOffsetAt(text: string, blockIndex: number): number {
    const blocks = this.markdownBlocks(text);
    return this.markdownBlockOffsets(text, blocks)[blockIndex] ?? -1;
  }

  private listItemText(item: string): string {
    return item.replace(/^\s*(?:[-*+]|\d+[.)])\s+/, '');
  }

  private markdownBlockOffsets(text: string, blocks: MarkdownBlock[]): number[] {
    const offsets: number[] = [];
    let cursor = 0;
    for (const block of blocks) {
      const found = text.indexOf(block.text, cursor);
      const offset = found >= 0 ? found : cursor;
      offsets.push(offset);
      cursor = offset + block.text.length;
    }
    return offsets;
  }

  private lineStart(text: string, lineIndex: number): number {
    let offset = 0;
    for (let i = 0; i < lineIndex; i++) {
      const newline = text.indexOf('\n', offset);
      if (newline < 0) return text.length;
      offset = newline + 1;
    }
    return offset;
  }

  private markdownBlocks(text: string): MarkdownBlock[] {
    return MarkdownSplitter.split(text);
  }

  private isLiveFinalBlock(row: ChatMessageDto, partIndex: number, blockIndex: number, blockCount: number): boolean {
    const lastMessage = this.messages.length > 0 ? this.messages[this.messages.length - 1] : undefined;
    if (!this.generating || row.isPostedWhole || lastMessage === undefined || lastMessage.sendKey() !== row.sendKey() || blockIndex !== blockCount - 1) return false;
    if (partIndex < 0) return true;
    let lastTextIndex = -1;
    for (const part of row.textParts) {
      if (!part.reasoning && part.text.length > 0) lastTextIndex = part.index;
    }
    for (const item of row.activityItems) {
      if (item.kind === 'completion-text' && item.text.length > 0) lastTextIndex = item.index;
    }
    if (lastTextIndex < 0 && row.text.length > 0 && row.textParts.length === 0 && row.activityItems.length === 0) {
      return partIndex === LEGACY_TEXT_ACTIVITY_INDEX;
    }
    return partIndex === lastTextIndex;
  }

  private translationValue(block: MarkdownBlock): string | undefined {
    return LiveTranslation.value(this.draftHostId, this.translationSource, this.translationTarget, block.text);
  }

  private translationEligible(block: MarkdownBlock): boolean {
    return this.translationSource !== this.translationTarget && LiveTranslation.worthTranslating(block.text) &&
      !LiveTranslation.isSkipped(this.draftHostId, this.translationSource, this.translationTarget, block.text);
  }

  /** Runs outside Builder code when a completed history snapshot is installed. */
  private ensureAutomaticTranslations(): void {
    const mode = SettingsStore.liveTranslationModeKey();
    if (this.translationHost === undefined ||
      (mode !== LiveTranslationMode.Translation && mode !== LiveTranslationMode.Bilingual)) {
      this.cancelAllLiveThoughtTranslations();
      return;
    }
    for (const message of this.messages) {
      if (message.role !== 'assistant') continue;
      if (!this.generating) {
        for (const block of this.markdownBlocks(message.text)) {
          if (block.kind === BlockKind.Prose && this.translationEligible(block) && this.translationValue(block) === undefined) {
            this.requestTranslation(block.text);
          }
        }
      }
      this.ensureThinkingTranslations(message);
    }
  }

  /** Requests completed thinking paragraphs during a turn; the final live
   *  paragraph follows the phone clients' 1200 ms settle window. */
  private ensureThinkingTranslations(row: ChatMessageDto): void {
    const timeline = this.activityTimeline(row);
    for (const entry of timeline) {
      if (entry.kind !== 'activity' || entry.segment === undefined) continue;
      const segment = entry.segment;
      if (!this.activitySegmentOpen(row, segment)) {
        for (const phase of segment.phases) {
          if (phase.kind === 'thinking') {
            this.cancelLiveThoughtTranslation(row.id + '\n' + segment.index + '\n' + phase.id);
          }
        }
        continue;
      }
      const segmentLive = this.activitySegmentLive(row, segment);
      for (let index = 0; index < segment.phases.length; index++) {
        const phase = segment.phases[index];
        if (phase.kind !== 'thinking') continue;
        const key = row.id + '\n' + segment.index + '\n' + phase.id;
        if (this.activitySettings(row).foldsThinkingPhases(segment.thinkingOnly) &&
          !this.activityThoughtOpen(row, segment, phase)) {
          this.cancelLiveThoughtTranslation(key);
          continue;
        }
        const thought = this.activityThought(row, segment, phase);
        if (thought.length === 0) {
          this.cancelLiveThoughtTranslation(key);
          continue;
        }
        const paragraphs = LiveTranslation.paragraphs(thought);
        const phaseLive = this.generating && this.activityPhaseLive(segmentLive, segment, index);
        const settledCount = phaseLive ? Math.max(0, paragraphs.length - 1) : paragraphs.length;
        for (let paragraphIndex = 0; paragraphIndex < settledCount; paragraphIndex++) {
          const text = paragraphs[paragraphIndex];
          if (this.thoughtTranslationEligible(text) && this.thoughtTranslationValue(text) === undefined) {
            this.requestTranslation(text);
          }
        }
        if (phaseLive && paragraphs.length > 0) {
          this.settleLiveThoughtTranslation(key, row.id, segment.index, phase.id, thought);
        } else {
          this.cancelLiveThoughtTranslation(key);
        }
      }
    }
  }

  private thoughtTranslationValue(text: string): string | undefined {
    return LiveTranslation.value(this.draftHostId, this.translationSource, this.translationTarget, text);
  }

  private thoughtTranslationEligible(text: string): boolean {
    return this.translationSource !== this.translationTarget && LiveTranslation.worthTranslating(text) &&
      !LiveTranslation.isSkipped(this.draftHostId, this.translationSource, this.translationTarget, text);
  }

  private settleLiveThoughtTranslation(key: string, messageId: string, segmentIndex: number, phaseId: number,
    thought: string): void {
    const paragraphs = LiveTranslation.paragraphs(thought);
    const paragraph = paragraphs.length > 0 ? paragraphs[paragraphs.length - 1] : '';
    if (paragraph.length === 0 || !this.thoughtTranslationEligible(paragraph) ||
      this.thoughtTranslationValue(paragraph) !== undefined) {
      this.cancelLiveThoughtTranslation(key);
      return;
    }
    if (this.thoughtSettleText.get(key) === thought && this.thoughtSettleTimer.has(key)) return;
    this.cancelLiveThoughtTranslation(key);
    const threadId = this.currentThreadId();
    this.thoughtSettleText.set(key, thought);
    const timer = setTimeout(() => {
      this.thoughtSettleTimer.delete(key);
      if (this.thoughtSettleText.get(key) !== thought || threadId !== this.currentThreadId() ||
        this.currentThoughtText(messageId, segmentIndex, phaseId) !== thought) return;
      this.thoughtSettleText.delete(key);
      const latest = LiveTranslation.paragraphs(thought);
      const settled = latest.length > 0 ? latest[latest.length - 1] : '';
      if (settled.length > 0 && this.thoughtTranslationEligible(settled) && this.thoughtTranslationValue(settled) === undefined) {
        this.requestTranslation(settled);
      }
    }, 1200);
    this.thoughtSettleTimer.set(key, timer);
  }

  private currentThoughtText(messageId: string, segmentIndex: number, phaseId: number): string | undefined {
    const row = this.messages.find((message: ChatMessageDto) => message.id === messageId);
    if (row === undefined) return undefined;
    for (const entry of this.activityTimeline(row)) {
      if (entry.kind !== 'activity' || entry.segment === undefined || entry.segment.index !== segmentIndex) continue;
      for (const phase of entry.segment.phases) {
        if (phase.id === phaseId && phase.kind === 'thinking') return this.activityThought(row, entry.segment, phase);
      }
    }
    return undefined;
  }

  private cancelLiveThoughtTranslation(key: string): void {
    const timer = this.thoughtSettleTimer.get(key);
    if (timer !== undefined) clearTimeout(timer);
    this.thoughtSettleTimer.delete(key);
    this.thoughtSettleText.delete(key);
  }

  private cancelAllLiveThoughtTranslations(): void {
    const keys: string[] = [];
    for (const key of this.thoughtSettleTimer.keys()) keys.push(key);
    for (const key of keys) this.cancelLiveThoughtTranslation(key);
  }

  @Builder
  private activityThoughtParagraph(text: string) {
    if (this.translationRevision >= 0) {
      Column({ space: 6 }) {
        ForEach(LiveTranslation.paragraphs(text), (paragraph: string, index: number) => {
          this.activityThoughtBlock(paragraph)
        }, (paragraph: string, index: number) => index.toString())
      }
      .width('100%')
      .padding({ left: 4, top: 2, bottom: 5 })
    }
  }

  @Builder
  private activityThoughtBlock(text: string) {
    if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.Translation && this.thoughtTranslationValue(text) !== undefined) {
      Text(this.thoughtTranslationValue(text) as string)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .width('100%')
    } else if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.Bilingual && this.thoughtTranslationValue(text) !== undefined) {
      Column({ space: 3 }) {
        if (SettingsStore.liveTranslationEmphasizeTranslation()) {
          Text(this.thoughtTranslationValue(text) as string).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
          Text(text).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
        } else {
          Text(text).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
          Text(this.thoughtTranslationValue(text) as string).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
        }
      }
      .width('100%')
    } else {
      Text(text)
        .fontSize(this.fs(Tokens.textCaption))
        .fontColor(this.secondary())
        .width('100%')
    }
  }

  /** Assistant prose only: translation requests wait until the final streaming paragraph settles. */
  @Builder
  private assistantProse(block: MarkdownBlock, live: boolean, row: ChatMessageDto | undefined = undefined,
    partIndex: number = -1, sourceOffset: number = -1) {
    // Reading this @State makes async answers invalidate this builder.
    if (this.translationRevision >= 0) {
      Column({ space: 5 }) {
        if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.Translation && this.translationValue(block) !== undefined) {
          this.proseLines(this.translationValue(block) as string)
        } else {
          if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.Bilingual && this.translationValue(block) !== undefined && SettingsStore.liveTranslationEmphasizeTranslation()) {
            this.proseLinesTranslated(this.translationValue(block) as string)
            this.proseLinesMuted(block.text, row, partIndex, sourceOffset)
          } else {
            this.proseLines(block.text, row, partIndex, sourceOffset)
            if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.Bilingual && this.translationValue(block) !== undefined) {
              this.proseLinesTranslated(this.translationValue(block) as string)
            }
          }
          if (SettingsStore.liveTranslationModeKey() === LiveTranslationMode.OnDemand && !live && this.translationEligible(block)) {
            if (LiveTranslation.isAsked(this.draftHostId, this.translationSource, this.translationTarget, block.text) && LiveTranslation.isPending(this.draftHostId, this.translationSource, this.translationTarget, block.text)) {
              Text(this.translationLabel('chat_translating', 'Translating…'))
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.secondary())
                .padding({ top: 1, bottom: 1 })
            } else if (LiveTranslation.isAsked(this.draftHostId, this.translationSource, this.translationTarget, block.text) && this.translationValue(block) !== undefined) {
              this.proseLinesTranslated(this.translationValue(block) as string)
              Text(this.translationLabel('chat_hide_translation', 'Hide translation'))
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.secondary())
                .padding({ top: 1, bottom: 1 })
                .onClick(() => this.toggleTranslation(block.text))
            } else {
              Text(this.translationLabel('chat_translate', 'Translate'))
                .fontSize(this.fs(Tokens.textCaption))
                .fontColor(this.accent())
                .padding({ top: 1, bottom: 1 })
                .onClick(() => this.toggleTranslation(block.text))
            }
          }
        }
      }
      .width('100%')
    }
  }

  @Builder
  private proseLinesTranslated(text: string) {
    Row({ space: 8 }) {
      Column().width(2).height('100%').backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
      this.proseLines(text)
    }
    .alignItems(VerticalAlign.Top)
    .width('100%')
    .padding({ left: 2, top: 2, bottom: 2 })
  }

  @Builder
  private proseLinesMuted(text: string, row: ChatMessageDto | undefined = undefined,
    partIndex: number = -1, sourceOffset: number = -1) {
    Column({ space: 2 }) {
      ForEach(text.split('\n'), (line: string, index: number) => {
        this.inlineLine(line, Tokens.textBody, this.secondary(), FontWeight.Normal, row, partIndex,
          sourceOffset < 0 ? -1 : sourceOffset + this.lineStart(text, index))
      }, (line: string, index: number) => `${index}`)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  private requestTranslation(text: string): void {
    const host = this.translationHost;
    if (host === undefined) {
      return;
    }
    const navigation = this.navigation;
    LiveTranslation.request(this.draftHostId, host, this.translationSource, this.translationTarget, text, () => {
      if (navigation === this.navigation) {
        this.translationRevision++;
      }
    });
  }

  private toggleTranslation(text: string): void {
    const asked = LiveTranslation.toggleAsked(this.draftHostId, this.translationSource, this.translationTarget, text);
    this.translationRevision++;
    if (asked) {
      this.requestTranslation(text);
    }
  }

  private translationLabel(key: string, fallback: string): string {
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager === undefined) {
        return fallback;
      }
      if (key === 'chat_hide_translation') {
        return resourceText(manager, $r('app.string.chat_hide_translation'), '');
      }
      if (key === 'chat_translating') {
        return resourceText(manager, $r('app.string.chat_translating'), '');
      }
      return resourceText(manager, $r('app.string.chat_translate'), '');
    } catch (e) {
      return fallback;
    }
  }

  /** Prose lines with inline marks; `$…$` math shows its LaTeX monospace. */
  @Builder
  private proseLines(text: string, row: ChatMessageDto | undefined = undefined,
    partIndex: number = -1, sourceOffset: number = -1) {
    Column({ space: 2 }) {
      ForEach(text.split('\n'), (line: string, index: number) => {
        this.inlineLine(line, Tokens.textBody, this.fg(), FontWeight.Normal, row, partIndex,
          sourceOffset < 0 ? -1 : sourceOffset + this.lineStart(text, index))
      }, (line: string, index: number) => `${index}`)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /** One Text lays out the complete line, so link labels wrap with their prose. */
  @Builder
  private inlineLine(line: string, size: number, color: string, weight: FontWeight = FontWeight.Normal,
    row: ChatMessageDto | undefined = undefined, partIndex: number = -1, sourceOffset: number = -1) {
    Stack({ alignContent: Alignment.TopStart }) {
      Text() {
        ForEach(InlineMarkdown.parse(line), (span: InlineSpan) => {
          if (span.style === InlineStyle.Math) {
            this.inlineMathSpan(span, color, size, weight, row, partIndex, sourceOffset)
          } else {
            this.inlineSpanPieces(span, color, weight, row, partIndex, sourceOffset)
          }
        }, (span: InlineSpan, index: number) => `${index}`)
      }
      .fontSize(this.fs(size))
      .fontColor(color)
      .fontWeight(weight)
      .width('100%')

      if (this.pendingInlineMath(line, color, this.fs(size), row, sourceOffset).length > 0) {
        ChatMathInlineRasterizer({
          formulas: this.pendingInlineMath(line, color, this.fs(size), row, sourceOffset),
          color: color,
          fontSize: this.fs(size),
          onRaster: (latex: string, raster: ChatMathRaster): void => {
            this.inlineMathRevision += 1;
          }
        })
          .width(1)
          .height(1)
          .opacity(0)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
  }

  @Builder
  private inlineMathSpan(span: InlineSpan, color: string, size: number, weight: FontWeight,
    row: ChatMessageDto | undefined, partIndex: number, sourceOffset: number) {
    if (this.inlineMathRaster(span.text, color, this.fs(size)) !== undefined) {
      ImageSpan(this.inlineMathRaster(span.text, color, this.fs(size))?.dataUrl ?? '')
        .width(this.inlineMathRaster(span.text, color, this.fs(size))?.width ?? 0)
        .height(this.inlineMathRaster(span.text, color, this.fs(size))?.height ?? 0)
        .objectFit(ImageFit.Fill)
        .verticalAlign(ImageSpanAlignment.CENTER)
    } else {
      this.inlineSpanPieces(span, color, weight, row, partIndex, sourceOffset)
    }
  }

  private inlineMathRaster(latex: string, color: string, fontSize: number): ChatMathRaster | undefined {
    const key = ChatMathCache.key(latex, color, fontSize, false);
    const revision = this.inlineMathRevision;
    if (revision < 0) return undefined;
    return ChatMathCache.rasters.get(key);
  }

  private pendingInlineMath(line: string, color: string, fontSize: number,
    row: ChatMessageDto | undefined, sourceOffset: number): string[] {
    if (row !== undefined && row.role === 'assistant' && this.textRevealEnabled && sourceOffset >= 0) {
      const stream = this.textStreams.get(row.id);
      if (stream !== undefined && (stream.hasRevealBacklog() || stream.hasFadeBacklog(Date.now()))) return [];
    }
    const pending: string[] = [];
    for (const span of InlineMarkdown.parse(line)) {
      if (span.style !== InlineStyle.Math || ChatMathCache.looksUnclosed(span.text)) continue;
      const key = ChatMathCache.key(span.text, color, fontSize, false);
      if (this.inlineMathRaster(span.text, color, fontSize) !== undefined || ChatMathCache.failedInline.has(key)) continue;
      if (!pending.includes(span.text)) pending.push(span.text);
    }
    return pending;
  }

  @Builder
  private inlineSpanPieces(span: InlineSpan, color: string, weight: FontWeight,
    row: ChatMessageDto | undefined, partIndex: number, sourceOffset: number) {
    ForEach(this.inlineFadePieces(span, row, partIndex, sourceOffset), (piece: InlineFadePiece, pieceIndex: number) => {
      if (span.style === InlineStyle.Link && chatWebUrl(span.href).length > 0) {
        Span(this.inlinePieceText(span, piece, pieceIndex, row, partIndex, sourceOffset))
          .fontColor(this.colorWithOpacity(this.dark() ? Palette.foreground2Dark : Palette.foreground2, piece.opacity))
          .decoration({ type: TextDecorationType.Underline })
          .accessibilityText(piece.text)
          .onClick(() => { this.openLink(span.href); })
      } else {
        Span(this.inlinePieceText(span, piece, pieceIndex, row, partIndex, sourceOffset))
          .fontColor(this.colorWithOpacity(color, piece.opacity))
          .fontWeight(span.style === InlineStyle.Bold ? FontWeight.Bold : weight)
          .fontStyle(span.style === InlineStyle.Italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(span.style === InlineStyle.Code || span.style === InlineStyle.Math ? 'monospace' : '')
      }
    }, (piece: InlineFadePiece, pieceIndex: number) => `${pieceIndex}`)
  }

  private inlinePieceText(span: InlineSpan, piece: InlineFadePiece, pieceIndex: number,
    row: ChatMessageDto | undefined, partIndex: number, sourceOffset: number): string {
    if (span.style !== InlineStyle.Math) return piece.text;
    const pieces = this.inlineFadePieces(span, row, partIndex, sourceOffset);
    return `${pieceIndex === 0 ? span.mathOpen : ''}${piece.text}` +
      `${pieceIndex === pieces.length - 1 ? span.mathClose : ''}`;
  }

  private inlineFadePieces(span: InlineSpan, row: ChatMessageDto | undefined,
    partIndex: number, sourceOffset: number): InlineFadePiece[] {
    const stream = row !== undefined && row.role === 'assistant' && this.textRevealEnabled && sourceOffset >= 0
      ? this.textStreams.get(row.id) : undefined;
    if (stream === undefined || span.text.length === 0) return [new InlineFadePiece(span.text, 1)];
    const now = Date.now();
    const pieces: InlineFadePiece[] = [];
    let start = 0;
    let opacity = stream.fadeOpacity(partIndex, sourceOffset + span.sourceStart, now);
    for (let i = 1; i <= span.text.length; i++) {
      const nextOpacity = i < span.text.length
        ? stream.fadeOpacity(partIndex, sourceOffset + span.sourceStart + i, now) : -1;
      if (i === span.text.length || Math.abs(nextOpacity - opacity) > 0.0001) {
        pieces.push(new InlineFadePiece(span.text.substring(start, i), opacity));
        start = i;
        opacity = nextOpacity;
      }
    }
    return pieces;
  }

  /** ArkUI span colors accept #AARRGGBB; retain any existing alpha. */
  private colorWithOpacity(color: string, opacity: number): string {
    if (opacity >= 0.999) return color;
    const value = color.trim();
    let alpha = 1;
    let rgb = '';
    if (/^#[0-9a-fA-F]{6}$/.test(value)) {
      rgb = value.substring(1);
    } else if (/^#[0-9a-fA-F]{8}$/.test(value)) {
      alpha = parseInt(value.substring(1, 3), 16) / 255;
      rgb = value.substring(3);
    } else {
      return color;
    }
    const leading = Math.round(Math.max(0, Math.min(1, opacity * alpha)) * 255).toString(16).padStart(2, '0');
    return `#${leading}${rgb}`;
  }

  @Builder
  private streamedCodeText(text: string, color: string, row: ChatMessageDto, partIndex: number, sourceOffset: number) {
    Text() {
      ForEach(this.inlineFadePieces(new InlineSpan(text, InlineStyle.Code, '', 0), row, partIndex, sourceOffset),
        (piece: InlineFadePiece, index: number) => {
        Span(piece.text)
          .fontColor(this.colorWithOpacity(color, piece.opacity))
          .fontFamily('monospace')
      }, (piece: InlineFadePiece, index: number) => `${index}`)
    }
    .fontSize(this.fs(Tokens.textCaption))
    .fontColor(color)
    .fontFamily('monospace')
    .width('100%')
  }

  /**
   * One tool call card with expandable input/output panels. Task and Agent
   * rows open the delegated agent detail, matching both mobile clients.
   */
  @Builder
  private toolCard(messageId: string, tool: ToolCallPart, index: number) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        if (this.toolRunning(tool)) {
          ActivityBreathingDot({ active: this.floatingEffects, color: this.waitingColor() })
        }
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
        if (ChatSubagentCall.isSubagent(tool) && tool.toolCallId.length > 0 && this.sideChat === undefined) {
          this.selectedSubagentToolCallId = tool.toolCallId;
          this.subagentSheetShown = true;
        } else {
          this.toggleTool(messageId, index);
        }
      })
      if (this.toolExpanded(messageId, index)) {
        if (tool.inputText.length > 0) {
          Text(this.activityString($r('app.string.chat_subagent_input'), 'Input'))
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
          Text(this.activityString($r('app.string.chat_subagent_output'), 'Output'))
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
          Text(this.activityString($r('app.string.chat_subagent_error'), 'Error'))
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
          Text(this.activityString($r('app.string.chat_subagent_empty_payload'), 'No input or output yet.'))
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
    const name = tool.toolName.length > 0 ? tool.toolName : this.activityString($r('app.string.chat_subagent_tool'), 'Tool');
    return tool.state.length > 0 ? `${name} · ${tool.state}` : name;
  }

  private toolRunning(tool: ToolCallPart): boolean {
    return tool.state.length === 0 || tool.state === 'input-streaming' || tool.state === 'input-available';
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
  private detailsBlock(messageId: string, block: MarkdownBlock, row: ChatMessageDto,
    partIndex: number, sourceOffset: number) {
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
          this.proseLines(block.text, row, partIndex, sourceOffset)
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
  private footnotesBlock(text: string, row: ChatMessageDto, partIndex: number, sourceText: string) {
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
            this.inlineLine(this.footnoteBody(note), Tokens.textCaption, this.secondary(), FontWeight.Normal, row, partIndex,
              this.footnoteSourceOffset(sourceText, this.footnoteBody(note)))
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

  /** Maps an extracted note body back to its original definition line. */
  private footnoteSourceOffset(source: string, body: string): number {
    if (body.length === 0) return -1;
    const lines = source.split('\n');
    let offset = 0;
    for (const line of lines) {
      const definition = /^ {0,3}\[\^[^\]\s]+\]:[ \t]?/.exec(line);
      if (definition !== null) {
        const lineBody = line.substring(definition[0].length);
        if (lineBody.length > 0 && body.startsWith(lineBody)) return offset + definition[0].length;
      }
      offset += line.length + 1;
    }
    return -1;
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
  private static copyParts(target: ChatMessageDto, source: ChatMessageDto, sameMessage: boolean = true): void {
    target.createdAt = source.createdAt;
    target.botAuthored = source.botAuthored;
    target.isPostedWhole = source.isPostedWhole;
    target.replyTo = source.replyTo;
    target.voice = source.voice;
    if (sameMessage) {
      target.isCompactionSummary = source.isCompactionSummary;
      target.isCompactionIndicator = source.isCompactionIndicator;
      target.liveTurnMessageId = source.liveTurnMessageId;
      target.compactedPartsBefore = source.compactedPartsBefore;
      target.wirePartCount = source.wirePartCount;
      target.compactedMessageCount = source.compactedMessageCount;
      target.originalTokens = source.originalTokens;
      target.compactedTokens = source.compactedTokens;
      target.compactionSummary = source.compactionSummary;
    }
    target.isHiddenRepeat = source.isHiddenRepeat;
    target.hasEndResources = source.hasEndResources;
    target.reasoningDuration = source.reasoningDuration;
    target.textParts = source.textParts;
    target.streamSeq = source.streamSeq;
    target.streamEpoch = source.streamEpoch;
    target.reasoning = source.reasoning;
    target.toolName = source.toolName;
    target.hasTool = source.hasTool;
    target.toolState = source.toolState;
    target.tools = source.tools;
    target.activityItems = source.activityItems;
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

  private personalBubbleColor(): string {
    return this.dark() ? Palette.pillDark : Palette.pill;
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

/** A row-local sweep so the live Activity shimmer does not rebuild the chat. */
@Component
struct ActivitySummaryText {
  @Prop text: string = '';
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop baseColor: string = '#777777';
  @Prop highlightColor: string = '#ffffff';
  @Prop fontSize: number = 14;
  @State private phase: number = 0;
  private sweepTimer: number = -1;
  private sweepStartedAt: number = 0;

  aboutToAppear(): void {
    this.syncSweep();
  }

  aboutToDisappear(): void {
    this.stopSweep();
  }

  private onActiveChanged(): void {
    this.syncSweep();
  }

  private syncSweep(): void {
    if (!this.active || deviceInfo.sdkApiVersion < 20) {
      this.stopSweep();
      return;
    }
    if (this.sweepTimer !== -1) return;
    this.sweepStartedAt = Date.now();
    this.sweepTimer = setInterval(() => {
      if (!this.active) {
        this.stopSweep();
        return;
      }
      this.phase = ((Date.now() - this.sweepStartedAt) % 2000) / 2000;
    }, 16);
  }

  private stopSweep(): void {
    if (this.sweepTimer !== -1) {
      clearInterval(this.sweepTimer);
      this.sweepTimer = -1;
    }
    this.sweepStartedAt = 0;
    this.phase = 0;
  }

  private shader(): LinearGradientOptions | undefined {
    if (!this.active) return undefined;
    const center = -0.24 + this.phase * 1.48;
    const stop = (value: number): number => Math.max(0, Math.min(1, value));
    return {
      angle: 90,
      colors: [
        [this.baseColor, 0],
        [this.baseColor, stop(center - 0.2)],
        [this.highlightColor, stop(center - 0.045)],
        [this.highlightColor, stop(center + 0.045)],
        [this.baseColor, stop(center + 0.2)],
        [this.baseColor, 1]
      ]
    };
  }

  @Available({ minApiVersion: 'HarmonyOS 6.0.0' })
  @Builder
  private shimmerText() {
    Text(this.text)
      .fontSize(this.fontSize)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.baseColor)
      .shaderStyle(this.shader())
      .layoutWeight(1)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  @Builder
  private staticText() {
    Text(this.text)
      .fontSize(this.fontSize)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.baseColor)
      .layoutWeight(1)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  build() {
    this.staticText();
  }
}

/** Remembers entries already shown so a recycled ListItem cannot replay its motion. */
class ChatEntryMotionLedger {
  private static readonly states: Map<string, string> = new Map<string, string>();

  static claim(key: string, eligible: boolean): boolean {
    const state = ChatEntryMotionLedger.states.get(key);
    if (state === 'seen') return false;
    if (state === 'pending') return false;
    ChatEntryMotionLedger.states.set(key, eligible ? 'pending' : 'seen');
    ChatEntryMotionLedger.trim();
    return eligible;
  }

  static finish(key: string): void {
    if (ChatEntryMotionLedger.states.get(key) === 'pending') {
      ChatEntryMotionLedger.states.delete(key);
      ChatEntryMotionLedger.states.set(key, 'seen');
      ChatEntryMotionLedger.trim();
    }
  }

  private static trim(): void {
    while (ChatEntryMotionLedger.states.size > 512) {
      for (const key of ChatEntryMotionLedger.states.keys()) {
        ChatEntryMotionLedger.states.delete(key);
        break;
      }
    }
  }
}

/** A one-shot entry motion keyed by the message send and timeline entry. */
@Component
struct ChatEntryMotion {
  @Prop motionKey: string = '';
  @Prop eligible: boolean = false;
  @Prop @Watch('onEffectsChanged') effectsEnabled: boolean = true;
  @Prop personal: boolean = false;
  @BuilderParam content: () => void = this.emptyContent;

  @State private progress: number = 0;
  @State private active: boolean = false;
  private completed: boolean = false;

  aboutToAppear(): void {
    this.active = ChatEntryMotionLedger.claim(this.motionKey, this.eligible && this.effectsEnabled);
    if (!this.active) {
      this.progress = 1;
      return;
    }
    this.getUIContext().animateTo({
      duration: this.personal ? 220 : 240,
      curve: Curve.EaseOut
    }, () => {
      this.progress = 1;
      this.finish();
    });
  }

  aboutToDisappear(): void {
    this.finish();
  }

  private onEffectsChanged(): void {
    if (this.effectsEnabled || !this.active) return;
    this.active = false;
    this.progress = 1;
    this.finish();
  }

  private finish(): void {
    if (this.completed) return;
    this.completed = true;
    ChatEntryMotionLedger.finish(this.motionKey);
  }

  @Builder
  private emptyContent() {
    Blank();
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .opacity(this.active ? this.progress : 1)
    .scale({
      x: this.active && this.personal ? 0.94 + 0.06 * this.progress : 1,
      y: this.active && this.personal ? 0.94 + 0.06 * this.progress : 1
    })
    .translate({ x: 0, y: this.active && !this.personal ? (1 - this.progress) * 6 : 0 })
  }
}

/** A 6dp breathing status dot animated by ArkUI property animation. */
@Component
struct ActivityBreathingDot {
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @Prop color: string = '#ae7d53';
  @State private breathOpacity: number = 1;

  aboutToAppear(): void {
    this.syncPulse();
  }

  private onActiveChanged(): void {
    this.syncPulse();
  }

  private syncPulse(): void {
    if (!this.active) {
      this.stopPulse();
      return;
    }
    this.getUIContext().animateTo({
      duration: 900,
      curve: Curve.EaseInOut,
      iterations: -1,
      playMode: PlayMode.Alternate
    }, () => {
      this.breathOpacity = 0.35;
    });
  }

  private stopPulse(): void {
    this.getUIContext().animateTo({ duration: 0 }, () => {
      this.breathOpacity = 1;
    });
  }

  build() {
    Circle()
      .width(6)
      .height(6)
      .fill(this.color)
      .opacity(0.8 * this.breathOpacity)
  }
}

/**
 * Right-to-left swipe on one message to reply (`SwipeReply.swift` /
 * `SwipeReply.kt`): the bubble follows the finger with the rubber band, a
 * circular reply badge fades in on the trailing side, one haptic tick fires
 * when the trigger is crossed, and lifting past it replies. Left-to-right
 * drags are left to the system back gesture, vertical drags to the list.
 */
@Component
struct SwipeReplyRow {
  swipeEnabled: boolean = false;
  onReply: (() => void) | undefined = undefined;
  @BuilderParam rowContent: () => void = this.emptyRow;

  @State private pull: number = 0;
  @State private progress: number = 0;
  @State private armed: boolean = false;
  private readonly state: SwipeReplyState = new SwipeReplyState();
  private locked: boolean = false;
  private startX: number = 0;
  private rowWidth: number = 0;
  private rowHeight: number = 0;
  private touchY: number = 0;

  build() {
    Stack({ alignContent: Alignment.End }) {
      if (this.swipeEnabled && this.progress > 0) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.arrowshape_turn_up_left'))
            .fontSize(SwipeReplyMetrics.BADGE_SIZE - 10)
            .fontColor([Palette.primaryForeground])
        }
        .width(SwipeReplyMetrics.BADGE_SIZE)
        .height(SwipeReplyMetrics.BADGE_SIZE)
        .backgroundColor(this.armed ? Palette.primary : Palette.pill)
        .borderRadius(SwipeReplyMetrics.BADGE_SIZE / 2)
        .opacity(SwipeReplyMetrics.badgeAlpha(this.progress))
        .scale({ x: SwipeReplyMetrics.badgeScale(this.progress, this.armed, false),
          y: SwipeReplyMetrics.badgeScale(this.progress, this.armed, false) })
        .position({ x: SwipeReplyMetrics.badgeCenterX(this.pull, this.progress, this.rowWidth) - SwipeReplyMetrics.BADGE_SIZE / 2,
          y: Math.max(0, SwipeReplyMetrics.badgeCenterY(this.touchY, this.rowHeight) - SwipeReplyMetrics.BADGE_SIZE / 2) })
      }
      Column() {
        this.rowContent()
      }
      .width('100%')
      .translate({ x: this.pull })
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
          .onActionStart((event: GestureEvent) => { this.begin(event); })
          .onActionUpdate((event: GestureEvent) => { this.update(event); })
          .onActionEnd(() => { this.finish(); })
          .onActionCancel(() => { this.cancel(); })
      )
    }
    .width('100%')
    .onAreaChange((before: Area, after: Area) => {
      this.rowWidth = Number(after.width);
      this.rowHeight = Number(after.height);
    })
  }

  @Builder
  private emptyRow() {
    Blank();
  }

  private begin(event: GestureEvent): void {
    if (!this.swipeEnabled) {
      return;
    }
    const x = Number(event.fingerList[0]?.localX ?? 0);
    if (SwipeReplyMetrics.isInRightEdgeZone(x, this.rowWidth)) {
      this.locked = false;
      return;
    }
    this.startX = x;
    this.touchY = Number(event.fingerList[0]?.localY ?? 0);
    this.state.begin();
    this.locked = false;
    this.pull = 0;
    this.progress = 0;
    this.armed = false;
  }

  private update(event: GestureEvent): void {
    if (!this.state.active()) {
      return;
    }
    const dx = Number(event.offsetX);
    const dy = Number(event.offsetY);
    if (!this.locked) {
      const decision = SwipeReplyMetrics.evaluateLock(dx, dy);
      if (decision === SwipeLockDecision.Reject) {
        this.cancel();
        return;
      }
      if (decision !== SwipeLockDecision.LockHorizontal) {
        return;
      }
      this.locked = true;
    }
    if (this.state.update(dx)) {
      Haptics.selection();
    }
    this.pull = this.state.visualOffset();
    this.progress = this.state.progress();
    this.armed = this.state.armed();
  }

  private finish(): void {
    if (this.state.end()) {
      Haptics.light();
      this.onReply?.();
    }
    this.reset();
  }

  private cancel(): void {
    this.state.cancel();
    this.reset();
  }

  private reset(): void {
    this.locked = false;
    this.pull = 0;
    this.progress = 0;
    this.armed = false;
  }
}
