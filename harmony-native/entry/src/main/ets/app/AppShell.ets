import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { resourceText } from '../design/SafeText';
import { i18n } from '@kit.LocalizationKit';
import { Dependencies, PeerHerdrConnection, SideChatHostConnection } from './Dependencies';
import { PairingView } from '../features/pairing/PairingView';
import { PairingStrings } from '../features/pairing/PairingStrings';
import { Pairing } from '../features/pairing/Pairing';
import { PairingLink } from '../features/pairing/PairingLink';
import { PairingStore } from '../features/pairing/PairingStore';
import { DeviceIdentity, DeviceHeaders } from '../features/pairing/DeviceIdentity';
import { HostPresence } from '../core/relay/HostProbe';
import { RelayClient } from '../core/relay/RelayClient';
import { DirectClient } from '../core/networking/DirectClient';
import { HostTransport } from '../core/networking/HostTransport';
import { AlmaApi, ApiRawResponse, ApiRequestError, ThreadSummary, ThreadWithMessages, Workspace, ModelInfo, AgentsInfo, ProviderConfig, AgentTaskDetail, SkillInfo, ContextUsage, ProviderModelRow, UploadedImage, HealthInfo, ThreadLabel, TrashedThread, ProjectThreadOrder, ProviderTestResult, UpdateCheckResult } from '../core/networking/AlmaApi';
import { ThreadGrouping, GroupableThread, WorkspaceRef } from '../core/threads/ThreadGrouping';
import { NewReplies } from '../core/threads/NewReplies';
import { ChatListSort } from '../core/threads/ChatSort';
import { ThreadListView } from '../features/threads/ThreadListView';
import { ListPrefs } from '../features/threads/ListPrefs';
import { RecentlyDeletedView, TrashedActionResult, TrashedLoadResult } from '../features/threads/RecentlyDeletedView';
import { ThreadSocket, ThreadEvent } from '../core/networking/ThreadSocket';
import { ThreadLedger } from '../core/ledger/ThreadLedger';
import { Notifications } from '../platform/Notifications';
import { AgentLiveView } from '../platform/AgentLiveView';
import { HerdrClient, HerdrEvent } from '../core/networking/HerdrClient';
import { HerdrPromptDeliveryUnknown } from '../core/herdr/AgentLaunch';
import { AgentStatus, HerdrPane, HerdrSnapshot } from '../core/herdr/HerdrModels';
import { HerdrScope } from '../core/herdr/HerdrFleet';
import { AgentActivityState } from '../core/herdr/AgentActivityState';
import { AgentNotificationPrompt } from '../core/herdr/AgentNotificationPrompt';
import { AppSettings, CodingAgent, DesktopUpdate, Feature } from '../core/settings/AppSettings';
import { NotifyPrefs } from '../core/settings/NotifyPrefs';
import { ScheduledSend } from '../core/chat/ScheduledSend';
import { ConnectionLog } from '../core/logging/ConnectionLog';
import { SettingsHandlers } from '../features/settings/SettingsHandlers';
import { SettingsStore } from '../features/settings/SettingsStore';
import { SettingsStyle, systemDark } from '../features/settings/SettingsTheme';
import { HandoffSocket, HandoffEvent, HandoffEventKind } from '../core/networking/HandoffSocket';
import { PendingQuestion, QuestionAnswer } from '../core/networking/HandoffQuestions';
import { PendingApproval } from '../core/networking/HandoffApprovals';
import { ChatView } from '../features/chat/ChatView';
import { ChatPipPreview } from '../core/chat/ChatPip';
import { SideChatPage } from '../features/chat/SideChatPage';
import { SideChatLaunch, SideChatReturn } from '../core/chat/SideChatLaunch';
import { SideAgent } from '../core/chat/SideChat';
import { SettingsView } from '../features/settings/SettingsView';
import { AgentsView } from '../features/agents/AgentsView';
import { BoardsClient } from '../core/networking/BoardsClient';
import { WorkspaceClient } from '../core/networking/WorkspaceClient';
import { TerminalNotice } from '../core/workspace/TerminalClient';
import { WorkspaceView } from '../features/workspace/WorkspaceView';
import { WorkspacePreviewUpdate } from '../core/workspace/WorkspacePreview';
import { WorkspaceScreenView } from '../features/workspace/WorkspaceScreenView';
import { LeadClient, LeadRequestError } from '../core/networking/LeadClient';
import { LeadIndex, LeadOpen } from '../core/lead/LeadModels';
import { LegionClient } from '../core/networking/LegionClient';
import { LegionView } from '../features/legion/LegionView';
import { WindowChrome } from '../platform/WindowChrome';
import { Logger } from '../platform/Logger';
import { ApprovalNotificationAction, ComposeLink, DeepLink, HerdrNotificationAction, NotificationReply, PendingShortcut, RemotePushRoute } from '../platform/DeepLink';
import { HarmonyPush } from '../platform/HarmonyPush';
import { CryptoProbe } from '../platform/CryptoProbe';
import { Palette, Tokens } from '../design/Tokens';
import { GlassBar, GlassIconButton } from '../design/Glass';
import { BotsClient } from '../core/networking/BotsClient';
import { PersonalHomeView } from '../features/personal/PersonalHomeView';
import { PersonalBot, BotRoom, PersonalOverview } from '../core/personal/PersonalModels';
import { ThreadHome, ThreadHomeBack } from '../core/threads/ThreadHome';
import { ProjectOrderView } from '../features/threads/ProjectOrderView';
import { ThreadHomeFace } from '../core/threads/ThreadHomeBots';
import { ShareInbox, IncomingShare } from '../platform/ShareInbox';
import { ShareTargetPicker } from '../features/threads/ShareTargetPicker';
import { ImageAnnotationResult, ImageEditHandoff } from '../core/chat/ImageAnnotation';

const CHAT_SIDEBAR_WIDTH: number = 310;
const HERDR_ACTIVITY_DISCONNECT_GRACE_MS: number = 5000;
// Match the iOS phone canvas and Index's edge-to-edge surface. A separate
// gray host page left a visible seam under the transparent status bar.
const THREAD_LIST_BACKGROUND: string = Palette.background;

/**
 * The application shell: lifecycle, current host, navigation.
 *
 * While no host is paired it shows the pairing page, mirroring
 * `RootView.swift:68-69` and `RootView.kt:56-61`: pairing is the root gate,
 * and the root swaps once a host is set.
 *
 * After a pairing it probes the host. The probe answers "can I reach my
 * computer?" without the encrypted tunnel, so the shell can say something true
 * about the host before sending and streaming exist.
 */
@Component
export struct AppShell {
  back: ThreadHomeBack = new ThreadHomeBack();
  private settingsBack: ThreadHomeBack = new ThreadHomeBack();
  private workspaceBack: ThreadHomeBack = new ThreadHomeBack();
  private agentBack: ThreadHomeBack = new ThreadHomeBack();
  @State private pairing: Pairing | undefined = undefined;
  @State private pairingsRestored: boolean = false;
  @State private presence: HostPresence = HostPresence.Unknown;
  @State private probing: boolean = false;
  /** 'idle' | 'connecting' | 'online' | 'offline' — the connection machine. */
  @State private connState: string = 'idle';
  @State private threads: ThreadSummary[] = [];
  /** Local New Replies ids, projected through the current host's Lead setting. */
  @State private unreadReplyIds: string[] = [];
  private newReplies: NewReplies = new NewReplies();
  /** Search: the query and whether the list shows search results. */
  @State private searchQuery: string = '';
  @State private searching: boolean = false;
  @State private searchResults: ThreadSummary[] = [];
  /** The host's projects, and the one a new chat is filed under. */
  @State private workspaces: Workspace[] = [];
  @State private models: ModelInfo[] = [];
  @State private agentsInfo: AgentsInfo = new AgentsInfo();
  @State private providers: ProviderConfig[] = [];
  @State private skills: SkillInfo[] = [];
  @State private showAgents: boolean = false;
  @State private showPersonal: boolean = false;
  /** A tapped Legion operation, opened directly from a remote notification. */
  @State private showLegionPage: boolean = false;
  @State private legionPushRequest: RemotePushRoute | undefined = undefined;
  @State private personalPage: string = 'home';
  /** The phone's visible side in the three-way home switch. */
  @State private homeSide: string = 'alma';
  /** Build herdr the first time it is shown, then keep its state offscreen. */
  @State private herdrHomeWarmed: boolean = false;
  /** 0 = Alma, 1 = herdr; live value while a horizontal page drag is active. */
  @State private homeSwipeProgress: number = 0;
  @State private homeSwipeDragging: boolean = false;
  @State private showDesktopScreen: boolean = false;
  @State private searchExpanded: boolean = false;
  private returnToPersonal: boolean = false;
  private returnToAgents: boolean = false;
  @State private homeWidth: number = 0;
  @State private homeHeight: number = 0;
  @State private phoneUse: string = 'computer';
  @State private launchPage: string = 'home';
  @State private personalHome: boolean = true;
  @State private homeMode: string = 'alma';
  @State private personalAvailable: boolean = false;
  @State private personalThreadId: string = '';
  private personalProbing: boolean = false;
  @State private bots: PersonalBot[] = [];
  @State private rooms: BotRoom[] = [];
  private botsLoading: boolean = false;
  private botsReload: boolean = false;
  private homePending: boolean = true;
  private switchedHost: boolean = false;
  private connectAttempt: number = 0;
  @State private refreshingList: boolean = false;
  private activeSearch: string = '';
  private activeSearchResults: ThreadSummary[] = [];
  private searchRequest: number = 0;
  /** Whether the host has herdr (`/api/herdr/info` answered with a bool online);
   *  null while asking, false on an older Alma. */
  @State private herdrAvailable: boolean | undefined = undefined;
  @State private herdrOnline: boolean = true;
  /** Whether the list shows the archived chats instead of the active ones. */
  @State private showArchived: boolean = false;
  /** Whether the list shows chats Alma started for background work. */
  @State private showBackgroundSessions: boolean = false;
  /** The rename sheet: the thread being renamed and the draft title. */
  @State private renameOpen: boolean = false;
  /** Which groups have had "Show all" tapped (folded by default past 5 rows). */
  @State private revealedGroups: string[] = [];
  @State private renameDraft: string = '';
  private renameTarget: ThreadSummary | undefined = undefined;
  @State private newThreadWorkspace: string = '';
  @State private connError: string = '';
  /** The thread opened in the chat view, if any. */
  @State private openThread: ThreadSummary | undefined = undefined;
  /** Side Chat stays above its parent so both composers keep their drafts. */
  @State private sideChatLaunch: SideChatLaunch | undefined = undefined;
  /** Resolved only after a second paired host has answered the side-chat capability check. */
  @State private sideChatRouteReady: boolean = false;
  private sideChatRouteAttempt: number = 0;
  private sideChatRouteHost: SideChatHostConnection | undefined = undefined;
  private sideChatRouteApi: AlmaApi | undefined = undefined;
  private sideChatRouteSocket: ThreadSocket | undefined = undefined;
  private sideChatRouteLedger: ThreadLedger | undefined = undefined;
  private sideChatRouteModels: ModelInfo[] = [];
  @State private sideChatReference: string = '';
  @State private sideChatAgentReturn: SideChatReturn | undefined = undefined;
  /** Today can ask the chat to reveal one older message after its load. */
  @State private pendingRevealMessageId: string = '';
  private revealFallbackThreadId: string = '';
  private revealFallbackPaneId: string = '';
  @State private herdrOpenPaneId: string = '';
  /** A prefilled draft for the next opened chat (a compose link), consumed once. */
  private pendingDraft: string | undefined = undefined;
  /** A share waiting for the reader to choose a chat, then that chat's composer. */
  @State private incomingShare: IncomingShare | undefined = undefined;
  @State private chatShare: IncomingShare | undefined = undefined;
  /** System entry actions wait here until the paired host is online. */
  private pendingShortcutAction: PendingShortcut | undefined = undefined;
  @State private notificationReply: NotificationReply | undefined = undefined;
  /** A Push Kit tap waiting for its paired host to connect. */
  private remotePushRoute: RemotePushRoute | undefined = undefined;
  private remotePushRoutingToken: string = '';
  @State private herdrNotificationAction: HerdrNotificationAction | undefined = undefined;
  /** Which pane is open in the visible Herdr view, for notification suppression. */
  private visibleHerdrPaneId: string = '';
  /** Per-connection ledger: the first live snapshot primes it without alerts. */
  private herdrNotificationBaselineReady: boolean = false;
  private herdrNotificationAttention: Map<string, string> = new Map<string, string>();
  /** The first live snapshot reconciles an old ongoing card; later idle after
   *  active becomes the native clients' short-lived "All done" card. */
  private herdrActivityBaselineReady: boolean = false;
  private herdrActivityWasActive: boolean = false;
  private herdrActivityRenderVersion: number = 0;
  private herdrActivityDisconnectTimer: number = -1;
  /** Android restarts its ongoing service when the app returns to foreground. */
  @StorageProp('alma.foreground') @Watch('foregroundChanged') private foreground: boolean = true;
  private foregroundLeftAt: number = 0;
  private foregroundResumeVersion: number = 0;
  private herdrStartFinished: HerdrClient | undefined = undefined;
  @State private voiceRequestToken: string = '';
  private shareUnsubscribe: (() => void) | undefined = undefined;
  private shortcutUnsubscribe: (() => void) | undefined = undefined;
  private notificationReplyUnsubscribe: (() => void) | undefined = undefined;
  private herdrNotificationActionUnsubscribe: (() => void) | undefined = undefined;
  private approvalNotificationActionUnsubscribe: (() => void) | undefined = undefined;
  private remotePushUnsubscribe: (() => void) | undefined = undefined;
  private pushTokenUnsubscribe: (() => void) | undefined = undefined;
  private pushMessageUnsubscribe: (() => void) | undefined = undefined;
  private notifyPrefsUnsubscribe: (() => void) | undefined = undefined;
  private pushToken: string = '';
  private pushNotifySent: string = '';
  /** Capability returned by the active host's push-device registration. */
  @State private pushCapable: boolean | undefined = undefined;
  @State private pushBlocked: string = '';
  private notifyResendTimer: number = -1;
  private herdrEventUnsubscribe: (() => void) | undefined = undefined;
  @State private shareSheetOpen: boolean = false;
  @State private showSettings: boolean = false;
  @State private deviceSwitcherOpen: boolean = false;
  @State private addingDevice: boolean = false;
  @State private showTrash: boolean = false;
  /** Re-reads Recently Deleted after this device or a paired device changes it. */
  @State private deletedTick: number = 0;
  /** IDs from the last trash read, used to identify a restore broadcast. */
  private trashThreadIds: string[] = [];
  @State private pairings: Pairing[] = [];
  /** The host's labels (`GET /api/thread-labels`), for the GTD layout. */
  @State private labels: ThreadLabel[] = [];
  /** The host's settings the list reads (`GET /api/settings`). */
  @State private projectThreadSort: string = 'recent';
  @State private projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  @State private projectOrder: string[] = [];
  /** The computer's sidebar order as last read (the fallback when the phone follows it). */
  @State private computerProjectOrder: string[] = [];
  /** This phone's own project order is being arranged (ProjectOrderView). */
  @State private reorderingProjects: boolean = false;
  /** This phone's list choices, loaded from preferences before the first list. */
  private listPrefs: ListPrefs = new ListPrefs();
  @State private listPrefsLoaded: boolean = false;
  private api: AlmaApi | undefined = undefined;
  private botsClient: BotsClient | undefined = undefined;
  @State private boardsClient: BoardsClient | undefined = undefined;
  /** Boards pages refresh when the live host broadcasts board_changed. */
  @State private boardChangeRevision: number = 0;
  /** The workspace client (Files / Changes) for the current host. */
  private workspaceClient: WorkspaceClient | undefined = undefined;
  /** The workspace page: whether it is open, its project id and start path. */
  @State private showWorkspace: boolean = false;
  @State private showWorkspaceScreen: boolean = false;
  @State private workspaceInitialTab: string = 'files';
  @State private screenPipPreview: ChatPipPreview | undefined = undefined;
  @State private browserPipPreview: ChatPipPreview | undefined = undefined;
  @State private hostHasDisplay: boolean = false;
  /** The latest terminal_created / terminal_closed for the open chat, handed
   *  to the workspace panel's Terminal tab (the shell owns the socket). */
  @State private terminalNotice: TerminalNotice = TerminalNotice.none();
  @State private workspaceTurnRevision: number = 0;
  @State private workspaceId: string = '';
  @State private workspacePath: string = '';
  /** A workspace image edit is handled by the still-mounted chat underneath it. */
  @State private pendingWorkspaceImageEdit: ImageEditHandoff | undefined = undefined;
  @State private leadClient: LeadClient | undefined = undefined;
  /** The host index retains child IDs whose per-thread parent link is no longer in the active lead list. */
  @State private leadIndex: LeadIndex | undefined = undefined;
  @State private leadIndexKnown: boolean = false;
  @State private leadChildThreadIds: string[] = [];
  private leadIndexRequest: number = 0;
  @State private legionClient: LegionClient | undefined = undefined;
  /** The host's settings document (`GET /api/settings`). */
  @State private settings: AppSettings = new AppSettings();
  @State private settingsKnown: boolean = false;
  /** The computer's own Alma update (`GET /api/update/status`). */
  @State private update: DesktopUpdate | undefined = undefined;
  /** The saved theme (`system` | `light` | `dark`), mirrored into @State so a
   *  change in Settings repaints every screen that calls `dark()`. */
  @State private themeMode: string = 'system';
  /** The saved Text Size key, mirrored for the same reason. */
  @State private textSizeKey: string = 'standard';
  private handlersObject: SettingsHandlers | undefined = undefined;
  private appearanceUnsub: (() => void) | undefined = undefined;
  private logTimer: number = -1;
  /** Unsubscribes from links arriving while the app is running. */
  private deepLinkUnsubscribe: (() => void) | undefined = undefined;
  private threadLinkUnsubscribe: (() => void) | undefined = undefined;
  private composeLinkUnsubscribe: (() => void) | undefined = undefined;
  /** A conversation link waiting for the host to be online, if any. */
  private pendingThreadFromLink: string | undefined = undefined;
  /** A complete compose destination waiting for the host and current route. */
  private pendingComposeRoute: ComposeLink | undefined = undefined;
  /** Pending AskUserQuestion requests and tool approvals from the handoff sockets. */
  @State private pendingQuestions: PendingQuestion[] = [];
  @State private pendingApprovals: PendingApproval[] = [];
  /** One-shot action from a local approval notification, held until its host is ready. */
  private approvalNotificationAction: ApprovalNotificationAction | undefined = undefined;
  /** The active local approval notice per chat, so a resolved request can be cleared. */
  private approvalNotificationIds: Map<string, string> = new Map<string, string>();
  /** Settings › Security › "Auto-approve all tool requests". */
  @State private autoApproveToolRequests: boolean = false;
  private unsubscribeQuestions: (() => void) | undefined = undefined;
  private unsubscribeApprovals: (() => void) | undefined = undefined;
  /** Unsubscribes from the process-wide thread socket's notification feed. */
  private socketUnsubscribe: (() => void) | undefined = undefined;
  private socketDisconnectedUnsubscribe: (() => void) | undefined = undefined;
  /** The threads currently generating (to notice the moment one finishes). */
  private generatingIds: string[] = [];
  /** Parent threads with a currently streaming background subagent. */
  @State private subagentWorkingThreadIds: string[] = [];
  private subagentSnapshotIds: Set<string> = new Set<string>();
  private liveSubagentRuns: Map<string, Set<string>> = new Map<string, Set<string>>();
  private subagentRefreshSerial: number = 0;
  private subagentRefreshRequests: Map<string, number> = new Map<string, number>();
  /** A Lead destination waiting for its paired computer to finish connecting. */
  private pendingLeadThreadId: string = '';
  private pendingLeadPaneId: string = '';

  aboutToAppear(): void {
    Dependencies.shared().start();
    this.back.handle = () => this.goBack();
    const context = this.getUIContext().getHostContext();
    // Phone-local preferences (theme, text size, terminal font/scheme/size,
    // connection log) load before the first paint so the views resolve the
    // saved appearance instead of flashing the system default.
    if (context !== undefined) {
      NotifyPrefs.load(context as common.Context);
      SettingsStore.load(context as common.Context).then(() => {
        this.themeMode = SettingsStore.themeMode();
        this.textSizeKey = SettingsStore.textSizeKey();
      }).catch(() => {
        Logger.warn('could not read the settings preferences');
      });
    }
    this.pushTokenUnsubscribe = HarmonyPush.onToken((token: string) => {
      if (token === this.pushToken) return;
      this.pushToken = token;
      this.pushNotifySent = '';
      this.registerPushDevice();
    });
    this.pushMessageUnsubscribe = HarmonyPush.onMessage((data: string) => this.handleForegroundPush(data));
    this.notifyPrefsUnsubscribe = NotifyPrefs.onChange(() => this.notifyStateMayChange());
    this.appearanceUnsub = SettingsStore.onChange(() => {
      this.themeMode = SettingsStore.themeMode();
      this.textSizeKey = SettingsStore.textSizeKey();
      // The system bars follow the appearance too: Android repaints them in
      // `DisposableEffect(dark)`, iOS leaves them to the system material.
      WindowChrome.appearanceChanged(this.getUIContext().getHostContext() as common.Context | undefined, this.dark());
    });
    // Persists the connection log buffer when lines were added.
    this.logTimer = setInterval(() => {
      const ctx = this.getUIContext().getHostContext();
      if (ctx !== undefined) {
        SettingsStore.persistLogIfChanged(ctx as common.Context);
      }
    }, 5000);
    if (context !== undefined) {
      this.listPrefs.load(context as common.Context).then(() => {
        this.phoneUse = this.listPrefs.phoneUse;
        this.launchPage = this.listPrefs.launchPage;
        this.personalHome = this.listPrefs.personalHome;
        this.listPrefsLoaded = true;
        this.showInitialLanding();
        this.updateHome();
      });
    } else {
      this.listPrefsLoaded = true;
    }
    this.restore();
    // The host unit-test previewer has no crypto modules, so the tunnel's
    // primitives can only be checked on a device. One line per primitive in
    // hilog answers it before any tunnel code depends on them.
    CryptoProbe.run();
    // A pairing link that opened the app: ask before pairing, as both clients do.
    const link = DeepLink.take();
    if (link !== undefined) {
      this.confirmDeepLink(link);
    }
    // A link arriving while the app is already open (`onNewWant`): ask too.
    // Without this, a deep link from a browser while Alma sits in the
    // background parsed fine and then did nothing.
    this.deepLinkUnsubscribe = DeepLink.onLink((arrived: PairingLink) => {
      this.confirmDeepLink(arrived);
    });
    // `alma://thread/<id>` and `alma://compose?text=…` links: open the chat
    // or a new chat with the draft, once the host is online.
    const pendingThread = DeepLink.takeThread();
    if (pendingThread !== undefined) {
      this.pendingThreadFromLink = pendingThread;
    }
    const pendingCompose = DeepLink.takeComposeRoute();
    if (pendingCompose !== undefined) {
      this.pendingComposeRoute = pendingCompose;
    }
    this.threadLinkUnsubscribe = DeepLink.onThreadLink((id: string) => {
      this.pendingThreadFromLink = id;
      this.applyPendingLinks();
    });
    this.composeLinkUnsubscribe = DeepLink.onComposeRoute((link: ComposeLink) => {
      this.pendingComposeRoute = link;
      this.applyPendingLinks();
    });
    this.pendingShortcutAction = DeepLink.takeShortcut();
    this.shortcutUnsubscribe = DeepLink.onShortcut((shortcut: PendingShortcut) => {
      this.pendingShortcutAction = shortcut;
      this.applySystemEntries();
    });
    const pendingReply = DeepLink.takeNotificationReply();
    if (pendingReply !== undefined) {
      this.notificationReply = pendingReply;
    }
    this.notificationReplyUnsubscribe = DeepLink.onNotificationReply((reply: NotificationReply) => {
      this.notificationReply = reply;
      this.applySystemEntries();
    });
    const pendingHerdrAction = DeepLink.takeHerdrNotificationAction();
    if (pendingHerdrAction !== undefined) {
      this.herdrNotificationAction = pendingHerdrAction;
    }
    this.herdrNotificationActionUnsubscribe = DeepLink.onHerdrNotificationAction((action: HerdrNotificationAction) => {
      this.herdrNotificationAction = action;
      this.applySystemEntries();
    });
    const pendingApprovalAction = DeepLink.takeApprovalNotificationAction();
    if (pendingApprovalAction !== undefined) {
      this.approvalNotificationAction = pendingApprovalAction;
    }
    this.approvalNotificationActionUnsubscribe = DeepLink.onApprovalNotificationAction((action: ApprovalNotificationAction) => {
      this.approvalNotificationAction = action;
      this.applySystemEntries();
    });
    this.remotePushRoute = DeepLink.takeRemotePush();
    this.remotePushUnsubscribe = DeepLink.onRemotePush((route: RemotePushRoute) => {
      this.remotePushRoute = route;
      this.applySystemEntries();
    });
    this.shareUnsubscribe = ShareInbox.onShare((share: IncomingShare) => {
      this.receiveShare(share);
    });
    const pendingShare = ShareInbox.take();
    if (pendingShare !== undefined) {
      this.receiveShare(pendingShare);
    }
    this.applySystemEntries();
  }

  aboutToDisappear(): void {
    this.back.handle = undefined;
    this.deepLinkUnsubscribe?.();
    this.deepLinkUnsubscribe = undefined;
    this.threadLinkUnsubscribe?.();
    this.threadLinkUnsubscribe = undefined;
    this.composeLinkUnsubscribe?.();
    this.composeLinkUnsubscribe = undefined;
    this.shortcutUnsubscribe?.();
    this.shortcutUnsubscribe = undefined;
    this.notificationReplyUnsubscribe?.();
    this.notificationReplyUnsubscribe = undefined;
    this.herdrNotificationActionUnsubscribe?.();
    this.herdrNotificationActionUnsubscribe = undefined;
    this.approvalNotificationActionUnsubscribe?.();
    this.approvalNotificationActionUnsubscribe = undefined;
    this.remotePushUnsubscribe?.();
    this.remotePushUnsubscribe = undefined;
    this.pushTokenUnsubscribe?.();
    this.pushTokenUnsubscribe = undefined;
    this.pushMessageUnsubscribe?.();
    this.pushMessageUnsubscribe = undefined;
    this.notifyPrefsUnsubscribe?.();
    this.notifyPrefsUnsubscribe = undefined;
    if (this.notifyResendTimer !== -1) {
      clearTimeout(this.notifyResendTimer);
      this.notifyResendTimer = -1;
    }
    this.herdrEventUnsubscribe?.();
    this.herdrEventUnsubscribe = undefined;
    this.shareUnsubscribe?.();
    this.shareUnsubscribe = undefined;
    this.socketUnsubscribe?.();
    this.socketUnsubscribe = undefined;
    this.socketDisconnectedUnsubscribe?.();
    this.socketDisconnectedUnsubscribe = undefined;
    this.appearanceUnsub?.();
    this.appearanceUnsub = undefined;
    if (this.logTimer !== -1) {
      clearInterval(this.logTimer);
      this.logTimer = -1;
    }
  }

  /**
   * The confirm dialog for a pairing deep link: a link opened from a browser
   * must not pair the phone silently (`RootView.swift:123-133`).
   */
  private confirmDeepLink(link: PairingLink): void {
    const encrypted = link.e2e ? 'End-to-end encrypted.' : 'Not end-to-end encrypted.';
    // UIContext.showAlertDialog, not the deprecated AlertDialog.show.
    this.getUIContext().showAlertDialog({
      title: 'Connect Alma to this computer?',
      message: `${link.host()}\n${encrypted}`,
      autoCancel: true,
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Connect',
        action: () => {
          this.pair(link);
        }
      }
    });
  }

  build() {
    Column() {
      if (this.pairing === undefined) {
        if (this.pairingsRestored) {
          PairingView({
            themeMode: this.themeMode,
            onPair: (link: PairingLink) => {
              this.pair(link);
            }
          })
        } else {
          Column() {
            LoadingProgress().width(28).height(28)
          }
          .width('100%').height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
        }
      } else {
        Stack({ alignContent: Alignment.TopStart }) {
          Column() {
            this.hostPage()
          }
          .width(this.splitHome() ? CHAT_SIDEBAR_WIDTH : '100%')
          .height('100%')
          .visibility(this.hasDetail() && !this.splitHome() ? Visibility.Hidden : Visibility.Visible)
          if (this.hasDetail()) {
            Column() {
              this.detailPage()
            }
            .width(this.splitHome() ? this.homeWidth - CHAT_SIDEBAR_WIDTH : '100%')
            .height('100%')
            .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
            .position({ x: this.splitHome() ? CHAT_SIDEBAR_WIDTH : 0, y: 0 })
          } else if (this.splitHome()) {
            Column() {
              Text('No chat open')
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.secondary())
            }
            .justifyContent(FlexAlign.Center)
            .width(this.homeWidth - CHAT_SIDEBAR_WIDTH)
            .height('100%')
            .position({ x: CHAT_SIDEBAR_WIDTH, y: 0 })
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
        .onAreaChange((_: Area, area: Area) => {
          const width = Number(area.width);
          const height = Number(area.height);
          if (width > 0 && height > 0 && (width !== this.homeWidth || height !== this.homeHeight)) {
            this.homeWidth = width;
            this.homeHeight = height;
            this.showInitialLanding();
            this.updateHome();
          }
        })
        .bindContentCover(this.renameOpen, this.renameSheet(), { modalTransition: ModalTransition.DEFAULT })
        .bindContentCover(this.reorderingProjects, this.projectOrderSheet(), {
          modalTransition: ModalTransition.DEFAULT,
          onWillDismiss: (action: DismissContentCoverAction) => {
            this.reorderingProjects = false;
            action.dismiss();
          }
        })
        .bindContentCover(this.shareSheetOpen, this.shareTargetPicker(), {
          modalTransition: ModalTransition.DEFAULT,
          onWillDismiss: (action: DismissContentCoverAction) => {
            if (this.shareSheetOpen) {
              this.shareSheetOpen = false;
              this.incomingShare = undefined;
            }
            action.dismiss();
          }
        })
        .bindSheet(this.showSettings, this.settingsSheet(), {
          detents: [this.addingDevice ? SheetSize.LARGE : 680, SheetSize.LARGE],
          dragBar: false,
          showClose: false,
          backgroundColor: SettingsStyle.bg(this.dark()),
          scrollSizeMode: ScrollSizeMode.CONTINUOUS,
          preferType: SheetType.CENTER,
          onWillDismiss: () => {
            this.showSettings = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private settingsSheet() {
    if (this.addingDevice) {
      // Keep pairing inside the Settings sheet so Done returns to Settings.
      PairingView({
        themeMode: this.themeMode,
        onPair: (link: PairingLink) => {
          this.addingDevice = false;
          this.pair(link);
        },
        onDone: () => {
          this.addingDevice = false;
        }
      })
    } else {
      SettingsView({
        pairings: this.pairings,
        activeId: this.pairing?.id,
        onForget: (id: string) => this.forget(id),
        onSelectDevice: (id: string) => this.switchHost(id),
        pushCapable: this.pushCapable,
        pushBlocked: this.pushBlocked,
        onClose: () => this.closeSettings(),
        onAddDevice: () => { this.addingDevice = true; },
        botCount: this.bots.length,
        roomCount: this.rooms.length,
        onOpenBots: () => {
          this.homePending = false;
          this.showAgents = false;
          this.homeSide = 'alma';
          this.personalPage = 'bots';
          this.showPersonal = true;
          this.closeSettings();
        },
        phoneUse: this.phoneUse,
        launchPage: this.launchPage,
        homeMode: this.homeMode,
        initialProjectsSort: this.listPrefs.projectsSort,
        initialGtdSort: this.listPrefs.gtdSort,
        onPhoneUse: (value: string) => this.pickPhoneUse(value),
        onLaunchPage: (value: string) => this.pickLaunchPage(value),
        onProjectsSortPicked: (raw: string) => {
          const context = this.getUIContext().getHostContext();
          if (context !== undefined) this.listPrefs.setProjectsSort(context as common.Context, raw);
        },
        onGtdSortPicked: (raw: string) => {
          const context = this.getUIContext().getHostContext();
          if (context !== undefined) this.listPrefs.setGtdSort(context as common.Context, raw);
        },
        onProjectThreadSortPicked: (mode: string) => this.setProjectThreadSort(mode),
        back: this.settingsBack,
        connState: this.connState,
        hostLabel: this.pairing?.title() ?? '',
        providers: this.providers,
        skills: this.skills,
        models: this.models,
        settings: this.settings,
        settingsKnown: this.settingsKnown,
        update: this.update,
        handlers: this.handlers(),
        autoApproveToolRequests: this.autoApproveToolRequests,
        onSetAutoApproveToolRequests: (on: boolean) => this.setAutoApproveToolRequests(on)
      })
    }
  }

  @Builder
  private detailPage() {
    Stack() {
      Column() {
      if (this.addingDevice && !this.showSettings) {
        // The title switcher's pairing page. Settings owns its own pairing
        // page inside the cover so the two do not mount together.
        PairingView({
          themeMode: this.themeMode,
          onPair: (link: PairingLink) => {
            this.addingDevice = false;
            this.pair(link);
          },
          onDone: () => {
            this.addingDevice = false;
          }
        })
      } else if (this.showWorkspace) {
        Stack() {
          if (this.openThread !== undefined) {
            Column() {
              this.chatPage()
            }
            .width('100%')
            .height('100%')
            .visibility(Visibility.Hidden)
          } else if (this.showPersonal) {
            Column() {
              this.personalChat()
            }
            .width('100%')
            .height('100%')
            .visibility(Visibility.Hidden)
          }
          WorkspaceView({
            workspaceId: this.workspaceId,
            startPath: this.workspacePath,
            client: this.workspaceClient,
            transport: Dependencies.shared().getTransport(),
            threadId: this.showPersonal ? this.personalThreadId : this.openThread?.id ?? '',
            threadTitle: this.showPersonal ? this.personalSummary()?.title ?? 'Alma' : this.openThread?.title ?? '',
            hostSettings: this.settings,
            themeMode: this.themeMode,
            terminalNotice: this.terminalNotice,
            initialTab: this.workspaceInitialTab,
            pairingId: this.pairing?.id ?? '',
            turnRevision: this.workspaceTurnRevision,
            canShowScreen: this.hostHasDisplay,
            screenOpen: this.showWorkspaceScreen,
            encrypted: this.pairing?.link.e2e === true,
            onScreenPreviewUpdate: (update: WorkspacePreviewUpdate) => this.workspacePreviewChanged(update),
            onBrowserPreviewUpdate: (update: WorkspacePreviewUpdate) => this.workspacePreviewChanged(update),
            back: this.workspaceBack,
            onScreen: (open: boolean) => { this.showWorkspaceScreen = open; },
            onImageEdit: (result: ImageAnnotationResult) => this.requestWorkspaceImageEdit(result),
            onClose: () => {
              this.showWorkspace = false;
            }
          })
        }
        .width('100%')
        .height('100%')
      } else if (this.showTrash) {
        RecentlyDeletedView({
          deletedTick: this.deletedTick,
          loadTrash: () => this.loadTrash(),
          onRestore: (id: string) => this.restoreFromTrash(id),
          onPurge: (id: string) => this.purgeFromTrash(id),
          onClose: () => {
            this.showTrash = false;
          }
        })
      } else if (this.showLegionPage) {
        LegionView({
          client: this.legionClient,
          themeMode: this.themeMode,
          openRequest: this.legionPushRequest,
          onOpenRequestConsumed: (token: string) => {
            if (this.legionPushRequest?.token === token) this.legionPushRequest = undefined;
          },
          onOpenRef: (open: LeadOpen) => this.openLeadTarget(open),
          onBack: () => {
            this.showLegionPage = false;
            this.legionPushRequest = undefined;
          }
        })
      } else if (this.showPersonal) {
        PersonalHomeView({
          getClient: () => this.botsClient,
          themeMode: this.themeMode,
          connected: this.connState === 'online',
          models: this.models,
          personalThreadId: this.personalThreadId,
          initialPage: this.personalPage,
          onPersonalThreadReady: (id: string) => {
            this.personalThreadId = id;
            this.personalAvailable = true;
          },
          onSearch: () => {
            this.showPersonal = false;
            this.personalPage = 'home';
            this.openThread = undefined;
          },
          onOpenThreadId: (id: string, title?: string, messageId?: string,
            fallbackThreadId?: string, fallbackPaneId?: string) => {
            this.openThreadId(id, title, messageId, fallbackThreadId, fallbackPaneId);
          },
          onOpenHerdrPane: (paneId: string) => this.openHerdrPane(paneId),
          onClose: () => { this.showPersonal = false; this.personalPage = 'home'; },
          chatContent: (): void => { this.personalChat(); }
        })
      } else if (this.showAgents) {
        Column() {
          if (this.homeMode === 'herdr') {
            Row() {
              Blank()
              GlassIconButton({
                icon: $r('sys.symbol.gearshape'),
                iconSize: 18,
                diameter: 36,
                dark: this.dark(),
                label: 'Settings',
                onTap: () => this.openSettings()
              })
            }
            .width('100%')
            .padding({ right: 12, top: 2 })
          }
          Column() {
            AgentsView({
              info: this.agentsInfo,
              hostSettings: this.settings,
              hiddenFeatures: this.settings.hiddenFeatures,
              themeMode: this.themeMode,
              loadTask: (id: string) => this.loadAgentTask(id),
              onResumeTask: (id: string) => this.resumeAgentTask(id),
              herdr: Dependencies.shared().getHerdr(),
              pairings: this.pairings,
              activePairingID: this.pairing?.id ?? '',
              onPeerRevoked: (id: string) => this.forget(id),
              onPeerConnected: (_host: PeerHerdrConnection) => this.registerPushDevice(),
              onPeerSnapshot: () => this.notifyStateMayChange(),
              workspaceClient: this.workspaceClient,
              transport: Dependencies.shared().getTransport(),
              voiceHost: this.api,
              terminalNotice: this.terminalNotice,
              agentBack: this.agentBack,
              showGit: Feature.shows(this.settings.hiddenFeatures, Feature.Git.id),
              showTerminal: Feature.shows(this.settings.hiddenFeatures, Feature.Terminal.id),
              showOutputs: Feature.shows(this.settings.hiddenFeatures, Feature.Outputs.id),
              showScheduledSend: Feature.shows(this.settings.hiddenFeatures, Feature.ScheduledSend.id),
              showSideChat: Feature.shows(this.settings.hiddenFeatures, 'sideChat'),
              sideChatReturn: this.sideChatAgentReturn,
              onSideChatReturnConsumed: (token: string) => {
                if (this.sideChatAgentReturn?.token === token) this.sideChatAgentReturn = undefined;
              },
              onOpenSideChat: (launch: SideChatLaunch) => { this.openSideChat(launch); },
              boardsClient: this.boardsClient,
              boardRevision: this.boardChangeRevision,
              leadClient: this.leadClient,
              legionClient: this.legionClient,
              legionOpenRequest: this.visibleAgentsLegionRequest(),
              onLegionOpenRequestConsumed: (token: string) => {
                if (this.legionPushRequest?.token === token) {
                  this.legionPushRequest = undefined;
                  this.applySystemEntries();
                }
              },
              onOpenLeadRef: (open: LeadOpen) => this.openLeadTarget(open),
              initialPaneId: this.herdrOpenPaneId,
              onInitialPaneConsumed: (paneId: string) => {
                if (this.herdrOpenPaneId === paneId) {
                  this.herdrOpenPaneId = '';
                }
              },
              onPaneChanged: (paneId: string) => this.onHerdrPaneChanged(paneId),
              onOpenThread: (id: string) => { this.openThreadById(id); },
              herdrAvailable: this.herdrAvailable,
              herdrOnline: this.herdrOnline,
              onClose: () => {
                if (this.homeMode !== 'herdr') {
                  this.showAgents = false;
                  if (this.returnToPersonal) {
                    this.showPersonal = true;
                    this.returnToPersonal = false;
                  }
                }
              }
            })
          }
          .width('100%')
          .layoutWeight(1)
        }
        .width('100%')
        .height('100%')
      } else if (this.openThread !== undefined) {
        this.chatPage()
      }
      }
      .width('100%')
      .height('100%')
      if (!this.showWorkspace && this.shouldMountWorkspacePreview()) {
        this.workspacePreviewPage()
      }
      if (this.sideChatLaunch !== undefined) {
        if (this.sideChatRouteReady) {
          SideChatPage({
            launch: this.sideChatLaunch,
            api: this.sideChatRouteApi,
            socket: this.sideChatRouteSocket,
            ledger: this.sideChatRouteLedger,
            models: this.sideChatRouteModels,
            themeMode: this.themeMode,
            onDeleteMessage: (id: string) => this.sideChatRouteApi?.deleteMessage(id) ?? Promise.resolve(false),
            onLoadUsage: (id: string, model: string) => this.sideChatRouteApi?.contextUsage(id, model) ?? Promise.resolve(undefined),
            onUploadImage: (data: Uint8Array, mediaType: string) => this.sideChatRouteApi?.uploadImage(data, mediaType) ?? Promise.resolve(undefined),
            onLoadImage: (src: string) => this.sideChatRouteApi?.imageData(src) ?? Promise.resolve(undefined),
            voiceHost: this.sideChatRouteApi,
            onClose: () => { this.closeSideChat(); },
            onBringBack: (text: string, _lastMessageId: string | undefined) => {
              if (this.sideChatLaunch?.agent !== undefined) {
                this.sideChatAgentReturn = new SideChatReturn(text);
              } else {
                this.sideChatReference = text;
              }
            }
          })
            .width('100%')
            .height('100%')
        } else {
          Column() {
            LoadingProgress().width(28).height(28)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
      }
    }
    .width('100%')
    .height('100%')
  }

  private chatThread(): ThreadSummary | undefined { return this.openThread; }

  /** A one-shot Legion push belongs to the page the user can currently see.
   * Workspace keeps its chat mounted underneath, and Side Chat can cover the
   * parent; neither covered page may consume the request. */
  private visibleChatLegionRequest(): RemotePushRoute | undefined {
    if (this.openThread === undefined || this.showWorkspace || this.showTrash || this.showLegionPage ||
      this.showPersonal || this.showAgents || this.showSettings || this.addingDevice || this.shareSheetOpen ||
      this.deviceSwitcherOpen || this.reorderingProjects || this.renameOpen || this.sideChatLaunch !== undefined) {
      return undefined;
    }
    return this.legionPushRequest;
  }

  /** The detail-level AgentsView is the notification route's active Herdr
   * pane. Covers and higher-priority detail pages keep its request pending. */
  private visibleAgentsLegionRequest(): RemotePushRoute | undefined {
    if (!this.showAgents || this.showWorkspace || this.showTrash || this.showLegionPage || this.showPersonal ||
      this.showSettings || this.addingDevice || this.shareSheetOpen || this.deviceSwitcherOpen || this.reorderingProjects ||
      this.renameOpen || this.sideChatLaunch !== undefined) {
      return undefined;
    }
    return this.legionPushRequest;
  }

  /** Resolve a side chat's host before mounting its chat, so a first question
   *  cannot be sent to the current computer while the paired host connects. */
  private openSideChat(launch: SideChatLaunch): void {
    this.sideChatLaunch = launch;
    const attempt = ++this.sideChatRouteAttempt;
    this.sideChatRouteReady = false;
    this.sideChatRouteHost = undefined;
    this.sideChatRouteApi = undefined;
    this.sideChatRouteSocket = undefined;
    this.sideChatRouteLedger = undefined;
    this.sideChatRouteModels = [];

    const hostId = launch.routeToCurrentHost ? SideAgent.LOCAL_HOST : (launch.agent?.host ?? SideAgent.LOCAL_HOST);
    const target = hostId.length > 0 && hostId !== SideAgent.LOCAL_HOST && hostId !== this.pairing?.id
      ? this.pairings.find((row: Pairing) => row.id === hostId)
      : undefined;
    if (target === undefined) {
      this.useLocalSideChatRoute();
      this.sideChatRouteReady = true;
      return;
    }
    this.resolveSideChatRoute(target, attempt);
  }

  private async resolveSideChatRoute(pairing: Pairing, attempt: number): Promise<void> {
    const deps = Dependencies.shared();
    let host: SideChatHostConnection | undefined = undefined;
    try {
      host = await deps.sideChatHost(pairing, () => this.onSideChatHostRevoked(pairing));
      this.registerPushDevice();
      if (!await host.api.keepsSideChats()) {
        deps.releaseSideChatHost(pairing.id);
        if (attempt === this.sideChatRouteAttempt && this.sideChatLaunch !== undefined) {
          this.useLocalSideChatRoute();
          this.sideChatRouteReady = true;
        }
        return;
      }
      const models = await host.api.models();
      if (attempt !== this.sideChatRouteAttempt || this.sideChatLaunch === undefined) {
        deps.releaseSideChatHost(pairing.id);
        return;
      }
      this.sideChatRouteHost = host;
      this.sideChatRouteApi = host.api;
      this.sideChatRouteSocket = host.socket;
      this.sideChatRouteLedger = host.ledger;
      this.sideChatRouteModels = models;
      this.sideChatRouteReady = true;
    } catch (error) {
      if (host !== undefined) deps.releaseSideChatHost(pairing.id);
      Logger.warn('could not route side chat to the paired host');
      if (attempt === this.sideChatRouteAttempt && this.sideChatLaunch !== undefined) {
        this.useLocalSideChatRoute();
        this.sideChatRouteReady = true;
      }
    }
  }

  private useLocalSideChatRoute(): void {
    this.sideChatRouteHost = undefined;
    this.sideChatRouteApi = this.api;
    this.sideChatRouteSocket = Dependencies.shared().getSocket();
    this.sideChatRouteLedger = Dependencies.shared().ledger;
    this.sideChatRouteModels = this.models.slice();
  }

  private closeSideChat(): void {
    const host = this.sideChatRouteHost;
    this.sideChatRouteAttempt++;
    this.sideChatLaunch = undefined;
    this.sideChatRouteReady = false;
    this.sideChatRouteHost = undefined;
    this.sideChatRouteApi = undefined;
    this.sideChatRouteSocket = undefined;
    this.sideChatRouteLedger = undefined;
    this.sideChatRouteModels = [];
    if (host !== undefined) Dependencies.shared().releaseSideChatHost(host.id);
  }

  private onSideChatHostRevoked(pairing: Pairing): void {
    DeviceIdentity.forget(pairing.link.target, pairing.link.code);
    this.forget(pairing.id);
  }

  @Builder
  private chatPage() {
    if (this.chatThread() !== undefined) {
      // Keep the chat mounted under Workspace so its send/outbox state remains
      // the owner of an image edit from Files, as it is under the mobile sheet.
      ChatView({
        thread: this.chatThread()!,
        hostSettings: this.settings,
        room: this.rooms.find((room: BotRoom) => room.threadId === this.chatThread()!.id),
        roomBots: this.bots,
        botsClient: this.botsClient,
        onRoomUpdated: (room: BotRoom) => this.applyRoomUpdate(room),
        initialDraft: this.pendingDraft,
        incomingShare: this.chatShare?.targetThreadId === this.chatThread()!.id ? this.chatShare : undefined,
        onIncomingShareConsumed: (id: string) => {
          if (this.chatShare?.id === id) this.chatShare = undefined;
        },
        notificationReply: this.notificationReply?.threadId === this.chatThread()!.id ? this.notificationReply : undefined,
        onNotificationReplyConsumed: (token: string) => {
          if (this.notificationReply?.token === token) {
            this.notificationReply = undefined;
            this.applySystemEntries();
          }
        },
        revealMessageId: this.pendingRevealMessageId,
        onRevealMessageResult: (messageId: string, found: boolean) => this.onRevealMessageResult(messageId, found),
        draftHostId: this.pairing?.id ?? '',
        translationHost: this.api,
        translationSource: this.settings.translationSource,
        translationTarget: this.settings.translationTarget,
        themeMode: this.themeMode,
        api: (id: string) => this.loadThread(id),
        onDeleteMessage: (id: string) => this.deleteMessage(id),
        onBranchThread: (threadId: string, messageId: string) => { this.branchThread(threadId, messageId); },
        onReact: (messageId: string, emoji: string, add: boolean) => { this.react(messageId, emoji, add); },
        socket: Dependencies.shared().getSocket(),
        ledger: Dependencies.shared().ledger,
        models: this.models,
        onLoadUsage: (id: string, model: string) => this.loadUsage(id, model),
        onUploadImage: (data: Uint8Array, mediaType: string) => this.uploadImage(data, mediaType),
        onLoadImage: (src: string) => this.loadImage(src),
        voiceHost: this.api,
        showScheduledSend: Feature.shows(this.settings.hiddenFeatures, Feature.ScheduledSend.id),
        onSetScheduledSend: (id: string, text: string, at: number): Promise<ScheduledSend | undefined> => {
          const api = this.api;
          return api !== undefined ? api.setScheduledSend(id, text, at) : Promise.resolve(undefined);
        },
        onCancelScheduledSend: (id: string): Promise<boolean> => {
          const api = this.api;
          return api !== undefined ? api.cancelScheduledSend(id) : Promise.resolve(false);
        },
        leadClient: this.leadClient,
        legionClient: this.legionClient,
        legionOpenRequest: this.visibleChatLegionRequest(),
        onLegionOpenRequestConsumed: (token: string) => {
          if (this.legionPushRequest?.token === token) {
            this.legionPushRequest = undefined;
            this.applySystemEntries();
          }
        },
        onOpenLeadThread: (id: string) => this.openThreadById(id),
        onOpenLeadRef: (open: LeadOpen) => this.openLeadTarget(open),
        pendingQuestions: this.pendingQuestions,
        pendingApprovals: this.pendingApprovals,
        screenPipPreview: this.screenPipPreview,
        browserPipPreview: this.browserPipPreview,
        onAnswerQuestion: (requestId: string, action: string, answers: QuestionAnswer[] | undefined) => {
          this.answerQuestion(requestId, action, answers);
        },
        onAnswerApproval: (requestId: string, action: string) => { this.answerApproval(requestId, action); },
        onApproveAllTools: (request: PendingApproval) => { this.approveAllTools(request); },
        pendingWorkspaceImageEdit: this.pendingWorkspaceImageEdit,
        onWorkspaceImageEditFinished: (id: string, sent: boolean) => this.finishWorkspaceImageEdit(id, sent),
        onOpenWorkspace: () => { this.openWorkspace(); },
        onOpenScreenFullscreen: () => {
          this.openWorkspace();
          this.showWorkspaceScreen = true;
        },
        onOpenBrowserWorkspace: () => { this.openWorkspace('browser'); },
        onBack: () => this.closeChat(),
        sideChatReference: this.sideChatReference,
        onSideChatReferenceConsumed: (reference: string) => {
          if (this.sideChatReference === reference) this.sideChatReference = '';
        },
        onOpenSideChat: (launch: SideChatLaunch) => { this.openSideChat(launch); }
      })
    }
  }

  /** Alma's conversation is the phone's personal landing page. */
  @Builder
  private personalChat() {
    ChatView({
      thread: this.personalSummary(),
      hostSettings: this.settings,
      hideHeader: true,
      personalMode: true,
      contentTopInset: 124,
      personalReady: !this.personalProbing || this.personalThreadId.length > 0,
      incomingShare: this.chatShare?.targetThreadId === this.personalThreadId ? this.chatShare : undefined,
      onIncomingShareConsumed: (id: string) => {
        if (this.chatShare?.id === id) {
          this.chatShare = undefined;
        }
      },
      notificationReply: this.notificationReply?.threadId === this.personalThreadId ? this.notificationReply : undefined,
      onNotificationReplyConsumed: (token: string) => {
        if (this.notificationReply?.token === token) {
          this.notificationReply = undefined;
          this.applySystemEntries();
        }
      },
      voiceRequest: this.voiceRequestToken,
      onVoiceRequestHandled: (token: string) => {
        if (this.voiceRequestToken === token) {
          this.voiceRequestToken = '';
        }
      },
      draftHostId: this.pairing?.id ?? '',
      translationHost: this.api,
      translationSource: this.settings.translationSource,
      translationTarget: this.settings.translationTarget,
      themeMode: this.themeMode,
      api: (id: string) => this.loadThread(id),
      onCreatePersonalThread: () => this.createPersonalThread(),
      onPersonalThreadCreated: (thread: ThreadSummary) => this.registerPersonalThread(thread),
      onDeleteMessage: (id: string) => this.deleteMessage(id),
      onBranchThread: (threadId: string, messageId: string) => {
        this.branchThread(threadId, messageId);
      },
      onReact: (messageId: string, emoji: string, add: boolean) => {
        this.react(messageId, emoji, add);
      },
      socket: Dependencies.shared().getSocket(),
      ledger: Dependencies.shared().ledger,
      models: this.models,
      onLoadUsage: (id: string, model: string) => this.loadUsage(id, model),
      onUploadImage: (data: Uint8Array, mediaType: string) => this.uploadImage(data, mediaType),
      onLoadImage: (src: string) => this.loadImage(src),
      voiceHost: this.api,
      leadClient: this.leadClient,
      onOpenLeadThread: (id: string) => this.openThreadById(id),
      onOpenLeadRef: (open: LeadOpen) => this.openLeadTarget(open),
      pendingQuestions: this.pendingQuestions,
      pendingApprovals: this.pendingApprovals,
      screenPipPreview: this.screenPipPreview,
      browserPipPreview: this.browserPipPreview,
      onAnswerQuestion: (requestId: string, action: string, answers: QuestionAnswer[] | undefined) => {
        this.answerQuestion(requestId, action, answers);
      },
      onAnswerApproval: (requestId: string, action: string) => {
        this.answerApproval(requestId, action);
      },
      onApproveAllTools: (request: PendingApproval) => {
        this.approveAllTools(request);
      },
      onOpenWorkspace: () => { this.openWorkspace(); },
      onOpenScreenFullscreen: () => {
        this.openWorkspace();
        this.showWorkspaceScreen = true;
      },
      onOpenBrowserWorkspace: () => { this.openWorkspace('browser'); }
    })
  }

  /** Builds a row when the personal endpoint knows its thread but the list has not returned it yet. */
  private personalSummary(): ThreadSummary | undefined {
    if (this.personalThreadId.length === 0) {
      return undefined;
    }
    const found = this.findThread(this.personalThreadId);
    if (found !== undefined) {
      return found;
    }
    const summary = new ThreadSummary();
    summary.id = this.personalThreadId;
    summary.title = 'Alma';
    return summary;
  }

  private shouldMountWorkspacePreview(): boolean {
    return !this.showTrash && !this.showLegionPage && !this.showAgents && !this.showSettings && !this.addingDevice &&
      (this.openThread !== undefined || this.showPersonal);
  }

  private workspacePreviewChanged(update: WorkspacePreviewUpdate): void {
    const preview = new ChatPipPreview(update.pixelMap, update.width, update.height,
      update.connected, update.bound, update.failed);
    if (update.surface === 'screen') {
      this.screenPipPreview = preview;
    } else if (update.surface === 'browser') {
      this.browserPipPreview = preview;
    }
  }

  @Builder
  private workspacePreviewPage() {
    WorkspaceView({
      workspaceId: this.workspaceThread()?.workspaceId ?? '',
      startPath: '',
      client: this.workspaceClient,
      transport: Dependencies.shared().getTransport(),
      threadId: this.showPersonal ? this.personalThreadId : this.openThread?.id ?? '',
      threadTitle: this.showPersonal ? this.personalSummary()?.title ?? 'Alma' : this.openThread?.title ?? '',
      hostSettings: this.settings,
      themeMode: this.themeMode,
      terminalNotice: this.terminalNotice,
      initialTab: 'files',
      pairingId: this.pairing?.id ?? '',
      turnRevision: this.workspaceTurnRevision,
      canShowScreen: this.hostHasDisplay,
      screenOpen: false,
      encrypted: this.pairing?.link.e2e === true,
      onScreenPreviewUpdate: (update: WorkspacePreviewUpdate) => this.workspacePreviewChanged(update),
      onBrowserPreviewUpdate: (update: WorkspacePreviewUpdate) => this.workspacePreviewChanged(update),
    }).visibility(Visibility.Hidden)
  }

  private async createPersonalThread(): Promise<ThreadSummary | undefined> {
    const api = this.api;
    if (api === undefined) {
      throw new Error(resourceText(this.getUIContext().getHostContext()?.resourceManager,
        $r('app.string.workspace_not_connected'), 'Not connected to your computer.'));
    }
    const thread = await api.createThread('Alma');
    if (thread === undefined) {
      throw new Error(resourceText(this.getUIContext().getHostContext()?.resourceManager,
        $r('app.string.chat_alma_conversation_create_failed'), "Couldn't create the chat"));
    }
    return thread;
  }

  private registerPersonalThread(thread: ThreadSummary): void {
    if (this.personalThreadId !== thread.id) this.browserPipPreview = undefined;
    this.personalThreadId = thread.id;
    this.personalAvailable = true;
    this.threads = [thread].concat(this.threads.filter((row: ThreadSummary) => row.id !== thread.id));
    this.botsClient?.setMainThread(thread.id).catch(() => {
      Logger.warn('could not set Alma personal conversation');
    });
  }

  /** Show the saved phone home while the paired computer is still connecting. */
  private showInitialLanding(): void {
    const pairing = this.pairing;
    if (!this.homePending || !this.listPrefsLoaded || pairing === undefined || this.homeWidth === 0 ||
      this.switchedHost || this.showSettings || this.addingDevice ||
      this.pendingThreadFromLink !== undefined || this.pendingComposeRoute !== undefined ||
      this.herdrNotificationAction !== undefined || this.openThread !== undefined) {
      return;
    }
    // While the computer is connecting, use this phone's choice or the last
    // answer kept for this pairing. A first launch has no answer yet and
    // starts on Alma, the same side iOS keeps until the host replies.
    let shown = this.listPrefs.shownFor(pairing.id) ?? 'alma';
    if (this.phoneUse === 'alma') {
      shown = 'alma';
    } else if (this.phoneUse === 'herdr') {
      shown = 'herdr';
    }
    const target = ThreadHome.landing(shown, this.launchPage, this.personalHome,
      this.regularWidth(), this.switchedHost);
    if (target === 'home') {
      this.personalPage = 'home';
      this.showPersonal = true;
    }
  }

  @Builder
  private hostPage() {
    Column() {
      this.listHeader()
      if (this.connState === 'online' && !this.showArchived && !this.showBackgroundSessions) {
        this.homeSwitch()
      }
      if (this.connState === 'connecting' || !this.listPrefsLoaded) {
        Column({ space: 10 }) {
          LoadingProgress().width(32).height(32)
          Text('Connecting to your computer…')
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.connState === 'offline') {
        Column({ space: 10 }) {
          Text(this.connError.length > 0 ? this.connError : 'Could not connect to your computer.')
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.secondary())
            .textAlign(TextAlign.Center)
            .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
          Button('Try again')
            .fontSize(this.fs(Tokens.textBody))
            .height(40)
            .borderRadius(10)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .onClick(() => this.connect())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Column() {
          if (this.showDesktopScreen) {
            Stack({ alignContent: Alignment.TopStart }) {
              WorkspaceScreenView({
                dark: this.dark(),
                transport: Dependencies.shared().getTransport(),
                encrypted: this.pairing?.link.e2e === true,
                pairingId: this.pairing?.id ?? '',
                onClose: () => { this.showDesktopScreen = false; this.homeSide = 'alma'; }
              })
                .width('100%')
                .height('100%')
            }
            .width('100%')
            .layoutWeight(1)
          } else if (this.showArchived || this.showBackgroundSessions) {
            Column() {
              this.threadList(this.showArchived, this.showBackgroundSessions, this.searchQuery, this.searchResults)
            }
              .width('100%')
              .height('100%')
              .layoutWeight(1)
          } else {
            this.homePages()
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : THREAD_LIST_BACKGROUND)
  }

  @Builder
  private listHeader() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.showArchived || this.showBackgroundSessions || this.personalIsRoot()) {
          GlassIconButton({
            icon: $r('sys.symbol.chevron_backward'),
            iconSize: 20,
            diameter: 46,
            dark: this.dark(),
            label: 'Back',
            onTap: () => this.backFromList()
          })
        }
        if (this.showArchived || this.showBackgroundSessions) {
          Text(this.showArchived ? 'Archived' : 'Background Sessions')
            .fontSize(this.fs(Tokens.textHeadline))
            .fontColor(this.fg())
            .fontWeight(FontWeight.Medium)
            .layoutWeight(1)
        } else {
          Row({ space: 5 }) {
            Text(this.pairing?.title() ?? 'Alma')
              .fontSize(this.fs(Tokens.textHeadline))
              .fontColor(this.fg())
              .fontWeight(FontWeight.Medium)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(13)
              .fontColor([this.secondary()])
          }
          .layoutWeight(1)
          .onClick(() => { this.deviceSwitcherOpen = true; })
          .bindSheet(this.deviceSwitcherOpen, this.deviceSwitcherSheet(), {
            detents: [this.deviceSwitcherHeight(), SheetSize.LARGE],
            dragBar: false,
            showClose: false,
            backgroundColor: SettingsStyle.bg(this.dark()),
              scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            preferType: SheetType.CENTER,
            onWillDismiss: () => { this.deviceSwitcherOpen = false; }
          })
          SymbolGlyph($r('sys.symbol.wifi'))
            .fontSize(19)
            .fontColor([this.secondary()])
          Circle({ width: 8, height: 8 })
            .fill(this.connState === 'online' ? '#45a36f' : (this.connState === 'connecting' ? '#d4a445' : '#98989f'))
        }
      }
      .width('100%')
      .height(44)
      if (this.connState === 'online' && this.searchExpanded) {
        Row({ space: 8 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([this.secondary()])
            TextInput({ placeholder: 'Search chats', text: this.searchQuery })
            .layoutWeight(1)
            .height(38)
            .backgroundColor(Color.Transparent)
            .fontColor(this.fg())
            .placeholderColor(this.secondary())
            .onChange((value: string) => {
              this.searchQuery = value;
              this.searchResults = [];
              this.runSearch(value);
            })
          }
          .layoutWeight(1)
          .height(40)
          .padding({ left: 12, right: 10 })
          .borderRadius(20)
          .backgroundColor(this.inputColor())
          GlassIconButton({
            icon: $r('sys.symbol.xmark'),
            iconSize: 17,
            diameter: 36,
            dark: this.dark(),
            label: 'Close search',
            onTap: () => {
              this.searchExpanded = false;
              this.searchQuery = '';
              this.searchResults = [];
              this.searching = false;
            }
          })
        }
        .width('100%')
      }
    }
    .padding({ left: 18, right: 30, top: 2, bottom: 4 })
    .width('100%')
  }

  @Builder
  private homeSwitch() {
    Stack({ alignContent: Alignment.Center }) {
      Row({ space: 4 }) {
        if (this.homeMode !== 'herdr') {
          this.homeSegment('alma', 'Alma')
        }
        if (this.homeMode !== 'alma' || this.hasLegacyAgents() || this.homeSide === 'herdr') {
          this.homeSegment('herdr', 'herdr')
        }
        if (this.hostHasDisplay) {
          this.homeSegment('desktop', '桌面')
        }
      }
      .width('91%')
      .height(31)
      .padding(2)
      .borderRadius(23)
      .backgroundColor(this.dark() ? Palette.pillDark : '#ededf1')
    }
    .width('100%')
    .height(31)
    .margin({ bottom: 8 })
  }

  @Builder
  private homeSegment(side: string, title: string) {
    Row({ space: 6 }) {
      if (side === 'alma') {
        Image($r('app.media.app_icon_display'))
          .width(16)
          .height(16)
          .borderRadius(4)
          .objectFit(ImageFit.Cover)
          .clip(true)
      } else if (side === 'herdr') {
        Image($r('app.media.herdr_mark'))
          .width(15)
          .height(15)
          .fillColor(this.homeSide === side ? this.fg() : this.secondary())
      } else {
        SymbolGlyph($r('sys.symbol.display')).fontSize(15).fontColor([this.homeSide === side ? this.fg() : this.secondary()])
      }
      Text(title)
        .fontSize(this.fs(14))
        .fontWeight(this.homeSide === side ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.homeSide === side ? this.fg() : this.secondary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .borderRadius(20)
    .backgroundColor(this.homeSide === side ? (this.dark() ? Palette.cardDark : Palette.card) : Color.Transparent)
    .onClick(() => this.pickHomeSide(side))
  }

  @Builder
  private listFoot() {
    Row() {
      GlassBar({ dark: this.dark(), radius: 30 }) {
        Row({ space: 4 }) {
          GlassIconButton({ icon: $r('sys.symbol.gearshape'), iconSize: 23, diameter: 48,
            dark: this.dark(), label: 'Settings', onTap: () => this.openSettings() })
          GlassIconButton({ icon: $r('sys.symbol.clock'), iconSize: 23, diameter: 48,
            dark: this.dark(), label: 'History', onTap: () => this.openArchived() })
        }
        .height(56)
        .padding({ left: 6, right: 6 })
      }
      Blank().layoutWeight(1)
      GlassIconButton({ icon: $r('sys.symbol.square_and_pencil'), iconSize: 23, diameter: 56,
        dark: this.dark(), label: 'New chat', onTap: () => this.newThread() })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 20 })
    .align(Alignment.Bottom)
  }

  /** Alma chats and herdr stay mounted in one clipped viewport; the top switch
   *  slides the selected page into view without replacing the host screen. */
  @Builder
  private homePages() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          this.threadList(false, false, this.searchQuery, this.searchResults)
        }
        .width('100%')
        .layoutWeight(1)
        if (this.homeSide === 'alma') {
          this.listFoot()
        }
      }
      .width('100%')
      .height('100%')
      .translate({ x: -this.homePageProgress() * this.homePagesWidth(), y: 0 })
      .opacity(1 - this.homePageProgress() * 0.12)
      .gesture(this.homeSidePanGesture())

      if (this.herdrHomeWarmed) {
        Column() {
          AgentsView({
            info: this.agentsInfo,
            hostSettings: this.settings,
            hiddenFeatures: this.settings.hiddenFeatures,
            themeMode: this.themeMode,
            loadTask: (id: string) => this.loadAgentTask(id),
            onResumeTask: (id: string) => this.resumeAgentTask(id),
            herdr: Dependencies.shared().getHerdr(),
            pairings: this.pairings,
            activePairingID: this.pairing?.id ?? '',
            onPeerRevoked: (id: string) => this.forget(id),
            onPeerConnected: (_host: PeerHerdrConnection) => this.registerPushDevice(),
            onPeerSnapshot: () => this.notifyStateMayChange(),
            workspaceClient: this.workspaceClient,
            transport: Dependencies.shared().getTransport(),
            voiceHost: this.api,
            terminalNotice: this.terminalNotice,
            agentBack: this.agentBack,
            showGit: Feature.shows(this.settings.hiddenFeatures, Feature.Git.id),
            showTerminal: Feature.shows(this.settings.hiddenFeatures, Feature.Terminal.id),
            showOutputs: Feature.shows(this.settings.hiddenFeatures, Feature.Outputs.id),
            showScheduledSend: Feature.shows(this.settings.hiddenFeatures, Feature.ScheduledSend.id),
            boardsClient: this.boardsClient,
            boardRevision: this.boardChangeRevision,
            leadClient: this.leadClient,
            legionClient: this.legionClient,
            // homePages stays mounted as a warm cache behind detailPage. The
            // Legion push route opens a fresh detail-level AgentsView, which
            // alone owns this one-shot request.
            legionOpenRequest: undefined,
            onLegionOpenRequestConsumed: (token: string) => {
              if (this.legionPushRequest?.token === token) {
                this.legionPushRequest = undefined;
                this.applySystemEntries();
              }
            },
            onOpenLeadRef: (open: LeadOpen) => this.openLeadTarget(open),
            initialPaneId: this.herdrOpenPaneId,
            onInitialPaneConsumed: (paneId: string) => {
              if (this.herdrOpenPaneId === paneId) {
                this.herdrOpenPaneId = '';
              }
            },
            onPaneChanged: (paneId: string) => this.onHerdrPaneChanged(paneId),
            onOpenThread: (id: string) => { this.openThreadById(id); },
            herdrAvailable: this.herdrAvailable,
            herdrOnline: this.herdrOnline,
            embeddedInHome: true,
            onHomeSideSwipe: (offsetX: number, phase: string) => this.updateHomeSideSwipe(offsetX, phase)
          })
        }
        .width('100%')
        .height('100%')
        .translate({ x: (1 - this.homePageProgress()) * this.homePagesWidth(), y: 0 })
        .opacity(this.homePageProgress() <= 0.001 ? 0 : 0.88 + 0.12 * this.homePageProgress())
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .animation({ duration: this.homeSwipeDragging ? 0 : 320, curve: Curve.EaseInOut })
  }

  private homePagesWidth(): number {
    return Math.max(1, this.splitHome() ? CHAT_SIDEBAR_WIDTH : this.homeWidth);
  }

  private homePageProgress(): number {
    return this.homeSwipeDragging ? this.homeSwipeProgress : (this.homeSide === 'herdr' ? 1 : 0);
  }

  private homeSideSwipeEnabled(): boolean {
    return this.homeMode !== 'alma' || this.hasLegacyAgents() || this.homeSide === 'herdr';
  }

  private homeSidePanGesture(): PanGestureInterface {
    return PanGesture({
      fingers: 1,
      direction: this.homeSideSwipeEnabled() ? PanDirection.Horizontal : PanDirection.None,
      distance: 10
    })
      .onActionStart((event: GestureEvent) => { this.updateHomeSideSwipe(event.offsetX, 'start'); })
      .onActionUpdate((event: GestureEvent) => { this.updateHomeSideSwipe(event.offsetX, 'update'); })
      .onActionEnd((event: GestureEvent) => { this.updateHomeSideSwipe(event.offsetX, 'end'); })
      .onActionCancel(() => { this.updateHomeSideSwipe(0, 'cancel'); });
  }

  private updateHomeSideSwipe(offsetX: number, phase: string): void {
    if (phase === 'cancel') {
      this.homeSwipeDragging = false;
      return;
    }
    if (!this.homeSideSwipeEnabled()) {
      return;
    }
    if (phase === 'start') {
      this.herdrHomeWarmed = true;
      this.homeSwipeDragging = true;
    }
    const from = this.homeSide === 'herdr' ? 1 : 0;
    const width = this.homePagesWidth();
    this.homeSwipeProgress = Math.max(0, Math.min(1, from - offsetX / width));
    if (phase === 'end') {
      this.homeSide = this.homeSwipeProgress >= 0.5 ? 'herdr' : 'alma';
      this.showDesktopScreen = false;
      this.homeSwipeDragging = false;
    }
  }

  @Builder
  private threadList(archived: boolean, background: boolean, query: string, results: ThreadSummary[]) {
    ThreadListView({
      threads: this.threads,
      showArchivedOnly: archived,
      showBackgroundOnly: background,
      workspaces: this.workspaces,
      labels: this.labels,
      searchResults: results,
      searchQuery: query,
      openThreadId: this.splitHome() ? this.openThread?.id : undefined,
      foldLeadThreads: this.settings.foldLeadThreads,
      unreadThreadIds: this.unreadReplyIds.filter((id: string) => !this.shouldSuppressLeadChildUnread(id)),
      waitingThreadIds: this.waitingThreadIds(),
      projectThreadSort: this.projectThreadSort,
      projectThreadOrder: this.projectThreadOrder,
      projectOrder: this.projectOrder,
      initialLayout: this.listPrefs.layout,
      initialProjectsSort: this.listPrefs.projectsSort,
      initialGtdSort: this.listPrefs.gtdSort,
      initialCollapsed: this.listPrefs.collapsed,
      subagentWorkingThreadIds: this.subagentWorkingThreadIds,
      themeMode: this.themeMode,
      compactTitles: this.splitHome() || (this.homeWidth > 0 && this.homeWidth < 360),
      language: this.getUIContext().getHostContext()?.resourceManager.getConfigurationSync().locale ?? 'en',
      searching: this.searching && archived === this.showArchived && background === this.showBackgroundSessions,
      bots: this.bots,
      rooms: this.rooms,
      botsClient: this.botsClient,
      showBots: Feature.shows(this.settings.hiddenFeatures, Feature.Bots.id),
      hiddenFeatures: this.settings.hiddenFeatures,
      personalFace: this.regularWidth() && this.personalHome && this.personalAvailable,
      personalSelected: this.showPersonal || (this.openThread !== undefined && this.chatThread()!.id === this.personalThreadId),
      personalThreadId: this.personalThreadId,
      onFace: (face: ThreadHomeFace) => this.openFace(face),
      onStartSearch: () => { this.searchExpanded = true; },
      onNewBot: () => {
        this.homePending = false;
        this.showAgents = false;
        this.personalPage = 'bots';
        this.showPersonal = true;
        this.homeSide = 'alma';
      },
      onManageBots: () => {
        this.homePending = false;
        this.showAgents = false;
        this.personalPage = 'bots';
        this.showPersonal = true;
        this.homeSide = 'alma';
      },
      onOpen: (id: string) => {
        const row = this.findThread(id);
        if (row !== undefined) {
          this.homePending = false;
          this.showPersonal = false;
          this.openRequestedChat(row);
        }
      },
      onProjectOrderChanged: (projectId: string, visibleIds: string[]) => {
        this.reorderProjectThreads(projectId, visibleIds);
      },
      onToggleFavorite: (thread: ThreadSummary) => this.toggleFavorite(thread),
      onFavoritePicked: (ids: string[], favorite: boolean) => this.favoriteThreads(ids, favorite),
      onArchivePicked: (ids: string[]) => this.archiveThreads(ids),
      onUnarchive: (threadId: string) => this.unarchiveThread(threadId),
      onDeletePicked: (ids: string[]) => this.deleteThreads(ids),
      onThreadActions: (thread: ThreadSummary) => this.threadActions(thread),
      onMarkRead: (threadId: string) => this.markThreadRead(threadId),
      onLayoutPicked: (key: string) => {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.listPrefs.setLayout(context as common.Context, key);
        }
      },
      onProjectsSortPicked: (raw: string) => {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.listPrefs.setProjectsSort(context as common.Context, raw);
        }
      },
      onGtdSortPicked: (raw: string) => {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.listPrefs.setGtdSort(context as common.Context, raw);
        }
      },
      onMacSortPicked: (mode: string) => this.setProjectThreadSort(mode),
      onCollapsedChanged: (ids: string[]) => {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.listPrefs.setCollapsed(context as common.Context, ids);
        }
      },
      onOpenArchived: () => this.openArchived(),
      onOpenBackgroundSessions: () => this.openBackgroundSessions(),
      onOpenTrash: () => { this.showTrash = true; }
      , onReorderProjects: () => { this.reorderingProjects = true; }
    })
  }

  private hasDetail(): boolean {
    return this.addingDevice || this.showWorkspace || this.showTrash ||
      this.showLegionPage || this.showPersonal || this.showAgents || this.openThread !== undefined;
  }

  private splitHome(): boolean {
    return this.regularWidth() && this.homeMode !== 'herdr' && !this.showAgents &&
      !this.showLegionPage && !this.showSettings && !this.addingDevice && !this.showTrash && !this.showWorkspace &&
      !this.returnToAgents;
  }

  private regularWidth(): boolean {
    // Match the other phones: a compact phone rotated sideways stays one column.
    return this.homeWidth >= 600 && this.homeHeight >= 600;
  }

  private personalIsRoot(): boolean {
    return this.connState === 'online' && this.personalHome && this.personalAvailable &&
      this.homeMode !== 'herdr' && !this.regularWidth();
  }

  private pickPhoneUse(value: string): void {
    this.phoneUse = value;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      this.listPrefs.setPhoneUse(context as common.Context, value);
    }
    this.updateHome();
  }

  private pickLaunchPage(value: string): void {
    this.launchPage = value;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      this.listPrefs.setLaunchPage(context as common.Context, value);
    }
  }

  /** Saves or drops this phone's project order (`undefined` follows the computer). */
  private setPhoneProjectOrder(ids: string[] | undefined): void {
    const pairing = this.pairing;
    const context = this.getUIContext().getHostContext();
    if (pairing === undefined || context === undefined) {
      return;
    }
    const ordered = ids === undefined ? [] : ids.slice();
    this.projectOrder = ordered.length > 0 ? ordered : this.computerProjectOrder;
    this.listPrefs.setPhoneProjectOrder(context as common.Context, pairing.id, ids).catch(() => {
      Logger.warn('could not save the phone project order');
    });
  }

  /** This phone's project order page (`ProjectOrderView`). */
  @Builder
  private projectOrderSheet() {
    ProjectOrderView({
      projects: this.workspaces,
      order: this.projectOrder,
      followsComputer: this.projectOrderIsFollowed(),
      dark: this.dark(),
      zh: i18n.System.getSystemLanguage().toLowerCase().startsWith('zh'),
      onSave: (ids: string[]) => { this.setPhoneProjectOrder(ids); },
      onRestore: () => { this.setPhoneProjectOrder(undefined); },
      onBack: () => { this.reorderingProjects = false; }
    })
  }

  private projectOrderIsFollowed(): boolean {
    const pairing = this.pairing;
    return pairing === undefined || this.listPrefs.phoneProjectOrderFor(pairing.id).length === 0;
  }

  private closeSettings(): void {
    this.showSettings = false;
    this.updateHome();
  }

  private rememberHerdrPane(paneId: string, pairingID: string = this.pairing?.id ?? '',
    storedPaneID: string = paneId): void {
    const id = paneId.trim();
    if (id.length === 0) {
      return;
    }
    this.herdrOpenPaneId = id;
    const localID = storedPaneID.trim();
    const context = this.getUIContext().getHostContext();
    if (pairingID.length > 0 && localID.length > 0 && context !== undefined) {
      this.listPrefs.setLastHerdrPane(context as common.Context, pairingID, localID).catch(() => {
        Logger.warn('could not save the last herdr pane');
      });
    }
  }

  private onHerdrPaneChanged(paneId: string): void {
    this.visibleHerdrPaneId = paneId;
    if (paneId.length === 0) return;
    const route = HerdrScope.split(paneId);
    const pairing = route.scope === undefined
      ? this.pairing : this.pairings.find((row: Pairing) => row.id === route.scope);
    this.rememberHerdrPane(paneId, pairing?.id ?? '', route.local);
    if (pairing !== undefined) {
      Notifications.cancelHerdr(this.herdrHostKey(pairing), route.local);
    }
  }

  private updateHome(): void {
    const pairing = this.pairing;
    if (!this.listPrefsLoaded || this.connState !== 'online' || pairing === undefined) {
      return;
    }
    const known = ThreadHome.shown(this.phoneUse, this.settingsKnown, this.settings.almaEnabled,
      this.settings.herdrEnabled, this.herdrAvailable);
    const old = this.homeMode;
    this.homeMode = known ?? this.listPrefs.shownFor(pairing.id) ?? 'alma';
    if (known !== undefined) {
      const context = this.getUIContext().getHostContext();
      if (context !== undefined) {
        this.listPrefs.setShown(context as common.Context, pairing.id, known);
      }
    }
    if (this.homeMode === 'alma' && old !== 'alma') {
      this.showAgents = false;
      this.returnToAgents = false;
    } else if (this.homeMode === 'herdr') {
      this.showPersonal = false;
      this.returnToPersonal = false;
      if (this.herdrAvailable === true && this.openThread === undefined) {
        this.showAgents = true;
      }
    }
    if (!this.homePending || this.showSettings || this.addingDevice || this.homeWidth === 0) {
      return;
    }
    if (this.pendingThreadFromLink !== undefined || this.pendingComposeRoute !== undefined ||
      this.pendingShortcutAction !== undefined || this.notificationReply !== undefined ||
      this.herdrNotificationAction !== undefined ||
      this.incomingShare !== undefined || this.openThread !== undefined) {
      this.homePending = false;
      return;
    }
    // Let a host answer before applying a saved herdr launch target.
    const expectsHerdrOnly = this.phoneUse === 'herdr' ||
      (this.phoneUse === 'computer' && this.settingsKnown && !this.settings.almaEnabled && this.settings.herdrEnabled);
    if (known === undefined && (this.launchPage === 'herdr' || this.homeMode === 'herdr' || expectsHerdrOnly)) {
      return;
    }
    const target = ThreadHome.landing(this.homeMode, this.launchPage, this.personalHome,
      this.regularWidth(), this.switchedHost);
    this.homePending = false;
    if (target === 'herdr' && this.herdrOpenPaneId.length === 0) {
      this.herdrOpenPaneId = this.listPrefs.lastHerdrPaneFor(pairing.id);
    }
    if (target === 'home') {
      // The saved launch destination is the home page even while the host
      // resolves its conversation (or reports an older personal API).
      this.personalPage = 'home';
      this.showPersonal = true;
    } else {
      this.showPersonal = false;
    }
    if (target === 'herdr' && this.herdrAvailable === true) {
      if (this.homeMode === 'both') {
        this.homeSide = 'herdr';
        this.herdrHomeWarmed = true;
      } else {
        this.showAgents = true;
      }
    }
  }

  private goBack(): boolean {
    if (this.pairing === undefined || this.renameOpen) {
      return false;
    }
    // Side Chat is stacked above its parent, so close it before the parent
    // chat or Agents route handles the system Back gesture.
    if (this.sideChatLaunch !== undefined) {
      this.closeSideChat();
      return true;
    }
    if (this.showDesktopScreen) {
      this.showDesktopScreen = false;
      this.homeSide = 'alma';
      return true;
    }
    if (this.addingDevice) {
      this.addingDevice = false;
    } else if (this.showWorkspace) {
      if (this.showWorkspaceScreen) {
        this.showWorkspaceScreen = false;
      } else if (this.workspaceBack.handle?.() !== true) {
        this.showWorkspace = false;
      }
    } else if (this.showTrash) {
      this.showTrash = false;
    } else if (this.showLegionPage) {
      this.showLegionPage = false;
      this.legionPushRequest = undefined;
    } else if (this.showSettings) {
      return this.settingsBack.handle?.() ?? false;
    } else if (this.openThread !== undefined) {
      this.closeChat();
    } else if (this.showAgents) {
      return this.agentBack.handle?.() ?? false;
    } else if (this.homeSide === 'herdr' && this.herdrHomeWarmed && this.agentBack.handle !== undefined) {
      return this.agentBack.handle();
    } else if (this.showPersonal) {
      return false;
    } else if (this.showArchived || this.showBackgroundSessions || this.personalIsRoot()) {
      this.backFromList();
    } else {
      return false;
    }
    return true;
  }

  private closeChat(): void {
    this.openThread = undefined;
    this.pendingDraft = undefined;
    this.pendingRevealMessageId = '';
    this.revealFallbackThreadId = '';
    this.revealFallbackPaneId = '';
    this.showPersonal = this.returnToPersonal && this.homeMode !== 'herdr';
    this.showAgents = this.homeMode === 'herdr' || this.returnToAgents;
    this.returnToPersonal = false;
    this.returnToAgents = false;
  }

  private openArchived(): void {
    this.homePending = false;
    this.activeSearch = this.searchQuery;
    this.activeSearchResults = this.searchResults;
    this.showBackgroundSessions = false;
    this.showArchived = true;
    this.searchQuery = '';
    this.searchResults = [];
    this.searching = false;
    this.searchRequest++;
  }

  private openBackgroundSessions(): void {
    this.homePending = false;
    this.activeSearch = this.searchQuery;
    this.activeSearchResults = this.searchResults;
    this.showArchived = false;
    this.showBackgroundSessions = true;
    this.searchQuery = '';
    this.searchResults = [];
    this.searching = false;
    this.searchRequest++;
  }

  private backFromList(): void {
    if (this.showArchived || this.showBackgroundSessions) {
      this.showArchived = false;
      this.showBackgroundSessions = false;
      this.searchQuery = this.activeSearch;
      this.searchResults = this.activeSearchResults;
      this.searching = false;
      this.searchRequest++;
    } else if (this.personalIsRoot()) {
      this.personalPage = 'home';
      this.showPersonal = true;
    }
  }

  private deviceSwitcherHeight(): number {
    return Math.min(520, Math.max(260, 152 + this.pairings.length * 64));
  }

  @Builder
  private deviceSwitcherSheet() {
    Column({ space: Tokens.spaceSm }) {
      Row() {
        Text(PairingStrings.switcherTitle(i18n.System.getSystemLanguage().toLowerCase().startsWith('zh')))
          .fontSize(this.fs(Tokens.textHeadline))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
        GlassIconButton({
          icon: $r('sys.symbol.xmark'),
          iconSize: 16,
          diameter: 36,
          dark: this.dark(),
          label: 'Close',
          onTap: () => { this.deviceSwitcherOpen = false; }
        })
      }
      .width('100%')
      .height(44)
      List() {
        ForEach(this.pairings, (pairing: Pairing) => {
          ListItem() {
            Row({ space: Tokens.spaceSm }) {
              SymbolGlyph($r('sys.symbol.display'))
                .fontSize(20)
                .fontColor([this.secondary()])
                .width(24)
                .height(24)
              Text(pairing.title())
                .fontSize(this.fs(Tokens.textBody))
                .fontColor(this.fg())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (pairing.id === this.pairing?.id) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(16)
                  .fontColor([this.fg()])
              }
            }
            .width('100%')
            .height(56)
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          }
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .borderRadius(16)
          .onClick(() => {
            this.deviceSwitcherOpen = false;
            if (pairing.id !== this.pairing?.id) this.switchHost(pairing.id);
          })
        }, (pairing: Pairing) => pairing.id)
        ListItem() {
          Row({ space: Tokens.spaceSm }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(19)
              .fontColor([SettingsStyle.accent(this.dark())])
              .width(24)
              .height(24)
            Text(PairingStrings.title(false, i18n.System.getSystemLanguage().toLowerCase().startsWith('zh')))
              .fontSize(this.fs(Tokens.textBody))
              .fontColor(SettingsStyle.accent(this.dark()))
              .layoutWeight(1)
          }
          .width('100%')
          .height(56)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .borderRadius(16)
        .onClick(() => {
          this.deviceSwitcherOpen = false;
          this.openAddDeviceFromList();
        })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .divider({ strokeWidth: 0 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd, bottom: Tokens.spaceMd })
    .backgroundColor(SettingsStyle.bg(this.dark()))
  }

  private resetHome(switched: boolean): void {
    this.connectAttempt++;
    this.herdrOpenPaneId = '';
    this.showLegionPage = false;
    this.legionPushRequest = undefined;
    this.showWorkspace = false;
    this.showWorkspaceScreen = false;
    this.workspaceInitialTab = 'files';
    this.screenPipPreview = undefined;
    this.browserPipPreview = undefined;
    this.hostHasDisplay = false;
    this.homeMode = 'alma';
    this.homePending = true;
    this.switchedHost = switched;
    this.showPersonal = false;
    this.showAgents = false;
    this.showArchived = false;
    this.showBackgroundSessions = false;
    this.returnToPersonal = false;
    this.returnToAgents = false;
    this.activeSearch = '';
    this.activeSearchResults = [];
    this.searching = false;
    this.searchRequest++;
    this.settingsKnown = false;
    this.settings = new AppSettings();
    this.herdrAvailable = undefined;
    this.herdrOnline = true;
    this.agentsInfo = new AgentsInfo();
    this.personalAvailable = false;
    this.personalThreadId = '';
    this.personalProbing = false;
    this.bots = [];
    this.rooms = [];
    this.botsLoading = false;
    this.botsReload = false;
    this.refreshingList = false;
    this.socketUnsubscribe?.();
    this.socketUnsubscribe = undefined;
    this.generatingIds = [];
    this.subagentSnapshotIds.clear();
    this.liveSubagentRuns.clear();
    this.subagentRefreshRequests.clear();
    this.subagentWorkingThreadIds = [];
  }

  private probePersonal(): void {
    const client = this.botsClient;
    if (client === undefined || !this.personalHome) {
      return;
    }
    const threadIdAtStart = this.personalThreadId;
    this.personalProbing = true;
    client.personal().then((overview: PersonalOverview) => {
      if (this.botsClient === client) {
        this.personalAvailable = true;
        // A first-send may create the main conversation while this request is
        // in flight. Do not let its older overview clear the newly registered id.
        if (this.personalThreadId === threadIdAtStart) {
          if (this.personalThreadId !== overview.threadId) this.browserPipPreview = undefined;
          this.personalThreadId = overview.threadId;
        }
      }
    }).catch(() => {
      // An older computer can still show Chats without a personal home.
    }).finally(() => {
      if (this.botsClient === client) {
        this.personalProbing = false;
        this.updateHome();
      }
    });
  }

  private refreshHomeBots(): void {
    const client = this.botsClient;
    if (client === undefined) {
      return;
    }
    if (this.botsLoading) {
      this.botsReload = true;
      return;
    }
    this.botsLoading = true;
    // One failed endpoint leaves its last good rows in place. A burst of
    // events gets one follow-up read after the in-flight read finishes.
    Promise.all([
      client.bots().catch((): PersonalBot[] => this.bots),
      client.rooms().catch((): BotRoom[] => this.rooms)
    ]).then((rows: [PersonalBot[], BotRoom[]]) => {
      if (this.botsClient !== client) {
        return;
      }
      this.bots = rows[0];
      this.rooms = rows[1];
      this.botsLoading = false;
      if (this.botsReload) {
        this.botsReload = false;
        this.refreshHomeBots();
      }
    });
  }

  private applyRoomUpdate(room: BotRoom): void {
    this.rooms = this.rooms.map((current: BotRoom) => current.threadId === room.threadId ? room : current);
  }

  private refreshList(): void {
    const api = this.api;
    if (api === undefined || this.refreshingList) {
      return;
    }
    this.refreshingList = true;
    api.threads().then((threads: ThreadSummary[]) => {
      if (this.api === api) {
        this.threads = threads;
        this.refreshLeadIndex();
      }
    }).catch(() => {
      Logger.warn('could not refresh the chat list');
    }).finally(() => {
      if (this.api === api) {
        this.refreshingList = false;
      }
    });
    this.refreshHomeBots();
  }

  private openFace(face: ThreadHomeFace): void {
    this.homePending = false;
    if (face.personal || (face.bot?.isDefault === true && this.personalIsRoot())) {
      this.personalPage = 'home';
      this.showPersonal = true;
      this.openThread = undefined;
    } else if (face.threadId.length > 0) {
      this.openThreadById(face.threadId);
    } else if (face.bot !== undefined) {
      const client = this.botsClient;
      client?.openBotChat(face.bot.id).then((id: string) => {
        if (this.botsClient === client) {
          this.openThreadById(id);
          this.refreshHomeBots();
        }
      }).catch((error: Error) => {
        if (this.botsClient === client) {
          this.getUIContext().showAlertDialog({ title: 'Could not open bot chat', message: error.message,
            primaryButton: { value: 'OK', action: () => {} } });
        }
      });
    }
  }

  /** The rename sheet: a title field and Cancel/Rename. */
  @Builder
  private renameSheet() {
    Column() {
      Blank()
      Column({ space: 12 }) {
        Text('Rename conversation')
          .fontSize(this.fs(Tokens.textTitle))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.fg())
          .width('100%')
        TextInput({ placeholder: 'Title', text: this.renameDraft })
          .width('100%')
          .height(44)
          .borderRadius(Tokens.radiusCard)
          .backgroundColor(this.inputColor())
          .fontColor(this.fg())
          .onChange((value: string) => {
            this.renameDraft = value;
          })
        Row() {
          Blank()
          Button('Cancel')
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.renameOpen = false;
            })
          Button('Rename')
            .fontSize(this.fs(Tokens.textBody))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .borderRadius(10)
            .margin({ left: Tokens.spaceSm })
            .onClick(() => {
              this.commitRename();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(Tokens.spaceLg)
      .borderRadius({ topLeft: Tokens.radiusCard, topRight: Tokens.radiusCard })
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    }
    .width('100%')
    .height('100%')
  }

  /** `PUT /api/settings` `ui.projectThreadSort`, then the local list's sort. */
  private setProjectThreadSort(mode: string): void {
    const api = this.api;
    this.projectThreadSort = mode;
    if (api === undefined) {
      return;
    }
    api.setProjectThreadSort(mode)
      .catch(() => {
        Logger.warn('could not set the project thread sort');
      });
  }

  /** Switches the app to another paired computer and reconnects to it. */
  private switchHost(id: string): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    for (const p of this.pairings) {
      if (p.id !== id) {
        continue;
      }
      if (this.pairing?.id === id) {
        return;
      }
      const store = new PairingStore();
      store.setActiveId(context as common.Context, id)
        .catch(() => {
          Logger.warn('could not record the active pairing');
        });
      if (this.pairing !== undefined) {
        const hostKey = this.herdrHostKey(this.pairing);
        AgentLiveView.stop(hostKey);
        Notifications.cancelAgentsActivity(hostKey);
      }
      Dependencies.shared().disconnect();
      this.resetHome(true);
      this.api = undefined;
      this.trashThreadIds = [];
      this.botsClient = undefined;
      this.boardsClient = undefined;
      this.workspaceClient = undefined;
      this.leadClient = undefined;
      this.leadIndex = undefined;
      this.leadIndexKnown = false;
      this.leadChildThreadIds = [];
      this.threads = [];
      this.workspaces = [];
      this.labels = [];
      this.models = [];
      this.searchQuery = '';
      this.searchResults = [];
      this.openThread = undefined;
      this.pairing = p;
      this.pushCapable = undefined;
      this.pushBlocked = '';
      this.presence = HostPresence.Unknown;
      this.connect();
      return;
    }
  }

  /** Routes a Lead reference to its computer, opening the thread or pane there. */
  private openLeadTarget(open: LeadOpen): void {
    const requestedComputer = open.computerId.trim();
    const activePairing = this.pairing;
    const target = requestedComputer.length > 0
      ? (this.pairings.find((row: Pairing) => row.pushKey() === requestedComputer)
        ?? (activePairing?.pushKey() === requestedComputer ? activePairing : undefined))
      : activePairing;
    if (target === undefined) {
      const zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
      try {
        this.getUIContext().getPromptAction().showToast({
          message: zh ? '请先配对这台电脑，再打开此 Lead 链接。' : 'Pair this computer first to open this Lead link.'
        });
      } catch (_) {
      }
      return;
    }
    if (target.id !== this.pairing?.id) {
      this.pendingLeadThreadId = open.threadId;
      this.pendingLeadPaneId = open.pane;
      this.switchHost(target.id);
      return;
    }
    if (this.connState !== 'online') {
      this.pendingLeadThreadId = open.threadId;
      this.pendingLeadPaneId = open.pane;
      if (this.connState !== 'connecting') {
        this.connect();
      }
      return;
    }
    this.openLeadDestination(open.threadId, open.pane);
  }

  /** Opens a waiting Lead destination after the selected computer is online. */
  private consumePendingLeadTarget(): void {
    const threadId = this.pendingLeadThreadId;
    const paneId = this.pendingLeadPaneId;
    if (threadId.length === 0 && paneId.length === 0) {
      return;
    }
    this.pendingLeadThreadId = '';
    this.pendingLeadPaneId = '';
    this.openLeadDestination(threadId, paneId);
  }

  private openLeadDestination(threadId: string, paneId: string): void {
    if (threadId.length > 0) {
      this.openThreadById(threadId);
    } else if (paneId.length > 0) {
      this.openHerdrPane(paneId);
    }
  }

  /** "Add a Device" in the list's switcher: the pairing page over the list. */
  private openAddDeviceFromList(): void {
    this.addingDevice = true;
  }

  private loadTrash(): Promise<TrashedThread[] | TrashedLoadResult> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(this.trashedLoadError(0, 'Not connected to the computer.'));
    }
    return api.trashedThreads().then((rows: TrashedThread[]) => {
      if (this.api === api) {
        this.trashThreadIds = rows.map((row: TrashedThread) => row.id);
      }
      return rows;
    }).catch((error: Error) => {
      if (!(error instanceof ApiRequestError)) {
        throw error;
      }
      return this.trashedLoadError(error.status, error.message);
    });
  }

  /** Puts a chat back from Recently Deleted and puts it on the list. */
  private restoreFromTrash(id: string): Promise<boolean | TrashedActionResult> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(this.trashedActionError(0, 'Not connected to the computer.'));
    }
    return api.restoreThread(id)
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined) {
          return this.trashedActionError(0, 'The computer returned an invalid restored chat.');
        }
        if (this.api === api) {
          this.threads = [thread].concat(this.threads.filter((row: ThreadSummary) => row.id !== thread.id));
          this.noteTrashRemoved(id);
        }
        return true;
      }).catch((error: Error) => {
        if (!(error instanceof ApiRequestError)) {
          throw error;
        }
        return this.trashedActionError(error.status, error.message);
      });
  }

  /** Deletes a Recently Deleted chat for good. */
  private purgeFromTrash(id: string): Promise<boolean | TrashedActionResult> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(this.trashedActionError(0, 'Not connected to the computer.'));
    }
    return api.purgeThread(id).then((ok: boolean) => {
      if (ok && this.api === api) {
        this.trashThreadIds = this.trashThreadIds.filter((threadId: string) => threadId !== id);
      }
      return ok;
    }).catch((error: Error) => {
      if (!(error instanceof ApiRequestError)) {
        throw error;
      }
      return this.trashedActionError(error.status, error.message);
    });
  }

  private trashedLoadError(status: number, message: string): TrashedLoadResult {
    const result = new TrashedLoadResult();
    result.status = status;
    result.message = message;
    return result;
  }

  private trashedActionError(status: number, message: string): TrashedActionResult {
    const result = new TrashedActionResult();
    result.status = status;
    result.message = message;
    return result;
  }

  private noteTrashRemoved(id: string): void {
    const wasTracked = this.trashThreadIds.includes(id);
    this.trashThreadIds = this.trashThreadIds.filter((threadId: string) => threadId !== id);
    if (wasTracked) {
      this.deletedTick += 1;
    }
  }

  private presenceLabel(): string {
    switch (this.presence) {
      case HostPresence.Online:
        return 'The host is reachable.';
      case HostPresence.Offline:
        return this.pairing?.link.e2e === true
          ? 'The relay is up, but this host is not dialled in.'
          : 'The host did not answer.';
      default:
        return 'Could not tell yet — tap to check.';
    }
  }

  /** Reload the saved pairings so the gate survives a restart. */
  private restore(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      this.pairingsRestored = true;
      return;
    }
    const store = new PairingStore();
    store.loadAll(context as common.Context)
      .then(async (rows: Pairing[]) => {
        const activeId = await store.activeId(context as common.Context);
        this.pairings = rows;
        this.pairingsRestored = true;
        for (const row of rows) {
          if (row.id === activeId) {
            this.pairing = row;
            this.showInitialLanding();
            this.connect();
            return;
          }
        }
        if (rows.length > 0) {
          this.pairing = rows[0];
          this.showInitialLanding();
          this.connect();
        }
      })
      .catch(() => {
        this.pairingsRestored = true;
        Logger.warn('could not read saved pairings');
      });
  }

  private pair(link: PairingLink): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const store = new PairingStore();
    store.save(context as common.Context, link)
      .then((row: Pairing) => {
        // Pairing another host must drop the previous connection: the
        // transport and socket belong to the old host, and reusing them would
        // talk to it while the screen shows the new one.
        const sameHost = this.pairing?.link.target === row.link.target
          && this.pairing?.link.code === row.link.code;
        if (!sameHost) {
          if (this.pairing !== undefined) {
            const hostKey = this.herdrHostKey(this.pairing);
            AgentLiveView.stop(hostKey);
            Notifications.cancelAgentsActivity(hostKey);
          }
          Dependencies.shared().disconnect();
          this.resetHome(false);
          this.api = undefined;
          this.trashThreadIds = [];
          this.botsClient = undefined;
          this.boardsClient = undefined;
          this.workspaceClient = undefined;
          this.leadClient = undefined;
          this.leadIndex = undefined;
          this.leadIndexKnown = false;
          this.leadChildThreadIds = [];
          this.legionClient = undefined;
          this.threads = [];
          this.newReplies.reset();
          this.unreadReplyIds = [];
          this.workspaces = [];
          this.models = [];
          this.searchQuery = '';
          this.searchResults = [];
          this.openThread = undefined;
          this.pushCapable = undefined;
          this.pushBlocked = '';
        }
        this.pairing = row;
        this.pairings = this.pairings.filter((p: Pairing) => p.id !== row.id).concat([row]);
        this.presence = HostPresence.Unknown;
        this.connect();
      })
      .catch(() => {
        Logger.warn('could not save the pairing');
      });
  }

  /**
   * Open the encrypted tunnel to the host and load the thread list.
   *
   * This is the whole flow the plan calls for after pairing: connect, read the
   * threads, then (next) send and stream. A failure leaves the state machine
   * offline with the reason, and the page offers Try again.
   */
  private connect(): void {
    const link = this.pairing?.link;
    if (link === undefined) {
      return;
    }
    // Only an E2E pairing needs the connect code; a plaintext direct link has
    // none by definition (`e2e && code.isEmpty` is false for both).
    if (link.e2e && link.code.length === 0) {
      this.connState = 'offline';
      this.connError = 'This pairing has no code; pair again.';
      return;
    }
    this.connState = 'connecting';
    this.connError = '';
    const attempt = ++this.connectAttempt;

    const deps = Dependencies.shared();
    if (deps.getTransport() === undefined) {
      // e2e=1 is the encrypted relay tunnel; a link with no code is a plaintext
      // direct pairing (`alma://connect?u=<connect URL>`) dialled as-is.
      deps.setTransport(link.e2e ? new RelayClient(link.target, link.code) : new DirectClient(link.target));
    }
    const client = deps.getTransport();
    if (client === undefined) {
      return;
    }
    this.openWithIdentity(link).then((device: DeviceHeaders) => {
      if (attempt !== this.connectAttempt) {
        return;
      }
      client.connect()
        .then(async () => {
          if (attempt !== this.connectAttempt) {
            return;
          }
          const api = new AlmaApi(client, device);
          this.api = api;
          this.trashThreadIds = [];
          this.botsClient = new BotsClient(client, device);
          this.boardsClient = new BoardsClient(client, device);
          this.workspaceClient = new WorkspaceClient(client, device);
          this.leadClient = new LeadClient(client, device);
          this.leadIndex = undefined;
          this.leadIndexKnown = false;
          this.leadChildThreadIds = [];
          this.legionClient = new LegionClient(client, device);
          const threads = await api.threads();
          const workspaces = await api.workspaces();
          const labels = await api.threadLabels();
          const listSettings = await api.listSettings();
          const models = await api.models();
          const providers = await api.providers();
          const skills = await api.skills();
          if (attempt !== this.connectAttempt) {
            return;
          }
          this.threads = threads;
          this.refreshLeadIndex();
          this.workspaces = workspaces;
          this.labels = labels;
          if (listSettings !== undefined) {
            this.projectThreadSort = listSettings.projectThreadSort;
            this.projectThreadOrder = listSettings.projectThreadOrder;
            // This phone's own project order wins until "Restore Computer
            // Order" drops it (iOS `projectOrder`, Android `projectOrder`).
            this.computerProjectOrder = listSettings.projectOrder.slice();
            const phoneOrder = this.pairing === undefined ? [] : this.listPrefs.phoneProjectOrderFor(this.pairing.id);
            this.projectOrder = phoneOrder.length > 0 ? phoneOrder : listSettings.projectOrder;
          }
          this.models = models;
          this.providers = providers;
          this.skills = skills;
          await this.loadSettings(api);
          if (attempt !== this.connectAttempt) {
            return;
          }
          const context = this.getUIContext().getHostContext();
          if (context !== undefined) {
            this.newReplies.load(context as common.Context, this.pairing?.id ?? '', this.threads,
              (id: string) => this.shouldSuppressLeadChildUnread(id));
          }
          this.refreshUnreadReplyIds();
          api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
            if (update !== undefined && this.api === api) {
              this.update = update;
            }
          }).catch(() => {
          });
          this.connState = 'online';
          if (deps.getSocket() === undefined) {
            const socket = new ThreadSocket(client);
            deps.setSocket(socket);
            socket.connect();
          }
          this.watchNotifications(deps.getSocket());
          this.startHerdr(client, device);
          this.registerPushDevice(device.deviceId);
          this.probePersonal();
          this.refreshHomeBots();
          this.updateHome();
          this.loadAutoApprove(api);
          this.startHandoffSockets(deps, client);
          Logger.info(`connected: ${threads.length} threads`);
          this.learnHostIdentity(api);
          this.applySystemEntries();
          this.consumePendingLeadTarget();
        })
        .catch((e: Error) => {
          if (attempt !== this.connectAttempt) {
            return;
          }
          this.connState = 'offline';
          this.connError = e.message;
          Logger.warn(`connect failed: ${e.message}`);
        });
    });
  }

  /** The same level, sound, batch, mesh mirrors, and language sent by iOS/Android. */
  private pushNotifyBody(): Record<string, Object> {
    const snapshots: HerdrSnapshot[] = [];
    const active = Dependencies.shared().getHerdr();
    if (active !== undefined) snapshots.push(active.snapshot);
    snapshots.push(...Dependencies.shared().peerHerdrSnapshots());
    const language = i18n.System.getSystemLanguage().toLowerCase();
    const lang = language.startsWith('zh') ? 'zh' : language.startsWith('ko') ? 'ko' : 'en';
    return NotifyPrefs.body(snapshots, lang);
  }

  /** Debounces setting and Herdr mesh changes before telling every connected host. */
  private notifyStateMayChange(): void {
    if (this.pushToken.length === 0) return;
    const next = JSON.stringify(this.pushNotifyBody());
    if (next === this.pushNotifySent) return;
    if (this.notifyResendTimer !== -1) clearTimeout(this.notifyResendTimer);
    this.notifyResendTimer = setTimeout(() => {
      this.notifyResendTimer = -1;
      this.registerPushDevice();
    }, 1000);
  }

  /** Registers the Push Kit token against the active host and open peers. */
  private registerPushDevice(activeDeviceId?: string): void {
    const token = this.pushToken;
    if (token.length === 0) return;
    const notify = this.pushNotifyBody();
    this.pushNotifySent = JSON.stringify(notify);
    const deps = Dependencies.shared();
    const current = this.pairing;
    if (current !== undefined && this.api !== undefined) {
      void this.registerPushOnApi(this.api, current, token, notify, activeDeviceId);
    }
    for (const pairing of this.pairings) {
      if (pairing.id === current?.id) continue;
      const api = deps.peerApi(pairing.id);
      if (api !== undefined) void this.registerPushOnApi(api, pairing, token, notify);
    }
  }

  /** Uses the same per-computer DeviceIdentity as normal REST requests. */
  private async registerPushOnApi(api: AlmaApi, pairing: Pairing, token: string,
    notify: Record<string, Object>, knownDeviceId?: string): Promise<void> {
    try {
      const deviceId = knownDeviceId ?? await DeviceIdentity.id(pairing.link.target, pairing.link.code);
      const appVersion = await HarmonyPush.appVersion();
      if (token !== this.pushToken) return;
      const payload: Record<string, Object> = {};
      payload['token'] = token;
      payload['platform'] = 'harmony';
      payload['environment'] = 'production';
      payload['deviceName'] = deviceInfo.productModel.length > 0 ? deviceInfo.productModel : 'HarmonyOS';
      payload['appVersion'] = appVersion;
      payload['deviceId'] = deviceId;
      payload['notify'] = notify;
      const response = await api.requestResponse('POST', '/api/mobile/push-devices', JSON.stringify(payload));
      if (response.status >= 200 && response.status <= 299) {
        if (this.pairing?.id === pairing.id) {
          try {
            const registered = JSON.parse(response.text) as Record<string, Object>;
            const capable = registered['pushCapable'];
            const blocked = registered['pushBlocked'];
            this.pushCapable = typeof capable === 'boolean' ? capable as boolean : false;
            this.pushBlocked = typeof blocked === 'string' ? blocked as string : '';
          } catch (e) {
            Logger.warn(`Push Kit registration response could not be read from ${pairing.title()}`);
          }
        }
      } else {
        Logger.warn(`Push Kit registration rejected by ${pairing.title()}: HTTP ${response.status}`);
      }
    } catch (e) {
      Logger.warn(`Push Kit registration failed for ${pairing.title()}`);
    }
  }

  /**
   * Local notifications from the live thread socket: a reply that finishes
   * while the user is not looking at that chat. Mirrors Android's
   * `PushNotifications.noteGenerating` (a reset broadcast is not a finished
   * turn, postmortem/012; a turn never seen generating announces nothing).
   * Remote push covers launches where this socket is not running (see
   * `registerPushDevice` and `PARITY.md`).
   */
  private watchNotifications(socket: ThreadSocket | undefined): void {
    if (socket === undefined || this.socketUnsubscribe !== undefined) {
      return;
    }
    this.socketUnsubscribe = socket.onEvent((event: ThreadEvent) => {
      if (event.type === 'board_changed') {
        this.boardChangeRevision += 1;
      }
      if (event.type === 'bot_state_changed' || event.type === 'room_state_changed') {
        this.refreshHomeBots();
      }
      if (event.type === 'thread_deleted') {
        const deletedId = event.threadId();
        if (deletedId !== undefined) {
          this.threads = this.threads.filter((thread: ThreadSummary) => thread.id !== deletedId);
          this.searchResults = this.searchResults.filter((thread: ThreadSummary) => thread.id !== deletedId);
          if (this.openThread?.id === deletedId) {
            this.openThread = undefined;
          }
          this.deletedTick += 1;
        }
        return;
      }
      if (event.type === 'thread_created') {
        const thread = ThreadSummary.from(event.raw);
        if (thread !== undefined) {
          this.threads = [thread].concat(this.threads.filter((row: ThreadSummary) => row.id !== thread.id));
          if (this.trashThreadIds.includes(thread.id)) {
            this.noteTrashRemoved(thread.id);
          }
        }
        return;
      }
      const threadId = event.threadId();
      if (event.type === 'terminal_created' || event.type === 'terminal_closed') {
        // The workspace panel's Terminal tab follows this chat's shells; iOS
        // routes the same events through WorkspaceModel.handleTerminalEvent.
        const notice = TerminalNotice.fromEvent(event.raw, this.terminalNotice.seq + 1, event.type);
        if (notice !== undefined && (notice.threadId === this.openThread?.id ||
          (this.showAgents && notice.threadId.startsWith('hd:local:')))) {
          this.terminalNotice = notice;
        }
        return;
      }
      if (event.type === 'generating_snapshot') {
        this.applyGeneratingSnapshot(event);
        return;
      }
      if (event.type === 'subagent_message_added' || event.type === 'subagent_message_delta' ||
        event.type === 'subagent_message_completed') {
        this.applySubagentEvent(event, threadId ?? '');
        return;
      }
      if (threadId === undefined) {
        return;
      }
      if (event.type === 'thread_read') {
        if (this.newReplies.readElsewhere(threadId)) {
          this.refreshUnreadReplyIds();
        }
        return;
      }
      if (event.type === 'thread_generating') {
        const on = event.isGenerating();
        if (on === undefined) {
          return;
        }
        const at = this.generatingIds.indexOf(threadId);
        if (on && at < 0) {
          this.generatingIds.push(threadId);
        } else if (!on && at >= 0) {
          this.generatingIds.splice(at, 1);
        }
        this.patchThreadGenerating(threadId, on);
        if (!on && this.subagentWorkingThreadIds.includes(threadId)) {
          this.refreshLiveSubagents(threadId);
        }
        if (!on && at >= 0) {
          const reason = event.raw['reason'];
          if (typeof reason === 'string' && reason as string === 'reset') {
            return;
          }
          this.newReplies.generatingOff(threadId, true, this.visibleUnreadThreadId(),
            (id: string) => this.shouldSuppressLeadChildUnread(id), (id: string) => this.markThreadRead(id, true));
          this.refreshUnreadReplyIds();
          if (this.showWorkspace && this.openThread?.id === threadId) {
            this.workspaceTurnRevision += 1;
          }
          this.notifyReply(threadId);
        }
        return;
      }
    });
    this.socketDisconnectedUnsubscribe = socket.onDisconnected(() => {
      this.newReplies.disconnected();
    });
  }

  /** First snapshot after a socket connection establishes the generating baseline. */
  private applyGeneratingSnapshot(event: ThreadEvent): void {
    const raw = event.raw['ids'];
    const next = new Set<string>();
    if (Array.isArray(raw)) {
      for (const value of raw as Object[]) {
        if (typeof value === 'string' && value.length > 0) {
          next.add(value as string);
        }
      }
    }
    const before = new Set<string>(this.generatingIds);
    this.newReplies.snapshot(before, next, this.visibleUnreadThreadId(),
      (id: string) => this.shouldSuppressLeadChildUnread(id), (id: string) => this.markThreadRead(id, true));
    this.generatingIds = Array.from(next);
    const rawSubagents = event.raw['subagents'];
    const nextSubagents = new Set<string>();
    if (Array.isArray(rawSubagents)) {
      for (const value of rawSubagents as Object[]) {
        if (typeof value === 'string' && value.length > 0) {
          nextSubagents.add(value as string);
        }
      }
    }
    this.subagentSnapshotIds = nextSubagents;
    for (const id of this.liveSubagentRuns.keys()) {
      if (!nextSubagents.has(id)) this.refreshLiveSubagents(id);
    }
    this.syncSubagentWorkingThreadIds();
    this.threads = this.threads.map((thread: ThreadSummary) => {
      const on = next.has(thread.id);
      return thread.isGenerating === on ? thread : this.withGenerating(thread, on);
    });
    this.refreshUnreadReplyIds();
  }

  private applySubagentEvent(event: ThreadEvent, fallbackThreadId: string): void {
    let threadId = fallbackThreadId;
    let subagentMessageId = '';
    const contextValue = event.raw['context'];
    if (contextValue !== null && typeof contextValue === 'object' && !Array.isArray(contextValue)) {
      const context = contextValue as Record<string, Object>;
      const contextThreadId = context['threadId'];
      const contextMessageId = context['subagentMessageId'];
      if (typeof contextThreadId === 'string' && (contextThreadId as string).length > 0) {
        threadId = contextThreadId as string;
      }
      if (typeof contextMessageId === 'string') {
        subagentMessageId = contextMessageId as string;
      }
    }
    if (threadId.length === 0) return;
    if (event.type === 'subagent_message_added' || event.type === 'subagent_message_delta') {
      if (subagentMessageId.length > 0) {
        let runs = this.liveSubagentRuns.get(threadId);
        if (runs === undefined) {
          runs = new Set<string>();
          this.liveSubagentRuns.set(threadId, runs);
        }
        runs.add(subagentMessageId);
        this.syncSubagentWorkingThreadIds();
      }
      return;
    }
    if (subagentMessageId.length > 0) {
      const runs = this.liveSubagentRuns.get(threadId);
      runs?.delete(subagentMessageId);
      if (runs !== undefined && runs.size === 0) this.liveSubagentRuns.delete(threadId);
    }
    if (this.subagentSnapshotIds.has(threadId) && !this.liveSubagentRuns.has(threadId)) {
      this.refreshLiveSubagents(threadId);
    }
    this.syncSubagentWorkingThreadIds();
  }

  private syncSubagentWorkingThreadIds(): void {
    const held = new Set<string>(this.subagentSnapshotIds);
    for (const threadId of this.liveSubagentRuns.keys()) {
      const runs = this.liveSubagentRuns.get(threadId);
      if (runs !== undefined && runs.size > 0) held.add(threadId);
    }
    const next = Array.from(held).sort();
    if (next.length !== this.subagentWorkingThreadIds.length ||
      next.some((id: string, index: number) => id !== this.subagentWorkingThreadIds[index])) {
      this.subagentWorkingThreadIds = next;
    }
  }

  private async refreshLiveSubagents(threadId: string): Promise<void> {
    const api = this.api;
    if (api === undefined || threadId.length === 0) return;
    const request = ++this.subagentRefreshSerial;
    this.subagentRefreshRequests.set(threadId, request);
    try {
      const rows = await api.liveSubagents(threadId);
      if (this.api !== api || this.subagentRefreshRequests.get(threadId) !== request) return;
      const ids = new Set<string>();
      for (const row of rows) {
        if (row.message.id.length > 0) ids.add(row.message.id);
      }
      if (ids.size > 0) this.liveSubagentRuns.set(threadId, ids);
      else this.liveSubagentRuns.delete(threadId);
      this.subagentSnapshotIds.delete(threadId);
      this.syncSubagentWorkingThreadIds();
    } catch (_) {
      // Keep the last socket or generating snapshot state until a later event
      // can settle it; an offline request is not proof that work stopped.
    }
  }

  private visibleUnreadThreadId(): string | undefined {
    const id = this.openThread?.id;
    const chatVisible = !this.showSettings && !this.showAgents && !this.showPersonal && !this.showWorkspace &&
      !this.showTrash && !this.addingDevice;
    return id !== undefined && chatVisible && this.notificationThreadVisible(id) ? id : undefined;
  }

  private shouldSuppressLeadChildUnread(id: string): boolean {
    return !this.settings.showLeadChildrenInUnread && this.isLeadChildThread(id);
  }

  private isLeadChildThread(id: string): boolean {
    if (this.leadChildThreadIds.includes(id) || this.findThread(id)?.leadParentId !== undefined) {
      return true;
    }
    return this.leadIndex?.leads.some((lead) => lead.children.includes(id)) ?? false;
  }

  private refreshLeadIndex(): void {
    const client = this.leadClient;
    if (client === undefined) {
      return;
    }
    const request = ++this.leadIndexRequest;
    client.all()
      .then((index: LeadIndex) => {
        if (this.leadClient !== client || request !== this.leadIndexRequest) {
          return;
        }
        const childIds = new Set<string>(index.childThreads);
        for (const lead of index.leads) {
          for (const id of lead.children) {
            childIds.add(id);
          }
        }
        this.leadIndex = index;
        this.leadChildThreadIds = Array.from(childIds);
        this.leadIndexKnown = true;
        this.refreshUnreadReplyIds();
      })
      .catch((error: Error) => {
        if (this.leadClient !== client || request !== this.leadIndexRequest) {
          return;
        }
        if (error instanceof LeadRequestError && error.status === 404) {
          this.leadIndex = new LeadIndex();
          this.leadChildThreadIds = [];
          this.leadIndexKnown = true;
          this.refreshUnreadReplyIds();
          return;
        }
        this.leadIndexKnown = false;
      });
  }

  private refreshUnreadReplyIds(): void {
    this.newReplies.pruneSuppressed((id: string) => this.shouldSuppressLeadChildUnread(id));
    this.unreadReplyIds = NewReplies.section(this.threads, this.newReplies.unseen,
      (id: string) => this.shouldSuppressLeadChildUnread(id));
  }

  private waitingThreadIds(): string[] {
    const ids = new Set<string>();
    for (const question of this.pendingQuestions) {
      if (question.threadId !== undefined && question.threadId.length > 0) {
        ids.add(question.threadId);
      }
    }
    for (const approval of this.pendingApprovals) {
      if (approval.threadId !== undefined && approval.threadId.length > 0) {
        ids.add(approval.threadId);
      }
    }
    return Array.from(ids);
  }

  private withGenerating(thread: ThreadSummary, on: boolean): ThreadSummary {
    const updated = thread.copy();
    updated.isGenerating = on;
    return updated;
  }

  private patchThreadGenerating(id: string, on: boolean): void {
    if (this.threads.some((thread: ThreadSummary) => thread.id === id && thread.isGenerating !== on)) {
      this.threads = this.threads.map((thread: ThreadSummary) => thread.id === id && thread.isGenerating !== on
        ? this.withGenerating(thread, on) : thread);
    }
  }

  /** A read on this phone syncs through the host and clears the local mark. */
  private markThreadRead(id: string, force: boolean = false): void {
    const thread = this.findThread(id);
    const hadUnread = this.newReplies.markSeen(id);
    this.refreshUnreadReplyIds();
    if (id.startsWith('draft-') || (!force && !hadUnread && thread === undefined)) {
      return;
    }
    if (!force && !hadUnread && thread !== undefined) {
      const latest = Date.parse(thread.updatedAt);
      if (thread.readAt !== undefined && (!Number.isFinite(latest) || thread.readAt >= latest)) {
        return;
      }
    }
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.markThreadRead(id).then((ok: boolean) => {
      if (!ok || this.api !== api) {
        return;
      }
      this.threads = this.threads.map((row: ThreadSummary) => {
        if (row.id !== id) {
          return row;
        }
        const updated = row.copy();
        updated.readAt = Date.now();
        return updated;
      });
    }).catch(() => {
      Logger.warn('could not mark chat read');
    });
  }

  /** The reply finished: a notification unless the chat is on screen. */
  private notifyReply(threadId: string): void {
    if (this.notificationThreadVisible(threadId) || this.leadMutesNotification(threadId, false)) {
      return;
    }
    const thread = this.findThread(threadId);
    const title = thread !== undefined ? thread.title : '';
    Notifications.publish('reply', threadId, Notifications.replyContent(title, ''));
  }

  /** Push Kit suppresses its system notification while Alma is foregrounded.
   *  Re-apply the remote preference and visibility rules locally. */
  private handleForegroundPush(raw: string): void {
    if (AppStorage.get<boolean>('alma.foreground') !== true) return;
    try {
      const envelopeValue = JSON.parse(raw) as Object;
      if (typeof envelopeValue !== 'object' || envelopeValue === null) return;
      const envelope = envelopeValue as Record<string, Object>;
      const notificationValue = envelope['notification'];
      if (typeof notificationValue !== 'object' || notificationValue === null) return;
      const notification = notificationValue as Record<string, Object>;
      const clickValue = notification['clickAction'];
      if (typeof clickValue !== 'object' || clickValue === null) return;
      const click = clickValue as Record<string, Object>;
      const routeValue = click['data'];
      if (typeof routeValue !== 'object' || routeValue === null) return;
      const route = routeValue as Record<string, Object>;
      const threadValue = route['threadId'];
      if (typeof threadValue !== 'string' || threadValue.length === 0) return;
      const kindValue = route['kind'];
      const kind = typeof kindValue === 'string' ? kindValue as string : 'reply';
      const titleValue = notification['title'];
      const bodyValue = notification['body'];
      const title = typeof titleValue === 'string' ? titleValue as string : '';
      const body = typeof bodyValue === 'string' ? bodyValue as string : '';
      const screenValue = route['screen'];
      const categoryValue = route['category'];
      const screen = typeof screenValue === 'string' ? screenValue as string : '';
      const category = typeof categoryValue === 'string' ? categoryValue as string : '';
      const flagsValue = notification['notificationFlags'];
      const flags = typeof flagsValue === 'object' && flagsValue !== null
        ? flagsValue as Record<string, Object> : undefined;
      const quiet = flags !== undefined && flags['isSoundEnabled'] === false;
      const active = this.pairing;
      const macValue = route['mac'];
      const mac = typeof macValue === 'string' ? macValue as string : '';
      const threadId = threadValue as string;
      if ((kind === 'reply' || kind === 'question' || kind === 'approval') &&
        this.leadMutesNotification(threadId, kind !== 'reply')) {
        return;
      }
      const paneValue = route['paneId'];
      let paneId = typeof paneValue === 'string' ? paneValue as string : '';
      if (kind === 'agent' && paneId.length === 0 && threadId.startsWith('herdr:')) {
        paneId = threadId.substring('herdr:'.length);
      }
      const meshValue = route['mesh'];
      const opValue = route['legionOp'];
      const askValue = route['legionAsk'];
      const leadValue = route['lead'];
      const computerValue = route['computerId'];
      const mesh = typeof meshValue === 'string' ? meshValue as string : '';
      const legionOp = typeof opValue === 'string' ? opValue as string : '';
      const legionAsk = typeof askValue === 'string' ? askValue as string : '';
      const lead = typeof leadValue === 'string' ? leadValue as string : '';
      const computerId = typeof computerValue === 'string' ? computerValue as string : '';
      const digestValue = route['digest'];
      const digest = typeof digestValue === 'string' && /^[0-9]+$/.test(digestValue) && Number(digestValue) > 0;
      const urgentValue = route['urgent'];
      const urgent = urgentValue === '1' || (urgentValue !== '0' &&
        (kind === 'question' || kind === 'agent' || kind === 'legion' && legionAsk.length > 0));
      const remote = new RemotePushRoute(threadId, kind, mac, paneId, screen, category, mesh,
        legionOp, legionAsk, lead, computerId);
      const content = Notifications.remoteContent(title, kind === 'reply' && body.length === 0 ? 'Reply finished' : body);

      // Android handles a held summary before agent/reply/Legion state. It is
      // non-urgent and is not suppressed by whichever page is visible.
      if (digest) {
        void Notifications.publishRemote(remote, content, false, quiet, true);
        return;
      }
      if (kind === 'agent') {
        const source = mac.length === 0 ? active : this.pairings.find((pairing: Pairing) => pairing.pushKey() === mac);
        if (source !== undefined) {
          const scope = active !== undefined && source.id === active.id ? undefined : source.id;
          if (paneId.length > 0 && this.remotePushAgentVisible(HerdrScope.scoped(paneId, scope))) return;
        }
        if (paneId.length > 0) {
          // A completed pane already appears in the Agents list; both phones
          // leave its foreground push in the shade without a banner or sound.
          void Notifications.publishRemote(remote, content, urgent, quiet || !urgent, false);
          return;
        }
      }
      if (kind === 'reply') {
        const source = mac.length === 0 ? active : this.pairings.find((pairing: Pairing) => pairing.pushKey() === mac);
        if (source !== undefined && (active === undefined || source.id !== active.id)) {
          // Android records a reply from another paired host in that host's
          // New Replies scope; it must not mark the visible host's thread.
          const context = this.getUIContext().getHostContext();
          if (context !== undefined) {
            const peerReplies = new NewReplies();
            peerReplies.load(context as common.Context, source.id, [], (_id: string) => false);
            peerReplies.noteEnded(threadId, undefined, (_id: string) => false, (_id: string) => {});
          }
        } else if (source !== undefined) {
          const generatingAt = this.generatingIds.indexOf(threadId);
          if (generatingAt >= 0) this.generatingIds.splice(generatingAt, 1);
          this.patchThreadGenerating(threadId, false);
          this.newReplies.noteEnded(threadId, this.visibleUnreadThreadId(),
            (id: string) => this.shouldSuppressLeadChildUnread(id), (id: string) => this.markThreadRead(id, true));
          this.refreshUnreadReplyIds();
          if (this.showWorkspace && this.openThread?.id === threadId) this.workspaceTurnRevision += 1;
        }
      }
      if (this.remotePushThreadVisible(threadId) && (kind !== 'legion' || legionAsk.length === 0)) return;
      void Notifications.publishRemote(remote, content, urgent, quiet, false);
    } catch (e) {
      Logger.warn('could not process a foreground Push Kit message');
    }
  }

  /** A remote chat push is visible only when its chat is the unobscured page. */
  private remotePushThreadVisible(threadId: string): boolean {
    if (AppStorage.get<boolean>('alma.foreground') !== true || this.openThread?.id !== threadId ||
      this.showWorkspace || this.showTrash || this.showLegionPage || this.showPersonal || this.showAgents ||
      this.showSettings || this.addingDevice || this.shareSheetOpen || this.deviceSwitcherOpen ||
      this.reorderingProjects || this.renameOpen || this.sideChatLaunch !== undefined) {
      return false;
    }
    return true;
  }

  /** A remote agent push is visible only on its same host-scoped Herdr pane. */
  private remotePushAgentVisible(scopedPaneId: string): boolean {
    if (this.showWorkspace || this.showTrash || this.showLegionPage || this.showPersonal || this.showSettings ||
      this.addingDevice || this.shareSheetOpen || this.deviceSwitcherOpen || this.reorderingProjects ||
      this.renameOpen || this.sideChatLaunch !== undefined) {
      return false;
    }
    return this.herdrPaneVisible(scopedPaneId);
  }

  /**
   * The device identity for the current pairing: stable in the platform
   * keystore, so the host lists this phone once. When the host refuses the
   * phone (`403 device_revoked`), forget the pairing and the id — scanning the
   * code again pairs as a new phone, as iOS does (`PARITY.md` §"Divergence
   * that changes behaviour").
   */
  private async openWithIdentity(link: PairingLink): Promise<DeviceHeaders> {
    const id = await DeviceIdentity.id(link.target, link.code);
    const pairingId = this.pairing?.id;
    return new DeviceHeaders(id, () => {
      this.onDeviceRevoked(pairingId);
    });
  }

  /** The host removed this phone from its Remote Access list. */
  private onDeviceRevoked(pairingId: string | undefined): void {
    const link = this.pairing?.link;
    if (link === undefined) {
      return;
    }
    Logger.warn('forgetting a revoked pairing');
    DeviceIdentity.forget(link.target, link.code);
    if (pairingId !== undefined) {
      this.forget(pairingId);
    }
  }

  /**
   * After a successful connect: learn the host's name and id from
   * `/api/health`, record them on the pairing row, and — as Android does —
   * check whether this new pairing supersedes an older row for the same
   * computer whose code the Mac has since replaced (proved by the signed
   * `pairing-replaced` answer, never by name alone).
   */
  private learnHostIdentity(api: AlmaApi): void {
    const context = this.getUIContext().getHostContext();
    const pairing = this.pairing;
    if (context === undefined || pairing === undefined) {
      return;
    }
    api.health()
      .then((info: HealthInfo | undefined) => {
        if (this.api === api && this.pairing?.id === pairing.id) {
          this.hostHasDisplay = info?.display !== false;
        }
        if (info === undefined) {
          return;
        }
        pairing.name = info.name ?? pairing.name;
        pairing.deviceId = info.deviceId ?? pairing.deviceId;
        const store = new PairingStore();
        store.setIdentity(context as common.Context, pairing.id, info.name, info.deviceId)
          .then(() => {
            // As both mobile clients do, fold links now that /api/health can
            // prove two rows reach one computer by deviceId or E2E code.
            // Keep the pairing currently on screen so a relay change cannot
            // leave this session attached to the old target.
            store.foldSameComputers(context as common.Context, this.pairing?.id)
              .then((rows: Pairing[]) => {
                this.pairings = rows;
                if (this.api === api && this.pairing?.id === pairing.id) {
                  this.retireSuperseded(context as common.Context, pairing);
                }
              })
              .catch(() => {
                Logger.warn('could not fold duplicate pairings');
              });
          })
          .catch(() => {
            Logger.warn('could not record the host identity');
          });
      })
      .catch(() => {
        Logger.warn('could not read the host identity');
      });
  }

  /**
   * An older pairing of the same computer (same relay, same name, a code the
   * Mac has since replaced) goes, once the Mac proves the old code was
   * replaced (`PairingReplaced` / `RelayClient.probeReplaced`). Port of
   * Android's `AppModel.retireSuperseded`, which fixed the phone sitting on a
   * dead pairing after a re-pair (Discord, Android 2.1).
   */
  private retireSuperseded(context: common.Context, current: Pairing): void {
    const store = new PairingStore();
    store.loadAll(context)
      .then((rows: Pairing[]) => {
        const candidates = PairingStore.superseded(current, rows);
        for (const old of candidates) {
          RelayClient.probeReplaced(old.link.target, old.link.code)
            .then((replaced: boolean) => {
              if (!replaced) {
                return;
              }
              Logger.info(`retiring pairing ${old.id}: its code was replaced by ${current.id}`);
              DeviceIdentity.forget(old.link.target, old.link.code);
              store.forget(context, old.id)
                .then(() => {
                  this.pairings = this.pairings.filter((p: Pairing) => p.id !== old.id);
                })
                .catch(() => {
                  Logger.warn('could not retire the superseded pairing');
                });
            })
            .catch(() => {
              Logger.warn('could not probe the superseded pairing');
            });
        }
      })
      .catch(() => {
        Logger.warn('could not read the pairings for supersede check');
      });
  }


  /**
   * The two handoff sockets: pending user questions and tool approvals. Each
   * Connected event (every (re)connect) is answered with a fresh GET so
   * nothing raised while the socket was down is missed, as Android/iOS do.
   */
  private startHandoffSockets(deps: Dependencies, client: HostTransport): void {
    this.unsubscribeQuestions?.();
    this.unsubscribeApprovals?.();
    this.unsubscribeQuestions = undefined;
    this.unsubscribeApprovals = undefined;
    let qs = deps.getQuestionSocket();
    if (qs === undefined) {
      qs = new HandoffSocket(client, '/ws/handoff/user-questions');
      deps.setQuestionSocket(qs);
    }
    this.unsubscribeQuestions = qs.onEvent((event: HandoffEvent) => {
      this.onQuestionEvent(event);
    });
    qs.start();
    let aps = deps.getApprovalSocket();
    if (aps === undefined) {
      aps = new HandoffSocket(client, '/ws/handoff/tool-approvals');
      deps.setApprovalSocket(aps);
    }
    this.unsubscribeApprovals = aps.onEvent((event: HandoffEvent) => {
      this.onApprovalEvent(event);
    });
    aps.start();
  }

  private onQuestionEvent(event: HandoffEvent): void {
    if (event.kind === HandoffEventKind.Connected) {
      this.refreshQuestions();
      return;
    }
    if (event.kind === HandoffEventKind.Show && event.request !== undefined) {
      const question = PendingQuestion.from(event.request);
      if (question === undefined) {
        return;
      }
      const list: PendingQuestion[] = [];
      let replaced = false;
      for (const q of this.pendingQuestions) {
        if (q.requestId === question.requestId) {
          list.push(question);
          replaced = true;
        } else {
          list.push(q);
        }
      }
      if (!replaced) {
        list.push(question);
      }
      this.pendingQuestions = list;
      if (!replaced && question.threadId !== undefined && question.threadId.length > 0 &&
        !this.leadMutesNotification(question.threadId, true) && !this.notificationThreadVisible(question.threadId)) {
        const first = question.questions.length > 0 ? question.questions[0] : undefined;
        const thread = this.findThread(question.threadId);
        this.approvalNotificationIds.delete(question.threadId);
        Notifications.publish('question', question.threadId,
          Notifications.questionContent(thread?.title ?? '', first?.header ?? '', first?.question ?? ''));
      }
      return;
    }
    if (event.kind === HandoffEventKind.Resolved) {
      this.pendingQuestions = this.pendingQuestions.filter((q: PendingQuestion) => q.requestId !== event.requestId);
    }
  }

  private onApprovalEvent(event: HandoffEvent): void {
    if (event.kind === HandoffEventKind.Connected) {
      this.refreshApprovals();
      return;
    }
    if (event.kind === HandoffEventKind.Show && event.request !== undefined) {
      const approval = PendingApproval.from(event.request);
      if (approval === undefined) {
        return;
      }
      const list: PendingApproval[] = [];
      let replaced = false;
      for (const a of this.pendingApprovals) {
        if (a.requestId === approval.requestId) {
          list.push(approval);
          replaced = true;
        } else {
          list.push(a);
        }
      }
      if (!replaced) {
        list.push(approval);
      }
      this.pendingApprovals = list;
      if (!replaced && approval.threadId !== undefined && approval.threadId.length > 0 &&
        !this.leadMutesNotification(approval.threadId, true) && !this.notificationThreadVisible(approval.threadId)) {
        const thread = this.findThread(approval.threadId);
        const pairing = this.pairing;
        this.approvalNotificationIds.set(approval.threadId, approval.requestId);
        if (pairing !== undefined) {
          const title = approval.shownTitle();
          const detail = approval.asked() ?? '';
          Notifications.publishApproval(approval.threadId, pairing.id, pairing.pushKey() ?? '',
            approval.requestId, title, detail,
            Notifications.approvalContent(thread?.title ?? '', title, detail));
        }
      }
      return;
    }
    if (event.kind === HandoffEventKind.Resolved) {
      const approvalThread = this.approvalThreadFor(event.requestId);
      if (approvalThread !== undefined) {
        this.approvalNotificationIds.delete(approvalThread);
        Notifications.cancelChat('question', approvalThread);
      }
      this.pendingApprovals = this.pendingApprovals.filter((a: PendingApproval) => a.requestId !== event.requestId);
    }
  }

  private approvalThreadFor(requestId: string): string | undefined {
    let found: string | undefined = undefined;
    this.approvalNotificationIds.forEach((id: string, threadId: string) => {
      if (id === requestId) found = threadId;
    });
    return found;
  }

  private leadMutesNotification(threadId: string, needsYou: boolean): boolean {
    return this.settings.muteLeadChildNotifications && this.isLeadChildThread(threadId) &&
      !(needsYou && this.settings.notifyLeadChildNeedsYou);
  }

  private notificationThreadVisible(threadId: string): boolean {
    return AppStorage.get<boolean>('alma.foreground') === true && this.openThread?.id === threadId;
  }

  private refreshQuestions(): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.pendingQuestions()
      .then((list: PendingQuestion[]) => {
        if (this.api === api) {
          this.pendingQuestions = list;
        }
      })
      .catch(() => {
      });
  }

  private refreshApprovals(): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.pendingApprovals()
      .then((list: PendingApproval[]) => {
        if (this.api === api) {
          this.pendingApprovals = list;
        }
      })
      .catch(() => {
      });
  }

  /** Re-reads the host before answering a local approval notification. */
  private async performApprovalNotificationAction(action: ApprovalNotificationAction): Promise<void> {
    const pairing = this.pairing;
    const api = this.api;
    if (pairing === undefined || api === undefined || pairing.id !== action.pairingId ||
      (pairing.pushKey() ?? '') !== action.hostKey) {
      return;
    }
    const list = await api.pendingApprovals();
    if (this.api !== api || this.pairing?.id !== action.pairingId ||
      (this.pairing?.pushKey() ?? '') !== action.hostKey) {
      return;
    }
    this.pendingApprovals = list;
    const current = list.find((approval: PendingApproval) => approval.requestId === action.requestId);
    if (current === undefined ||
      Notifications.approvalIdentity(current.shownTitle(), current.asked() ?? '') !== action.identity) {
      return;
    }
    this.answerApproval(action.requestId, action.decision);
  }

  /** Answer or skip one pending question, with rollback if the send fails. */
  private answerQuestion(requestId: string, action: string, answers: QuestionAnswer[] | undefined): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    let removed: PendingQuestion | undefined = undefined;
    for (const q of this.pendingQuestions) {
      if (q.requestId === requestId) {
        removed = q;
      }
    }
    this.pendingQuestions = this.pendingQuestions.filter((q: PendingQuestion) => q.requestId !== requestId);
    api.respondQuestion(requestId, action, answers)
      .then((ok: boolean) => {
        if (!ok) {
          this.refreshQuestions();
        }
      })
      .catch(() => {
        if (this.api === api && removed !== undefined
          && this.pendingQuestions.every((q: PendingQuestion) => q.requestId !== requestId)) {
          this.pendingQuestions = this.pendingQuestions.concat([removed]);
        }
        this.refreshQuestions();
      });
  }

  /** Answer one tool approval (`deny` / `allow_always` / `allow_once`). */
  private answerApproval(requestId: string, action: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    let removed: PendingApproval | undefined = undefined;
    for (const a of this.pendingApprovals) {
      if (a.requestId === requestId) {
        removed = a;
      }
    }
    this.pendingApprovals = this.pendingApprovals.filter((a: PendingApproval) => a.requestId !== requestId);
    api.respondApproval(requestId, action)
      .then((ok: boolean) => {
        if (!ok) {
          this.refreshApprovals();
        }
      })
      .catch(() => {
        if (this.api === api && removed !== undefined
          && this.pendingApprovals.every((a: PendingApproval) => a.requestId !== requestId)) {
          this.pendingApprovals = this.pendingApprovals.concat([removed]);
        }
        this.refreshApprovals();
      });
  }

  /**
   * "Run every tool without asking from now on": turns auto-approve on and
   * allows this request once, concurrently, as both clients do.
   */
  private approveAllTools(request: PendingApproval): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    this.pendingApprovals = this.pendingApprovals.filter((a: PendingApproval) => a.requestId !== request.requestId);
    this.autoApproveToolRequests = true;
    api.setAutoApproveToolRequests(true).catch(() => {
    });
    api.respondApproval(request.requestId, 'allow_once')
      .then((ok: boolean) => {
        if (!ok) {
          this.refreshApprovals();
        }
      })
      .catch(() => {
        if (this.api === api
          && this.pendingApprovals.every((a: PendingApproval) => a.requestId !== request.requestId)) {
          this.pendingApprovals = this.pendingApprovals.concat([request]);
        }
        this.refreshApprovals();
      });
  }

  private loadAutoApprove(api: AlmaApi): void {
    api.autoApproveToolRequests()
      .then((on: boolean) => {
        if (this.api === api) {
          this.autoApproveToolRequests = on;
        }
      })
      .catch(() => {
      });
  }

  private setAutoApproveToolRequests(on: boolean): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    const previous = this.autoApproveToolRequests;
    this.autoApproveToolRequests = on;
    api.setAutoApproveToolRequests(on)
      .then((ok: boolean) => {
        if (!ok) {
          this.autoApproveToolRequests = previous;
        }
      })
      .catch(() => {
        this.autoApproveToolRequests = previous;
      });
  }

  /** Toggles one provider and updates the row. */
  private toggleProvider(id: string, enabled: boolean): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setProviderEnabled(id, enabled)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ProviderConfig[] = [];
        for (const p of this.providers) {
          if (p.id === id) {
            const copy = new ProviderConfig();
            copy.id = p.id;
            copy.name = p.name;
            copy.type = p.type;
            copy.baseURL = p.baseURL;
            copy.enabled = enabled;
            copy.modelCount = p.modelCount;
            copy.hasKey = p.hasKey;
            updated.push(copy);
          } else {
            updated.push(p);
          }
        }
        this.providers = updated;
      })
      .catch(() => {
        Logger.warn('could not toggle the provider');
      });
  }

  /** Loads one provider's models. */
  private loadProviderModels(id: string): Promise<ProviderModelRow[]> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve([]);
    }
    return api.providerModels(id, []);
  }

  /** Saves one provider's enabled models. */
  private setProviderModels(id: string, modelIds: string[]): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setProviderModels(id, modelIds)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        // Refresh the provider row's model count.
        api.providers().then((rows: ProviderConfig[]) => {
          this.providers = rows;
        });
      })
      .catch(() => {
        Logger.warn('could not set the provider models');
      });
  }

  /** Sets one provider's API key and refreshes its row. */
  private setProviderKey(id: string, apiKey: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setProviderKey(id, apiKey)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ProviderConfig[] = [];
        for (const p of this.providers) {
          if (p.id === id) {
            const copy = new ProviderConfig();
            copy.id = p.id;
            copy.name = p.name;
            copy.type = p.type;
            copy.baseURL = p.baseURL;
            copy.enabled = p.enabled;
            copy.modelCount = p.modelCount;
            copy.hasKey = apiKey.length > 0;
            updated.push(copy);
          } else {
            updated.push(p);
          }
        }
        this.providers = updated;
      })
      .catch(() => {
        Logger.warn('could not set the provider key');
      });
  }

  /** Adds one provider and reloads the list. */
  private addProvider(name: string, type: string, apiKey: string, baseURL: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.addProvider(name, type, apiKey, baseURL)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        api.providers()
          .then((rows: ProviderConfig[]) => {
            this.providers = rows;
          });
      })
      .catch(() => {
        Logger.warn('could not add the provider');
      });
  }

  /** Deletes one provider and removes the row. */
  private deleteProvider(id: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.deleteProvider(id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        this.providers = this.providers.filter((p: ProviderConfig) => p.id !== id);
      })
      .catch(() => {
        Logger.warn('could not delete the provider');
      });
  }

  /** Toggles one skill and updates the row. */
  private toggleSkill(id: string, enabled: boolean): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setSkillEnabled(id, enabled)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: SkillInfo[] = [];
        for (const s of this.skills) {
          if (s.id === id) {
            const copy = new SkillInfo();
            copy.id = s.id;
            copy.name = s.name;
            copy.description = s.description;
            copy.enabled = enabled;
            copy.source = s.source;
            updated.push(copy);
          } else {
            updated.push(s);
          }
        }
        this.skills = updated;
      })
      .catch(() => {
        Logger.warn('could not toggle the skill');
      });
  }

  /** Loads `GET /api/settings` and keeps the computer's theme names for the
   *  terminal's "Same as Computer" choice. */
  private async loadSettings(api: AlmaApi): Promise<void> {
    const settings = await api.settings();
    if (settings === undefined || this.api !== api) {
      return;
    }
    this.settings = settings;
    this.settingsKnown = true;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.noteMacThemes(context as common.Context, settings.darkTheme, settings.lightTheme).catch(() => {
      });
    }
  }

  /** The handlers object the Settings screens call through. Built once and
   *  cached, so every page talks to the same bound methods. */
  private handlers(): SettingsHandlers {
    const existing = this.handlersObject;
    if (existing !== undefined) {
      return existing;
    }
    const h = new SettingsHandlers();
    h.loadPairings = () => this.reloadPairings();
    h.forgetPairing = (id: string) => {
      this.forget(id);
    };
    h.addDevice = () => {
      this.addingDevice = true;
    };
    h.loadProviders = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(this.providers);
      }
      return api.providers().then((rows: ProviderConfig[]) => {
        this.providers = rows;
        return rows;
      });
    };
    h.createProvider = (name: string, type: string, apiKey: string, baseURL: string) => this.createProviderAsync(name, type, apiKey, baseURL);
    h.deleteProvider = (id: string) => this.deleteProviderAsync(id);
    h.updateProvider = (id: string, patch: Record<string, Object>) => this.updateProviderAsync(id, patch);
    h.setProviderModels = (id: string, modelIds: string[], available?: Record<string, Object>[]) =>
      this.saveProviderModelsAsync(id, modelIds, available);
    h.loadProviderModels = (provider: ProviderConfig) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve([]);
      }
      return api.providerModels(provider.id, provider.models);
    };
    h.fetchProviderModels = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(undefined);
      }
      return api.fetchProviderModels(id);
    };
    h.testProvider = (id: string, modelId?: string) => {
      const api = this.api;
      if (api === undefined) {
        const failed = new ProviderTestResult();
        failed.error = 'Not connected';
        return Promise.resolve(failed);
      }
      return api.testProvider(id, modelId);
    };
    h.loadSkills = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(this.skills);
      }
      return api.skills().then((rows: SkillInfo[]) => {
        this.skills = rows;
        return rows;
      });
    };
    h.setSkillEnabled = (id: string, enabled: boolean) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.setSkillEnabled(id, enabled).then((ok: boolean) => {
        if (ok) {
          this.applySkillEnabled(id, enabled);
        }
        return ok;
      });
    };
    h.loadSettings = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(undefined);
      }
      return api.settings().then((settings: AppSettings | undefined) => {
        if (settings !== undefined) {
          this.settings = settings;
          this.settingsKnown = true;
        }
        return settings;
      });
    };
    h.saveSettings = (patch: Record<string, Object>) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(undefined);
      }
      return api.putSettings(patch).then((settings: AppSettings | undefined) => {
        if (settings !== undefined) {
          this.settings = settings;
          this.settingsKnown = true;
          this.newReplies.pruneSuppressed((id: string) => this.shouldSuppressLeadChildUnread(id));
          this.refreshUnreadReplyIds();
          const context = this.getUIContext().getHostContext();
          if (context !== undefined) {
            SettingsStore.noteMacThemes(context as common.Context, settings.darkTheme, settings.lightTheme).catch(() => {
            });
          }
        }
        return settings;
      });
    };
    h.setSkillExtraction = (key: string, on: boolean) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.setSkillExtraction(key, on);
    };
    h.loadCodingAgents = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(undefined);
      }
      return api.codingAgents();
    };
    h.updateCodingAgents = (kinds: string[]) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve([]);
      }
      return api.updateCodingAgents(kinds);
    };
    h.loadTrash = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.reject(new ApiRequestError(0, 'Not connected to the computer.'));
      }
      return api.trashedThreads().then((rows: TrashedThread[]) => {
        if (this.api === api) {
          this.trashThreadIds = rows.map((row: TrashedThread) => row.id);
        }
        return rows;
      });
    };
    h.restoreThread = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.restoreThread(id).then((thread: ThreadSummary | undefined) => {
        if (thread !== undefined) {
          if (this.api === api) {
            this.threads = [thread].concat(this.threads.filter((row: ThreadSummary) => row.id !== thread.id));
            this.noteTrashRemoved(id);
          }
          return true;
        }
        return false;
      });
    };
    h.purgeThread = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.purgeThread(id).then((ok: boolean) => {
        if (ok && this.api === api) {
          this.trashThreadIds = this.trashThreadIds.filter((threadId: string) => threadId !== id);
        }
        return ok;
      });
    };
    h.loadPrompts = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve([]);
      }
      return api.prompts();
    };
    h.loadPluginCommands = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve([]);
      }
      return api.pluginCommands();
    };
    h.loadDesktopUpdate = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(undefined);
      }
      return api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
        if (update !== undefined) {
          this.update = update;
        }
        return update;
      });
    };
    h.checkDesktopUpdate = () => {
      const api = this.api;
      if (api === undefined) {
        const failed = new UpdateCheckResult();
        failed.status = 'error';
        return Promise.resolve(failed);
      }
      return api.checkDesktopUpdate().then((result: UpdateCheckResult) => {
        api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
          if (update !== undefined) {
            this.update = update;
          }
        }).catch(() => {
        });
        return result;
      });
    };
    h.downloadDesktopUpdate = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      const before = this.update;
      if (before !== undefined && before.available()) {
        const next = new DesktopUpdate();
        next.current = before.current;
        next.status = 'downloading';
        next.supported = before.supported;
        next.version = before.version;
        next.percent = 0;
        this.update = next;
      }
      return api.downloadDesktopUpdate().then((ok: boolean) => {
        api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
          if (update !== undefined) {
            this.update = update;
          }
        }).catch(() => {
        });
        return ok;
      });
    };
    h.installDesktopUpdate = () => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve('error');
      }
      return api.installDesktopUpdate();
    };
    h.requestApi = (method: string, path: string, jsonBody: string | undefined) => {
      const api = this.api;
      if (api === undefined) {
        const missing = new ApiRawResponse();
        missing.status = 0;
        return Promise.resolve(missing);
      }
      return api.requestResponse(method, path, jsonBody);
    };
    this.handlersObject = h;
    return h;
  }

  /** Every pairing this phone holds, for the Settings root. */
  private reloadPairings(): Promise<Pairing[]> {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return Promise.resolve(this.pairings);
    }
    const store = new PairingStore();
    return store.loadAll(context as common.Context).then((rows: Pairing[]) => {
      this.pairings = rows;
      return rows;
    });
  }

  private createProviderAsync(name: string, type: string, apiKey: string, baseURL: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.addProvider(name, type, apiKey, baseURL).then((ok: boolean) => {
      if (ok) {
        api.providers().then((rows: ProviderConfig[]) => {
          this.providers = rows;
        }).catch(() => {
        });
      }
      return ok;
    });
  }

  private deleteProviderAsync(id: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.deleteProvider(id).then((ok: boolean) => {
      if (ok) {
        this.providers = this.providers.filter((p: ProviderConfig) => p.id !== id);
      }
      return ok;
    });
  }

  private updateProviderAsync(id: string, patch: Record<string, Object>): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.updateProvider(id, patch).then((ok: boolean) => {
      if (ok) {
        api.providers().then((rows: ProviderConfig[]) => {
          this.providers = rows;
        }).catch(() => {
        });
      }
      return ok;
    });
  }

  private saveProviderModelsAsync(id: string, modelIds: string[], available?: Record<string, Object>[]): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    const call = available !== undefined
      ? api.saveProviderModelsWithAvailable(id, modelIds, available)
      : api.setProviderModels(id, modelIds);
    return call.then((ok: boolean) => {
      if (ok) {
        api.providers().then((rows: ProviderConfig[]) => {
          this.providers = rows;
        }).catch(() => {
        });
      }
      return ok;
    });
  }

  /** Applies an already-saved skill toggle to the loaded list. */
  private applySkillEnabled(id: string, enabled: boolean): void {
    const updated: SkillInfo[] = [];
    for (const s of this.skills) {
      if (s.id === id) {
        const copy = new SkillInfo();
        copy.id = s.id;
        copy.name = s.name;
        copy.description = s.description;
        copy.enabled = enabled;
        copy.source = s.source;
        updated.push(copy);
      } else {
        updated.push(s);
      }
    }
    this.skills = updated;
  }

  /** The context-window usage for the open thread. */
  private loadUsage(id: string, model: string): Promise<ContextUsage | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.contextUsage(id, model);
  }

  /** Uploads one image to the host's gallery cache. */
  private uploadImage(data: Uint8Array, mediaType: string): Promise<UploadedImage | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.uploadImage(data, mediaType);
  }

  /** Adds or removes one emoji reaction on a message. */
  private react(messageId: string, emoji: string, add: boolean): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setMessageReaction(messageId, emoji, add)
      .catch(() => {
        Logger.warn('could not react to the message');
      });
  }

  /** Branches a new conversation at a message and opens it. */
  private branchThread(threadId: string, messageId: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.branchThread(threadId, messageId)
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined) {
          this.connError = 'Could not branch the conversation.';
          return;
        }
        this.threads = [thread].concat(this.threads);
        this.markThreadRead(thread.id);
        this.openThread = thread;
      })
      .catch(() => {
        Logger.warn('could not branch the thread');
      });
  }

  /** Deletes one message through the API client. */
  private deleteMessage(id: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.deleteMessage(id);
  }

  /** Resumes one agent task on the host. */
  private resumeAgentTask(id: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.resumeAgentTask(id);
  }

  /** Starts the herdr client for this host (herdr `/api/herdr/info` then
   *  `/ws/herdr?delta=1`); the shell mirrors its state for the Agents home.
   *  A host without herdr answers 404, and the home falls back to `/api/agents`. */
  private startHerdr(client: HostTransport, device: DeviceHeaders): void {
    const deps = Dependencies.shared();
    const herdr = new HerdrClient(client, device);
    this.herdrEventUnsubscribe?.();
    this.herdrEventUnsubscribe = undefined;
    this.herdrNotificationBaselineReady = false;
    this.herdrNotificationAttention.clear();
    this.herdrActivityBaselineReady = false;
    this.herdrActivityWasActive = false;
    this.herdrActivityRenderVersion++;
    if (this.herdrActivityDisconnectTimer !== -1) {
      clearTimeout(this.herdrActivityDisconnectTimer);
      this.herdrActivityDisconnectTimer = -1;
    }
    this.visibleHerdrPaneId = '';
    this.herdrStartFinished = undefined;
    deps.setHerdr(herdr);
    const pairing = this.pairing;
    this.herdrEventUnsubscribe = herdr.onEvent((event: HerdrEvent) => {
      if (deps.getHerdr() !== herdr) {
        return;
      }
      this.herdrAvailable = herdr.available;
      this.herdrOnline = herdr.herdrOnline;
      if (event.type === 'open') {
        if (this.herdrActivityDisconnectTimer !== -1) {
          clearTimeout(this.herdrActivityDisconnectTimer);
          this.herdrActivityDisconnectTimer = -1;
        }
        // The first snapshot on each connection is the new baseline. In
        // particular, an old "All done" grace card must not survive a fresh
        // connection whose snapshot says there is no active work.
        this.herdrActivityBaselineReady = false;
        this.herdrActivityWasActive = false;
      } else if (event.type === 'close') {
        this.herdrActivityBaselineReady = false;
        this.herdrActivityWasActive = false;
        this.herdrActivityRenderVersion++;
        if (this.herdrActivityDisconnectTimer !== -1) {
          clearTimeout(this.herdrActivityDisconnectTimer);
        }
        this.herdrActivityDisconnectTimer = setTimeout(() => {
          this.herdrActivityDisconnectTimer = -1;
          if (pairing !== undefined && deps.getHerdr() === herdr && this.pairing?.id === pairing.id && !herdr.connected) {
            AgentLiveView.stop(this.herdrHostKey(pairing));
            Notifications.cancelAgentsActivity(this.herdrHostKey(pairing));
          }
        }, HERDR_ACTIVITY_DISCONNECT_GRACE_MS);
      } else if (event.type === 'snapshot') {
        this.notifyStateMayChange();
        this.syncHerdrActivity(herdr, pairing);
        this.syncHerdrNotifications(herdr, pairing);
        this.applySystemEntries();
      } else if (event.type === 'herdr') {
        this.syncHerdrActivity(herdr, pairing);
      } else if (event.type === 'mutes') {
        this.cancelMutedHerdrNotifications(herdr, pairing);
      }
    });
    herdr.start().then(() => {
      if (deps.getHerdr() !== herdr) {
        herdr.close();
        return;
      }
      this.herdrStartFinished = herdr;
      this.herdrAvailable = herdr.available;
      this.herdrOnline = herdr.herdrOnline;
      this.updateHome();
      if (herdr.available === false) {
        if (pairing !== undefined) {
          AgentLiveView.stop(this.herdrHostKey(pairing));
          Notifications.cancelAgentsActivity(this.herdrHostKey(pairing));
        }
        this.loadLegacyAgents();
      }
      this.applySystemEntries();
    }).catch(() => {
      Logger.warn('herdr start failed');
    });
  }

  private herdrHostKey(pairing: Pairing): string {
    return pairing.pushKey() ?? `p:${pairing.id}`;
  }

  private herdrPairingFor(hostKey: string): Pairing | undefined {
    const key = hostKey.trim();
    if (key.length === 0) return this.pairing;
    return this.pairings.find((row: Pairing) => row.pushKey() === key || `p:${row.id}` === key);
  }

  private herdrPaneMuted(client: HerdrClient, pane: HerdrPane): boolean {
    const workspace = client.snapshot.workspace(pane.workspaceID);
    const tab = client.snapshot.tab(pane.tabID);
    return (workspace !== undefined && client.isMuted(workspace) === true) ||
      (tab !== undefined && client.isMutedTab(tab) === true);
  }

  private herdrPaneVisible(paneId: string): boolean {
    const foreground = AppStorage.get<boolean>('alma.foreground') === true;
    const herdrShown = this.showAgents || this.homeMode === 'herdr' ||
      (this.homeMode === 'both' && this.homeSide === 'herdr');
    return foreground && herdrShown && this.visibleHerdrPaneId === paneId;
  }

  /** Reconnects Herdr on resume so its first frame refreshes the card state. */
  private foregroundChanged(): void {
    const dependencies = Dependencies.shared();
    const herdr = dependencies.getHerdr();
    if (!this.foreground) {
      if (this.foregroundLeftAt === 0) this.foregroundLeftAt = Date.now();
      if (herdr !== undefined) {
        this.syncHerdrActivity(herdr, this.pairing);
      } else if (this.pairing !== undefined) {
        const hostKey = this.herdrHostKey(this.pairing);
        AgentLiveView.stop(hostKey);
        Notifications.cancelAgentsActivity(hostKey);
      }
      return;
    }
    const awayMs = this.foregroundLeftAt > 0 ? Math.max(0, Date.now() - this.foregroundLeftAt) : 0;
    this.foregroundLeftAt = 0;
    this.refreshQuestions();
    this.refreshApprovals();
    this.refreshLeadIndex();
    const transport = dependencies.getTransport();
    if (transport !== undefined && awayMs > 0) {
      const version = ++this.foregroundResumeVersion;
      transport.resumeAfterForeground(awayMs).then((alive: boolean) => {
        if (alive || version !== this.foregroundResumeVersion || !this.foreground ||
          dependencies.getTransport() !== transport) return;
        Logger.warn('host transport did not recover after foreground resume; reconnecting');
        dependencies.disconnect();
        this.connect();
      }).catch(() => {
        if (version !== this.foregroundResumeVersion || !this.foreground ||
          dependencies.getTransport() !== transport) return;
        Logger.warn('host transport health check failed after foreground resume; reconnecting');
        dependencies.disconnect();
        this.connect();
      });
    }
    if (herdr !== undefined) herdr.kick();
  }

  /**
   * Keeps one cross-agent status card in the notification shade, matching
   * iOS AgentsActivity and Android AgentsOngoing. A live snapshot updates the
   * first blocked/working pane; the first idle snapshot after work publishes
   * the 15-minute "All done" card. A first idle snapshot only removes a stale
   * card from a previous process session.
   */
  private syncHerdrActivity(client: HerdrClient, pairing: Pairing | undefined): void {
    if (pairing === undefined || this.pairing?.id !== pairing.id || Dependencies.shared().getHerdr() !== client) return;
    const renderVersion = ++this.herdrActivityRenderVersion;
    const hostKey = this.herdrHostKey(pairing);
    if (!client.herdrOnline) {
      this.herdrActivityBaselineReady = false;
      this.herdrActivityWasActive = false;
      if (this.herdrActivityDisconnectTimer !== -1) {
        clearTimeout(this.herdrActivityDisconnectTimer);
        this.herdrActivityDisconnectTimer = -1;
      }
      AgentLiveView.stop(hostKey);
      Notifications.cancelAgentsActivity(hostKey);
      return;
    }
    const state = AgentActivityState.of(client.snapshot);
    const active = state.active();
    if (!this.herdrActivityBaselineReady) {
      this.herdrActivityBaselineReady = true;
      if (!active) {
        AgentLiveView.stop(hostKey);
        Notifications.cancelAgentsActivity(hostKey);
        return;
      }
    }
    if (active) {
      this.herdrActivityWasActive = true;
    } else if (!this.herdrActivityWasActive) {
      return;
    } else {
      this.herdrActivityWasActive = false;
    }

    const resources = this.getUIContext().getHostContext()?.resourceManager;
    const agentsLabel = resourceText(resources, $r('app.string.shortcut_agents'), 'Agents');
    const needsInput = resourceText(resources, $r('app.string.agents_activity_needs_input'), 'Needs your input');
    const workingLabel = resourceText(resources, $r('app.string.agents_activity_working'), 'Working');
    const doneLabel = resourceText(resources, $r('app.string.agents_activity_all_done'), 'All done');
    const waitingCount = resourceText(resources, $r('app.string.agents_activity_waiting_count'), '{count} waiting');
    const workingCount = resourceText(resources, $r('app.string.agents_activity_working_count'), '{count} working');
    const who = [state.workspace, state.agent].map((part: string): string => part.trim())
      .filter((part: string): boolean => part.length > 0).join(' · ');
    const headline = who.length > 0 ? who : agentsLabel;
    const status = active
      ? (state.blocked > 0 ? needsInput : workingLabel)
      : doneLabel;
    const title = state.title.trim();
    const detail = active && title.length > 0 ? `${status} — ${title}` : status;
    const countParts: string[] = [];
    if (state.blocked > 0) countParts.push(waitingCount.replace('{count}', `${state.blocked}`));
    if (state.working > 0) countParts.push(workingCount.replace('{count}', `${state.working}`));
    const lines = active ? state.agents.map((row) => {
      const rowWho = [row.workspace, row.agent].map((part: string): string => part.trim())
        .filter((part: string): boolean => part.length > 0).join(' · ');
      const rowTitle = row.title.trim();
      const rowLabel = rowTitle.length > 0 ? rowTitle : rowWho;
      const rowStatus = row.status === AgentStatus.Blocked
        ? needsInput
        : (row.status === AgentStatus.Working ? workingLabel : '');
      return [rowLabel, rowStatus].filter((part: string) => part.length > 0).join(' — ');
    }) : [];
    const counts = countParts.join(' · ');
    AgentLiveView.sync(hostKey, state.paneID, headline, detail, counts, lines, active, this.foreground)
      .then((liveViewActive: boolean): void => {
        if (renderVersion !== this.herdrActivityRenderVersion || this.pairing?.id !== pairing.id ||
          Dependencies.shared().getHerdr() !== client) {
          return;
        }
        if (active && liveViewActive) {
          Notifications.cancelAgentsActivity(hostKey);
        } else {
          Notifications.publishAgentsActivity(hostKey, state.paneID, headline, detail, counts, lines, active);
        }
      });
  }

  private syncHerdrNotifications(client: HerdrClient, pairing: Pairing | undefined): void {
    if (pairing === undefined || this.pairing?.id !== pairing.id) return;
    const next = new Map<string, string>();
    for (const pane of client.snapshot.panes) {
      if (!pane.agentPresent) continue;
      const key = pane.attentionKey();
      if (key.length > 0) next.set(pane.id, key);
    }
    if (!this.herdrNotificationBaselineReady) {
      this.herdrNotificationAttention = next;
      this.herdrNotificationBaselineReady = true;
      return;
    }

    const previous = this.herdrNotificationAttention;
    const hostKey = this.herdrHostKey(pairing);
    previous.forEach((attention: string, paneId: string) => {
      if (!next.has(paneId)) {
        Notifications.cancelHerdr(hostKey, paneId);
      }
    });
    this.herdrNotificationAttention = next;
    next.forEach((attention: string, paneId: string) => {
      if (previous.get(paneId) === attention) return;
      const pane = client.snapshot.pane(paneId);
      if (pane !== undefined) {
        this.publishHerdrPaneNotification(client, pairing, pane, attention);
      }
    });
  }

  private async publishHerdrPaneNotification(client: HerdrClient, pairing: Pairing,
    pane: HerdrPane, attention: string): Promise<void> {
    if (this.herdrPaneMuted(client, pane) || this.herdrPaneVisible(pane.id)) return;
    const blocked = pane.agentStatus === AgentStatus.Blocked;
    const done = pane.agentStatus === AgentStatus.Done;
    if (!blocked && !done) return;

    let screen: string | undefined = undefined;
    if (blocked) {
      try {
        screen = await client.screen(pane.id);
      } catch (e) {
        screen = undefined;
      }
    }
    if (Dependencies.shared().getHerdr() !== client || this.pairing?.id !== pairing.id ||
      this.herdrNotificationAttention.get(pane.id) !== attention) return;
    const current = client.snapshot.pane(pane.id);
    if (current === undefined || current.attentionKey() !== attention || this.herdrPaneMuted(client, current) ||
      this.herdrPaneVisible(pane.id)) return;

    const zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    const doneWord = zh ? '已完成' : 'Finished';
    const inputWord = resourceText(this.getUIContext().getHostContext()?.resourceManager,
      $r('app.string.agents_activity_needs_input'), 'Needs your input');
    const parsedQuestion = blocked && screen !== undefined ? AgentNotificationPrompt.notificationSummary(screen) : '';
    const what = blocked
      ? (parsedQuestion.length === 0 || parsedQuestion === 'Needs your input' ? inputWord : parsedQuestion)
      : (done ? doneWord : inputWord);
    const tab = client.snapshot.tab(current.tabID)?.displayName() ?? '';
    const workspace = client.snapshot.workspace(current.workspaceID)?.title() ?? '';
    const title = current.label.trim().length > 0 ? current.label.trim()
      : (current.turnTitle.trim().length > 0 ? current.turnTitle.trim()
        : (tab.length > 0 ? tab : (workspace.length > 0 ? workspace : current.displayName())));
    const detail: string[] = [what];
    if (blocked && current.turnTitle.trim().length > 0 && title !== current.turnTitle.trim()) {
      detail.push(current.turnTitle.trim());
    }
    if (tab.length > 0 && title !== tab) detail.push(tab);
    if (workspace.length > 0 && title !== workspace) detail.push(workspace);
    const canAnswer = blocked && screen !== undefined && AgentNotificationPrompt.canAnswer(screen);
    const hostKey = this.herdrHostKey(pairing);
    await Notifications.publishHerdr(blocked ? 'blocked' : 'done', current.id, hostKey,
      Notifications.herdrContent(title, detail.join(' · '), done), canAnswer ? screen : undefined);
    const latestKey = this.herdrNotificationAttention.get(current.id);
    const latest = client.snapshot.pane(current.id);
    if (latestKey !== attention || (latest !== undefined &&
      (this.herdrPaneMuted(client, latest) || this.herdrPaneVisible(current.id)))) {
      await Notifications.cancelHerdr(hostKey, current.id);
      if (latestKey !== undefined && latest !== undefined && latest.attentionKey() === latestKey &&
        !this.herdrPaneMuted(client, latest) && !this.herdrPaneVisible(current.id)) {
        await this.publishHerdrPaneNotification(client, pairing, latest, latestKey);
      }
    }
  }

  private cancelMutedHerdrNotifications(client: HerdrClient, pairing: Pairing | undefined): void {
    if (pairing === undefined || this.pairing?.id !== pairing.id) return;
    const hostKey = this.herdrHostKey(pairing);
    this.herdrNotificationAttention.forEach((attention: string, paneId: string) => {
      const pane = client.snapshot.pane(paneId);
      if (pane !== undefined && this.herdrPaneMuted(client, pane)) {
        Notifications.cancelHerdr(hostKey, paneId);
      }
    });
  }

  /** One agent task's detail, for the Agents screen. */
  private loadAgentTask(id: string): Promise<AgentTaskDetail | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.agentTaskDetail(id);
  }

  /** Opens a host thread from the Personal page through the existing ChatView. */
  private openThreadId(id: string, title?: string, messageId?: string,
    fallbackThreadId?: string, fallbackPaneId?: string): void {
    if (id.length === 0) {
      return;
    }
    const found = this.findThread(id);
    const thread = found ?? new ThreadSummary();
    if (found === undefined) {
      thread.id = id;
      thread.title = title?.trim() || 'Chat';
    }
    this.returnToPersonal = true;
    this.pendingRevealMessageId = messageId ?? '';
    this.revealFallbackThreadId = messageId !== undefined ? (fallbackThreadId ?? '') : '';
    this.revealFallbackPaneId = messageId !== undefined ? (fallbackPaneId ?? '') : '';
    this.markThreadRead(thread.id);
    this.openThread = thread;
    this.showPersonal = false;
  }

  private onRevealMessageResult(messageId: string, found: boolean): void {
    if (this.pendingRevealMessageId !== messageId) {
      return;
    }
    this.pendingRevealMessageId = '';
    const fallbackThreadId = this.revealFallbackThreadId;
    const fallbackPaneId = this.revealFallbackPaneId;
    this.revealFallbackThreadId = '';
    this.revealFallbackPaneId = '';
    if (found) {
      return;
    }
    if (fallbackPaneId.length > 0) {
      this.openHerdrPane(fallbackPaneId);
    } else if (fallbackThreadId.length > 0 && fallbackThreadId !== this.openThread?.id) {
      this.openThreadId(fallbackThreadId);
    }
  }

  private openHerdrPane(paneId: string): void {
    const id = paneId.trim();
    if (id.length === 0) {
      return;
    }
    this.pendingRevealMessageId = '';
    this.revealFallbackThreadId = '';
    this.revealFallbackPaneId = '';
    this.pendingDraft = undefined;
    this.openThread = undefined;
    this.herdrOpenPaneId = id;
    this.returnToPersonal = this.returnToPersonal || this.showPersonal;
    this.showPersonal = false;
    this.showAgents = true;
  }

  /** Routes a remote agent alert to its listed mesh copy when the alerted pane
   *  is not present on its source computer, matching the mobile AgentFleet
   *  lookup. A mesh key chooses a pane only; the tap never executes an alert
   *  action. */
  private routeRemoteAgentPush(route: RemotePushRoute, target: Pairing, paneId: string): void {
    if (this.remotePushRoutingToken === route.token) return;
    this.remotePushRoutingToken = route.token;
    this.resolveRemoteAgentPane(route, target, paneId).then((resolved: string) => {
      if (this.remotePushRoute?.token !== route.token) return;
      this.remotePushRoute = undefined;
      this.remotePushRoutingToken = '';
      this.homePending = false;
      this.showSettings = false;
      this.showLegionPage = false;
      this.legionPushRequest = undefined;
      this.openHerdrPane(resolved);
    }).catch(() => {
      if (this.remotePushRoute?.token !== route.token) return;
      this.remotePushRoute = undefined;
      this.remotePushRoutingToken = '';
      this.homePending = false;
      this.showSettings = false;
      this.showLegionPage = false;
      this.legionPushRequest = undefined;
      const scope = target.id === this.pairing?.id ? undefined : target.id;
      this.openHerdrPane(HerdrScope.scoped(paneId, scope));
    });
  }

  /** Finds the current host-local or mirrored pane named by an agent push. */
  private async resolveRemoteAgentPane(route: RemotePushRoute, target: Pairing, paneId: string): Promise<string> {
    const dependencies = Dependencies.shared();
    const sourceScope = target.id === this.pairing?.id ? undefined : target.id;
    let source: HerdrClient | undefined = undefined;
    if (sourceScope === undefined) {
      source = dependencies.getHerdr();
    } else {
      const connection = await dependencies.peerHerdr(target, () => this.forget(target.id));
      source = connection.herdr;
    }
    const original = HerdrScope.scoped(paneId, sourceScope);
    if (source?.snapshot.pane(paneId) !== undefined || route.mesh.trim().length === 0) return original;
    const sourceMeshPane = source?.snapshot.panes.find((pane: HerdrPane) => pane.meshKey?.key === route.mesh);
    if (sourceMeshPane !== undefined) return HerdrScope.scoped(sourceMeshPane.id, sourceScope);

    const active = dependencies.getHerdr();
    const activePane = active?.snapshot.panes.find((pane: HerdrPane) => pane.meshKey?.key === route.mesh);
    if (activePane !== undefined) return activePane.id;
    for (const pairing of this.pairings) {
      if (pairing.id === this.pairing?.id || pairing.id === target.id) continue;
      try {
        const connection = await dependencies.peerHerdr(pairing, () => this.forget(pairing.id));
        const pane = connection.herdr.snapshot.panes.find((item: HerdrPane) => item.meshKey?.key === route.mesh);
        if (pane !== undefined) return HerdrScope.scoped(pane.id, pairing.id);
      } catch (_) {
        // An unreachable saved pairing is not a reason to lose the original push route.
      }
    }
    return original;
  }

  private hasLegacyAgents(): boolean {
    return this.herdrAvailable === false && this.phoneUse !== 'alma' &&
      (this.phoneUse !== 'computer' || this.settings.herdrEnabled) &&
      (this.agentsInfo.running.length > 0 || this.agentsInfo.recent.length > 0);
  }

  private loadLegacyAgents(): void {
    const api = this.api;
    api?.agents().then((info: AgentsInfo) => {
      if (this.api === api) {
        this.agentsInfo = info;
      }
    }).catch(() => {
      Logger.warn('could not read legacy agent tasks');
    });
  }

  private openAgents(): void {
    if (this.homeMode !== 'alma' || this.hasLegacyAgents()) {
      this.showAgents = true;
      this.homePending = false;
    }
  }

  /** Switches the phone's home surface while keeping its three-way chrome. */
  private pickHomeSide(side: string): void {
    if (side === this.homeSide && !this.showDesktopScreen) {
      return;
    }
    this.homeSwipeDragging = false;
    this.homePending = false;
    if (side === 'herdr') {
      if (this.homeMode === 'alma' && !this.hasLegacyAgents()) {
        try {
          this.getUIContext().getPromptAction().showToast({ message: 'herdr is not enabled for this computer.' });
        } catch (_) {
        }
        return;
      }
      this.herdrHomeWarmed = true;
      this.showDesktopScreen = false;
      this.homeSide = side;
    } else if (side === 'desktop') {
      if (!this.hostHasDisplay) {
        try {
          this.getUIContext().getPromptAction().showToast({ message: 'This computer has no display to show.' });
        } catch (_) {
        }
        return;
      }
      this.homeSide = side;
      this.showDesktopScreen = true;
    } else {
      this.homeSide = 'alma';
      this.showDesktopScreen = false;
    }
  }

  /** Loads the pairing list and shows the settings screen. */
  private openSettings(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const store = new PairingStore();
    store.loadAll(context as common.Context)
      .then((rows: Pairing[]) => {
        this.pairings = rows;
        this.showSettings = true;
      })
      .catch(() => {
        this.pairings = [];
        this.showSettings = true;
      });
  }

  /** Forgets one pairing and, if it was the active one, returns to pairing. */
  private forget(id: string): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const active = this.pairing;
    const api = this.api;
    const token = this.pushToken;
    if (active?.id === id && api !== undefined && token.length > 0) {
      void api.requestResponse('DELETE', `/api/mobile/push-devices/${encodeURIComponent(token)}`, undefined)
        .catch(() => Logger.warn('could not remove Push Kit registration from the host'));
    }
    const store = new PairingStore();
    store.forget(context as common.Context, id)
      .then(() => {
        Dependencies.shared().releasePeerHerdr(id);
        this.pairings = this.pairings.filter((p: Pairing) => p.id !== id);
        if (this.pairing?.id === id) {
          const hostKey = this.herdrHostKey(this.pairing);
          AgentLiveView.stop(hostKey);
          Notifications.cancelAgentsActivity(hostKey);
          Dependencies.shared().disconnect();
          this.resetHome(false);
          this.api = undefined;
          this.trashThreadIds = [];
          this.botsClient = undefined;
          this.boardsClient = undefined;
          this.workspaceClient = undefined;
          this.leadClient = undefined;
          this.leadIndex = undefined;
          this.leadIndexKnown = false;
          this.leadChildThreadIds = [];
          this.legionClient = undefined;
          this.pairing = undefined;
          this.openThread = undefined;
          this.showSettings = false;
          this.threads = [];
          this.workspaces = [];
          this.models = [];
          this.searchQuery = '';
          this.searchResults = [];
          this.connState = 'idle';
          this.connError = '';
        }
      })
      .catch(() => {
        Logger.warn('could not forget the pairing');
      });
  }

  /** The action sheet a long press opens on a thread row. */
  private threadActions(thread: ThreadSummary): void {
    this.getUIContext().showActionSheet({
      title: thread.title.length > 0 ? thread.title : 'Untitled',
      message: 'Choose an action',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: [
        {
          title: 'Rename',
          action: () => {
            this.renameThread(thread);
          }
        },
        {
          title: thread.isArchived() ? 'Unarchive' : 'Archive',
          action: () => {
            if (thread.isArchived()) {
              this.unarchiveThread(thread.id);
            } else {
              this.setArchived(thread, true);
            }
          }
        },
        {
          title: 'Set Status',
          action: () => {
            this.chooseGtdStatus(thread);
          }
        },
        {
          title: 'Move up',
          action: () => {
            this.moveThread(thread, -1);
          }
        },
        {
          title: 'Move down',
          action: () => {
            this.moveThread(thread, 1);
          }
        },
        {
          title: 'Delete',
          action: () => {
            this.deleteThread(thread);
          }
        }
      ]
    });
  }

  /**
   * Manual order inside a project (the desktop's drag order,
   * `settings.ui.projectThreadOrder`): swaps the chat with its neighbour in
   * the project's current manual order and saves the whole order through
   * `PUT /api/settings`. Only a chat filed under a project moves; "No
   * project" has no drag order.
   */
  private moveThread(thread: ThreadSummary, delta: number): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    const projectId = thread.workspaceId;
    if (projectId === undefined || projectId.length === 0) {
      return;
    }
    // The threads in the same project (root workspace), with the fields the
    // grouping reads.
    const rows: GroupableThread[] = [];
    for (const row of this.threads) {
      if (row.id === thread.id) {
        continue;
      }
      if (row.workspaceId !== projectId) {
        continue;
      }
      const g = new GroupableThread();
      g.id = row.id;
      g.workspaceId = row.workspaceId;
      g.isFavorited = row.isFavorited;
      g.updatedAt = row.updatedAt;
      g.createdAt = row.createdAt;
      rows.push(g);
    }
    const self = new GroupableThread();
    self.id = thread.id;
    self.workspaceId = thread.workspaceId;
    self.isFavorited = thread.isFavorited;
    self.updatedAt = thread.updatedAt;
    self.createdAt = thread.createdAt;
    rows.push(self);

    const refs: WorkspaceRef[] = [];
    for (const w of this.workspaces) {
      const ref = new WorkspaceRef();
      ref.id = w.id;
      ref.name = w.name;
      ref.path = w.path;
      ref.parentWorkspaceId = w.parentWorkspaceId;
      refs.push(ref);
    }
    const order = this.projectThreadOrder;
    const threadOrder = new Map<string, string[]>();
    for (const pid of order.projectIds()) {
      threadOrder.set(pid, order.idsFor(pid));
    }
    const groups = ThreadGrouping.groups(rows, refs, this.projectOrder, threadOrder,
      this.projectThreadSort, ChatListSort.Manual);
    let ordered: string[] = [];
    for (const g of groups) {
      if (g.id === projectId) {
        for (const t of g.threads) {
          ordered.push(t.id);
        }
        break;
      }
    }
    if (ordered.length === 0) {
      ordered = rows.map((r: GroupableThread) => r.id);
    }
    const at = ordered.indexOf(thread.id);
    if (at < 0) {
      return;
    }
    const to = at + delta;
    if (to < 0 || to >= ordered.length) {
      return;
    }
    const swapped = ordered.slice();
    swapped[at] = ordered[to];
    swapped[to] = ordered[at];
    this.saveProjectThreadOrder(projectId, swapped);
  }

  private reorderProjectThreads(projectId: string, visibleIds: string[]): void {
    if (this.api === undefined || projectId.length === 0 || visibleIds.length < 2) {
      return;
    }
    this.saveProjectThreadOrder(projectId, visibleIds);
  }

  private saveProjectThreadOrder(projectId: string, visibleIds: string[]): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    const next = this.projectThreadOrder.clone();
    next.putVisible(projectId, visibleIds);
    this.projectThreadOrder = next;
    this.projectThreadSort = 'manual';
    api.setProjectThreadManualOrder(next)
      .catch(() => {
        Logger.warn('could not save the thread order');
      });
  }

  /** The GTD statuses a chat can be moved to (`metadata.gtdStatus`). */
  private chooseGtdStatus(thread: ThreadSummary): void {
    const sheets: SheetInfo[] = [];
    for (const st of ThreadGrouping.GTD_STATUSES) {
      const on = (thread.gtdStatus.length > 0 ? thread.gtdStatus : 'inbox') === st.id;
      sheets.push({
        title: `${on ? '✓ ' : ''}${st.title}`,
        action: () => {
          this.setGtdStatus(thread, st.id);
        }
      });
    }
    this.getUIContext().showActionSheet({
      title: 'Set Status',
      message: 'Choose a GTD status',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** Sets one chat's GTD status through `PUT /api/threads/:id` metadata. */
  private setGtdStatus(thread: ThreadSummary, status: string): void {
    const api = this.api;
    const currentStatus = thread.gtdStatus.length > 0 ? thread.gtdStatus : 'inbox';
    if (api === undefined || currentStatus === status || (status === 'archived' && this.archiveBlocked(thread))) {
      return;
    }
    const previousStatus = currentStatus !== 'archived' ? currentStatus : 'inbox';
    const request = status === 'archived'
      ? api.setThreadArchived(thread.id, true, previousStatus)
      : thread.isArchived() ? api.restoreArchivedThread(thread.id, status) : api.setThreadGtdStatus(thread.id, status);
    request
      .then((ok: boolean) => {
        if (!ok || this.api !== api) {
          return;
        }
        const copy = thread.copy();
        copy.gtdStatus = status;
        copy.archivedFrom = status === 'archived' ? previousStatus : undefined;
        this.replaceThreadRow(copy);
      })
      .catch(() => {
        Logger.warn('could not set the GTD status');
      });
  }

  /** Renames a conversation through the API and the row in place. */
  private renameThread(thread: ThreadSummary): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    this.renameTarget = thread;
    this.renameDraft = thread.title;
    this.renameOpen = true;
  }

  /** Commits the rename draft to the host and the row. */
  private commitRename(): void {
    const thread = this.renameTarget;
    const api = this.api;
    this.renameOpen = false;
    this.renameTarget = undefined;
    if (thread === undefined || api === undefined) {
      return;
    }
    const next = this.renameDraft.trim();
    if (next.length === 0 || next === thread.title) {
      return;
    }
    api.renameThread(thread.id, next)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ThreadSummary[] = [];
        for (const row of this.threads) {
          if (row.id === thread.id) {
            const copy = new ThreadSummary();
            copy.id = row.id;
            copy.title = next;
            copy.isGenerating = row.isGenerating;
            copy.isFavorited = row.isFavorited;
            copy.workspaceId = row.workspaceId;
            copy.updatedAt = row.updatedAt;
            copy.createdAt = row.createdAt;
            copy.model = row.model;
            copy.archivedFrom = row.archivedFrom;
            updated.push(copy);
          } else {
            updated.push(row);
          }
        }
        this.threads = updated;
      })
      .catch(() => {
        Logger.warn('could not rename the thread');
      });
  }

  /** Archives or unarchives a conversation and updates the row. */
  private setArchived(thread: ThreadSummary, archived: boolean): void {
    if (!archived) {
      this.unarchiveThread(thread.id);
      return;
    }
    const api = this.api;
    if (api === undefined || this.archiveBlocked(thread)) {
      return;
    }
    const previousStatus = thread.gtdStatus.length > 0 && thread.gtdStatus !== 'archived' ? thread.gtdStatus : 'inbox';
    api.setThreadArchived(thread.id, true, previousStatus)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const copy = thread.copy();
        copy.gtdStatus = 'archived';
        copy.archivedFrom = previousStatus;
        this.replaceThreadRow(copy);
        if (this.openThread?.id === thread.id) {
          this.openThread = undefined;
        }
      })
      .catch(() => {
        Logger.warn('could not archive the thread');
      });
  }

  /** Unarchive under the GTD status saved before the chat was put away. */
  private unarchiveThread(threadId: string): void {
    const api = this.api;
    const thread = this.findThread(threadId);
    if (api === undefined || thread === undefined || !thread.isArchived()) {
      return;
    }
    const previous = thread.archivedFrom;
    const status = previous !== undefined && previous.length > 0 && previous !== 'archived' ? previous : 'inbox';
    api.restoreArchivedThread(threadId, status)
      .then((ok: boolean) => {
        if (!ok || this.api !== api) {
          return;
        }
        const copy = thread.copy();
        copy.gtdStatus = status;
        copy.archivedFrom = undefined;
        this.replaceThreadRow(copy);
      })
      .catch(() => {
        Logger.warn('could not unarchive the thread');
      });
  }

  /** Live generating rows and Leads are held, together with each persisted or live parent above them. */
  private archiveBlocked(thread: ThreadSummary): boolean {
    const held = new Set<string>(this.generatingIds);
    for (const id of this.subagentWorkingThreadIds) held.add(id);
    for (const question of this.pendingQuestions) {
      if (question.threadId !== undefined && question.threadId.length > 0) held.add(question.threadId);
    }
    for (const approval of this.pendingApprovals) {
      if (approval.threadId !== undefined && approval.threadId.length > 0) held.add(approval.threadId);
    }
    const listedParents = new Map<string, string>();
    const liveParents = new Map<string, string>();
    for (const row of this.threads) {
      if (row.isGenerating) {
        held.add(row.id);
      }
      if (row.leadParentId !== undefined) {
        listedParents.set(row.id, row.leadParentId);
      }
    }
    const index = this.leadIndex;
    if (index !== undefined) {
      for (const lead of index.leads) {
        if (!lead.ref.startsWith('alma:')) {
          continue;
        }
        const parentId = lead.open.threadId.length > 0 ? lead.open.threadId : lead.ref.substring(5);
        if (parentId.length === 0) {
          continue;
        }
        if (lead.working > 0) {
          held.add(parentId);
        }
        for (const childId of lead.children) {
          liveParents.set(childId, parentId);
        }
      }
    }
    if (!this.leadIndexKnown) {
      listedParents.forEach((parentId: string) => {
        held.add(parentId);
      });
      liveParents.forEach((parentId: string) => {
        held.add(parentId);
      });
    }
    const pending = Array.from(held);
    while (pending.length > 0) {
      const id = pending.pop() ?? '';
      const listed = listedParents.get(id);
      if (listed !== undefined && !held.has(listed)) {
        held.add(listed);
        pending.push(listed);
      }
      const live = liveParents.get(id);
      if (live !== undefined && !held.has(live)) {
        held.add(live);
        pending.push(live);
      }
    }
    return thread.isGenerating || this.generatingIds.includes(thread.id) || held.has(thread.id);
  }

  /** Applies a thread metadata change to every view currently holding that row. */
  private replaceThreadRow(thread: ThreadSummary): void {
    this.threads = this.threads.map((row: ThreadSummary) => row.id === thread.id ? thread : row);
    this.searchResults = this.searchResults.map((row: ThreadSummary) => row.id === thread.id ? thread : row);
    if (this.openThread?.id === thread.id) {
      this.openThread = thread;
    }
  }

  /** Deletes a conversation and removes the row. */
  private deleteThread(thread: ThreadSummary): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.deleteThread(thread.id)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        this.threads = this.threads.filter((row: ThreadSummary) => row.id !== thread.id);
        this.searchResults = this.searchResults.filter((row: ThreadSummary) => row.id !== thread.id);
        this.deletedTick += 1;
        if (this.openThread?.id === thread.id) {
          this.openThread = undefined;
        }
      })
      .catch(() => {
        Logger.warn('could not delete the thread');
      });
  }

  /** Runs the same server backed action for every selected conversation. */
  private favoriteThreads(ids: string[], favorite: boolean): void {
    for (const id of ids) {
      const thread = this.findThread(id);
      if (thread !== undefined && thread.isFavorited !== favorite) {
        this.setFavorite(thread, favorite);
      }
    }
  }

  private archiveThreads(ids: string[]): void {
    for (const id of ids) {
      const thread = this.findThread(id);
      if (thread !== undefined && !thread.isArchived()) {
        this.setArchived(thread, true);
      }
    }
  }

  private deleteThreads(ids: string[]): void {
    for (const id of ids) {
      const thread = this.findThread(id);
      if (thread !== undefined) {
        this.deleteThread(thread);
      }
    }
  }

  /** Opens a Lead child in the existing chat surface. */
  private openThreadById(id: string): void {
    const found = this.findThread(id);
    if (found !== undefined) {
      this.openRequestedChat(found);
      return;
    }
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.thread(id).then((detail: ThreadWithMessages | undefined) => {
      const thread = detail?.thread;
      if (thread !== undefined && this.api === api) {
        this.threads = [thread].concat(this.threads);
        this.openRequestedChat(thread);
      }
    }).catch(() => {
      Logger.warn('could not open the requested chat');
    });
  }

  private openRequestedChat(thread: ThreadSummary, draft?: string): void {
    this.refreshQuestions();
    this.refreshApprovals();
    if (this.openThread?.id === thread.id) {
      return;
    }
    this.browserPipPreview = undefined;
    this.markThreadRead(thread.id);
    this.homePending = false;
    this.returnToPersonal = this.returnToPersonal || this.showPersonal;
    this.returnToAgents = this.returnToAgents || this.showAgents;
    this.showPersonal = false;
    this.showAgents = false;
    this.showSettings = false;
    this.pendingDraft = draft;
    this.openThread = thread;
  }

  /** One thread by id from the loaded list. */
  private findThread(id: string): ThreadSummary | undefined {
    for (const thread of this.threads) {
      if (thread.id === id) {
        return thread;
      }
    }
    for (const thread of this.searchResults) {
      if (thread.id === id) {
        return thread;
      }
    }
    return undefined;
  }

  /** Only the response for the current input and computer can update results. */
  private runSearch(query: string): void {
    const request = ++this.searchRequest;
    const trimmed = query.trim();
    if (trimmed.length === 0) {
      this.searchResults = [];
      this.searching = false;
      return;
    }
    const api = this.api;
    if (api === undefined) {
      return;
    }
    this.searching = true;
    api.searchThreads(trimmed)
      .then((rows: ThreadSummary[]) => {
        // Ignore a result that arrived after the query moved on.
        if (request !== this.searchRequest || this.api !== api) {
          return;
        }
        this.searchResults = rows;
        this.searching = false;
      })
      .catch(() => {
        if (request === this.searchRequest && this.api === api) {
          this.searching = false;
        }
      });
  }

  private inputColor(): string {
    return this.dark() ? Palette.borderDark : '#f1f1f4';
  }

  /** Pins/unpins a conversation and updates the row in place. */
  private toggleFavorite(thread: ThreadSummary): void {
    this.setFavorite(thread, !thread.isFavorited);
  }

  private setFavorite(thread: ThreadSummary, favorite: boolean): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setThreadFavorited(thread.id, favorite)
      .then((ok: boolean) => {
        if (!ok || this.api !== api) {
          return;
        }
        const current = this.findThread(thread.id);
        const copy = (current ?? thread).copy();
        copy.isFavorited = favorite;
        this.replaceThreadRow(copy);
      })
      .catch(() => {
        Logger.warn('could not update the favourite flag');
      });
  }

  /** Creates a new conversation and opens it (in the chosen project, if any). */
  private newThread(): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    this.homePending = false;
    this.showPersonal = false;
    if (this.workspaces.length > 0) {
      this.chooseProjectForNewThread();
      return;
    }
    api.createThread('New chat')
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined) {
          this.connError = 'Could not create a conversation.';
          return;
        }
        this.threads = [thread].concat(this.threads);
        this.markThreadRead(thread.id);
        this.openThread = thread;
      })
      .catch((e: Error) => {
        this.connError = e.message;
      });
  }

  /** The project picker a new chat opens when the host has projects. */
  private chooseProjectForNewThread(): void {
    const sheets: SheetInfo[] = [];
    sheets.push({
      title: 'No project',
      action: () => {
        this.createThreadIn(undefined);
      }
    });
    for (const workspace of this.workspaces) {
      sheets.push({
        title: workspace.displayName(),
        action: () => {
          this.createThreadIn(workspace.id);
        }
      });
    }
    this.getUIContext().showActionSheet({
      title: 'New conversation',
      message: 'Choose a project',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** Creates a chat, optionally filed under a project. */
  private createThreadIn(workspaceId: string | undefined): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.createThread('New chat', undefined, workspaceId)
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined) {
          this.connError = 'Could not create a conversation.';
          return;
        }
        this.threads = [thread].concat(this.threads);
        this.markThreadRead(thread.id);
        this.openThread = thread;
      })
      .catch((e: Error) => {
        this.connError = e.message;
      });
  }

  /** One thread with its messages, for the chat view. */
  private loadThread(id: string): Promise<ThreadWithMessages | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.thread(id);
  }

  /**
   * Opens the open chat's project workspace (Files / Changes). A chat with no
   * project has none; the view says so rather than showing an empty page.
   */
  private openWorkspace(initialTab: string = 'files'): void {
    const thread = this.workspaceThread();
    const workspaceId = thread?.workspaceId;
    this.workspaceId = workspaceId !== undefined ? workspaceId : '';
    let path = '';
    if (workspaceId !== undefined) {
      for (const w of this.workspaces) {
        if (w.id === workspaceId) {
          path = w.path;
        }
      }
    }
    this.workspacePath = path;
    this.workspaceInitialTab = initialTab;
    this.showWorkspaceScreen = false;
    this.showWorkspace = true;
  }

  private workspaceThread(): ThreadSummary | undefined {
    return this.showPersonal ? this.personalSummary() : this.openThread;
  }

  /** Lets the mounted chat own uploads, optimistic rows and its normal outbox. */
  private requestWorkspaceImageEdit(result: ImageAnnotationResult): Promise<void> {
    const threadId = this.openThread?.id;
    if (!this.showWorkspace || threadId === undefined || threadId.length === 0) {
      const message = resourceText(this.getUIContext().getHostContext()?.resourceManager, $r('app.string.chat_image_edit_wait'),
        'Wait for the current message to finish sending.');
      return Promise.reject(new Error(message));
    }
    if (this.pendingWorkspaceImageEdit !== undefined) {
      const message = resourceText(this.getUIContext().getHostContext()?.resourceManager, $r('app.string.chat_image_edit_wait'),
        'Wait for the current message to finish sending.');
      return Promise.reject(new Error(message));
    }
    return new Promise<void>((resolve, reject) => {
      this.pendingWorkspaceImageEdit = new ImageEditHandoff(threadId, result, resolve, (error: Error) => reject(error));
    });
  }

  private finishWorkspaceImageEdit(id: string, sent: boolean): void {
    const pending = this.pendingWorkspaceImageEdit;
    if (pending === undefined || pending.id !== id) return;
    this.pendingWorkspaceImageEdit = undefined;
    if (sent) {
      this.showWorkspaceScreen = false;
      this.showWorkspace = false;
    }
  }

  /** Fetches an image's bytes behind the paired transport (AlmaApi.imageData). */
  private loadImage(src: string): Promise<Uint8Array | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.imageData(src);
  }

  /**
   * `alma://thread/<id>` opens that conversation; ComposeLink preserves the
   * Here/New/Thread destination and leaves its text unsent in the composer.
   * Links wait until the host is online, then consume once.
   */
  private applyPendingLinks(): void {
    if (this.connState !== 'online') {
      return;
    }
    const threadId = this.pendingThreadFromLink;
    if (threadId !== undefined) {
      this.homePending = false;
      this.pendingThreadFromLink = undefined;
      this.openThreadById(threadId);
    }
    const compose = this.pendingComposeRoute;
    if (compose !== undefined) {
      this.homePending = false;
      this.pendingComposeRoute = undefined;
      this.openComposeRoute(compose);
    }
  }

  /** Opens a compose link's destination without sending its draft. */
  private openComposeRoute(link: ComposeLink): void {
    this.showSettings = false;
    const homeChatVisible = this.showPersonal && this.personalPage === 'home';
    const chatVisible = !this.showWorkspace && !this.showTrash && !this.showLegionPage &&
      !this.showAgents && !this.showSettings && !this.addingDevice && !this.shareSheetOpen &&
      !this.deviceSwitcherOpen && !this.reorderingProjects && !this.renameOpen &&
      this.sideChatLaunch === undefined;
    const here = chatVisible
      ? (homeChatVisible && this.personalThreadId.length > 0
        ? this.personalThreadId : (!this.showPersonal ? this.openThread?.id : undefined))
      : undefined;
    if (link.target === 'new' || (link.target === 'here' && here === undefined)) {
      this.openCompose(link.text);
      return;
    }
    const threadId = link.target === 'thread' ? link.threadId : (here ?? '');
    if (threadId.length === 0) {
      this.openCompose(link.text);
      return;
    }
    if (link.text.length > 0) {
      const draft = new IncomingShare();
      draft.targetThreadId = threadId;
      draft.text = link.text;
      this.chatShare = draft;
    }
    if (threadId === this.personalThreadId) {
      this.showAgents = false;
      this.showPersonal = true;
      this.personalPage = 'home';
      this.openThread = undefined;
      return;
    }
    this.openThreadById(threadId);
  }

  /** Keeps a Share Kit payload until the host and destination picker are ready. */
  private receiveShare(share: IncomingShare): void {
    this.incomingShare = share;
    this.homePending = false;
    this.applySystemEntries();
  }

  /**
   * Applies one queued system entry after the paired host is ready. Explicit
   * links win, then notification replies, shares, and launcher shortcuts.
   * Leaving the lower-priority entries queued lets a user finish the current
   * system action before another entry changes the visible route.
   */
  private applySystemEntries(): void {
    if (this.pairing === undefined) {
      return;
    }
    if (this.connState === 'online' &&
      (this.pendingThreadFromLink !== undefined || this.pendingComposeRoute !== undefined)) {
      this.applyPendingLinks();
      return;
    }
    const approvalAction = this.approvalNotificationAction;
    if (approvalAction !== undefined) {
      if (!this.pairingsRestored) return;
      const target = this.pairings.find((row: Pairing) => row.id === approvalAction.pairingId);
      if (target === undefined || (target.pushKey() ?? '') !== approvalAction.hostKey) {
        this.approvalNotificationAction = undefined;
        return;
      }
      if (target.id !== this.pairing?.id) {
        this.switchHost(target.id);
        return;
      }
      if (this.connState !== 'online') {
        if (this.connState !== 'connecting') this.connect();
        return;
      }
      this.approvalNotificationAction = undefined;
      this.performApprovalNotificationAction(approvalAction).catch(() => {
        Logger.warn('could not verify a notification approval');
      });
      return;
    }
    const herdrAction = this.herdrNotificationAction;
    if (herdrAction !== undefined) {
      if (!this.pairingsRestored) return;
      const target = this.herdrPairingFor(herdrAction.hostKey);
      if (target === undefined) {
        this.herdrNotificationAction = undefined;
        this.publishHerdrNotificationActionFailure(herdrAction,
          this.herdrActionText($r('app.string.herdr_action_another_device'), "It's on another device. Open Alma to answer."));
        return;
      }
      if (target.id !== this.pairing.id) {
        this.switchHost(target.id);
        return;
      }
      if (this.connState !== 'online') {
        if (this.connState !== 'connecting') this.connect();
        return;
      }
      const herdr = Dependencies.shared().getHerdr();
      if (herdrAction.action !== 'open' &&
        (herdr === undefined || this.herdrStartFinished !== herdr || (herdr.available === true && !herdr.live))) {
        return;
      }
      this.herdrNotificationAction = undefined;
      this.homePending = false;
      this.showSettings = false;
      this.openHerdrPane(herdrAction.paneId);
      if (herdrAction.action === 'allow' || herdrAction.action === 'deny' || herdrAction.action === 'reply') {
        this.performHerdrNotificationActionWithRetry(herdrAction).then((reason: string) => {
          if (reason.length > 0) this.publishHerdrNotificationActionFailure(herdrAction, reason);
        }).catch((e: Error) => {
          if (e instanceof HerdrPromptDeliveryUnknown) {
            Logger.warn('Herdr notification action delivery could not be confirmed');
            return;
          }
          const reason = e instanceof Error ? e.message : String(e);
          this.publishHerdrNotificationActionFailure(herdrAction,
            reason.length > 0 ? reason : this.herdrActionText($r('app.string.herdr_action_failed'), 'Something went wrong.'));
        });
      }
      return;
    }
    const remotePush = this.remotePushRoute;
    if (remotePush !== undefined) {
      if (!this.pairingsRestored) return;
      const target = remotePush.mac.trim().length === 0
        ? this.pairing
        : this.pairings.find((row: Pairing) => row.pushKey() === remotePush.mac);
      if (target === undefined) {
        this.remotePushRoute = undefined;
        this.legionPushRequest = undefined;
        return;
      }
      this.legionPushRequest = remotePush.kind === 'legion' && remotePush.legionOp.trim().length > 0 &&
        remotePush.legionAsk.trim().length > 0 ? remotePush : undefined;
      let paneId = remotePush.paneId.trim();
      if (remotePush.kind === 'agent' && paneId.length === 0 && remotePush.threadId.startsWith('herdr:')) {
        paneId = remotePush.threadId.substring('herdr:'.length);
      }
      if (remotePush.kind === 'agent' && paneId.length > 0) {
        this.routeRemoteAgentPush(remotePush, target, paneId);
        return;
      }
      if (remotePush.kind === 'legion' && paneId.length > 0 && remotePush.computerId.trim().length > 0 &&
        remotePush.computerId !== remotePush.mac) {
        const memberHost = this.pairings.find((row: Pairing) => row.pushKey() === remotePush.computerId);
        if (memberHost !== undefined) {
          this.remotePushRoute = undefined;
          this.remotePushRoutingToken = '';
          this.homePending = false;
          this.showSettings = false;
          this.showLegionPage = false;
          const memberScope = memberHost.id === this.pairing?.id ? undefined : memberHost.id;
          this.openHerdrPane(HerdrScope.scoped(paneId, memberScope));
          return;
        }
      }
      if (remotePush.kind === 'legion') {
        if (target.id !== this.pairing?.id) {
          this.switchHost(target.id);
          return;
        }
        if (this.connState !== 'online') {
          if (this.connState !== 'connecting') this.connect();
          return;
        }
        this.remotePushRoute = undefined;
        this.homePending = false;
        this.showSettings = false;
        this.showAgents = false;
        this.showPersonal = false;
        this.showTrash = false;
        this.showWorkspace = false;
        this.showLegionPage = false;
        this.openThread = undefined;
        this.herdrOpenPaneId = '';
        const lead = LeadOpen.from(remotePush.lead);
        if (lead.threadId.length > 0) {
          this.openThreadById(lead.threadId);
        } else if (lead.pane.length > 0 && lead.computerId.length === 0) {
          this.openHerdrPane(lead.pane);
        } else {
          this.openThreadById(remotePush.threadId);
        }
        return;
      }
      if (target.id !== this.pairing?.id) {
        this.switchHost(target.id);
        return;
      }
      if (this.connState !== 'online') {
        if (this.connState !== 'connecting') this.connect();
        return;
      }
      this.remotePushRoute = undefined;
      this.openThreadById(remotePush.threadId);
      return;
    }
    if (this.connState !== 'online') {
      return;
    }
    const reply = this.notificationReply;
    if (reply !== undefined) {
      this.homePending = false;
      this.showSettings = false;
      this.showAgents = false;
      if (reply.threadId === this.personalThreadId && this.personalThreadId.length > 0) {
        this.showPersonal = true;
        this.personalPage = 'home';
        this.openThread = undefined;
      } else {
        this.openThreadById(reply.threadId);
      }
      return;
    }
    const share = this.incomingShare;
    if (share !== undefined) {
      this.homePending = false;
      if (!this.shareSheetOpen) {
        this.showSettings = false;
        this.presentShareTargets(share);
      }
      return;
    }
    const pendingShortcut = this.pendingShortcutAction;
    if (pendingShortcut === undefined) {
      return;
    }
    this.pendingShortcutAction = undefined;
    if (pendingShortcut.expired()) {
      return;
    }
    const action = pendingShortcut.action;
    this.homePending = false;
    this.showSettings = false;
    switch (action) {
      case 'newChat':
        this.newThread();
        return;
      case 'personalChat':
        this.showAgents = false;
        this.showPersonal = true;
        this.personalPage = 'home';
        this.voiceRequestToken = '';
        return;
      case 'voiceChat':
        this.showAgents = false;
        this.showPersonal = true;
        this.personalPage = 'home';
        this.voiceRequestToken = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
        return;
      case 'agents':
        this.showPersonal = false;
        this.showAgents = true;
        if (this.homeMode === 'both') {
          this.homeSide = 'herdr';
          this.herdrHomeWarmed = true;
        }
        return;
    }
  }

  /** Re-reads a blocked pane and verifies the exact prompted screen before keys are sent. */
  private herdrActionText(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private publishHerdrNotificationActionFailure(action: HerdrNotificationAction, reason: string): void {
    const title = this.herdrActionText($r('app.string.herdr_action_failed_title'), "Couldn't answer the agent");
    const body = reason.length > 0
      ? reason : this.herdrActionText($r('app.string.herdr_action_open_alma'), 'Open Alma to answer.');
    void Notifications.publishHerdrActionFailure(action.paneId, action.hostKey,
      Notifications.remoteContent(title, body));
  }

  private async performHerdrNotificationAction(action: HerdrNotificationAction): Promise<string> {
    const herdr = Dependencies.shared().getHerdr();
    if (herdr === undefined || herdr.available !== true || !herdr.herdrOnline || !herdr.live) {
      return this.herdrActionText($r('app.string.herdr_action_open_alma'), 'Open Alma to answer.');
    }
    const pane = herdr.snapshot.pane(action.paneId);
    if (pane === undefined || !pane.agentPresent) {
      return this.herdrActionText($r('app.string.herdr_action_question_changed'), 'The question changed. Open Alma to see it.');
    }
    if (action.action === 'allow' || action.action === 'deny') {
      if (pane.agentStatus !== AgentStatus.Blocked || action.screen.length === 0) {
        return this.herdrActionText($r('app.string.herdr_action_question_changed'), 'The question changed. Open Alma to see it.');
      }
      const seenKey = pane.attentionKey();
      const currentScreen = await herdr.screen(action.paneId);
      const current = herdr.snapshot.pane(action.paneId);
      if (Dependencies.shared().getHerdr() !== herdr || current === undefined ||
        current.attentionKey() !== seenKey || current.agentStatus !== AgentStatus.Blocked) {
        return this.herdrActionText($r('app.string.herdr_action_question_changed'), 'The question changed. Open Alma to see it.');
      }
      const keys = AgentNotificationPrompt.answerKeys(action.screen, currentScreen, action.action === 'allow');
      if (keys === undefined) {
        return this.herdrActionText($r('app.string.herdr_action_question_changed'), 'The question changed. Open Alma to see it.');
      }
      await herdr.sendKeys(action.paneId, keys);
      return '';
    }
    if (action.action === 'reply') {
      const text = action.text.trim();
      if (text.length === 0) return '';
      await herdr.prompt(action.paneId, text);
    }
    return '';
  }

  /** Mirrors the mobile notification action's single retry after an ordinary failure. */
  private async performHerdrNotificationActionWithRetry(action: HerdrNotificationAction): Promise<string> {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        return await this.performHerdrNotificationAction(action);
      } catch (e) {
        // A reply can have reached the computer even when its confirmation was
        // lost; repeating it could send the prompt twice.
        if (e instanceof HerdrPromptDeliveryUnknown) throw e;
        if (attempt === 0) {
          await new Promise<void>((resolve: () => void) => {
            setTimeout(() => { resolve(); }, 1000);
          });
          continue;
        }
        const reason = e instanceof Error ? e.message : String(e);
        return reason.length > 0
          ? reason : this.herdrActionText($r('app.string.herdr_action_failed'), 'Something went wrong.');
      }
    }
    return this.herdrActionText($r('app.string.herdr_action_failed'), 'Something went wrong.');
  }

  /** Opens the iOS/Android-style "Send to" destination picker. */
  private presentShareTargets(share: IncomingShare): void {
    if (this.incomingShare?.id !== share.id) {
      return;
    }
    this.shareSheetOpen = true;
  }

  /** Searchable "Send to" picker shared by the iOS and Android clients. */
  @Builder
  private shareTargetPicker() {
    if (this.incomingShare !== undefined) {
      ShareTargetPicker({
        share: this.incomingShare,
        threads: this.threads,
        personalThreadId: this.personalThreadId,
        dark: this.dark(),
        onCancel: () => {
          const share = this.incomingShare;
          this.shareSheetOpen = false;
          if (share !== undefined && this.incomingShare?.id === share.id) {
            this.incomingShare = undefined;
          }
        },
        onPick: (threadId: string) => {
          const share = this.incomingShare;
          if (share === undefined) {
            this.shareSheetOpen = false;
            return;
          }
          if (share.expired()) {
            this.shareSheetOpen = false;
            this.incomingShare = undefined;
            return;
          }
          this.removeOversizedShareFiles(share);
          if (threadId.length === 0) {
            this.createShareChat(share);
          } else {
            this.placeShareInChat(share, threadId);
          }
        }
      })
    }
  }

  /** Reports oversized Share Kit placeholders and filters them before ChatView. */
  private removeOversizedShareFiles(share: IncomingShare): void {
    const oversized = share.files.filter((file) => file.errorCode === 'share_file_too_large');
    if (oversized.length === 0) return;
    const message = resourceText(this.getUIContext().getHostContext()?.resourceManager,
      $r('app.string.share_file_too_large'), '{name} is larger than 20 MB.')
      .replace('{name}', oversized[0].filename);
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (_) {
    }
    share.files = share.files.filter((file) => file.errorCode === undefined);
  }

  /** Attaches the share to a known chat and navigates through ChatView. */
  private placeShareInChat(share: IncomingShare, threadId: string): void {
    this.shareSheetOpen = false;
    share.targetThreadId = threadId;
    this.chatShare = share;
    if (this.incomingShare?.id === share.id) {
      this.incomingShare = undefined;
    }
    this.pendingDraft = undefined;
    this.pendingRevealMessageId = '';
    if (threadId === this.personalThreadId) {
      this.showAgents = false;
      this.showPersonal = true;
      this.personalPage = 'home';
      this.openThread = undefined;
      return;
    }
    this.openThreadById(threadId);
  }

  /** Creates the share target without routing through the ordinary project picker. */
  private createShareChat(share: IncomingShare): void {
    this.shareSheetOpen = false;
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.createThread('New chat').then((thread: ThreadSummary | undefined) => {
      if (thread === undefined || this.api !== api) {
        this.connError = 'Could not create a conversation.';
        if (this.incomingShare?.id === share.id) {
          this.shareSheetOpen = false;
          this.applySystemEntries();
        }
        return;
      }
      if (share.expired()) {
        return;
      }
      this.threads = [thread].concat(this.threads);
      share.targetThreadId = thread.id;
      this.chatShare = share;
      if (this.incomingShare?.id === share.id) {
        this.incomingShare = undefined;
      }
      this.openRequestedChat(thread);
    }).catch((e: Error) => {
      this.connError = e.message;
      if (this.incomingShare?.id === share.id) {
        this.shareSheetOpen = false;
        this.applySystemEntries();
      }
    });
  }

  /** Opens a new chat whose composer starts with `text` (not sent). */
  private openCompose(text: string): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.createThread('New chat')
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined || this.api !== api) {
          return;
        }
        this.threads = [thread].concat(this.threads);
        // Set the draft before the chat mounts: ChatView reads `initialDraft`
        // when it is created, and a later write would arrive too late.
        this.openRequestedChat(thread, text);
      })
      .catch(() => {
        Logger.warn('could not open a new chat for a compose link');
      });
  }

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
   *  over the device's colour mode. Reads `themeMode` so a change in Settings
   *  repaints this screen too. */
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    const mode = this.themeMode;
    return mode === 'dark' ? true : (mode === 'light' ? false : systemDark(context));
  }
}
