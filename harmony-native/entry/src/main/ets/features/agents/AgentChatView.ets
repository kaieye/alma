import { HerdrClient, HerdrEvent } from '../../core/networking/HerdrClient';
import { LegionClient } from '../../core/networking/LegionClient';
import { LeadOpen } from '../../core/lead/LeadModels';
import { resourceText } from '../../design/SafeText';
import { i18n } from '@kit.LocalizationKit';
import { webview } from '@kit.ArkWeb';
import { HostTransport } from '../../core/networking/HostTransport';
import { WorkspaceClient } from '../../core/networking/WorkspaceClient';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { boardColumn, PaneBoard } from '../../core/boards/BoardModels';
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import {
  AgentChatItem,
  AgentChatKind,
  AgentStatus,
  AgentStatuses,
  HerdrToolCall,
  HerdrChatAnswer,
  HerdrChatTurn,
  HerdrChatTurns,
  HerdrRecap,
  HerdrRecapAnswer,
  HerdrRecaps,
  HerdrRecapThrottle,
  HerdrQueuedMessage,
  HerdrSnapshot,
  Wire
} from '../../core/herdr/HerdrModels';
import { AgentActionError, AgentBranchResult, AgentChatQuotes, AgentPipActivity, AgentQueueBack, AgentQueueBackend,
  AgentQueueEdit, AgentRewind, AgentRewindChanges, AgentRewindInfo, AgentSendIdentity,
  AgentThinkingParagraphs } from '../../core/herdr/AgentChatActions';
import { BoardContextFold, ChatPageMerge } from '../../core/herdr/HerdrModel';
import { AgentRail } from '../../core/herdr/AgentRail';
import { ChatFollow, ChatLoad, PaneChatFeed } from '../../core/herdr/PaneFeeds';
import { AgentDockLiveTools } from '../../core/herdr/AgentDockChanges';
import { TerminalPaneView } from './TerminalPaneView';
import { AgentDockView } from './AgentDockView';
import { AgentFind, AgentFindHit, AgentFindSegment } from '../../core/herdr/AgentFind';
import { AgentFindBar } from './AgentFindBar';
import { ScheduledSend } from '../../core/chat/ScheduledSend';
import { ScheduledSendSheet, ScheduledSendStrip } from '../chat/ScheduledSendView';
import { IconButton } from '../../design/Controls';
import { RemoteImage } from '../../design/RemoteImage';
import { Palette, Tokens } from '../../design/Tokens';
import { ImagePicker } from '../../platform/ImagePicker';
import { Haptics } from '../../platform/Haptics';
import { ChatFilePicker } from '../../platform/ChatFilePicker';
import { SharedFile } from '../../platform/ShareInbox';
import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { AgentFileQuote, AgentFileQuoteKind } from '../../core/herdr/AgentFileQuote';
import { GoalLoopCommands, HerdrGoalLoop } from '../../core/herdr/GoalLoopModels';
import { SwarmPost, SwarmSnapshot } from '../../core/herdr/SwarmModels';
import { GoalLoopChip, GoalLoopPanel } from './GoalLoopView';
import { SwarmPanel, SwarmStrip } from './SwarmView';
import { floatingEffects, GlassSurface } from '../../design/Glass';
import { SettingsStore } from '../settings/SettingsStore';
import { SendRippleOverlay } from '../chat/SendRipple';
import { TouchRippleOverlay, TouchRippleSession } from '../chat/TouchRippleOverlay';
import { SpeechText } from '../../core/speech/SpeechText';
import { SpeechPrefs, SpeechReader } from '../../platform/Speech';
import { VoiceNoteHost } from '../../platform/VoiceNoteMedia';
import { ThreadSummary } from '../../core/networking/AlmaApi';
import { ReplyTo, Cite, selectedPassage } from '../../core/chat/MessageReply';
import { SideAgent, SideChat } from '../../core/chat/SideChat';
import { SideChatLaunch, SideChatReturn } from '../../core/chat/SideChatLaunch';
import { AgentChatStepGroups } from '../../core/herdr/AgentChatStepGroups';
import { HerdrSent, HerdrSentItem } from '../../core/herdr/AgentDockOutputs';
import { ToolGroupSummaries, ToolGroupSummaryStore } from '../../core/chat/ToolGroupSummaries';
import { TerminalSide } from '../../core/herdr/AgentTerminals';
import { AgentShipActions } from './AgentShipActions';
import { AgentGamesTip } from './AgentGamesTip';
import { AgentGames, GamesHint } from '../../core/herdr/AgentGames';
import { AppSettings, PromptInfo } from '../../core/settings/AppSettings';
import { AgentLaunchCommand } from '../../core/herdr/AgentLaunch';
import { LiveTranslation, LiveTranslationMode } from '../../core/chat/LiveTranslation';
import { ActivityFoldSettings } from '../../core/chat/ActivityFolding';
import { TurnRail, TurnRailMark } from '../chat/TurnRail';
import { Logger } from '../../platform/Logger';
import { RemotePushRoute } from '../../platform/DeepLink';
import { AgentSubagentSheet, AgentSubagentToolRow, AgentSubagentTray } from './AgentSubagentSheet';
import { LegionChatBar } from '../legion/LegionChatBar';
import { AgentComposerDrafts, AgentLaunchAttachmentHandoff, AgentLaunchHandoff } from '../../core/herdr/AgentLaunch';
import { ChatFileCard, ChatVideoCard } from '../chat/ChatAttachmentCards';
import { ChatLivePIP } from '../chat/ChatLivePIP';
import { ChatPipPreview } from '../../core/chat/ChatPip';
import { WorkspaceFilePreview } from '../workspace/WorkspaceFilePreview';
import { Utf8 } from '../../core/markdown/Utf8';
import { WorkspaceFileContent } from '../../core/workspace/WorkspaceFiles';
import { WorkspacePageOrigin } from '../../core/workspace/WorkspacePageOrigin';
import { chatWebUrl, openSystemBrowser } from '../chat/ChatBrowser';

const CHAT_READ_ERROR = 'Could not load the chat.';
const AGENT_WORKING_PERIOD_MS = 1600;

/** One shared 25 fps beat for every visible working mark. */
class AgentWorkingClock {
  private readonly listeners: Set<(time: number) => void> = new Set<(time: number) => void>();
  private timer: number = -1;

  subscribe(listener: (time: number) => void): () => void {
    this.listeners.add(listener);
    if (this.timer === -1) {
      this.timer = setInterval(() => {
        const time = Date.now();
        this.listeners.forEach((callback: (time: number) => void) => callback(time));
      }, 40);
    }
    return () => {
      this.listeners.delete(listener);
      if (this.listeners.size === 0 && this.timer !== -1) {
        clearInterval(this.timer);
        this.timer = -1;
      }
    };
  }
}

const agentWorkingClock = new AgentWorkingClock();

/** A file picked for the agent's prompt: uploaded, then sent as its path. */
class AgentAttachment {
  readonly id: string;
  readonly name: string;
  readonly mediaType: string;
  readonly data: Uint8Array;
  path: string = '';
  uploading: boolean = true;
  failed: boolean = false;

  constructor(name: string, mediaType: string, data: Uint8Array, id: string = '') {
    this.id = id.length > 0 ? id : `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    this.name = name;
    this.mediaType = mediaType;
    this.data = data;
  }
}

/** A local sent bubble while the paired pane writes its transcript row. */
class AgentPendingChatMessage {
  readonly item: AgentChatItem;
  readonly baseIDs: Set<string>;

  constructor(item: AgentChatItem, baseIDs: Set<string>) {
    this.item = item;
    this.baseIDs = baseIDs;
  }
}


/** Adapts HerdrClient to the queue-edit contract without relying on ArkTS structural typing. */
class AgentQueueBackendProxy implements AgentQueueBackend {
  private readonly client: HerdrClient;

  constructor(client: HerdrClient) {
    this.client = client;
  }

  takeQueue(paneID: string, idempotencyKey: string): Promise<AgentQueueBack> {
    return this.client.takeQueue(paneID, idempotencyKey);
  }
}

class AgentSentWidgetBridge {
  onMessage: ((payload: string) => void) | undefined = undefined;

  postMessage(payload: string): void {
    this.onMessage?.(payload);
  }
}

const AGENT_SENT_WIDGET_ORIGIN = 'https://alma-herdr-widget.local';

/** The phones resolve a sent widget's relative src/poster files beside it. */
function agentSentWidgetHTML(html: string, paneID: string, htmlPath: string): string {
  const slash = htmlPath.lastIndexOf('/');
  const dir = slash > 0 ? htmlPath.substring(0, slash) : '';
  const attribute = /\b(src|poster)\s*=\s*(?:"([^"]*)"|'([^']*)')/gi;
  return html.replace(attribute, (match: string, name: string, doubleValue: string, singleValue: string) => {
    const quote = doubleValue !== undefined ? '"' : "'";
    const raw = (doubleValue !== undefined ? doubleValue : singleValue).trim();
    const lower = raw.toLowerCase();
    if (raw.length === 0 || raw.startsWith('#') || raw.startsWith('//') || lower.startsWith('http://') ||
      lower.startsWith('https://') || lower.startsWith('data:') || lower.startsWith('blob:') ||
      raw.startsWith('/api/') || lower.startsWith('alma-card://')) return match;
    let ref = raw;
    if (lower.startsWith('file://')) ref = decodeURIComponent(raw.substring('file://'.length));
    if (!ref.startsWith('/') && dir.length > 0) ref = `${dir}/${ref}`;
    const route = `${AGENT_SENT_WIDGET_ORIGIN}/api/herdr/sent/${encodeURIComponent(paneID)}/${encodeURIComponent(ref)}`;
    return `${name}=${quote}${route}${quote}`;
  });
}

/** A successful `alma send widget` file rendered in its step transcript. */
@Component
struct AgentSentWidget {
  @Prop paneID: string = '';
  @Prop path: string = '';
  @Prop title: string = '';
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop herdr: HerdrClient | undefined = undefined;
  onPrompt: ((text: string) => void) | undefined = undefined;
  onOpenFile: (() => void) | undefined = undefined;

  @State private page: string = '';
  @State private failed: boolean = false;
  @State private widgetHeight: number = 120;
  private readonly controller: webview.WebviewController = new webview.WebviewController();
  private readonly schemeHandler: webview.WebSchemeHandler = new webview.WebSchemeHandler();
  private readonly bridge: AgentSentWidgetBridge = new AgentSentWidgetBridge();
  private controllerReady: boolean = false;
  private installed: boolean = false;

  aboutToAppear(): void {
    this.bridge.onMessage = (payload: string) => this.receive(payload);
    this.loadPage();
  }

  aboutToDisappear(): void {
    try {
      this.controller.deleteJavaScriptRegister('AlmaWidget');
      this.controller.loadUrl('about:blank');
    } catch (_) {}
    this.controllerReady = false;
    this.installed = false;
  }

  private async loadPage(): Promise<void> {
    const client = this.herdr;
    if (client === undefined || this.paneID.length === 0 || this.path.length === 0) {
      this.failed = true;
      return;
    }
    try {
      const page = Utf8.decode(await client.sent(this.paneID, this.path));
      if (page.trim().length === 0) {
        this.failed = true;
        return;
      }
      this.page = page;
      this.attachPage();
    } catch (_) {
      this.failed = true;
    }
  }

  private attachPage(): void {
    if (!this.controllerReady || this.installed || this.page.length === 0) return;
    this.installed = true;
    this.schemeHandler.onRequestStart((request: webview.WebSchemeHandlerRequest,
      handler: webview.WebResourceHandler): boolean => {
      const prefix = `${AGENT_SENT_WIDGET_ORIGIN}/api/herdr/sent/`;
      const address = request.getRequestUrl();
      if (!address.startsWith(prefix)) return false;
      const tail = address.substring(prefix.length).split(/[?#]/, 1)[0];
      const separator = tail.indexOf('/');
      if (separator <= 0) return false;
      let paneID = '';
      let path = '';
      try {
        paneID = decodeURIComponent(tail.substring(0, separator));
        path = decodeURIComponent(tail.substring(separator + 1));
      } catch (_) {
        return false;
      }
      const finish = (bytes: Uint8Array | undefined): void => {
        const mime = WorkspacePageOrigin.mimeType(path);
        const response = new webview.WebSchemeHandlerResponse();
        response.setStatus(bytes === undefined ? 404 : 200);
        response.setStatusText(bytes === undefined ? 'Not Found' : 'OK');
        response.setMimeType(mime);
        response.setEncoding(WorkspacePageOrigin.isTextual(mime) ? 'utf-8' : '');
        response.setHeaderByName('Access-Control-Allow-Origin', '*', true);
        handler.didReceiveResponse(response);
        const body = bytes ?? new Uint8Array(0);
        handler.didReceiveResponseBody(body.buffer.slice(body.byteOffset,
          body.byteOffset + body.byteLength) as ArrayBuffer);
        handler.didFinish();
      };
      const client = this.herdr;
      if (client === undefined || paneID !== this.paneID) {
        finish(undefined);
      } else {
        client.sent(paneID, path).then((bytes: Uint8Array) => finish(bytes)).catch(() => finish(undefined));
      }
      return true;
    });
    try {
      this.controller.setWebSchemeHandler('https', this.schemeHandler);
      this.controller.registerJavaScriptProxy(this.bridge, 'AlmaWidget', ['postMessage']);
      const listener = "window.addEventListener('message',function(e){var d=e.data;if(d&&typeof d==='object'&&typeof d.type==='string'){try{AlmaWidget.postMessage(JSON.stringify(d));}catch(err){}}});";
      const script = `<script>${listener}</script>`;
      const resolved = agentSentWidgetHTML(this.page, this.paneID, this.path);
      const document = /<\/head>/i.test(resolved)
        ? resolved.replace(/<\/head>/i, `${script}</head>`) : `${script}${resolved}`;
      this.controller.loadData(document, 'text/html', 'UTF-8', `${AGENT_SENT_WIDGET_ORIGIN}/`);
    } catch (_) {
      this.installed = false;
      this.failed = true;
    }
  }

  private receive(payload: string): void {
    const message = Wire.parseObject(payload);
    const kind = Wire.str(message, 'type') ?? '';
    if (kind === 'widget-resize') {
      const next = Wire.num(message, 'height') ?? 0;
      if (next > 0) this.widgetHeight = Math.min(4000, Math.ceil(next));
    } else if (kind === 'open-link') {
      const safe = chatWebUrl(Wire.str(message, 'url') ?? '');
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      if (safe.length > 0 && context !== undefined) openSystemBrowser(context, safe).catch(() => {});
    } else if (kind === 'send-prompt') {
      const text = Wire.str(message, 'text') ?? '';
      if (text.length > 0) {
        Haptics.light();
        this.onPrompt?.(text);
      }
    }
  }

  build() {
    if (this.failed) {
      ChatFileCard({ filename: HerdrSent.fileName(this.path), dark: this.dark, zh: this.zh,
        onTap: () => { this.onOpenFile?.(); } })
    } else if (this.page.length === 0) {
      Row() {
        LoadingProgress().width(20).height(20)
      }.width('100%').height(this.widgetHeight).justifyContent(FlexAlign.Center)
    } else {
      Web({ src: 'about:blank', controller: this.controller })
        .width('100%').height(this.widgetHeight).backgroundColor(Color.Transparent)
        .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
        .onControllerAttached(() => {
          this.controllerReady = true;
          this.attachPage();
        })
        .onLoadIntercept((event: OnLoadInterceptEvent) => {
          if (!event.data.isMainFrame()) return false;
          const address = event.data.getRequestUrl();
          if (address === 'about:blank' || address.startsWith('data:') || address.startsWith(`${AGENT_SENT_WIDGET_ORIGIN}/`)) return false;
          const safe = chatWebUrl(address);
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
          if (safe.length > 0 && context !== undefined) openSystemBrowser(context, safe).catch(() => {});
          return true;
        })
    }
  }
}

/**
 * The shared 3×3 work mark from the iOS and Android Agents homes. The
 * Gaussian light band follows their 1.6 second, seven-diagonal loop. Canvas
 * is repainted at the Android port's 25 fps Canvas cadence with a common
 * clock phase, without changing ArkUI state for every frame. When effects
 * are off, the center diagonal is drawn once and the timer is stopped.
 */
@Component
export struct AgentWorkingIndicator {
  @Prop @Watch('inputsChanged') sideLength: number = 14;
  @Prop @Watch('inputsChanged') color: string = '#777777';

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private ready: boolean = false;
  private effectsEnabled: boolean = false;
  private frameTime: number = 0;
  private clockUnsubscribe: (() => void) | undefined = undefined;
  private settingsUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.refreshEffects();
    this.settingsUnsubscribe = SettingsStore.onChange(() => this.refreshEffects());
  }

  aboutToDisappear(): void {
    this.settingsUnsubscribe?.();
    this.settingsUnsubscribe = undefined;
    this.stop();
  }

  build() {
    Canvas(this.context)
      .width(this.sideLength)
      .height(this.sideLength)
      .accessibilityText($r('app.string.chat_activity_working'))
      .onReady(() => {
        this.ready = true;
        this.canvasWidth = this.context.width;
        this.canvasHeight = this.context.height;
        this.paint();
      })
      .onAreaChange((_before: Area, after: Area) => {
        this.canvasWidth = Number(after.width);
        this.canvasHeight = Number(after.height);
        this.paint();
      })
  }

  private inputsChanged(): void {
    this.paint();
  }

  private refreshEffects(): void {
    const enabled = SettingsStore.visualEffectsEnabled() && !SettingsStore.reduceMotionEnabled();
    if (enabled === this.effectsEnabled) {
      this.paint();
      return;
    }
    this.effectsEnabled = enabled;
    if (enabled) {
      if (this.clockUnsubscribe === undefined) {
        this.clockUnsubscribe = agentWorkingClock.subscribe((time: number) => {
          this.frameTime = time;
          this.paint();
        });
      }
    } else {
      this.stop();
    }
    this.paint();
  }

  private stop(): void {
    this.clockUnsubscribe?.();
    this.clockUnsubscribe = undefined;
    this.frameTime = 0;
  }

  private paint(): void {
    if (!this.ready || this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }
    this.context.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
    const side = Math.min(this.canvasWidth, this.canvasHeight);
    const frameTime = this.frameTime || Date.now();
    const phase = this.effectsEnabled ? (frameTime % AGENT_WORKING_PERIOD_MS) / AGENT_WORKING_PERIOD_MS : 2 / 7;
    const dot = side / 6;
    const pitch = side * 3 / 8;
    const insetX = (this.canvasWidth - side) / 2 + (side - 2 * pitch - dot) / 2;
    const insetY = (this.canvasHeight - side) / 2 + (side - 2 * pitch - dot) / 2;
    const x = phase * 7;
    this.context.fillStyle = this.color;
    for (let i = 0; i < 9; i++) {
      const diagonal = Math.floor(i / 3) + i % 3;
      const distance = ((diagonal - x + 10.5) % 7) - 3.5;
      const light = Math.exp(-(distance * distance) / (2 * 0.95 * 0.95));
      const diameter = dot * (1 + 0.2 * light);
      const centerX = insetX + (i % 3) * pitch + dot / 2;
      const centerY = insetY + Math.floor(i / 3) * pitch + dot / 2;
      this.context.globalAlpha = 0.2 + 0.8 * light;
      this.context.beginPath();
      this.context.arc(centerX, centerY, diameter / 2, 0, Math.PI * 2);
      this.context.fill();
    }
    this.context.globalAlpha = 1;
  }
}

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
  /** Board card associated with this local pane, when it was opened from a card. */
  @Prop paneBoard: PaneBoard | undefined = undefined;
  /** Opens the Board that owns this pane; the caller resolves the route for the current host. */
  onOpenPaneBoard: ((paneID: string, boardID: string) => void) | undefined = undefined;
  /** Pairing scope for per-host composer drafts. */
  @Prop @Watch('onPaneChanged') draftHostId: string = '';
  @Prop @Watch('onLaunchHandoffChanged') launchHandoff: AgentLaunchHandoff | undefined = undefined;
  onLaunchHandoffConsumed: ((token: string) => void) | undefined = undefined;
  herdr: HerdrClient | undefined = undefined;
  workspaceClient: WorkspaceClient | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  legionClient: LegionClient | undefined = undefined;
  @Prop legionOpenRequest: RemotePushRoute | undefined = undefined;
  onLegionOpenRequestConsumed: ((token: string) => void) | undefined = undefined;
  onOpenLeadRef: ((open: LeadOpen) => void) | undefined = undefined;
  /** Computer voice playback, with the phone voice fallback. */
  @Prop voiceHost: VoiceNoteHost | undefined = undefined;
  agentBack: ThreadHomeBack | undefined = undefined;
  @Prop terminalNotice: TerminalNotice = TerminalNotice.none();
  @Prop showDockGit: boolean = true;
  @Prop showDockTerminal: boolean = true;
  @Prop showDockOutputs: boolean = true;
  @Prop showScheduledSend: boolean = false;
  @Prop showSideChat: boolean = false;
  @Prop sideChatReturn: SideChatReturn | undefined = undefined;
  onSideChatReturnConsumed: ((token: string) => void) | undefined = undefined;
  onOpenSideChat: ((launch: SideChatLaunch) => void) | undefined = undefined;
  /** Mirrors the optional Ship composer action in mobile Features to Show. */
  @Prop showShip: boolean = false;
  /** Mirrors the user's Goals & Loops setting from the app shell. */
  @Prop showGoals: boolean = false;
  @Prop themeMode: string = 'system';
  /** Shared host defaults for activity runs in Alma Chat and Herdr Chat. */
  @Prop hostSettings: AppSettings = new AppSettings();
  /** Latest screen frame for this pane's computer, supplied by Workspace. */
  @Prop screenPipPreview: ChatPipPreview | undefined = undefined;
  /** Latest browser frame for this pane's computer, supplied by Workspace. */
  @Prop browserPipPreview: ChatPipPreview | undefined = undefined;
  /** Opens the pane computer's Screen surface in Workspace. */
  onOpenScreenFullscreen: (() => void) | undefined = undefined;
  /** Opens the pane computer's Browser surface in Workspace. */
  onOpenBrowserWorkspace: (() => void) | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  onOpenPane: ((paneID: string) => void) | undefined = undefined;
  @Prop selectedGame: string = 'bubbles';
  onOpenGames: ((paneID: string, agentName: string, status: string,
    working: boolean, needsYou: boolean, activity: string, startedAt: number) => void) | undefined = undefined;
  onGamesContextChanged: ((paneID: string, agentName: string, status: string,
    working: boolean, needsYou: boolean, activity: string, startedAt: number) => void) | undefined = undefined;

  @State private rows: AgentChatRow[] = [];
  @State private turnMarks: TurnRailMark[] = [];
  @State private turnRailCurrent: number = -1;
  @State private draft: string = '';
  @State private quoteTexts: string[] = [];
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private sending: boolean = false;
  @State private queuedMessages: HerdrQueuedMessage[] = [];
  @State private promptSuggestions: PromptInfo[] = [];
  @State private promptsLoaded: boolean = false;
  @State private promptsLoading: boolean = false;
  @State private promptPickerClosed: boolean = false;
  @State private editingMessageID: string = '';
  @State private rewindTargetID: string = '';
  @State private rewindModes: string[] = [];
  @State private rewindSelectedMode: string = '';
  @State private rewindInfoMessage: string = '';
  @State private rewindPointText: string = '';
  @State private rewindChanges: AgentRewindChanges | undefined = undefined;
  @State private rewindPreviewLoading: boolean = false;
  @State private rewindLoading: boolean = false;
  @State private rewinding: boolean = false;
  @State private rewindError: string = '';
  @State private rewindNotice: string = '';
  @State private branchingMessageID: string = '';
  @State private sentPreviewPath: string = '';
  @State private previewRevision: number = 0;
  @State private pendingMessages: AgentPendingChatMessage[] = [];
  @State private flightVisible: boolean = false;
  @State private flightProgress: number = 0;
  @State private shouldFlyPending: boolean = false;
  @State private flightText: string = '';
  @State private screenPipDismissed: boolean = false;
  @State private browserPipDismissed: boolean = false;
  @State private browserPipArmed: boolean = false;
  @State private chatRootWidth: number = 0;
  @State private chatRootHeight: number = 0;
  private pendingFlightID: string = '';
  private pendingDraftBeforeEdit: string = '';
  private pendingAttachmentsBeforeEdit: AgentAttachment[] = [];
  private pendingQuotesBeforeEdit: string[] = [];
  private readonly uiIdentityByServerID: Map<string, string> = new Map<string, string>();
  private renderedPendingSignature: string = '';
  private rootOriginX: number = 0;
  private rootOriginY: number = 0;
  private composerOriginX: number = 0;
  private composerOriginY: number = 0;
  private flightTargetX: number = 0;
  private flightTargetY: number = 0;
  private flightTimer: number = -1;
  private flightClaimedID: string = '';
  private rewindNoticeTimer: number = -1;
  private pipWasWorking: boolean = false;
  private readonly thinkingDrafts: Map<string, string> = new Map<string, string>();
  private readonly thinkingSettleTimers: Map<string, number> = new Map<string, number>();
  @State private translationRevision: number = 0;
  @State private compactedSummaryItem: AgentChatItem | undefined = undefined;
  /** The agent row currently being read aloud, if any. */
  @State private speakingID: string = '';
  @State private sendRippleTick: number = 0;
  @State private sendRippleAt: number = 0;
  @State private sendRippleOriginX: number = 0;
  @State private sendRippleOriginY: number = 0;
  @State private effectsEnabled: boolean = false;
  @State private rippleEnabled: boolean = false;
  private readonly touchRippleSession: TouchRippleSession = new TouchRippleSession();
  @State private scheduledSend: ScheduledSend | undefined = undefined;
  @State private scheduleShown: boolean = false;
  @State private scheduleInitialText: string = '';
  @State private zh: boolean = false;
  @State private stopping: boolean = false;
  @State @Watch('onAgentPipStatusChanged') private status: string = 'idle';
  @State private summaryRevision: number = 0;
  @State private stepFoldChoices: Map<string, boolean> = new Map<string, boolean>();
  @State private thoughtFoldChoices: Map<string, boolean> = new Map<string, boolean>();
  @State private heldStepIDs: Set<string> = new Set<string>();
  @State private title: string = '';
  @State private hasMore: boolean = false;
  /** The error code of an answer with no page (`no_agent_session`, ...). */
  @State private unavailable: string = '';
  /** Whether the pane's terminal screen is shown instead of its chat. */
  @State private showTerminal: boolean = false;
  @State private cwd: string = '';
  @State private dockTab: string = '';
  @State private finding: boolean = false;
  @State private findQuery: string = '';
  @State private findHits: AgentFindHit[] = [];
  @State private findIndex: number = 0;
  @State private findLoading: boolean = false;
  @State private findReveal: number = 0;
  /** Files attached to the prompt; their host paths ride before the words. */
  @State private attachments: AgentAttachment[] = [];
  @State private attaching: boolean = false;
  @State private goalDetail: HerdrGoalLoop | undefined = undefined;
  @State private goalShown: boolean = false;
  @State private swarmSnapshot: SwarmSnapshot | undefined = undefined;
  @State private swarmArrived: Map<number, number> = new Map<number, number>();
  @State private swarmShown: boolean = false;
  @State private gamesHintDue: boolean = false;
  @State private gamesHintOff: boolean = false;
  @State private gamesHintSnoozedUntil: number = 0;
  @State private gamesHintOpened: boolean = false;
  @State private composerFocused: boolean = false;
  @State private sideBack: string = '';
  /** A selectable message held while the text selection sheet is open. */
  @State private quoteSelectionShown: boolean = false;
  @State private quoteSelectionMessageId: string = '';
  @State private quoteSelectionRole: string = '';
  @State private quoteSelectionText: string = '';
  @State private quoteSelectionStart: number = 0;
  @State private quoteSelectionEnd: number = 0;
  @State private subagentTool: HerdrToolCall | undefined = undefined;
  @State private subagentsExpanded: boolean = false;
  private readonly chatScroller: Scroller = new Scroller();
  private dockBack: ThreadHomeBack = new ThreadHomeBack();
  private dockTools: AgentDockLiveTools = new AgentDockLiveTools();
  private feed: PaneChatFeed = new PaneChatFeed();
  private renderedItems: AgentChatItem[] | undefined = undefined;
  private renderedRecaps: string = '';
  private rowByID: Map<string, AgentChatRow> = new Map<string, AgentChatRow>();
  private turnTurns: HerdrChatTurn[] | undefined = undefined;
  private turnTurnsSessionID: string = '';
  private turnsRequestedKey: string = '';
  private turnsInFlightKey: string = '';
  private readonly turnMarkIndices: Map<string, number> = new Map<string, number>();
  private readonly turnMarkTops: Map<string, number> = new Map<string, number>();
  private messageViewportTop: number = 0;
  private messageViewportHeight: number = 0;
  private turnJumpAttempt: number = 0;
  private active: boolean = false;
  private epoch: number = 0;
  private readEpoch: number = 0;
  private observedSession: string = '';
  private unsubscribeSnapshot: (() => void) | undefined = undefined;
  private unsubscribeEvents: (() => void) | undefined = undefined;
  private closeStream: (() => void) | undefined = undefined;
  private retryTimer: number = -1;
  private silenceTimer: number = -1;
  private settingsUnsubscribe: (() => void) | undefined = undefined;
  private summaryUnsubscribe: (() => void) | undefined = undefined;
  private retryMs: number = 1000;
  private replaceRetryMs: number = 0;
  private sawTick: boolean = false;
  private loadingOlder: boolean = false;
  private loadingLatest: boolean = false;
  private recaps: HerdrRecap[] = [];
  private recapSession: string = '';
  private readonly recapThrottle: HerdrRecapThrottle = new HerdrRecapThrottle();
  private readonly speechReader: SpeechReader = new SpeechReader();
  private recapsLoadedFor: string = '';
  private swarmEtag: string = '';
  private swarmPollTimer: number = -1;
  private ongoingTimer: number = -1;
  private gamesHintTimer: number = -1;
  private workingAppearedAt: number = 0;
  private askedAt: number = 0;
  private appliedSideChatReturnToken: string = '';
  private appliedLaunchHandoffToken: string = '';
  private composerPaneID: string = '';
  private composerHostID: string = '';

  aboutToAppear(): void {
    this.active = true;
    this.applySideChatReturn();
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    const context = this.getUIContext().getHostContext();
    this.effectsEnabled = floatingEffects(context, SettingsStore.visualEffectsEnabled()) &&
      !SettingsStore.reduceMotionEnabled();
    this.rippleEnabled = this.effectsEnabled && SettingsStore.chatWaterEnabled();
    this.gamesHintOff = SettingsStore.gamesHintOffEnabled();
    const abilityContext = context as common.UIAbilityContext | undefined;
    if (abilityContext !== undefined) {
      this.gamesHintSnoozedUntil = GamesHint.snoozedUntil(abilityContext);
    }
    this.settingsUnsubscribe = SettingsStore.onChange(() => {
      this.effectsEnabled = floatingEffects(context, SettingsStore.visualEffectsEnabled()) &&
        !SettingsStore.reduceMotionEnabled();
      this.rippleEnabled = this.effectsEnabled && SettingsStore.chatWaterEnabled();
      this.gamesHintOff = SettingsStore.gamesHintOffEnabled();
      this.translationRevision++;
      this.scheduleThinkingTranslations();
    });
    this.summaryUnsubscribe = ToolGroupSummaryStore.shared.onChange(() => {
      this.summaryRevision++;
    });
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
    this.speechReader.stop();
    this.speakingID = '';
    if (this.rewindNoticeTimer !== -1) clearTimeout(this.rewindNoticeTimer);
    this.rewindNoticeTimer = -1;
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
    if (this.active) this.saveComposerDraft();
    this.active = false;
    this.speechReader.stop();
    this.speakingID = '';
    this.settingsUnsubscribe?.();
    this.settingsUnsubscribe = undefined;
    this.summaryUnsubscribe?.();
    this.summaryUnsubscribe = undefined;
    this.closeDock();
    if (this.flightTimer !== -1) clearTimeout(this.flightTimer);
    this.flightTimer = -1;
    this.flightVisible = false;
    this.clearThinkingTimers();
    this.epoch += 1;
    this.unsubscribeSnapshot?.();
    this.unsubscribeSnapshot = undefined;
    this.unsubscribeEvents?.();
    this.unsubscribeEvents = undefined;
    if (this.swarmPollTimer !== -1) clearTimeout(this.swarmPollTimer);
    this.swarmPollTimer = -1;
    if (this.ongoingTimer !== -1) clearTimeout(this.ongoingTimer);
    this.ongoingTimer = -1;
    if (this.gamesHintTimer !== -1) clearTimeout(this.gamesHintTimer);
    this.gamesHintTimer = -1;
    this.pauseChat();
  }

  onPaneChanged(): void {
    if (!this.active) {
      return;
    }
    this.saveComposerDraft();
    this.speechReader.stop();
    this.speakingID = '';
    if (this.rewindNoticeTimer !== -1) clearTimeout(this.rewindNoticeTimer);
    this.rewindNoticeTimer = -1;
    this.epoch += 1;
    this.pauseChat();
    this.closeDock();
    this.cwd = '';
    this.feed = new PaneChatFeed();
    this.turnTurns = undefined;
    this.turnTurnsSessionID = '';
    this.turnsRequestedKey = '';
    this.turnsInFlightKey = '';
    this.turnMarks = [];
    this.turnMarkIndices.clear();
    this.turnMarkTops.clear();
    this.turnRailCurrent = -1;
    this.messageViewportTop = 0;
    this.messageViewportHeight = 0;
    this.turnJumpAttempt++;
    this.loadingOlder = false;
    this.publishChat();
    this.observedSession = '';
    this.title = '';
    this.status = 'idle';
    this.notifyGamesContext();
    this.workingAppearedAt = 0;
    this.askedAt = 0;
    this.sideBack = '';
    this.gamesHintDue = false;
    this.gamesHintOpened = false;
    this.clearGamesHintTimer();
    this.draft = '';
    this.quoteTexts = [];
    this.attachments = [];
    this.queuedMessages = [];
    this.promptSuggestions = [];
    this.promptsLoaded = false;
    this.promptsLoading = false;
    this.promptPickerClosed = false;
    this.editingMessageID = '';
    this.pendingDraftBeforeEdit = '';
    this.pendingAttachmentsBeforeEdit = [];
    this.pendingQuotesBeforeEdit = [];
    this.pendingMessages = [];
    this.pendingFlightID = '';
    this.uiIdentityByServerID.clear();
    this.renderedPendingSignature = '';
    this.flightVisible = false;
    this.flightProgress = 0;
    this.flightClaimedID = '';
    this.shouldFlyPending = false;
    this.screenPipDismissed = false;
    this.browserPipDismissed = false;
    this.browserPipArmed = false;
    this.pipWasWorking = false;
    this.clearThinkingTimers();
    this.rewindTargetID = '';
    this.rewindModes = [];
    this.rewindSelectedMode = '';
    this.rewindInfoMessage = '';
    this.rewindPointText = '';
    this.rewindChanges = undefined;
    this.rewindPreviewLoading = false;
    this.rewindLoading = false;
    this.rewinding = false;
    this.rewindNotice = '';
    this.branchingMessageID = '';
    this.sentPreviewPath = '';
    this.composerPaneID = this.paneID;
    this.composerHostID = this.draftHostId;
    this.restoreComposerDraft();
    this.finding = false;
    this.findQuery = '';
    this.findHits = [];
    this.findIndex = 0;
    this.findLoading = false;
    this.sending = false;
    this.stopping = false;
    this.subagentTool = undefined;
    this.subagentsExpanded = false;
    this.loading = true;
    this.unavailable = '';
    this.error = '';
    this.retryMs = 1000;
    this.replaceRetryMs = 0;
    this.recaps = [];
    this.recapSession = '';
    this.recapsLoadedFor = '';
    this.goalDetail = undefined;
    this.swarmSnapshot = undefined;
    this.swarmArrived = new Map<number, number>();
    this.swarmEtag = '';
    if (this.swarmPollTimer !== -1) clearTimeout(this.swarmPollTimer);
    this.swarmPollTimer = -1;
    if (this.ongoingTimer !== -1) clearTimeout(this.ongoingTimer);
    this.ongoingTimer = -1;
    const snap = this.herdr?.snapshot;
    this.scheduledSend = snap?.pane(this.paneID)?.scheduledSend;
    if (snap !== undefined) {
      this.onSnapshot(snap);
    }
    this.refreshGoalLoop(this.epoch, this.herdr, this.paneID);
    this.scheduleSwarmPoll(0);
    this.loadLatest();
    this.applyLaunchHandoff();
  }

  onLaunchHandoffChanged(): void {
    // Let a pane change finish its composer reset before applying the new
    // pane's draft. This also covers a handoff to the pane already on screen.
    setTimeout(() => { this.applyLaunchHandoff(); }, 0);
  }

  private applyLaunchHandoff(): void {
    const handoff = this.launchHandoff;
    if (!this.active || handoff === undefined || handoff.token === this.appliedLaunchHandoffToken) return;
    this.appliedLaunchHandoffToken = handoff.token;
    const handoffQuote = AgentChatQuotes.splitAll(handoff.text);
    this.quoteTexts = handoffQuote.quotes;
    this.draft = handoffQuote.text;
    this.attachments = handoff.attachments.map((file: AgentLaunchAttachmentHandoff) => {
      const attachment = new AgentAttachment(file.name, file.mediaType, new Uint8Array(0), file.id);
      attachment.path = file.path;
      attachment.uploading = false;
      attachment.failed = file.failed;
      return attachment;
    });
    if (handoff.typed) {
      const warning = this.uiText($r('app.string.agent_launch_message_may_be_typed'),
        'The first message may already be in the agent input. Open the tab to check before sending it again.');
      this.error = handoff.notice.length > 0 ? `${handoff.notice}\n${warning}` : warning;
    } else if (handoff.notice.length > 0) {
      this.error = handoff.notice;
    }
    this.saveComposerDraft();
    this.onLaunchHandoffConsumed?.(handoff.token);
  }

  private composerContext(): common.UIAbilityContext | undefined {
    return this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
  }

  private saveComposerDraft(): void {
    if (this.composerPaneID.length === 0) return;
    const attachments = this.attachments.map((file: AgentAttachment) =>
      new AgentLaunchAttachmentHandoff(file.name, file.mediaType, file.path, file.id, file.failed));
    AgentComposerDrafts.save(this.composerContext(), this.composerHostID, this.composerPaneID,
      AgentChatQuotes.compose(this.quoteTexts, this.draft), attachments);
  }

  private restoreComposerDraft(): void {
    if (this.composerPaneID.length === 0) return;
    const draft = AgentComposerDrafts.load(this.composerContext(), this.composerHostID, this.composerPaneID);
    const split = AgentChatQuotes.splitAll(draft.text);
    this.quoteTexts = split.quotes;
    this.draft = split.text;
    this.attachments = draft.attachments.map((file: AgentLaunchAttachmentHandoff) => {
      const attachment = new AgentAttachment(file.name, file.mediaType, new Uint8Array(0), file.id);
      attachment.path = file.path;
      attachment.uploading = false;
      attachment.failed = file.failed;
      return attachment;
    });
  }

  /** Reads the host's recaps for this pane, then asks for a new one when idle. */
  private async loadRecaps(paneID: string, client: HerdrClient): Promise<void> {
    if (this.recapsLoadedFor === paneID) return;
    this.recapsLoadedFor = paneID;
    client.refreshPRNow();
    try {
      const answer = await client.recaps(paneID);
      if (!this.current(this.epoch, client, paneID)) return;
      if (answer !== undefined) this.takeRecaps(answer);
    } catch (_) {
      // An older host has no recap route; the chat still renders.
    }
    if (this.status !== 'idle' || !this.recapThrottle.take(paneID)) return;
    try {
      if (!this.current(this.epoch, client, paneID)) return;
      const answer = await client.makeRecap(paneID);
      if (!this.current(this.epoch, client, paneID)) return;
      if (answer !== undefined) this.takeRecaps(answer);
    } catch (_) {
      // The next visit can ask again.
    } finally {
      this.recapThrottle.done(paneID);
    }
  }

  private takeRecaps(answer: HerdrRecapAnswer): void {
    if (this.feed.sessionID.length > 0 && !HerdrRecaps.sameSession(this.feed.sessionID, answer.sessionID)) {
      return;
    }
    if (this.recapSession.length > 0 && this.recapSession !== answer.sessionID &&
      !HerdrRecaps.sameSession(this.recapSession, answer.sessionID)) {
      this.recaps = [];
    }
    this.recapSession = answer.sessionID;
    this.recaps = answer.recaps;
    this.publishChat();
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
    this.scheduledSend = pane?.scheduledSend;
    if (pane === undefined) {
      this.closeDock();
      this.cwd = '';
      this.title = '';
      this.status = 'idle';
      this.notifyGamesContext();
      return;
    }
    if (pane.cwd !== this.cwd) {
      this.closeDock();
      this.cwd = pane.cwd;
    }
    this.title = snap.name(pane);
    const changed = this.status !== pane.agentStatus;
    this.status = pane.agentStatus;
    this.notifyGamesContext();
    if (this.status === 'working') {
      if (changed || this.workingAppearedAt === 0) {
        this.workingAppearedAt = Date.now();
        this.gamesHintOpened = false;
      }
      this.scheduleGamesHint();
    } else {
      this.clearGamesHintTimer();
      this.gamesHintDue = false;
      this.gamesHintOpened = false;
      this.workingAppearedAt = 0;
    }
    this.goalDetail = this.herdr?.ongoing.get(this.paneID);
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
    this.queuedMessages = answer.queued;
    this.publishChat();
    if (result !== ChatLoad.Retry && this.error === CHAT_READ_ERROR) {
      this.error = '';
    }
    if (result === ChatLoad.Ready) {
      this.unavailable = '';
      this.follow(client, paneID, epoch);
      this.loadRecaps(paneID, client);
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
      ToolGroupSummaryStore.shared.applyHerdrChatEvent(event);
      if (Wire.str(event, 'type') === 'queued') {
        this.queuedMessages = HerdrQueuedMessage.list(event);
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
    this.notifyGamesContext();
    this.hasMore = this.feed.start > 0;
    this.refreshTurnRail();
    this.requestTurnList();
    this.claimPendingMessages();
    this.syncAgentPipActivity();
    this.scheduleThinkingTranslations();
    const held = AgentChatStepGroups.held(this.feed.items, this.status === AgentStatus.Working);
    if (held.size !== this.heldStepIDs.size || Array.from(held).some((id: string) => !this.heldStepIDs.has(id))) {
      this.heldStepIDs = held;
    }
    const recapSignature = this.recaps.map((recap: HerdrRecap) => `${recap.id}@${recap.after}`).join('|');
    const pendingSignature = this.pendingMessages.map((pending: AgentPendingChatMessage) =>
      `${pending.item.id}:${pending.item.text}`).join('|');
    if (this.renderedItems === this.feed.items && this.renderedRecaps === recapSignature &&
      this.renderedPendingSignature === pendingSignature) {
      return;
    }
    this.renderedItems = this.feed.items;
    this.renderedRecaps = recapSignature;
    this.renderedPendingSignature = pendingSignature;
    if (this.dockTools.onChange !== undefined) {
      this.dockTools.update(this.feed.items);
    }
    const transcript: AgentChatItem[] = [];
    const recapByItem = HerdrRecaps.placed(this.recaps,
      this.feed.items.map((item: AgentChatItem) => item.id));
    for (const item of this.feed.items) {
      transcript.push(item);
      const recap = recapByItem.get(item.id);
      if (recap !== undefined) {
        transcript.push(AgentChatItem.recap(recap));
      }
    }
    for (const pending of this.pendingMessages) transcript.push(pending.item);
    const byID = new Map<string, AgentChatRow>();
    const rows: AgentChatRow[] = [];
    for (const group of AgentChatStepGroups.grouping(transcript)) {
      if (group.isSteps) {
        const row = this.rowByID.get(group.id) ?? new AgentChatRow(group.items[0]);
        row.setGroup(group.items, true, group.prevTime, group.spanSeconds);
        byID.set(row.id, row);
        rows.push(row);
      } else {
        for (const item of group.items) {
          const identity = this.uiIdentityByServerID.get(item.id) ?? item.id;
          const row = this.rowByID.get(identity) ?? new AgentChatRow(item, identity);
          row.setGroup([item], false, group.prevTime, undefined);
          byID.set(identity, row);
          rows.push(row);
        }
      }
    }
    this.rowByID = byID;
    this.rows = rows;
    if (this.activeSubagents().length === 0) this.subagentsExpanded = false;
    this.scheduleGamesHint();
    this.scheduleStepSummaries();
    if (this.finding) this.refind(false);
  }

  private clearThinkingTimers(): void {
    for (const timer of this.thinkingSettleTimers.values()) clearTimeout(timer);
    this.thinkingSettleTimers.clear();
    this.thinkingDrafts.clear();
  }

  private scheduleThinkingTranslations(): void {
    const mode = SettingsStore.liveTranslationModeKey();
    const client = this.herdr;
    const source = this.hostSettings.translationSource;
    const target = this.hostSettings.translationTarget;
    if (client === undefined || (mode !== LiveTranslationMode.Translation && mode !== LiveTranslationMode.Bilingual) ||
      source === target) {
      this.clearThinkingTimers();
      return;
    }
    const scope = this.draftHostId.length > 0 ? this.draftHostId : this.paneID;
    const epoch = this.epoch;
    const paneID = this.paneID;
    const live = this.status === AgentStatus.Working && this.feed.items.length > 0
      ? this.feed.items[this.feed.items.length - 1] : undefined;
    const activeLive = new Set<string>();
    for (const item of this.feed.items) {
      if (item.kind !== AgentChatKind.Thinking) continue;
      const paragraphs = AgentThinkingParagraphs.split(item.text);
      const isLive = live?.id === item.id;
      const stableCount = isLive ? Math.max(0, paragraphs.length - 1) : paragraphs.length;
      for (let i = 0; i < stableCount; i++) {
        this.requestThinkingTranslation(client, epoch, paneID, scope, source, target, paragraphs[i]);
      }
      if (!isLive || paragraphs.length === 0) {
        const prior = this.thinkingSettleTimers.get(item.id);
        if (prior !== undefined) clearTimeout(prior);
        this.thinkingSettleTimers.delete(item.id);
        this.thinkingDrafts.delete(item.id);
        continue;
      }
      activeLive.add(item.id);
      const final = paragraphs[paragraphs.length - 1];
      if (this.thinkingDrafts.get(item.id) === final) continue;
      const prior = this.thinkingSettleTimers.get(item.id);
      if (prior !== undefined) clearTimeout(prior);
      this.thinkingDrafts.set(item.id, final);
      const timer = setTimeout(() => {
        this.thinkingSettleTimers.delete(item.id);
        const current = this.feed.items.find((known: AgentChatItem) => known.id === item.id);
        const last = this.feed.items.length > 0 ? this.feed.items[this.feed.items.length - 1] : undefined;
        if (current !== undefined && last?.id === item.id &&
          AgentThinkingParagraphs.split(current.text).slice(-1)[0] === final) {
          this.requestThinkingTranslation(client, epoch, paneID, scope, source, target, final);
        }
      }, 1200);
      this.thinkingSettleTimers.set(item.id, timer);
    }
    for (const id of Array.from(this.thinkingSettleTimers.keys())) {
      if (activeLive.has(id)) continue;
      const timer = this.thinkingSettleTimers.get(id);
      if (timer !== undefined) clearTimeout(timer);
      this.thinkingSettleTimers.delete(id);
      this.thinkingDrafts.delete(id);
    }
  }

  private requestThinkingTranslation(client: HerdrClient, epoch: number, paneID: string, scope: string,
    source: string, target: string, text: string): void {
    if (!LiveTranslation.worthTranslating(text)) return;
    LiveTranslation.request(scope, client.translationApi(), source, target, text, () => {
      if (this.current(epoch, client, paneID)) this.translationRevision++;
    });
  }

  /** The shared chat route has no client row id; hand the visible row over by its new id and exact sent text. */
  private claimPendingMessages(): void {
    const waiting = this.pendingMessages.slice();
    for (const item of this.feed.items) {
      if ((item.kind !== AgentChatKind.User && item.kind !== AgentChatKind.Notice) || item.id.length === 0 ||
        this.uiIdentityByServerID.has(item.id)) continue;
      const eligible = waiting.filter((pending: AgentPendingChatMessage) => !pending.baseIDs.has(item.id) &&
        (item.time === 0 || pending.item.time === 0 || item.time >= pending.item.time - 5000));
      let pending = eligible.find((candidate: AgentPendingChatMessage) =>
        AgentSendIdentity.standsFor(item, candidate.item.text));
      if (pending === undefined && item.kind === AgentChatKind.User && !item.queued) {
        const key = AgentSendIdentity.normalize(item.text);
        const queuedAlready = this.queuedMessages.some((queued: HerdrQueuedMessage) =>
          AgentSendIdentity.normalize(queued.text) === key);
        if (!queuedAlready && eligible.length > 0) pending = eligible[0];
      }
      if (pending === undefined) continue;
      this.uiIdentityByServerID.set(item.id, pending.item.id);
      this.claimFlight(item.id, pending.item.id);
      const at = waiting.indexOf(pending);
      if (at >= 0) waiting.splice(at, 1);
    }
    if (waiting.length !== this.pendingMessages.length) this.pendingMessages = waiting;
  }

  /** Keeps the complete session list and the currently loaded page in sync. */
  private refreshTurnRail(): void {
    const next = AgentRail.marks(this.turnTurns, this.feed.items, this.zh);
    let same = next.length === this.turnMarks.length;
    if (same) {
      for (let i = 0; i < next.length; i++) {
        if (next[i].id !== this.turnMarks[i].id || next[i].text !== this.turnMarks[i].text) {
          same = false;
          break;
        }
      }
    }
    if (!same) {
      this.turnMarks = next;
      this.turnMarkIndices.clear();
      for (let i = 0; i < next.length; i++) this.turnMarkIndices.set(next[i].id, i);
      for (const id of this.turnMarkTops.keys()) {
        if (!this.turnMarkIndices.has(id)) this.turnMarkTops.delete(id);
      }
    }
    this.updateTurnRailCurrent();
  }

  /** Android reloads when the pane session, page generation, or latest send changes. */
  private requestTurnList(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const sessionID = this.feed.sessionID;
    if (client === undefined || sessionID.length === 0 || !this.current(this.epoch, client, paneID)) return;

    if (this.turnTurnsSessionID.length > 0 && this.turnTurnsSessionID !== sessionID) {
      this.turnTurns = undefined;
      this.turnTurnsSessionID = '';
      this.refreshTurnRail();
    }
    let newestUser = '';
    for (let i = this.feed.items.length - 1; i >= 0; i--) {
      if (this.feed.items[i].kind === AgentChatKind.User) {
        newestUser = this.feed.items[i].id;
        break;
      }
    }
    const key = `${this.epoch}:${paneID}:${sessionID}:${this.feed.generation}:${newestUser}`;
    if (key === this.turnsRequestedKey || key === this.turnsInFlightKey) return;
    this.turnsRequestedKey = key;
    this.turnsInFlightKey = key;
    const epoch = this.epoch;
    client.chatTurns(paneID).then((answer: HerdrChatTurns) => {
      if (!this.current(epoch, client, paneID) || this.turnsInFlightKey !== key ||
        this.feed.sessionID !== sessionID || answer.sessionID !== sessionID) return;
      this.turnTurns = answer.turns;
      this.turnTurnsSessionID = answer.sessionID;
      this.refreshTurnRail();
    }).catch(() => {
      // The loaded page remains a useful rail when an older host has no turns route.
    }).finally(() => {
      if (this.turnsInFlightKey === key) this.turnsInFlightKey = '';
    });
  }

  /** The list row supplies its top in the viewport's coordinate space. */
  private reportTurnRow(row: AgentChatRow, area: Area): void {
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
    if (this.chatScroller.isAtEnd() || this.messageViewportHeight <= 0) {
      const last = marks.length - 1;
      if (this.turnRailCurrent !== last) this.turnRailCurrent = last;
      return;
    }
    const line = this.messageViewportHeight * 0.4;
    let firstPlaced = -1;
    let found = -1;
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

  /** Loads older pages on demand until the selected session turn is visible. */
  private async jumpToTurnMark(id: string): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID)) return;
    const attempt = ++this.turnJumpAttempt;
    while (attempt === this.turnJumpAttempt && this.current(epoch, client, paneID)) {
      const row = this.rows.findIndex((entry: AgentChatRow) => entry.id === id ||
        entry.items.some((item: AgentChatItem) => item.id === id));
      if (row >= 0) {
        this.chatScroller.scrollToIndex(row + (this.hasMore ? 1 : 0), this.effectsEnabled, ScrollAlign.START);
        return;
      }
      if (!this.hasMore) return;
      const loaded = await this.loadOlder();
      if (!loaded) return;
    }
  }

  /** The phone clients ask after a settled Herdr step group appears. */
  private scheduleStepSummaries(): void {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || !this.active || client.isClosed()) return;
    const groups = AgentChatStepGroups.summaryGroups(this.feed.items);
    void ToolGroupSummaryStore.shared.resolveHerdr(client, paneID,
      this.feed.sessionID.length > 0 ? this.feed.sessionID : undefined, groups, this.status === 'working');
  }

  /** Running `Agent` / `Task` calls at the pane's working bar. */
  private activeSubagents(): AgentChatItem[] {
    const out: AgentChatItem[] = [];
    for (const row of this.rows) {
      for (const item of row.items) {
        const tool = item.tool;
        if (item.kind === AgentChatKind.Tool && tool !== undefined && !tool.done &&
          (tool.name === 'Agent' || tool.name === 'Task')) out.push(item);
      }
    }
    return out;
  }

  private openSubagent(tool: HerdrToolCall): void {
    this.subagentTool = tool;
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

  private currentFind(): AgentFindHit | undefined {
    return this.findIndex >= 0 && this.findIndex < this.findHits.length ? this.findHits[this.findIndex] : undefined;
  }

  private currentFindStart(row: AgentChatRow): number {
    const hit = this.currentFind();
    return hit !== undefined && row.items.some((item: AgentChatItem) => item.id === hit.itemID) ? hit.start : -1;
  }

  private currentFindLength(row: AgentChatRow): number {
    const hit = this.currentFind();
    return hit !== undefined && row.items.some((item: AgentChatItem) => item.id === hit.itemID) ? hit.length : 0;
  }

  private currentFindItemID(row: AgentChatRow): string {
    const hit = this.currentFind();
    return hit !== undefined && row.items.some((item: AgentChatItem) => item.id === hit.itemID) ? hit.itemID : '';
  }

  private openFind(): void {
    this.finding = true;
    this.findQuery = '';
    this.findHits = [];
    this.findIndex = 0;
  }

  private closeFind(): void {
    this.finding = false;
    this.findHits = [];
    this.findIndex = 0;
    this.findLoading = false;
  }

  private changeFindQuery(query: string): void {
    this.findQuery = query;
    this.refind(true);
  }

  private refind(queryChanged: boolean): void {
    if (!this.finding) return;
    const previous = this.currentFind();
    const hits = AgentFind.hits(this.findQuery, this.feed.items);
    this.findHits = hits;
    if (!queryChanged && previous !== undefined) {
      const same = hits.findIndex((hit: AgentFindHit) => hit.same(previous));
      if (same >= 0) {
        this.findIndex = same;
        return;
      }
    }
    if (hits.length === 0) {
      this.findIndex = 0;
      return;
    }
    this.findIndex = hits.length - 1;
    this.revealFind();
  }

  private findStep(delta: number): void {
    if (this.findLoading || this.findQuery.trim().length === 0) return;
    if (delta < 0 && (this.findIndex === 0 || this.findHits.length === 0) && this.hasMore) {
      this.findOlder();
      return;
    }
    if (this.findHits.length === 0) return;
    this.findIndex = ((this.findIndex + delta) % this.findHits.length + this.findHits.length) % this.findHits.length;
    this.revealFind();
  }

  private async findOlder(): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) || !this.hasMore || this.loadingOlder) return;
    const anchor = this.findHits.length > 0 ? this.findHits[0] : undefined;
    const generation = this.feed.generation;
    const readEpoch = this.readEpoch;
    this.findLoading = true;
    this.stopFollowing();
    try {
      for (let page = 0; page < 20 && this.hasMore; page++) {
        const before = this.feed.start;
        if (before <= 0 || !this.current(epoch, client, paneID) || readEpoch !== this.readEpoch) break;
        this.loadingOlder = true;
        let answer: HerdrChatAnswer;
        try {
          answer = await client.chat(paneID, 60, before);
        } catch (e) {
          answer = new HerdrChatAnswer();
        }
        this.loadingOlder = false;
        if (!this.current(epoch, client, paneID) || readEpoch !== this.readEpoch) return;
        if (!this.feed.prepend(answer, generation)) break;
        this.publishChat();
        const anchorIndex = anchor === undefined ? -1 : this.findHits.findIndex((hit: AgentFindHit) => hit.same(anchor));
        if (anchorIndex > 0) {
          this.findIndex = anchorIndex - 1;
          this.revealFind();
          return;
        }
        if (anchor === undefined && this.findHits.length > 0) {
          this.findIndex = this.findHits.length - 1;
          this.revealFind();
          return;
        }
        if (this.feed.start >= before) break;
      }
      if (this.findHits.length > 0) {
        this.findIndex = this.findHits.length - 1;
        this.revealFind();
      }
    } finally {
      this.loadingOlder = false;
      this.findLoading = false;
      if (this.current(epoch, client, paneID) && !this.showTerminal) this.follow(client, paneID, epoch);
    }
  }

  private revealFind(): void {
    const hit = this.currentFind();
    if (hit === undefined) return;
    const rowIndex = this.rows.findIndex((row: AgentChatRow) => row.items.some((item: AgentChatItem) => item.id === hit.itemID));
    if (rowIndex < 0) return;
    this.findReveal += 1;
    this.chatScroller.scrollToIndex(rowIndex + (this.hasMore ? 1 : 0), this.effectsEnabled, ScrollAlign.CENTER);
  }

  /** Loads the page before the first held row without replacing live rows. */
  private async loadOlder(): Promise<boolean> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) ||
      this.loadingOlder || this.feed.start <= 0) {
      return false;
    }
    const generation = this.feed.generation;
    const readEpoch = this.readEpoch;
    this.loadingOlder = true;
    try {
      const answer: HerdrChatAnswer = await client.chat(paneID, 60, this.feed.start);
      if (!this.current(epoch, client, paneID) || readEpoch !== this.readEpoch) return false;
      const loaded = this.feed.prepend(answer, generation);
      if (loaded) this.publishChat();
      return loaded;
    } catch (_) {
      return false;
    } finally {
      if (this.current(epoch, client, paneID) && readEpoch === this.readEpoch) this.loadingOlder = false;
    }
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
          onFileQuote: (quote: AgentFileQuote) => { this.applyFileQuote(quote); },
          onClose: () => { this.closeDock(); }
        })
      } else {
        this.chatPage()
      }
    }
    .width('100%').height('100%')
    .bindSheet(this.scheduleShown, this.scheduledSendSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.scheduleShown = false; }
    })
    .bindSheet(this.goalShown, this.goalSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.goalShown = false; }
    })
    .bindSheet(this.swarmShown, this.swarmSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.swarmShown = false; }
    })
    .bindSheet(this.quoteSelectionShown, this.quoteSelectionSheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => {
        this.quoteSelectionShown = false;
        this.quoteSelectionMessageId = '';
        this.quoteSelectionRole = '';
        this.quoteSelectionText = '';
        this.quoteSelectionStart = 0;
        this.quoteSelectionEnd = 0;
      }
    })
    .bindSheet(this.subagentTool !== undefined, this.subagentSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.subagentTool = undefined; }
    })
    .bindSheet(this.rewindTargetID.length > 0, this.rewindSheet(), {
      detents: [SheetSize.MEDIUM],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => {
        this.rewindTargetID = '';
        this.rewindModes = [];
        this.rewindSelectedMode = '';
        this.rewindInfoMessage = '';
        this.rewindPointText = '';
        this.rewindChanges = undefined;
        this.rewindPreviewLoading = false;
        this.rewindError = '';
        this.rewindLoading = false;
      }
    })
    .bindSheet(this.compactedSummaryItem !== undefined, this.compactionSummarySheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.compactedSummaryItem = undefined; }
    })
    .bindContentCover(this.sentPreviewPath.length > 0, this.sentFilePreview(), {
      modalTransition: ModalTransition.DEFAULT,
      onDisappear: () => { this.sentPreviewPath = ''; }
    })
  }

  @Builder
  private subagentSheet() {
    if (this.subagentTool !== undefined) {
      AgentSubagentSheet({ paneID: this.paneID, tool: this.subagentTool, herdr: this.herdr,
        hostSettings: this.hostSettings, dark: this.dark(), zh: this.zh,
        onDismiss: () => { this.subagentTool = undefined; } })
    }
  }

  @Builder
  private rewindSheet() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.uiText($r('app.string.agent_rewind_title'), 'Rewind'))
        .fontSize(Tokens.textHeadline).fontWeight(FontWeight.Medium).fontColor(this.fg()).width('100%')
      if (this.rewindLoading) {
        Row() {
          LoadingProgress().width(20).height(20)
        }.width('100%').justifyContent(FlexAlign.Center).padding({ top: Tokens.spaceMd, bottom: Tokens.spaceMd })
      } else {
        if (this.rewindPointText.length > 0) {
          Text(AgentQueueEdit.display(this.rewindPointText))
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
            .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
        if (this.rewindInfoMessage.length > 0) {
          Text(this.rewindInfoMessage).fontSize(Tokens.textBody).fontColor(this.secondary()).width('100%')
        } else {
          ForEach(this.rewindModes, (mode: string) => {
            Button() {
              Row({ space: Tokens.spaceSm }) {
                Text(this.rewindModeLabel(mode)).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
                Text(this.rewindSelectedMode === mode ? '✓' : '')
                  .fontSize(Tokens.textBody).fontColor(this.dark() ? Palette.primaryDark : Palette.primary)
              }.width('100%')
            }
            .width('100%').height(44).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
            .backgroundColor(this.rewindSelectedMode === mode ? this.inputColor() : Color.Transparent)
            .enabled(!this.rewinding)
            .onClick(() => {
              Haptics.selection();
              this.rewindSelectedMode = mode;
            })
          }, (mode: string) => mode)
          if (this.rewindSelectedMode === AgentRewind.CODE || this.rewindSelectedMode === AgentRewind.BOTH) {
            if (this.rewindPreviewLoading) {
              Text(this.uiText($r('app.string.agent_rewind_checking_code'), 'Checking the code…'))
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            } else if (this.rewindChanges !== undefined) {
              Text(this.rewindChangeLine(this.rewindChanges))
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
                .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
        }
        if (this.rewindError.length > 0) {
          Text(this.rewindError).fontSize(Tokens.textCaption).fontColor(this.dark() ? '#f28b82' : '#d64545').width('100%')
        }
        Button(this.uiText($r('app.string.agent_rewind_confirm'), 'Rewind'))
          .width('100%').height(44).fontSize(Tokens.textBody)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(this.rewindSelectedMode.length > 0 && !this.rewinding && this.rewindInfoMessage.length === 0)
          .onClick(() => { this.runMessageRewind(this.rewindSelectedMode); })
      }
    }
    .width('100%').padding(Tokens.spaceLg)
  }

  private rewindChangeLine(changes: AgentRewindChanges): string {
    if (changes.files <= 0) {
      return this.uiText($r('app.string.agent_rewind_code_unchanged'), "The code hasn't changed since then.");
    }
    const paths = changes.paths.join(', ') + (changes.files > changes.paths.length ? ` +${changes.files - changes.paths.length}` : '');
    return this.uiText($r('app.string.agent_rewind_code_preview'),
      '{{files}} files go back (+{{insertions}} −{{deletions}}): {{paths}}')
      .replace('{{files}}', `${changes.files}`)
      .replace('{{insertions}}', `${changes.insertions}`)
      .replace('{{deletions}}', `${changes.deletions}`)
      .replace('{{paths}}', paths);
  }

  private rewindDoneNotice(mode: string, files: number | undefined): string {
    if (mode === AgentRewind.CODE) {
      return this.uiText($r('app.string.agent_rewind_done_code'), 'The code is back as it was. {{files}} files changed.')
        .replace('{{files}}', `${files ?? 0}`);
    }
    if (mode === AgentRewind.CONVERSATION) {
      return this.uiText($r('app.string.agent_rewind_done_conversation'),
        'Rewound the conversation. Your message is back in the box.');
    }
    return this.uiText($r('app.string.agent_rewind_done_both'),
      'Rewound the conversation and the code. Your message is back in the box.');
  }

  private rewindReasonText(reason: string): string {
    if (reason === 'remote') {
      return this.uiText($r('app.string.agent_rewind_reason_remote'), "Chats on another computer can't be rewound yet.");
    }
    if (reason === 'pane_not_found') {
      return this.uiText($r('app.string.agent_rewind_reason_pane_missing'), "This chat's agent isn't running any more.");
    }
    return this.uiText($r('app.string.agent_rewind_reason_empty'), 'This chat has nothing to rewind to yet.');
  }

  private rewindFailureText(error: Error): string {
    if (!(error instanceof AgentActionError)) {
      return error.message.length > 0 ? error.message : this.uiText($r('app.string.agent_rewind_error_generic'), "Couldn't rewind.");
    }
    switch (error.code) {
      case 'agent_busy':
        return this.uiText($r('app.string.agent_rewind_error_busy'), 'The agent is working. Stop it, then rewind.');
      case 'no_checkpoint':
        return this.uiText($r('app.string.agent_rewind_error_no_checkpoint'), "There's no snapshot of the code from then.");
      case 'message_not_found':
        return this.uiText($r('app.string.agent_rewind_error_message_missing'), "That message isn't in the chat any more.");
      case 'unsupported_agent':
        return this.uiText($r('app.string.agent_rewind_error_unsupported_agent'), "This agent's chats can't be rewound.");
      case 'herdr_unavailable':
        return this.uiText($r('app.string.agent_rewind_error_terminal'), "Couldn't reach the agent's terminal.");
      case 'unsupported':
        return error.message.length > 0 ? error.message : this.uiText($r('app.string.agent_rewind_error_unsupported'), "This chat can't be rewound.");
      default:
        return error.message.length > 0 ? error.message : this.uiText($r('app.string.agent_rewind_error_generic'), "Couldn't rewind.");
    }
  }

  private rewindModeLabel(mode: string): string {
    if (mode === AgentRewind.CONVERSATION) {
      return this.uiText($r('app.string.agent_rewind_restore_conversation'), 'Restore conversation');
    }
    if (mode === AgentRewind.CODE) {
      return this.uiText($r('app.string.agent_rewind_restore_code'), 'Restore code');
    }
    if (mode === AgentRewind.BOTH) {
      return this.uiText($r('app.string.agent_rewind_restore_both'), 'Restore code and conversation');
    }
    return mode;
  }

  @Builder
  private compactionSummarySheet() {
    Column({ space: Tokens.spaceMd }) {
      Text(this.uiText($r('app.string.chat_compaction_summary_title'), 'Compacted context'))
        .fontSize(Tokens.textHeadline).fontWeight(FontWeight.Medium).fontColor(this.fg()).width('100%')
      Scroll() {
        if (this.compactedSummaryItem !== undefined) {
          Text(this.compactedSummaryItem.summary)
            .fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
        }
      }
      .layoutWeight(1).width('100%')
    }
    .width('100%').height('100%').padding(Tokens.spaceLg)
  }

  @Builder
  private sentFilePreview() {
    if (this.sentPreviewPath.length > 0) {
      WorkspaceFilePreview({
        path: this.sentPreviewPath,
        revision: this.previewRevision,
        readText: (path: string) => this.sentFileText(path),
        readBytes: (path: string) => this.sentFileBytes(path),
        onBack: () => { this.sentPreviewPath = ''; }
      })
    }
  }

  private async sentFileText(path: string): Promise<WorkspaceFileContent> {
    const client = this.herdr;
    if (client === undefined) throw new Error('Not connected to your computer.');
    const file = new WorkspaceFileContent();
    file.content = Utf8.decode(await client.sent(this.paneID, path));
    return file;
  }

  private async sentFileBytes(path: string): Promise<Uint8Array> {
    const client = this.herdr;
    if (client === undefined) throw new Error('Not connected to your computer.');
    return client.sent(this.paneID, path);
  }

  @Builder
  private chatPage() {
    Stack() {
      Column() {
      this.header()
      this.statusChips()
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
        Stack() {
          List({ scroller: this.chatScroller }) {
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
                AgentChatBubble({
                  row: row, dark: this.dark(), findQuery: this.finding ? this.findQuery : '',
                  currentStart: this.currentFindStart(row), currentLength: this.currentFindLength(row),
                  findHitID: this.currentFindItemID(row),
                  hostSettings: this.hostSettings,
                  translationRevision: this.translationRevision,
                  translationScope: this.draftHostId.length > 0 ? this.draftHostId : this.paneID,
                  translationSource: this.hostSettings.translationSource,
                  translationTarget: this.hostSettings.translationTarget,
                  paneID: this.paneID,
                  herdr: this.herdr,
                  hiddenForFlight: this.flightVisible && row.id === this.pendingFlightID,
                  live: this.status === AgentStatus.Working,
                  held: this.heldStepIDs.has(row.id),
                  liveThought: this.liveThought(row),
                  stepChoice: this.stepFoldChoices.get(row.id),
                  thoughtChoices: this.thoughtFoldChoices,
                  summaryRevision: this.summaryRevision,
                  onToggleStep: (open: boolean) => this.setStepFold(row.id, open),
                  onToggleThought: (id: string, open: boolean) => this.setThoughtFold(id, open),
                  zh: this.zh,
                  speaking: this.speakingID === this.agentSpeechID(row.id),
                  onSpeak: (id: string, text: string) => { this.toggleAgentSpeech(id, text); },
                  onSelectText: (item: AgentChatItem) => { this.openMessageActions(item); },
                  onOpenSent: (path: string) => { this.sentPreviewPath = path; },
                  onOpenCompaction: (item: AgentChatItem) => { this.compactedSummaryItem = item; },
                  onOpenSubagent: (tool: HerdrToolCall) => { this.openSubagent(tool); }
                })
              }
              .onAreaChange((_before: Area, after: Area) => {
                this.reportTurnRow(row, after);
                this.reportFlightTarget(row, after);
              })
            }, (row: AgentChatRow) => row.id)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          .onScrollStop(() => { this.updateTurnRailCurrent(); })
          .onAreaChange((_before: Area, after: Area) => {
            this.messageViewportTop = Number(after.globalPosition.y);
            this.messageViewportHeight = Number(after.height);
            this.updateTurnRailCurrent();
          })
          .onTouch((event: TouchEvent) => {
            if (this.rippleEnabled) {
              this.touchRippleSession.touch(event);
            }
          })
          if (this.showsScreenPIP()) {
            ChatLivePIP({
              preview: this.screenPipPreview!,
              label: this.uiText($r('app.string.chat_pip_computer_screen'), 'Computer screen'),
              closeLabel: this.uiText($r('app.string.chat_pip_hide_screen'), 'Hide screen'),
              dark: this.dark(),
              fallbackAspect: 16 / 9,
              onOpen: () => { this.onOpenScreenFullscreen?.(); },
              onClose: () => { this.screenPipDismissed = true; }
            })
          } else if (this.showsBrowserPIP()) {
            ChatLivePIP({
              preview: this.browserPipPreview!,
              label: this.uiText($r('app.string.chat_pip_browser_page'), 'Browser page'),
              closeLabel: this.uiText($r('app.string.chat_pip_hide_browser'), 'Hide browser'),
              dark: this.dark(),
              fallbackAspect: 4 / 3,
              onOpen: () => { this.onOpenBrowserWorkspace?.(); },
              onClose: () => { this.browserPipDismissed = true; }
            })
          }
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
          if (this.turnMarks.length > 1 && !this.finding) {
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
        }
        .width('100%')
        .layoutWeight(1)
      }
      if (!this.showTerminal) {
        if (this.scheduledSend !== undefined) {
          ScheduledSendStrip({
            send: this.scheduledSend,
            dark: this.dark(),
            zh: this.zh,
            onEdit: () => { this.openScheduledSend(''); },
            onSendNow: () => { this.saveScheduledSend(this.scheduledSend?.text ?? '', Date.now()); },
            onCancel: () => { this.cancelScheduledSend(); }
          })
        }
        if (this.finding) {
          AgentFindBar({
            query: this.findQuery, index: this.findIndex, count: this.findHits.length,
            loadingOlder: this.findLoading, hasOlder: this.hasMore, dark: this.dark(),
            onQuery: (value: string) => { this.changeFindQuery(value); },
            onStep: (delta: number) => { this.findStep(delta); },
            onClose: () => { this.closeFind(); }
          })
        } else {
          if (this.activeSubagents().length > 0) {
            AgentSubagentTray({
              items: this.activeSubagents(),
              expanded: this.subagentsExpanded,
              dark: this.dark(),
              zh: this.zh,
              effects: this.effectsEnabled,
              onToggle: () => { this.subagentsExpanded = !this.subagentsExpanded; },
              onOpen: (tool: HerdrToolCall) => { this.openSubagent(tool); }
            })
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
          }
          this.gamesHint()
          if (this.canShowShipActions()) {
            AgentShipActions({
              zh: this.zh,
              dark: this.dark(),
              busy: this.sending,
              onSend: (prompt: string) => { this.send(prompt); }
            })
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
          }
          this.composer()
        }
      }
      }
      .width('100%')
      .height('100%')
      if (this.flightVisible) {
        Text(this.flightText)
          .fontSize(Tokens.textBody)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .width('100%')
          .scale({ x: 1 - 0.04 * this.flightProgress, y: 1 - 0.04 * this.flightProgress })
          .offset({
            x: this.flightX() - this.chatRootWidth / 2,
            y: this.flightY() - this.chatRootHeight / 2
          })
          .hitTestBehavior(HitTestMode.None)
          .zIndex(1000)
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_before: Area, after: Area) => {
      this.rootOriginX = Number(after.globalPosition.x);
      this.rootOriginY = Number(after.globalPosition.y);
      this.chatRootWidth = Number(after.width);
      this.chatRootHeight = Number(after.height);
    })
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
        immersive: true, tint: this.fg(), dark: this.dark(), label: 'Back',
        onTap: () => { this.onBack?.(); }
      })
      Column({ space: 0 }) {
        Button() {
          Row({ space: 4 }) {
            Text(this.title.length > 0 ? this.title : 'Chat')
              .fontSize(Tokens.textBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.fg())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('⌄').fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
          .width('100%')
        }
        .height(24)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .bindMenu(this.paneBoard !== undefined ? this.paneBoardMenu() : this.terminalMenu())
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
      if (!this.showTerminal) {
        Button($r('app.string.agent_find')).fontSize(Tokens.textCaption).height(30)
          .padding({ left: 8, right: 8 }).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.agent_find'))
          .onClick(() => { this.openFind(); })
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
            this.clearGamesHintTimer();
            this.gamesHintDue = false;
          } else {
            this.loadLatest();
            this.scheduleGamesHint();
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
  private terminalMenu() {
    Menu() {
      MenuItem({ content: 'New Terminal' }) {
        MenuItem({ content: 'Split Right' }).onClick(() => { this.splitTerminal(TerminalSide.Right); })
        MenuItem({ content: 'Split Down' }).onClick(() => { this.splitTerminal(TerminalSide.Down); })
      }
      if (this.isPlainTerminal()) {
        MenuItem({ content: 'Close Terminal' }).onClick(() => { this.closeTerminal(); })
      }
    }
  }

  private isPlainTerminal(): boolean {
    if (this.herdr === undefined) return false;
    const pane = this.herdr.snapshot.pane(this.paneID);
    return pane !== undefined && pane.agent.length === 0;
  }

  private splitTerminal(side: TerminalSide): void {
    const client = this.herdr;
    if (client === undefined || this.paneID.length === 0) return;
    this.error = '';
    client.splitTerminal(this.paneID, side).then((made: string | undefined) => {
      if (made !== undefined && made.length > 0) this.onOpenPane?.(made);
    }).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not open a terminal.';
    });
  }

  private closeTerminal(): void {
    const client = this.herdr;
    const pane = client?.snapshot.pane(this.paneID);
    if (client === undefined || pane === undefined || pane.agent.length > 0) return;
    this.error = '';
    client.closeTerminal(this.paneID).then(() => { this.onBack?.(); }).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not close the terminal.';
    });
  }

  @Builder
  private paneBoardMenu() {
    if (this.paneBoard !== undefined) {
      Menu() {
        MenuItem({ content: this.paneBoard.board.name, labelInfo: boardColumn(this.paneBoard.card.column).title })
          .onClick(() => {
            Haptics.selection();
            if (this.paneBoard !== undefined) this.onOpenPaneBoard?.(this.paneID, this.paneBoard.board.id);
          })
      }
    }
  }

  @Builder
  private statusChips() {
    if (!this.showTerminal && (this.goalDetail !== undefined || this.swarmSnapshot !== undefined)) {
      Scroll() {
        Row({ space: Tokens.spaceSm }) {
          if (this.goalEnabled() && this.goalDetail !== undefined) {
            GoalLoopChip({ detail: this.goalDetail, skew: this.herdr?.goalLoopSkew ?? 0, dark: this.dark(), zh: this.zh,
              onActivate: () => { this.goalShown = true; } })
          }
          if (this.swarmSnapshot !== undefined) {
            SwarmStrip({ snapshot: this.swarmSnapshot, dark: this.dark(), zh: this.zh,
              onActivate: () => { this.swarmShown = true; } })
          }
        }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
    }
  }

  @Builder
  private goalSheet() {
    GoalLoopPanel({
      detail: this.goalDetail,
      agent: this.currentAgent(),
      working: this.status === 'working',
      skew: this.herdr?.goalLoopSkew ?? 0,
      dark: this.dark(),
      zh: this.zh,
      send: (command: string) => { this.sendGoalCommand(command); },
      onDismiss: () => { this.goalShown = false; }
    })
  }

  @Builder
  private swarmSheet() {
    if (this.swarmSnapshot !== undefined) {
      SwarmPanel({
        snapshot: this.swarmSnapshot,
        arrived: this.swarmArrived,
        dark: this.dark(),
        zh: this.zh,
        post: (text: string, channel: string) => this.postToSwarm(text, channel),
        kill: (name: string) => this.killSwarmMember(name),
        end: () => this.endSwarm(),
        onDismiss: () => { this.swarmShown = false; },
        onOpenPane: (paneID: string) => { this.swarmShown = false; this.onOpenPane?.(paneID); }
      })
    }
  }

  @Builder
  private gamesHint() {
    if (this.showGamesHint()) {
      AgentGamesTip({
        tip: AgentGames.fromKey(this.selectedGame).tip,
        dark: this.dark(),
        onOpen: () => { this.openGamesFromWorking(); },
        onDismiss: () => { this.snoozeGamesHint(); }
      })
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
    }
  }

  private showGamesHint(): boolean {
    return !this.showTerminal && this.status === 'working' && this.gamesHintDue && !this.gamesHintOpened &&
      !this.stopping && !this.finding && !this.composerFocused &&
      GamesHint.shows(this.gamesHintOff, this.gamesHintSnoozedUntil);
  }

  private clearGamesHintTimer(): void {
    if (this.gamesHintTimer !== -1) clearTimeout(this.gamesHintTimer);
    this.gamesHintTimer = -1;
  }

  private turnAskedAt(): number | undefined {
    let asked = this.askedAt;
    for (const item of this.feed.items) {
      if (item.kind === AgentChatKind.User && !item.queued && item.time > asked) asked = item.time;
    }
    return asked > 0 ? asked : undefined;
  }

  private scheduleGamesHint(): void {
    this.clearGamesHintTimer();
    if (!this.active || this.status !== 'working' || this.showTerminal) {
      this.gamesHintDue = false;
      return;
    }
    const appearedAt = this.workingAppearedAt > 0 ? this.workingAppearedAt : Date.now();
    const start = GamesHint.usableTurnStart(this.turnAskedAt(), appearedAt);
    const wait = start + GamesHint.AFTER_MS - Date.now();
    if (wait <= 0) {
      this.gamesHintDue = true;
      return;
    }
    this.gamesHintDue = false;
    this.gamesHintTimer = setTimeout(() => {
      this.gamesHintTimer = -1;
      if (this.active && this.status === 'working' && !this.showTerminal) this.gamesHintDue = true;
    }, wait);
  }

  private snoozeGamesHint(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    Haptics.selection();
    this.gamesHintSnoozedUntil = Date.now() + GamesHint.SNOOZE_MS;
    if (context !== undefined) GamesHint.snooze(context);
  }

  private openGamesFromWorking(): void {
    Haptics.selection();
    this.gamesHintOpened = this.status === 'working';
    this.onOpenGames?.(this.paneID, this.title, this.statusLabel(),
      this.status === 'working', this.status === 'blocked', this.gameActivity(), this.gamesStartedAt());
  }

  private notifyGamesContext(): void {
    this.onGamesContextChanged?.(this.paneID, this.title, this.statusLabel(),
      this.status === 'working', this.status === 'blocked', this.gameActivity(), this.gamesStartedAt());
  }

  /** Keep the strip on the same turn start/fallback as the mobile working bar. */
  private gamesStartedAt(): number {
    const appearedAt = this.workingAppearedAt > 0 ? this.workingAppearedAt : Date.now();
    return GamesHint.usableTurnStart(this.turnAskedAt(), appearedAt);
  }

  private gameActivity(): string {
    for (let i = this.feed.items.length - 1; i >= 0; i--) {
      const item = this.feed.items[i];
      const tool = item?.tool;
      if (item?.kind !== AgentChatKind.Tool || tool === undefined || tool.done) continue;
      const parts: string[] = [];
      if (tool.name.length > 0) parts.push(tool.name);
      if (tool.summary.length > 0) parts.push(tool.summary);
      return parts.join(' ');
    }
    return '';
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
      if (this.showDockOutputs) {
        MenuItem({ content: 'Outputs' }).onClick(() => { this.openDock('outputs'); })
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

  private onAgentPipStatusChanged(): void {
    const working = this.status === AgentStatus.Working;
    if (working && !this.pipWasWorking) {
      this.screenPipDismissed = false;
      this.browserPipDismissed = false;
      this.browserPipArmed = false;
    } else if (!working) {
      this.browserPipArmed = false;
    }
    this.pipWasWorking = working;
    this.syncAgentPipActivity();
  }

  private syncAgentPipActivity(): AgentPipActivity {
    const activity = AgentPipActivity.latest(this.feed.items, this.status === AgentStatus.Working);
    if (activity.browser) this.browserPipArmed = true;
    return activity;
  }

  private showsScreenPIP(): boolean {
    return this.screenPipPreview !== undefined && !this.screenPipDismissed &&
      AgentPipActivity.latest(this.feed.items, this.status === AgentStatus.Working).screen;
  }

  private showsBrowserPIP(): boolean {
    return this.browserPipPreview !== undefined && this.browserPipArmed &&
      !this.browserPipDismissed && !this.showsScreenPIP();
  }

  private currentAgent(): string {
    return this.herdr?.snapshot.pane(this.paneID)?.agent ?? '';
  }

  private uiText(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  onSideChatReturnChanged(): void {
    this.applySideChatReturn();
  }

  private applySideChatReturn(): void {
    const returned = this.sideChatReturn;
    if (returned === undefined || returned.token === this.appliedSideChatReturnToken) return;
    this.appliedSideChatReturnToken = returned.token;
    this.sideBack = returned.text;
    this.onSideChatReturnConsumed?.(returned.token);
  }

  private sideChatOffered(): boolean {
    if (!this.showSideChat || this.herdr === undefined || this.herdr.isClosed() || this.paneID.length === 0) return false;
    const pane = this.herdr.snapshot.pane(this.paneID);
    return pane !== undefined && pane.hasChat() && pane.sessionID.length > 0 && pane.cwd.length > 0;
  }

  private sideAgent(): SideAgent | undefined {
    const herdr = this.herdr;
    const pane = herdr?.snapshot.pane(this.paneID);
    if (herdr === undefined || pane === undefined || !pane.hasChat() || pane.sessionID.length === 0 || pane.cwd.length === 0) return undefined;
    const machine = herdr.snapshot.workspace(pane.workspaceID)?.machine ?? '';
    return new SideAgent(SideAgent.LOCAL_HOST, pane.id, pane.sessionID, pane.agent,
      pane.cwd, this.title.length > 0 ? this.title : pane.displayName(), machine.length > 0);
  }

  private openSideChat(question?: string, reply?: ReplyTo): boolean {
    if (!this.sideChatOffered()) return false;
    const agent = this.sideAgent();
    const open = this.onOpenSideChat;
    if (agent === undefined || open === undefined) return false;
    const parent = new ThreadSummary();
    parent.id = agent.parent();
    parent.title = agent.title;
    open(new SideChatLaunch(parent, undefined, question, reply, agent));
    return true;
  }

  /** A held agent message can be quoted into a new side chat, matching the phone message actions. */
  private askAboutMessage(messageId: string, role: string, text: string): void {
    const passage = text.trim();
    if (passage.length === 0) return;
    const reply = ReplyTo.build(messageId, this.paneID, role, passage);
    const cite = Cite.build(messageId, this.paneID, passage);
    if (reply === undefined || cite === undefined) return;
    reply.cite = cite;
    this.openSideChat(undefined, reply);
  }

  /** Long-pressing a saved user or agent message opens its passage selector. */
  private openQuoteSelection(item: AgentChatItem): void {
    if (!this.sideChatOffered() || item.id.length === 0 || item.id.startsWith('sending-') ||
      (item.kind !== AgentChatKind.User && item.kind !== AgentChatKind.Assistant) || item.text.trim().length === 0) {
      return;
    }
    const shown = item.kind === AgentChatKind.User ? BoardContextFold.shown(item.text) : item.text;
    if (shown.trim().length === 0) return;
    this.quoteSelectionMessageId = item.id;
    this.quoteSelectionRole = item.kind === AgentChatKind.User ? 'user' : 'assistant';
    this.quoteSelectionText = shown;
    this.quoteSelectionStart = 0;
    this.quoteSelectionEnd = 0;
    this.quoteSelectionShown = true;
  }

  private selectedQuotePassage(): string {
    return selectedPassage(this.quoteSelectionText, this.quoteSelectionStart, this.quoteSelectionEnd);
  }

  private quoteSelectionCopyAll(): void {
    if (this.quoteSelectionText.length === 0) return;
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.quoteSelectionText);
    pasteboard.getSystemPasteboard().setData(data).catch(() => {
      Logger.warn('could not copy selected message text');
    });
  }

  private openSelectedPassageInSideChat(): void {
    const messageId = this.quoteSelectionMessageId;
    const passage = this.selectedQuotePassage();
    if (messageId.length === 0 || passage.length === 0 || this.quoteSelectionRole.length === 0) return;
    this.quoteSelectionShown = false;
    this.askAboutMessage(messageId, this.quoteSelectionRole, passage);
  }

  @Builder
  private quoteSelectionSheet() {
    Column({ space: Tokens.spaceMd }) {
      Text(this.zh ? '选择要引用的内容' : 'Select text to quote')
        .fontSize(Tokens.textHeadline)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .width('100%')
      Text(this.zh ? '拖动选择手柄来选取一段文字。' : 'Drag the selection handles to choose a passage.')
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
      Scroll() {
        Text(this.quoteSelectionText)
          .fontSize(Tokens.textBody)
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
          .onClick(() => { this.quoteSelectionCopyAll(); })
        Blank()
        if (this.sideChatOffered()) {
          Button(this.uiText($r('app.string.chat_ask_in_side_chat'), this.zh ? '在旁聊中提问' : 'Ask in Side Chat'))
            .height(42)
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
            .borderRadius(21)
            .fontColor(this.fg())
            .backgroundColor(this.inputColor())
            .enabled(this.selectedQuotePassage().length > 0)
            .onClick(() => { this.openSelectedPassageInSideChat(); })
        }
        Button(this.zh ? '完成' : 'Done')
          .height(42)
          .borderRadius(21)
          .fontColor(this.fg())
          .backgroundColor(this.inputColor())
          .onClick(() => { this.quoteSelectionShown = false; })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(Tokens.spaceLg)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private quoteBlock(text: string): string {
    return text.trim().split(/\r?\n/).map((line: string) => line.trim().length === 0 ? '>' : `> ${line.trim()}`).join('\n');
  }

  private goalEnabled(): boolean {
    return this.showGoals && GoalLoopCommands.supports(this.currentAgent()) && this.herdr?.ongoingSupported === true;
  }

  private refreshGoalLoop(epoch: number, client: HerdrClient | undefined, paneID: string): void {
    if (client === undefined || paneID.length === 0 || !this.current(epoch, client, paneID) || !client.ongoingSupported) return;
    client.loadOngoing(paneID).then(() => {
      if (!this.current(epoch, client, paneID)) return;
      this.goalDetail = client.ongoing.get(paneID);
      if (this.ongoingTimer !== -1) clearTimeout(this.ongoingTimer);
      this.ongoingTimer = setTimeout(() => {
        this.ongoingTimer = -1;
        this.refreshGoalLoop(epoch, client, paneID);
      }, 30000);
    }).catch(() => {});
  }

  private sendGoalCommand(command: string): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || paneID.length === 0 || command.trim().length === 0) return;
    client.prompt(paneID, command).then(() => {
      if (!this.current(epoch, client, paneID)) return;
      this.refreshGoalLoopAfterCommand(epoch, client, paneID);
    }).catch((error: Error) => {
      if (this.current(epoch, client, paneID)) this.error = error.message;
    });
  }

  /** Mirrors iOS/Android: read one second after the command, then five
   *  seconds after that read. These reads never take over the 30s poll timer. */
  private async refreshGoalLoopAfterCommand(epoch: number, client: HerdrClient, paneID: string): Promise<void> {
    await this.waitForGoalLoopRefresh(1000);
    if (!this.current(epoch, client, paneID)) return;
    try {
      await client.loadOngoing(paneID);
      if (this.current(epoch, client, paneID)) this.goalDetail = client.ongoing.get(paneID);
    } catch (_) {}
    await this.waitForGoalLoopRefresh(5000);
    if (!this.current(epoch, client, paneID)) return;
    try {
      await client.loadOngoing(paneID);
      if (this.current(epoch, client, paneID)) this.goalDetail = client.ongoing.get(paneID);
    } catch (_) {}
  }

  private waitForGoalLoopRefresh(delay: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => { setTimeout(() => { resolve(); }, delay); });
  }

  private scheduleSwarmPoll(delay: number): void {
    if (this.swarmPollTimer !== -1) clearTimeout(this.swarmPollTimer);
    this.swarmPollTimer = -1;
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || paneID.length === 0 || !this.active || client.isClosed()) return;
    this.swarmPollTimer = setTimeout(() => {
      this.swarmPollTimer = -1;
      this.pollSwarm(epoch, client, paneID);
    }, delay);
  }

  private async pollSwarm(epoch: number, client: HerdrClient, paneID: string): Promise<void> {
    if (!this.current(epoch, client, paneID)) return;
    let delay = 10000;
    try {
      const reply = await client.readSwarm(paneID, this.swarmEtag);
      if (!this.current(epoch, client, paneID)) return;
      if (reply.state === 'full' && reply.snapshot !== undefined) {
        this.swarmEtag = reply.snapshot.etag;
        this.recordSwarmSnapshot(reply.snapshot);
        delay = 2000;
      } else if (reply.state === 'unchanged') {
        delay = 2000;
      } else {
        this.swarmEtag = '';
        this.swarmSnapshot = undefined;
        this.swarmArrived = new Map<number, number>();
        delay = 5000;
      }
    } catch (e) {
      delay = 10000;
    }
    this.scheduleSwarmPoll(delay);
  }

  private recordSwarmSnapshot(next: SwarmSnapshot): void {
    const previous = this.swarmSnapshot;
    const arrived = new Map<number, number>();
    if (previous?.info.id === next.info.id) {
      const now = Date.now();
      for (const entry of this.swarmArrived.entries()) {
        const seq = entry[0];
        const at = entry[1];
        if (now - at < 3000) arrived.set(seq, at);
      }
      for (const post of next.posts) {
        if (!previous.posts.some((old: SwarmPost) => old.seq === post.seq)) arrived.set(post.seq, now);
      }
    }
    this.swarmArrived = arrived;
    this.swarmSnapshot = next;
  }

  private async postToSwarm(text: string, channel: string): Promise<void> {
    const client = this.herdr;
    const id = this.swarmSnapshot?.info.id;
    if (client === undefined || id === undefined) return;
    await client.postSwarm(id, text, channel);
    this.scheduleSwarmPoll(0);
  }

  private async killSwarmMember(name: string): Promise<void> {
    const client = this.herdr;
    const id = this.swarmSnapshot?.info.id;
    if (client === undefined || id === undefined) return;
    await client.killSwarmMember(id, name);
    this.scheduleSwarmPoll(0);
  }

  private async endSwarm(): Promise<void> {
    const client = this.herdr;
    const id = this.swarmSnapshot?.info.id;
    if (client === undefined || id === undefined) return;
    await client.endSwarm(id);
    this.scheduleSwarmPoll(0);
  }

  private changeComposerDraft(value: string): void {
    this.draft = value;
    const slash = AgentLaunchCommand.slashQuery(value);
    if (slash === undefined) this.promptPickerClosed = false;
    this.saveComposerDraft();
    if (slash !== undefined && !this.promptsLoaded && !this.promptsLoading) {
      const client = this.herdr;
      const paneID = this.paneID;
      if (client === undefined || paneID.length === 0) return;
      this.promptsLoading = true;
      client.savedPrompts().then((prompts: PromptInfo[]) => {
        if (client === this.herdr && paneID === this.paneID) {
          this.promptSuggestions = prompts;
          this.promptsLoaded = true;
        }
      }).catch(() => {}).finally(() => {
        if (client === this.herdr && paneID === this.paneID) this.promptsLoading = false;
      });
    }
  }

  private promptMatches(): PromptInfo[] {
    const slash = this.promptPickerClosed ? undefined : AgentLaunchCommand.slashQuery(this.draft);
    if (slash === undefined) return [];
    const query = slash.toLowerCase();
    return this.promptSuggestions.slice().filter((prompt: PromptInfo) =>
      query.length === 0 || prompt.name.toLowerCase().includes(query) || prompt.content.toLowerCase().includes(query))
      .sort((a: PromptInfo, b: PromptInfo) => {
        const score = (prompt: PromptInfo): number => prompt.name.toLowerCase().startsWith(query) ? 0 :
          prompt.name.toLowerCase().includes(query) ? 1 : 2;
        return score(a) - score(b);
      }).slice(0, 8);
  }

  private choosePrompt(prompt: PromptInfo): void {
    this.promptPickerClosed = true;
    this.draft = prompt.content;
    this.saveComposerDraft();
  }

  @Builder
  private promptPicker() {
    if (this.promptMatches().length > 0) {
      Column({ space: 4 }) {
        ForEach(this.promptMatches(), (prompt: PromptInfo) => {
          Column({ space: 2 }) {
            Text(prompt.name).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
            if (prompt.content.length > 0) {
              Text(prompt.content).fontSize(Tokens.textCaption).fontColor(this.secondary())
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(8).borderRadius(8)
          .backgroundColor(this.inputColor()).onClick(() => { this.choosePrompt(prompt); })
        }, (prompt: PromptInfo) => `saved-${prompt.id}`)
      }
      .width('100%').padding(8).borderRadius(12).backgroundColor(this.dark() ? Palette.cardDark : Palette.card)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    }
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (this.rewindNotice.length > 0) {
        Text(this.rewindNotice)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      }
      if (this.legionClient !== undefined && this.paneID.length > 0) {
        LegionChatBar({
          client: this.legionClient,
          reference: `herdr:${this.paneID}`,
          dark: this.dark(),
          zh: this.zh,
          openRequest: this.legionOpenRequest,
          onOpenRequestConsumed: (token: string) => { this.onLegionOpenRequestConsumed?.(token); },
          onOpenRef: (open: LeadOpen) => { this.onOpenLeadRef?.(open); }
        })
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      this.promptPicker()
      Column({ space: 6 }) {
        if (AgentQueueEdit.canEdit(this.queuedMessages)) {
          Row({ space: 8 }) {
            Text(this.zh ? `等待中的消息 · ${this.queuedMessages.length}` : `Queued · ${this.queuedMessages.length}`)
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
            Button(this.uiText($r('app.string.chat_hold_edit'), 'Edit'))
              .fontSize(Tokens.textCaption).height(28).padding({ left: 8, right: 8 })
              .fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .enabled(!this.sending && !this.attaching)
              .onClick(() => { this.editQueued(); })
          }
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        if (this.editingMessageID.length > 0) {
          Row({ space: 8 }) {
            Text(this.uiText($r('app.string.chat_hold_edit'), 'Edit'))
              .fontSize(Tokens.textCaption).fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .layoutWeight(1)
            IconButton({ icon: $r('sys.symbol.xmark'), iconSize: 14, diameter: 28,
              tint: this.secondary(), dark: this.dark(), label: this.zh ? '取消编辑' : 'Cancel edit',
              onTap: () => { this.cancelMessageEdit(); } })
          }
          .width('100%').padding({ left: 10, right: 6, top: 5, bottom: 5 })
          .borderRadius(10).backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark() ? '#f28b82' : '#d64545')
            .width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        if (this.sideBack.length > 0) {
          Row({ space: Tokens.spaceSm }) {
            Column({ space: 2 }) {
              Text(this.uiText($r('app.string.chat_side_chat'), this.zh ? '旁聊' : 'Side Chat'))
                .fontSize(Tokens.textCaption)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
              Text(this.sideBack)
                .fontSize(Tokens.textCaption)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .maxLines(4)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            IconButton({
              icon: $r('sys.symbol.xmark'),
              iconSize: 14,
              diameter: 28,
              tint: this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground,
              dark: this.dark(),
              label: this.uiText($r('app.string.chat_close_side_chat'), this.zh ? '关闭旁聊' : 'Close Side Chat'),
              onTap: () => { this.sideBack = ''; }
            })
          }
          .width('100%')
          .padding({ left: 10, right: 6, top: 7, bottom: 7 })
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        if (this.quoteTexts.length > 0) {
          Column({ space: 6 }) {
            ForEach(this.quoteTexts, (quote: string, index: number) => {
              Row({ space: 8 }) {
                Rect().width(2).height(36).fill(this.secondary())
                Text(quote)
                  .fontSize(Tokens.textCaption)
                  .fontColor(this.secondary())
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Button('×')
                  .fontSize(Tokens.textBody)
                  .height(28)
                  .width(28)
                  .fontColor(this.secondary())
                  .backgroundColor(Color.Transparent)
                  .onClick(() => {
                    const kept = this.quoteTexts.slice();
                    kept.splice(index, 1);
                    this.quoteTexts = kept;
                    this.saveComposerDraft();
                  })
              }
              .width('100%')
              .padding({ left: 10, right: 6, top: 6, bottom: 6 })
              .borderRadius(10)
              .backgroundColor(this.inputColor())
            }, (quote: string, index: number) => `${index}:${quote}`)
          }
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        if (this.attachments.length > 0) {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.attachments, (file: AgentAttachment) => {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.doc_text'))
                    .fontSize(14)
                    .fontColor([this.failed(file) ? '#d64545' : this.secondary()])
                  Text(file.uploading ? `${file.name} · …` : file.name)
                    .fontSize(Tokens.textCaption)
                    .fontColor(this.failed(file) ? '#d64545' : this.fg())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 160 })
                  Button('×')
                    .fontSize(Tokens.textCaption)
                    .height(20)
                    .width(20)
                    .backgroundColor(Color.Transparent)
                    .fontColor(this.secondary())
                    .onClick(() => { this.removeAttachment(file.id); })
                }
                .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(this.inputColor())
              }, (file: AgentAttachment) => file.id)
            }
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        Row({ space: 8 }) {
          IconButton({
            icon: $r('sys.symbol.paperclip'),
            iconSize: 18,
            diameter: 36,
            tint: this.secondary(),
            dark: this.dark(),
            label: this.zh ? '添加附件' : 'Attach a file',
            interactive: !this.sending && !this.attaching && this.paneID.length > 0,
            onTap: () => { this.openAttachMenu(); }
          })
          if (this.showScheduledSend) {
            IconButton({
              icon: $r('sys.symbol.clock'),
              iconSize: 18,
              diameter: 36,
              tint: this.secondary(),
              dark: this.dark(),
              label: this.zh ? '计划发送' : 'Schedule a Send',
              interactive: !this.sending && this.paneID.length > 0,
              onTap: () => { this.openScheduledSend(this.draft); }
            })
          }
          if (this.goalEnabled()) {
            Button(this.zh ? '目标' : 'Goal')
              .fontSize(Tokens.textCaption).height(36).padding({ left: 9, right: 9 })
              .fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .enabled(!this.sending && this.paneID.length > 0)
              .onClick(() => { this.goalShown = true; })
          }
          TextInput({ placeholder: 'Message the agent…', text: this.draft })
            .layoutWeight(1)
            .height(40)
            .borderRadius(10)
            .backgroundColor(this.effectsEnabled ? Color.Transparent : this.inputColor())
            .fontColor(this.fg())
            .placeholderColor(this.secondary())
            .enabled(!this.sending)
            .onChange((value: string) => {
              this.changeComposerDraft(value);
            })
            .onSubmit(() => {
              this.send();
            })
            .onFocus(() => { this.composerFocused = true; })
            .onBlur(() => { this.composerFocused = false; })
            .onAreaChange((_before: Area, after: Area) => {
              this.composerOriginX = Number(after.globalPosition.x) + Number(after.width) / 2;
              this.composerOriginY = Number(after.globalPosition.y) + Number(after.height) / 2;
            })
          Button('Send')
            .fontSize(Tokens.textBody)
            .height(40)
            .borderRadius(10)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .enabled(!this.sending && (this.draft.trim().length > 0 || this.readyAttachments() > 0))
            .onClick(() => {
              this.send();
            })
        }
        .width('100%')
        .padding(8)
        .borderRadius(22)
        .backgroundColor(this.composerFill())
        .backdropBlur(this.composerBlur())
        .border({ width: 0.8, color: this.dark() ? Palette.borderDark : Palette.border })
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
      }
      .width('100%')
      .onAreaChange((_before: Area, after: Area) => {
        this.sendRippleOriginX = Number(after.globalPosition.x) + Number(after.width) / 2;
        this.sendRippleOriginY = Number(after.globalPosition.y);
      })
    }
    .width('100%')
  }

  @Builder
  private scheduledSendSheet() {
    ScheduledSendSheet({
      current: this.scheduledSend,
      initialText: this.scheduleInitialText,
      dark: this.dark(),
      zh: this.zh,
      schedule: (text: string, at: number) => this.saveScheduledSend(text, at),
      cancel: () => this.cancelScheduledSend(),
      onDismiss: () => { this.scheduleShown = false; }
    })
  }

  private openScheduledSend(initialText: string): void {
    if (this.paneID.length === 0 || this.herdr === undefined) {
      return;
    }
    this.scheduleInitialText = initialText;
    this.scheduleShown = true;
  }

  /** The phones show Ship only for an agent pane with a settled last reply. */
  private canShowShipActions(): boolean {
    const pane = this.herdr?.snapshot.pane(this.paneID);
    if (!this.showShip || this.sending || this.status === AgentStatus.Working ||
      this.status === AgentStatus.Blocked || pane?.agent === undefined || pane.agent.length === 0 ||
      this.draft.trim().length > 0 || this.attachments.length > 0) {
      return false;
    }
    let lastAssistant = -1;
    let lastUser = -1;
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].item.kind === AgentChatKind.Assistant) lastAssistant = i;
      if (this.rows[i].item.kind === AgentChatKind.User) lastUser = i;
    }
    return lastAssistant >= 0 && lastUser <= lastAssistant;
  }

  /** Reads an agent transcript row aloud; tapping it again stops playback. */
  private toggleAgentSpeech(id: string, text: string): void {
    if (this.speakingID === id) {
      this.speechReader.stop();
      this.speakingID = '';
      return;
    }
    this.speakingID = id;
    const context = this.getUIContext().getHostContext();
    const voiceAudio = this.voiceHost?.voiceAudio === undefined
      ? undefined : (chunk: string): Promise<Uint8Array | undefined> => this.voiceHost!.voiceAudio!(chunk);
    this.speechReader.speak(text, context as common.Context | undefined, voiceAudio, SpeechPrefs.phoneFirst())
      .then((ok: boolean) => {
        if (this.speakingID !== id) return;
        this.speakingID = '';
        if (!ok) this.error = 'Text to speech is unavailable on this device.';
      });
  }

  private agentSpeechID(rowID: string): string {
    return `${this.paneID}:${rowID}`;
  }

  private liveThought(row: AgentChatRow): boolean {
    if (this.status !== AgentStatus.Working || this.feed.items.length === 0) return false;
    const last = this.feed.items[this.feed.items.length - 1];
    return last.kind === AgentChatKind.Thinking && row.items.some((item: AgentChatItem) => item.id === last.id);
  }

  private setStepFold(id: string, open: boolean): void {
    const next = new Map<string, boolean>(this.stepFoldChoices);
    next.set(id, open);
    Haptics.selection();
    this.getUIContext().animateTo({
      duration: this.effectsEnabled ? 280 : 0,
      // iOS Motion.snappy and Android Motion.spring(0.28, 1.0).
      curve: curves.springCurve(0, 1, 503.86, 44.88)
    }, () => {
      this.stepFoldChoices = next;
    });
  }

  private setThoughtFold(id: string, open: boolean): void {
    const next = new Map<string, boolean>(this.thoughtFoldChoices);
    next.set(id, open);
    Haptics.selection();
    this.getUIContext().animateTo({
      duration: this.effectsEnabled ? 280 : 0,
      // iOS Motion.snappy and Android Motion.spring(0.28, 1.0).
      curve: curves.springCurve(0, 1, 503.86, 44.88)
    }, () => {
      this.thoughtFoldChoices = next;
    });
  }

  private saveScheduledSend(text: string, at: number): Promise<boolean> {
    const client = this.herdr;
    const paneID = this.paneID;
    const normalized = text.trim();
    if (client === undefined || paneID.length === 0 || normalized.length === 0) {
      return Promise.resolve(false);
    }
    return client.setScheduledSend(paneID, normalized, at).then((send: ScheduledSend) => {
      if (paneID === this.paneID && this.draft.trim() === normalized) {
        this.draft = '';
        this.saveComposerDraft();
      }
      this.scheduledSend = send;
      return true;
    }).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not schedule the send.';
      return false;
    });
  }

  private cancelScheduledSend(): Promise<boolean> {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0) {
      return Promise.resolve(false);
    }
    return client.cancelScheduledSend(paneID).then(() => {
      this.scheduledSend = undefined;
      return true;
    }).catch((error: Error) => {
      this.error = error.message.length > 0 ? error.message : 'Could not cancel the scheduled send.';
      return false;
    });
  }

  private async editQueued(): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || !AgentQueueEdit.canEdit(this.queuedMessages) || this.sending) return;
    this.error = '';
    try {
      const back: AgentQueueBack = await AgentQueueEdit.take(new AgentQueueBackendProxy(client), paneID);
      if (client !== this.herdr || paneID !== this.paneID) return;
      const split = AgentChatQuotes.splitAll(AgentQueueEdit.display(back.text));
      this.draft = AgentChatQuotes.inFront(split.text, this.draft);
      const restoredQuotes = split.quotes.filter((quote: string) => !this.quoteTexts.includes(quote));
      this.quoteTexts = restoredQuotes.concat(this.quoteTexts);
      const files: AgentAttachment[] = [];
      for (const path of back.attachments) {
        const file = new AgentAttachment(HerdrSent.fileName(path), '', new Uint8Array(0));
        file.path = path;
        file.uploading = false;
        files.push(file);
      }
      this.attachments = files.concat(this.attachments);
      this.queuedMessages = [];
      this.promptPickerClosed = false;
      this.saveComposerDraft();
    } catch (error) {
      if (client !== this.herdr || paneID !== this.paneID) return;
      const failure = error as Error;
      if (error instanceof AgentActionError && error.code === 'queue_empty') {
        this.error = this.uiText($r('app.string.agent_queue_already_taken'),
          "The agent already has this message, so it can't be changed any more.");
      } else if (error instanceof AgentActionError && error.code === 'agent_blocked') {
        this.error = this.uiText($r('app.string.agent_queue_blocked'), 'The agent is waiting for your answer. Answer it first.');
      } else {
        this.error = failure.message.length > 0 ? failure.message : this.uiText($r('app.string.chat_send_retry'), 'Retry');
      }
    }
  }

  private messageTurnUser(item: AgentChatItem): AgentChatItem | undefined {
    if (item.kind === AgentChatKind.User) return item;
    if (item.kind !== AgentChatKind.Assistant) return undefined;
    const at = this.feed.items.findIndex((message: AgentChatItem) => message.id === item.id);
    for (let i = at - 1; i >= 0; i--) {
      const message = this.feed.items[i];
      if (message.kind === AgentChatKind.User && !message.queued) return message;
    }
    return undefined;
  }

  private openMessageActions(item: AgentChatItem): void {
    if (item.id.length === 0 || item.id.startsWith('sending-') || item.kind === AgentChatKind.Teammate) return;
    const pane = this.herdr?.snapshot.pane(this.paneID);
    const canRewind = AgentRewind.rewindable(pane);
    const canBranch = AgentRewind.branchable(pane) &&
      (item.kind === AgentChatKind.User || item.kind === AgentChatKind.Assistant) && !item.queued;
    const turnUser = this.messageTurnUser(item);
    const actions: SheetInfo[] = [];
    if (item.kind === AgentChatKind.User && !item.queued && canRewind) {
      actions.push({ title: this.uiText($r('app.string.chat_hold_edit'), 'Edit'), action: () => { this.editMessage(item); } });
      actions.push({ title: this.uiText($r('app.string.chat_send_retry'), 'Retry'), action: () => { this.retryMessage(item); } });
    } else if (item.kind === AgentChatKind.Assistant && turnUser !== undefined && canRewind) {
      actions.push({ title: this.uiText($r('app.string.chat_send_retry'), 'Retry'), action: () => { this.retryMessage(turnUser); } });
    }
    if (canBranch) {
      actions.push({ title: this.uiText($r('app.string.agent_message_branch'), 'Branch'), action: () => { this.branchMessage(item); } });
    }
    if (canRewind && turnUser !== undefined) {
      actions.push({ title: this.uiText($r('app.string.agent_message_rewind'), 'Rewind to here'),
        action: () => { this.openMessageRewind(turnUser.id); } });
    }
    if (this.sideChatOffered() && (item.kind === AgentChatKind.User || item.kind === AgentChatKind.Assistant) && !item.queued) {
      actions.push({ title: this.uiText($r('app.string.agent_message_quote'), 'Quote…'), action: () => { this.openQuoteSelection(item); } });
    }
    if (actions.length === 0) return;
    this.getUIContext().showActionSheet({
      title: '', message: undefined, autoCancel: true, confirm: undefined, sheets: actions
    });
  }

  private editMessage(item: AgentChatItem): void {
    if (item.id.length === 0 || item.id.startsWith('sending-') || item.queued || this.sending) return;
    this.pendingDraftBeforeEdit = this.draft;
    this.pendingAttachmentsBeforeEdit = this.attachments.slice();
    this.pendingQuotesBeforeEdit = this.quoteTexts.slice();
    this.editingMessageID = item.id;
    const split = AgentChatQuotes.splitAll(AgentQueueEdit.display(item.text));
    this.draft = split.text;
    this.quoteTexts = split.quotes;
    this.attachments = [];
    this.saveComposerDraft();
  }

  private cancelMessageEdit(): void {
    this.editingMessageID = '';
    this.draft = this.pendingDraftBeforeEdit;
    this.attachments = this.pendingAttachmentsBeforeEdit.slice();
    this.quoteTexts = this.pendingQuotesBeforeEdit.slice();
    this.pendingDraftBeforeEdit = '';
    this.pendingAttachmentsBeforeEdit = [];
    this.pendingQuotesBeforeEdit = [];
    this.saveComposerDraft();
  }

  private retryMessage(item: AgentChatItem): void {
    if (item.id.length === 0 || item.id.startsWith('sending-') || item.queued || this.sending) return;
    this.resendMessage(item.id, item.text, false);
  }

  private async resendMessage(messageID: string, text: string, commitEdit: boolean): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    if (client === undefined || !this.current(epoch, client, paneID) || this.sending || text.length === 0) return;
    const editingID = commitEdit ? this.editingMessageID : '';
    const editText = this.draft;
    const editFiles = this.attachments.slice();
    const editQuotes = this.quoteTexts.slice();
    if (this.status === AgentStatus.Working) {
      try { await client.sendKeys(paneID, ['esc']); } catch (_) {}
    }
    this.sending = true;
    this.error = '';
    let resentText = text;
    let pendingID = '';
    const deadline = Date.now() + 15000;
    try {
      while (true) {
        try {
          const result = await client.rewind(paneID, messageID, AgentRewind.CONVERSATION);
          if (!commitEdit && result.text.length > 0) resentText = AgentQueueEdit.display(result.text);
          break;
        } catch (error) {
          if (!(error instanceof AgentActionError) || error.code !== 'agent_busy' || Date.now() >= deadline) {
            throw error instanceof Error ? error : new Error(String(error));
          }
          await new Promise<void>((resolve: () => void) => setTimeout(resolve, 500));
        }
      }
      if (!this.current(epoch, client, paneID)) return;
      if (commitEdit) {
        this.editingMessageID = '';
        this.draft = '';
        this.quoteTexts = [];
        this.attachments = [];
        this.saveComposerDraft();
      }
      pendingID = this.addPendingMessage(resentText, this.canFly(resentText));
      this.askedAt = Date.now();
      await client.prompt(paneID, resentText);
      if (!this.current(epoch, client, paneID)) return;
      this.sending = false;
      this.pendingDraftBeforeEdit = '';
      this.pendingAttachmentsBeforeEdit = [];
      this.pendingQuotesBeforeEdit = [];
      this.draft = '';
      this.quoteTexts = [];
      this.attachments = [];
      this.saveComposerDraft();
      this.nudge();
    } catch (error) {
      if (!this.current(epoch, client, paneID)) return;
      this.sending = false;
      if (pendingID.length > 0) this.pendingMessages = this.pendingMessages.filter((pending: AgentPendingChatMessage) => pending.item.id !== pendingID);
      if (this.pendingFlightID === pendingID) {
        this.pendingFlightID = '';
        this.shouldFlyPending = false;
        this.flightVisible = false;
      }
      if (commitEdit) {
        this.editingMessageID = editingID;
        this.draft = editText;
        this.attachments = editFiles;
        this.quoteTexts = editQuotes;
        this.saveComposerDraft();
      } else {
        const split = AgentChatQuotes.splitAll(resentText);
        this.draft = split.text;
        this.quoteTexts = split.quotes;
        this.attachments = [];
        this.saveComposerDraft();
      }
      this.publishChat();
      const failure = error as Error;
      this.error = failure.message.length > 0 ? failure.message
        : this.uiText($r('app.string.chat_send_retry'), 'Retry');
    }
  }

  private async openMessageRewind(messageID: string): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || this.rewindLoading || this.rewinding) return;
    this.rewindTargetID = messageID;
    this.rewindModes = [];
    this.rewindSelectedMode = '';
    this.rewindInfoMessage = '';
    this.rewindPointText = this.feed.items.find((item: AgentChatItem) => item.id === messageID)?.text ?? '';
    this.rewindChanges = undefined;
    this.rewindPreviewLoading = false;
    this.rewindError = '';
    this.rewindLoading = true;
    try {
      const info: AgentRewindInfo = await client.rewindPoints(paneID);
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) {
        if (!info.supported) {
          this.rewindInfoMessage = this.rewindReasonText(info.reason);
        } else {
          this.rewindModes = AgentRewind.modes(info, messageID);
        }
        this.rewindSelectedMode = this.rewindModes.length > 0 ? this.rewindModes[0] : '';
        if (info.supported && this.rewindModes.length === 0) {
          this.rewindInfoMessage = this.uiText($r('app.string.agent_rewind_no_modes'), "This message can't be rewound to.");
        } else if (this.rewindModes.indexOf(AgentRewind.CODE) >= 0 || this.rewindModes.indexOf(AgentRewind.BOTH) >= 0) {
          this.loadRewindPreview(client, paneID, messageID);
        }
      }
    } catch (error) {
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) {
        const failure = error as Error;
        this.rewindInfoMessage = this.rewindFailureText(failure);
      }
    } finally {
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) this.rewindLoading = false;
    }
  }

  private async loadRewindPreview(client: HerdrClient, paneID: string, messageID: string): Promise<void> {
    this.rewindPreviewLoading = true;
    try {
      const changes = await client.rewindPreview(paneID, messageID);
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) {
        this.rewindChanges = changes;
      }
    } catch (_) {
      // Like both phone clients, the code preview is best effort; Rewind can still run.
    } finally {
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) {
        this.rewindPreviewLoading = false;
      }
    }
  }

  private async runMessageRewind(mode: string): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    const messageID = this.rewindTargetID;
    if (client === undefined || paneID.length === 0 || messageID.length === 0 ||
      mode.length === 0 || mode !== this.rewindSelectedMode || this.rewinding) return;
    this.rewinding = true;
    this.rewindError = '';
    try {
      const result = await client.rewind(paneID, messageID, mode);
      if (client !== this.herdr || paneID !== this.paneID || this.rewindTargetID !== messageID) return;
      if (mode !== AgentRewind.CODE && result.text.length > 0) {
        const split = AgentChatQuotes.splitAll(AgentQueueEdit.display(result.text));
        this.draft = split.text;
        this.quoteTexts = split.quotes;
        this.attachments = [];
        this.saveComposerDraft();
      }
      this.rewindNotice = this.rewindDoneNotice(mode, result.files);
      if (this.rewindNoticeTimer !== -1) clearTimeout(this.rewindNoticeTimer);
      this.rewindNoticeTimer = setTimeout(() => {
        this.rewindNotice = '';
        this.rewindNoticeTimer = -1;
      }, 5000);
      this.rewindTargetID = '';
      if (mode !== AgentRewind.CODE) this.nudge();
    } catch (error) {
      if (client === this.herdr && paneID === this.paneID && this.rewindTargetID === messageID) {
        const failure = error as Error;
        this.rewindError = this.rewindFailureText(failure);
      }
    } finally {
      if (client === this.herdr && paneID === this.paneID) this.rewinding = false;
    }
  }

  private async branchMessage(item: AgentChatItem): Promise<void> {
    const client = this.herdr;
    const paneID = this.paneID;
    if (client === undefined || paneID.length === 0 || this.branchingMessageID.length > 0 || item.id.length === 0) return;
    this.branchingMessageID = item.id;
    this.error = '';
    try {
      const mode = item.kind === AgentChatKind.Assistant ? 'after' : 'before';
      const branch: AgentBranchResult = await client.branch(paneID, item.id, mode);
      if (client === this.herdr && paneID === this.paneID) {
        if (branch.text.length > 0) {
          AgentComposerDrafts.save(this.composerContext(), this.composerHostID, branch.paneID, branch.text, []);
        }
        this.onOpenPane?.(branch.paneID);
      }
    } catch (error) {
      if (client === this.herdr && paneID === this.paneID) {
        const failure = error as Error;
        this.error = failure.message.length > 0 ? failure.message : 'Could not create the branch.';
      }
    } finally {
      if (client === this.herdr && paneID === this.paneID) this.branchingMessageID = '';
    }
  }

  private addPendingMessage(text: string, flies: boolean): string {
    const item = new AgentChatItem();
    item.id = `sending-${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    item.kind = AgentChatKind.User;
    item.text = text;
    item.time = Date.now();
    const baseIDs = new Set<string>(this.feed.items.map((known: AgentChatItem) => known.id));
    this.pendingMessages = this.pendingMessages.concat([new AgentPendingChatMessage(item, baseIDs)]);
    const canStartFlight = flies && this.pendingFlightID.length === 0;
    if (canStartFlight) {
      this.pendingFlightID = item.id;
      this.flightText = text;
      this.flightProgress = 0;
      this.flightVisible = false;
      this.flightClaimedID = '';
      this.shouldFlyPending = true;
    }
    this.publishChat();
    return item.id;
  }

  private canFly(text: string): boolean {
    const clean = AgentQueueEdit.display(text);
    const quote = AgentChatQuotes.splitAll(clean);
    return clean.trim().length > 0 && clean.length <= 600 && !SettingsStore.reduceMotionEnabled() &&
      quote.quotes.length === 0 && BoardContextFold.split(clean).context.length === 0 &&
      !/\.(png|jpe?g|gif|webp|heic)(?:[\s"'`]|$)/i.test(clean);
  }

  private reportFlightTarget(row: AgentChatRow, area: Area): void {
    if (!this.shouldFlyPending || row.id !== this.pendingFlightID || this.flightClaimedID === row.id) return;
    this.flightTargetX = Number(area.globalPosition.x) + Number(area.width) / 2;
    this.flightTargetY = Number(area.globalPosition.y) + Number(area.height) / 2;
    this.flightClaimedID = row.id;
    this.flightVisible = true;
    this.flightProgress = 0;
    this.getUIContext().animateTo({ duration: this.effectsEnabled ? 420 : 1, curve: Curve.FastOutSlowIn }, () => {
      this.flightProgress = 1;
    });
    if (this.flightTimer !== -1) clearTimeout(this.flightTimer);
    this.flightTimer = setTimeout(() => {
      this.flightVisible = false;
      this.shouldFlyPending = false;
      this.flightClaimedID = '';
      this.pendingFlightID = '';
      this.flightText = '';
      this.flightTimer = -1;
    }, this.effectsEnabled ? 440 : 20);
  }

  private claimFlight(serverID: string, identityID: string): void {
    if (serverID.length === 0 || this.pendingFlightID !== identityID) return;
    // `uiIdentityByServerID` already makes the optimistic row the transcript row.
    // The row's onAreaChange starts the flight when it has a measured target.
  }

  private flightX(): number {
    const from = this.composerOriginX - this.rootOriginX;
    const to = this.flightTargetX - this.rootOriginX;
    return from + (to - from) * this.flightProgress;
  }

  private flightY(): number {
    const from = this.composerOriginY - this.rootOriginY;
    const to = this.flightTargetY - this.rootOriginY;
    return from + (to - from) * this.flightProgress;
  }

  /** Sends the draft: `agent.prompt` with the paste fallback. */
  private send(prompt: string = ''): void {
    const client = this.herdr;
    const paneID = this.paneID;
    const epoch = this.epoch;
    const typed = prompt.length > 0 ? prompt : this.draft.trim();
    if (this.attachments.length === 0 && this.sideChatOffered()) {
      const question = SideChat.command(typed, ['/side']);
      if (question !== undefined && this.openSideChat(question)) {
        this.draft = '';
        this.saveComposerDraft();
        return;
      }
    }
    const ready = this.attachments.filter((file: AgentAttachment) => file.path.length > 0);
    const paths = ready.map((file: AgentAttachment) => file.path.includes(' ') ? `"${file.path}"` : file.path);
    const message = (paths.length > 0 ? paths.concat(typed.length > 0 ? [typed] : []) : [typed]).join(' ');
    const quotes = this.quoteTexts.slice();
    if (this.sideBack.length > 0) quotes.push(this.sideBack);
    const text = AgentChatQuotes.compose(quotes, message);
    if (client === undefined || !this.current(epoch, client, paneID) || paneID.length === 0 ||
      text.length === 0 || this.sending) {
      return;
    }
    if (prompt.length === 0 && this.editingMessageID.length > 0) {
      this.resendMessage(this.editingMessageID, text, true);
      return;
    }
    const originalDraft = this.draft;
    const originalAttachments = this.attachments.slice();
    const originalQuotes = this.quoteTexts.slice();
    const pendingID = this.addPendingMessage(text, this.canFly(text));
    this.sending = true;
    this.error = '';
    if (this.status !== 'working') this.askedAt = Date.now();
    this.scheduleGamesHint();
    this.noteSendRipple();
    client.prompt(paneID, text)
      .then(() => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.sending = false;
        this.draft = '';
        this.quoteTexts = [];
        this.attachments = [];
        this.saveComposerDraft();
        this.sideBack = '';
        this.nudge();
      })
      .catch((error: Error) => {
        if (!this.current(epoch, client, paneID)) {
          return;
        }
        this.sending = false;
        this.pendingMessages = this.pendingMessages.filter((pending: AgentPendingChatMessage) => pending.item.id !== pendingID);
        if (this.pendingFlightID === pendingID) {
          this.pendingFlightID = '';
          this.shouldFlyPending = false;
          this.flightVisible = false;
        }
        this.draft = originalDraft;
        this.quoteTexts = originalQuotes;
        this.attachments = originalAttachments;
        this.saveComposerDraft();
        this.publishChat();
        this.error = error.message.length > 0 ? error.message : 'Could not send the message.';
      });
  }

  /** The phones fire the wave as the composer dispatches the prompt. */
  private noteSendRipple(): void {
    if (!this.rippleEnabled) {
      return;
    }
    this.sendRippleAt = Date.now();
    this.sendRippleTick++;
  }

  /** Picks files for the prompt; each is uploaded before the send can use it. */
  private async attachFiles(): Promise<void> {
    const client = this.herdr;
    if (client === undefined || this.paneID.length === 0 || this.attaching) {
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      return;
    }
    this.attaching = true;
    try {
      const picked = await ChatFilePicker.pick(context);
      this.attaching = false;
      for (const file of picked) {
        this.addAttachment(client, new AgentAttachment(file.filename, file.mediaType, file.data));
      }
    } catch (e) {
      this.attaching = false;
      this.error = 'Could not open the file picker.';
    }
  }

  /** Picks one photo for the prompt, uploaded the same way. */
  private async attachPhoto(): Promise<void> {
    const client = this.herdr;
    if (client === undefined || this.paneID.length === 0 || this.attaching) {
      return;
    }
    this.attaching = true;
    const picked = await ImagePicker.pick();
    this.attaching = false;
    if (picked !== undefined) {
      this.addAttachment(client, new AgentAttachment(picked.filename, picked.mediaType, picked.data));
    }
  }

  /** Uploads one attachment and records the host path both phones send. */
  private addAttachment(client: HerdrClient, attachment: AgentAttachment): void {
    const epoch = this.epoch;
    const paneID = this.paneID;
    const hostID = this.composerHostID;
    this.attachments = this.attachments.concat([attachment]);
    this.saveComposerDraft();
    const name = attachment.name.length > 0 ? attachment.name : 'image';
    client.uploadFile(attachment.data, attachment.mediaType, name)
      .then((path: string) => {
        if (!this.current(epoch, client, paneID)) {
          AgentComposerDrafts.patchAttachment(this.composerContext(), hostID, paneID, attachment.id, path, false);
          return;
        }
        attachment.path = path;
        attachment.uploading = false;
        this.attachments = this.attachments.slice();
        this.saveComposerDraft();
      })
      .catch((error: Error) => {
        if (!this.current(epoch, client, paneID)) {
          AgentComposerDrafts.patchAttachment(this.composerContext(), hostID, paneID, attachment.id, '', true);
          return;
        }
        attachment.uploading = false;
        attachment.failed = true;
        this.attachments = this.attachments.slice();
        this.saveComposerDraft();
        this.error = error.message.length > 0 ? error.message : 'Upload failed.';
      });
  }

  private removeAttachment(id: string): void {
    this.attachments = this.attachments.filter((file: AgentAttachment) => file.id !== id);
    this.saveComposerDraft();
  }

  /** A file passage from the Dock: a mention joins the draft, a reference
   *  becomes a `path:line` tile, and a quote sits over the message. */
  private applyFileQuote(quote: AgentFileQuote): void {
    if (quote.kind === AgentFileQuoteKind.Quote) {
      this.quoteTexts = this.quoteTexts.concat([quote.quoteText()]);
    } else if (quote.kind === AgentFileQuoteKind.Reference) {
      const path = quote.place();
      if (!this.attachments.some((file: AgentAttachment) => file.path === path)) {
        const tile = new AgentAttachment(quote.tileName(), 'text/plain', new Uint8Array(0));
        tile.path = path;
        tile.uploading = false;
        this.attachments = this.attachments.concat([tile]);
      }
    } else {
      this.draft = AgentFileQuote.mentioning(quote.path, this.draft);
    }
    this.saveComposerDraft();
    this.closeDock();
  }

  private readyAttachments(): number {
    return this.attachments.filter((file: AgentAttachment) => file.path.length > 0).length;
  }

  private failed(file: AgentAttachment): boolean {
    return file.failed;
  }

  /** The two sources both phones offer: a photo, or a file from the computer. */
  private openAttachMenu(): void {
    const items: SheetInfo[] = [
      {
        title: this.zh ? '照片' : 'Photo',
        action: () => { this.attachPhoto(); }
      },
      {
        title: this.zh ? '文件' : 'File',
        action: () => { this.attachFiles(); }
      }
    ];
    if (this.sideChatOffered()) {
      items.push({
        title: this.uiText($r('app.string.chat_ask_in_side_chat'), this.zh ? '在旁聊中提问' : 'Ask in Side Chat'),
        action: () => { this.openSideChat(); }
      });
    }
    this.getUIContext().showActionSheet({
      title: this.zh ? '添加附件' : 'Attach',
      message: undefined,
      autoCancel: true,
      confirm: undefined,
      sheets: items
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

  private composerFill(): string {
    return this.effectsEnabled ? GlassSurface.barFill(this.dark()) : (this.dark() ? Palette.cardDark : Palette.card);
  }

  private composerBlur(): number {
    return this.effectsEnabled ? GlassSurface.barBlur(this.dark()) : 0;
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
  items: AgentChatItem[];
  isSteps: boolean = false;
  prevTime: number = 0;
  spanSeconds: number | undefined = undefined;

  constructor(item: AgentChatItem, identity: string = item.id) {
    this.id = identity;
    this.item = item;
    this.items = [item];
  }

  setGroup(items: AgentChatItem[], isSteps: boolean, prevTime: number, spanSeconds: number | undefined): void {
    if (items.length === 0) return;
    this.item = items[0];
    this.items = items.slice();
    this.isSteps = isSteps;
    this.prevTime = prevTime;
    this.spanSeconds = spanSeconds;
  }
}

@Component
struct AgentChatBubble {
  @ObjectLink row: AgentChatRow;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop speaking: boolean = false;
  @Prop findQuery: string = '';
  @Prop currentStart: number = -1;
  @Prop currentLength: number = 0;
  @Prop findHitID: string = '';
  @Prop hostSettings: AppSettings = new AppSettings();
  @Prop translationRevision: number = 0;
  @Prop translationScope: string = '';
  @Prop translationSource: string = 'auto';
  @Prop translationTarget: string = 'zh-Hans';
  @Prop paneID: string = '';
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop hiddenForFlight: boolean = false;
  @Prop live: boolean = false;
  @Prop held: boolean = false;
  @Prop liveThought: boolean = false;
  @Prop stepChoice: boolean | undefined = undefined;
  @Prop thoughtChoices: Map<string, boolean> = new Map<string, boolean>();
  @Prop summaryRevision: number = 0;
  onToggleStep: ((open: boolean) => void) | undefined = undefined;
  onToggleThought: ((id: string, open: boolean) => void) | undefined = undefined;
  onSpeak: ((id: string, text: string) => void) | undefined = undefined;
  onSelectText: ((item: AgentChatItem) => void) | undefined = undefined;
  onOpenSent: ((path: string) => void) | undefined = undefined;
  onOpenCompaction: ((item: AgentChatItem) => void) | undefined = undefined;
  onOpenSubagent: ((tool: HerdrToolCall) => void) | undefined = undefined;

  /** One bubble: the person's words right-aligned, the agent's left. */
  build() {
    Column({ space: 2 }) {
      if (this.row.isSteps) {
        if (this.summaryRevision >= 0) this.stepsGroup()
      } else if (this.row.item.kind === AgentChatKind.User) {
        this.searchableText(this.userText(this.row.item.text), true)
      } else if (this.row.item.kind === AgentChatKind.Tool) {
        if (this.row.item.tool !== undefined) {
          AgentSubagentToolRow({ paneID: this.paneID, tool: this.row.item.tool, herdr: this.herdr,
            hostSettings: this.hostSettings, dark: this.dark, zh: this.zh,
            onOpenSubagent: (tool: HerdrToolCall) => this.onOpenSubagent?.(tool) })
        } else {
          Text(this.toolText(this.row.item)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        }
      } else if (this.row.item.kind === AgentChatKind.Thinking) {
        Column({ space: 6 }) {
          Row({ space: 5 }) {
            Text(this.appString($r('app.string.chat_activity_thinking'), 'Thinking'))
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
            Text('›')
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .rotate({ angle: this.thoughtOpen(this.row.item.id) ? 90 : 0 })
          }
          .onClick(() => { this.onToggleThought?.(this.row.item.id, !this.thoughtOpen(this.row.item.id)); })
          if (this.thoughtOpen(this.row.item.id)) this.thinkingText(this.row.item.text)
        }
        .width('100%')
      } else if (this.row.item.kind === AgentChatKind.Notice) {
        if (this.row.item.summary.trim().length > 0) {
          Button() {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.archivebox')).fontSize(Tokens.textCaption).fontColor([this.secondary()])
              Text(this.appString($r('app.string.chat_context_compacted'), 'Context compacted'))
                .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
              Text(this.row.item.summary).fontSize(Tokens.textCaption).fontColor(this.secondary())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }
            .width('100%')
          }
          .width('100%').borderRadius(Tokens.radiusPill).padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(this.inputColor()).onClick(() => { this.onOpenCompaction?.(this.row.item); })
        } else {
          Text(this.row.item.text)
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        }
      } else if (this.row.item.kind === AgentChatKind.Recap) {
        Column({ space: 2 }) {
          Text('Recap')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .width('100%')
          if (this.row.item.ask.length > 0) {
            Text(this.row.item.ask)
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          this.searchableText(this.row.item.text, false)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      } else {
        Column({ space: 2 }) {
          this.searchableText(this.row.item.text, false)
          if (this.row.item.kind === AgentChatKind.Assistant && SpeechText.hasContent(this.row.item.text)) {
            Row() {
              IconButton({
                icon: this.speaking ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.waveform'),
                iconSize: 15,
                diameter: 28,
                tint: this.speaking ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary(),
                dark: this.dark,
                label: this.speaking ? 'Stop reading' : (this.zh ? '朗读' : 'Read aloud'),
                onTap: () => { this.onSpeak?.(this.row.id, this.row.item.text); }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.Start)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
    }
    .alignItems(!this.row.isSteps && this.row.item.kind === AgentChatKind.User ? HorizontalAlign.End : HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .opacity(this.hiddenForFlight ? 0 : 1)
    .gesture(LongPressGesture().onAction(() => {
      if (!this.row.isSteps && (this.row.item.kind === AgentChatKind.User || this.row.item.kind === AgentChatKind.Assistant)) {
        this.onSelectText?.(this.row.item);
      }
    }))
  }

  @Builder
  private thinkingText(text: string) {
    if (this.translationRevision >= 0) {
      Column({ space: 10 }) {
        ForEach(AgentThinkingParagraphs.split(text), (paragraph: string) => {
          this.thinkingParagraph(paragraph)
        }, (paragraph: string, index: number) => `${index}:${paragraph.length}`)
      }
      .width('100%')
    }
  }

  private translationMode(): string {
    return SettingsStore.liveTranslationModeKey();
  }

  private translatedText(text: string): string | undefined {
    return LiveTranslation.value(this.translationScope, this.translationSource, this.translationTarget, text);
  }

  @Builder
  private thinkingParagraph(text: string) {
    Column({ space: 4 }) {
      if (this.translationMode() === LiveTranslationMode.Translation && this.translatedText(text) !== undefined) {
        Text(this.translatedText(text)).fontSize(Tokens.textCaption).fontStyle(FontStyle.Italic).fontColor(this.secondary()).width('100%')
      } else {
        Text(text).fontSize(Tokens.textCaption).fontStyle(FontStyle.Italic).fontColor(this.secondary()).width('100%')
      }
      if (this.translationMode() === LiveTranslationMode.Bilingual && this.translatedText(text) !== undefined) {
        Text(this.translatedText(text)).fontSize(Tokens.textCaption).fontStyle(FontStyle.Italic).fontColor(this.secondary()).width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private stepsGroup() {
    Column({ space: 8 }) {
      Row({ space: 5 }) {
        if (this.stepLive() && this.stepDoneTools().length === 0) {
          LoadingProgress().width(10).height(10)
        }
        Text(this.stepHeader())
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.stepLive() && this.row.spanSeconds !== undefined) {
          Text(this.duration(this.row.spanSeconds))
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
        }
        if (!this.stepRunning() && this.stepHasError()) {
          Text('!').fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        Text('›')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .rotate({ angle: this.stepVisible() === 'line' ? 0 : 90 })
      }
      .width('100%')
      .height(32)
      .alignItems(VerticalAlign.Center)
      .onClick(() => { this.onToggleStep?.(this.stepVisible() === 'line'); })
      if (this.stepVisible() === 'all' || this.stepVisible() === 'tail') {
        Row() {
          Rect()
            .width(1)
            .fill(this.dark ? Palette.borderDark : Palette.border)
          Column({ space: 4 }) {
            ForEach(this.stepShownItems(), (item: AgentChatItem) => {
              this.stepItem(item, this.row.items.indexOf(item))
            }, (item: AgentChatItem) => item.id)
          }
          .layoutWeight(1)
          .padding({ left: 12, top: 4, bottom: 4 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      this.sentFiles()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private stepSentItems(): HerdrSentItem[] {
    const out: HerdrSentItem[] = [];
    const seen = new Set<string>();
    for (const tool of this.stepTools()) {
      for (const sent of HerdrSent.sends(tool)) {
        if (seen.has(sent.path)) continue;
        seen.add(sent.path);
        out.push(sent);
      }
    }
    return out;
  }

  private sentImage(path: string): Promise<Uint8Array | undefined> {
    const client = this.herdr;
    return client === undefined ? Promise.resolve(undefined) : client.sent(this.paneID, path);
  }

  @Builder
  private sentFiles() {
    if (this.stepSentItems().length > 0) {
      Column({ space: 8 }) {
        ForEach(this.stepSentItems(), (file: HerdrSentItem) => {
          if (HerdrSent.isImage(file.path)) {
            RemoteImage({
              src: HerdrSent.url(this.paneID, file.path),
              loadImage: () => this.sentImage(file.path),
              onTap: () => { this.onOpenSent?.(file.path); }
            })
          } else if (HerdrSent.isVideo(file.path)) {
            ChatVideoCard({ filename: HerdrSent.fileName(file.path), dark: this.dark, zh: this.zh,
              onTap: () => { this.onOpenSent?.(file.path); } })
          } else {
            // Harmony has no widgetRenderer surface yet; mobile falls back to the same file card if its page cannot draw.
            ChatFileCard({ filename: HerdrSent.fileName(file.path), dark: this.dark, zh: this.zh,
              onTap: () => { this.onOpenSent?.(file.path); } })
          }
        }, (file: HerdrSentItem) => file.path)
      }
      .width('100%')
    }
  }

  private thoughtOpen(id: string): boolean {
    return this.thoughtChoices.get(id) ?? false;
  }

  private stepTools(): HerdrToolCall[] {
    const tools: HerdrToolCall[] = [];
    for (const item of this.row.items) {
      if (item.kind === AgentChatKind.Tool && item.tool !== undefined) tools.push(item.tool);
    }
    return tools;
  }

  private stepRunning(): boolean {
    return this.stepTools().some((tool: HerdrToolCall) => !tool.done);
  }

  private stepDoneTools(): HerdrToolCall[] {
    return this.stepTools().filter((tool: HerdrToolCall) => tool.done);
  }

  private stepLive(): boolean {
    return this.stepRunning() || (this.live && this.held);
  }

  private stepVisible(): string {
    return new ActivityFoldSettings(this.hostSettings.toolCardDefaultExpand,
      this.hostSettings.autoCollapseReasoning).steps(this.stepChoice, this.stepLive());
  }

  private stepHasError(): boolean {
    return this.stepTools().some((tool: HerdrToolCall) => tool.isError);
  }

  private stepShownItems(): AgentChatItem[] {
    const start = this.stepVisible() === 'tail' ? Math.max(0, this.row.items.length - 4) : 0;
    return this.row.items.slice(start);
  }

  private stepHeader(): string {
    const live = this.stepLive();
    const doneTools = this.stepDoneTools();
    const tools = this.stepTools();
    const result = AgentChatStepGroups.summary(live ? doneTools : tools,
      (kind: string, count: number) => this.stepPhrase(kind, count));
    if (live && doneTools.length === 0) {
      return this.appString($r('app.string.agent_steps_working'), 'Working…');
    }
    if (live) return result;
    const summaryGroups = AgentChatStepGroups.summaryGroups(this.row.items);
    if (summaryGroups.length > 0) {
      const summary = ToolGroupSummaryStore.shared.summary(
        ToolGroupSummaries.herdrKey(summaryGroups[0].items), this.hostSettings.language);
      if (summary !== undefined && summary.length > 0) return summary;
    }
    const thinking = this.row.items.some((item: AgentChatItem) => item.kind === AgentChatKind.Thinking);
    return (thinking ? `${this.appString($r('app.string.chat_activity_thought'), 'Thought')} · ` : '') + result;
  }

  @Builder
  private stepItem(item: AgentChatItem, index: number) {
    if (item.kind === AgentChatKind.Thinking) {
      if (item.text.trim().length > 0) {
        Column({ space: 4 }) {
          Row({ space: 5 }) {
            Text(this.stepThoughtLabel(item, index, this.liveThought && index === this.row.items.length - 1))
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .layoutWeight(1)
            Text('›')
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .rotate({ angle: this.stepThoughtOpen(item.id) ? 90 : 0 })
          }
          .width('100%')
          .height(28)
          .onClick(() => { this.onToggleThought?.(item.id, !this.stepThoughtOpen(item.id)); })
          if (this.stepThoughtOpen(item.id)) {
            this.searchableTextAt(item.text, false, item.id === this.findHitID ? this.currentStart : -1,
              item.id === this.findHitID ? this.currentLength : 0)
          }
        }
        .width('100%')
      }
    } else if (item.kind === AgentChatKind.Tool) {
      if (item.tool !== undefined) {
        AgentSubagentToolRow({ paneID: this.paneID, tool: item.tool, herdr: this.herdr,
          hostSettings: this.hostSettings, dark: this.dark, zh: this.zh,
          onOpenSubagent: (tool: HerdrToolCall) => this.onOpenSubagent?.(tool) })
      } else {
        Text(this.toolText(item)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          .padding({ top: 4, bottom: 4 })
      }
    }
  }

  private stepThoughtOpen(id: string): boolean {
    return this.thoughtChoices.get(id) ?? !this.hostSettings.autoCollapseReasoning;
  }

  private stepThoughtLabel(item: AgentChatItem, index: number, live: boolean): string {
    if (live) return this.appString($r('app.string.chat_activity_thinking'), 'Thinking');
    const previous = index > 0 ? this.row.items[index - 1].time : this.row.prevTime;
    const seconds = previous > 0 && item.time > previous ? Math.round((item.time - previous) / 1000) : 0;
    if (seconds > 0 && seconds < 3600) {
      return this.appString($r('app.string.chat_activity_thought_for'), 'Thought for {duration}')
        .replace('{duration}', this.duration(seconds));
    }
    return this.appString($r('app.string.chat_activity_thought'), 'Thought');
  }

  private stepPhrase(kind: string, count: number): string {
    let one = $r('app.string.agent_steps_other_one');
    let many = $r('app.string.agent_steps_other_many');
    let fallbackOne = '1 other step';
    let fallbackMany = '{count} other steps';
    if (kind === 'command') {
      one = $r('app.string.agent_steps_command_one'); many = $r('app.string.agent_steps_command_many');
      fallbackOne = 'ran 1 command'; fallbackMany = 'ran {count} commands';
    } else if (kind === 'edit') {
      one = $r('app.string.agent_steps_edit_one'); many = $r('app.string.agent_steps_edit_many');
      fallbackOne = 'edited 1 file'; fallbackMany = 'edited {count} files';
    } else if (kind === 'read') {
      one = $r('app.string.agent_steps_read_one'); many = $r('app.string.agent_steps_read_many');
      fallbackOne = 'read 1 file'; fallbackMany = 'read {count} files';
    } else if (kind === 'search') {
      one = $r('app.string.agent_steps_search_one'); many = $r('app.string.agent_steps_search_many');
      fallbackOne = 'searched once'; fallbackMany = 'searched {count} times';
    } else if (kind === 'web') {
      one = $r('app.string.agent_steps_web_one'); many = $r('app.string.agent_steps_web_many');
      fallbackOne = 'looked up 1 page'; fallbackMany = 'looked up {count} pages';
    } else if (kind === 'agent') {
      one = $r('app.string.agent_steps_agent_one'); many = $r('app.string.agent_steps_agent_many');
      fallbackOne = 'ran 1 subagent'; fallbackMany = 'ran {count} subagents';
    }
    const template = count === 1 ? this.appString(one, fallbackOne) : this.appString(many, fallbackMany);
    return template.replace('{count}', `${count}`);
  }

  private duration(seconds: number): string {
    if (seconds >= 3600) return `${Math.floor(seconds / 3600)}h ${`${Math.floor(seconds / 60) % 60}`.padStart(2, '0')}m`;
    if (seconds >= 60) return `${Math.floor(seconds / 60)}m ${`${seconds % 60}`.padStart(2, '0')}s`;
    return `${seconds}s`;
  }

  private appString(resource: Resource, fallback: string): string {
    try {
      return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
    } catch (_) {
      return fallback;
    }
  }

  /** The words before the `[Board context]` marker, as `docs/board.md` says. */
  private userText(text: string): string {
    return BoardContextFold.shown(text);
  }

  @Builder
  private searchableText(text: string, user: boolean) {
    this.searchableTextAt(text, user, this.currentStart, this.currentLength)
  }

  @Builder
  private searchableTextAt(text: string, user: boolean, start: number, length: number) {
    if (user) {
      Text() {
        this.markedSegments(text, user, start, length)
      }
      .fontSize(Tokens.textBody)
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(Tokens.radiusCard)
      .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
      .width('100%')
    } else {
      Text() {
        this.markedSegments(text, user, start, length)
      }
      .fontSize(Tokens.textBody)
      .width('100%')
    }
  }

  @Builder
  private markedSegments(text: string, user: boolean, start: number, length: number) {
    ForEach(AgentFind.segments(text, this.findQuery, start, length),
      (segment: AgentFindSegment) => {
        Span(segment.text.length > 0 ? segment.text : ' ')
          .fontColor(segment.marked ? '#1c1917' : (user
            ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
            : this.fg()))
          .textBackgroundStyle({
            color: segment.current ? (this.dark ? '#fb923c' : '#fdba74')
              : (segment.marked ? (this.dark ? '#facc15' : '#fef08a') : Color.Transparent),
            radius: 3
          })
      }, (segment: AgentFindSegment, index: number) => `${index}:${segment.text.length}:${segment.current}`)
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
  private inputColor(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
