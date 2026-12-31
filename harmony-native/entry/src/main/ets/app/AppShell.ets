import { common } from '@kit.AbilityKit';
import { Dependencies } from './Dependencies';
import { PairingView } from '../features/pairing/PairingView';
import { Pairing } from '../features/pairing/Pairing';
import { PairingLink } from '../features/pairing/PairingLink';
import { PairingStore } from '../features/pairing/PairingStore';
import { DeviceIdentity, DeviceHeaders } from '../features/pairing/DeviceIdentity';
import { HostPresence } from '../core/relay/HostProbe';
import { RelayClient } from '../core/relay/RelayClient';
import { DirectClient } from '../core/networking/DirectClient';
import { HostTransport } from '../core/networking/HostTransport';
import { AlmaApi, ThreadPage, ThreadSummary, ThreadWithMessages, Workspace, ModelInfo, AgentsInfo, ProviderConfig, AgentTaskDetail, SkillInfo, ContextUsage, ProviderModelRow, UploadedImage, HealthInfo, ThreadLabel, TrashedThread, ProjectThreadOrder, ProviderTestResult, UpdateCheckResult } from '../core/networking/AlmaApi';
import { ThreadGrouping, GroupableThread, WorkspaceRef } from '../core/threads/ThreadGrouping';
import { ChatListSort } from '../core/threads/ChatSort';
import { ThreadListView, BackgroundSessionsView } from '../features/threads/ThreadListView';
import { ListPrefs } from '../features/threads/ListPrefs';
import { RecentlyDeletedView } from '../features/threads/RecentlyDeletedView';
import { ThreadSocket, ThreadEvent } from '../core/networking/ThreadSocket';
import { Notifications } from '../platform/Notifications';
import { HerdrClient, HerdrEvent } from '../core/networking/HerdrClient';
import { AppSettings, CodingAgent, DesktopUpdate, Feature } from '../core/settings/AppSettings';
import { ConnectionLog } from '../core/logging/ConnectionLog';
import { SettingsHandlers } from '../features/settings/SettingsHandlers';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';
import { HandoffSocket, HandoffEvent, HandoffEventKind } from '../core/networking/HandoffSocket';
import { PendingQuestion, QuestionAnswer } from '../core/networking/HandoffQuestions';
import { PendingApproval } from '../core/networking/HandoffApprovals';
import { ChatView } from '../features/chat/ChatView';
import { SettingsView } from '../features/settings/SettingsView';
import { AgentsView } from '../features/agents/AgentsView';
import { BoardsClient } from '../core/networking/BoardsClient';
import { WorkspaceClient } from '../core/networking/WorkspaceClient';
import { TerminalNotice } from '../core/workspace/TerminalClient';
import { WorkspaceView } from '../features/workspace/WorkspaceView';
import { LeadClient } from '../core/networking/LeadClient';
import { LegionClient } from '../core/networking/LegionClient';
import { LeadOpen } from '../core/lead/LeadModels';
import { Sha256 } from '../core/relay/Sha256';
import { WindowChrome } from '../platform/WindowChrome';
import { Logger } from '../platform/Logger';
import { DeepLink } from '../platform/DeepLink';
import { CryptoProbe } from '../platform/CryptoProbe';
import { Palette, Tokens } from '../design/Tokens';
import { BotsClient } from '../core/networking/BotsClient';
import { PersonalHomeView } from '../features/personal/PersonalHomeView';
import { PersonalBot, BotRoom, PersonalOverview } from '../core/personal/PersonalModels';
import { ThreadHome, ThreadHomeBack } from '../core/threads/ThreadHome';
import { ThreadHomeFace } from '../core/threads/ThreadHomeBots';
import { VoiceUploadResult } from '../core/chat/VoiceNote';

const CHAT_SIDEBAR_WIDTH: number = 310;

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
  @State private presence: HostPresence = HostPresence.Unknown;
  @State private probing: boolean = false;
  /** 'idle' | 'connecting' | 'online' | 'offline' — the connection machine. */
  @State private connState: string = 'idle';
  @State private threads: ThreadSummary[] = [];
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
  @State private initialAgentPage: string = '';
  @State private pendingMessageId: string = '';
  private pendingLeadOpen: LeadOpen | undefined = undefined;
  @State private showPersonal: boolean = false;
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
  /** A prefilled draft for the next opened chat (a compose link), consumed once. */
  private pendingDraft: string | undefined = undefined;
  @State private showSettings: boolean = false;
  @State private addingDevice: boolean = false;
  @State private showTrash: boolean = false;
  @State private showSessions: boolean = false;
  @State private pairings: Pairing[] = [];
  /** The host's labels (`GET /api/thread-labels`), for the GTD layout. */
  @State private labels: ThreadLabel[] = [];
  /** The host's settings the list reads (`GET /api/settings`). */
  @State private projectThreadSort: string = 'recent';
  @State private projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  @State private projectOrder: string[] = [];
  /** This phone's project order, or undefined while it follows the computer. */
  @State private phoneProjectOrder: string[] | undefined = undefined;
  /** This phone's list choices, loaded from preferences before the first list. */
  private listPrefs: ListPrefs = new ListPrefs();
  @State private listPrefsLoaded: boolean = false;
  private api: AlmaApi | undefined = undefined;
  private botsClient: BotsClient | undefined = undefined;
  @State private boardsClient: BoardsClient | undefined = undefined;
  /** The workspace client (Files / Changes) for the current host. */
  private workspaceClient: WorkspaceClient | undefined = undefined;
  /** The workspace page: whether it is open, its project id and start path. */
  @State private showWorkspace: boolean = false;
  @State private showWorkspaceScreen: boolean = false;
  @State private hostHasDisplay: boolean = false;
  /** The latest terminal_created / terminal_closed for the open chat, handed
   *  to the workspace panel's Terminal tab (the shell owns the socket). */
  @State private terminalNotice: TerminalNotice = TerminalNotice.none();
  @State private workspaceTurnRevision: number = 0;
  @State private workspaceId: string = '';
  @State private workspacePath: string = '';
  @State private leadClient: LeadClient | undefined = undefined;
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
  /** A compose link's draft text waiting for the app to open a new chat. */
  private pendingComposeText: string | undefined = undefined;
  /** Pending AskUserQuestion requests and tool approvals from the handoff sockets. */
  @State private pendingQuestions: PendingQuestion[] = [];
  @State private pendingApprovals: PendingApproval[] = [];
  /** Settings › Security › "Auto-approve all tool requests". */
  @State private autoApproveToolRequests: boolean = false;
  private unsubscribeQuestions: (() => void) | undefined = undefined;
  private unsubscribeApprovals: (() => void) | undefined = undefined;
  /** Unsubscribes from the process-wide thread socket's notification feed. */
  private socketUnsubscribe: (() => void) | undefined = undefined;
  /** The threads currently generating (to notice the moment one finishes). */
  private generatingIds: string[] = [];

  aboutToAppear(): void {
    Dependencies.shared().start();
    this.back.handle = () => this.goBack();
    const context = this.getUIContext().getHostContext();
    // Phone-local preferences (theme, text size, terminal font/scheme/size,
    // connection log) load before the first paint so the views resolve the
    // saved appearance instead of flashing the system default.
    if (context !== undefined) {
      SettingsStore.load(context as common.Context).then(() => {
        this.themeMode = SettingsStore.themeMode();
        this.textSizeKey = SettingsStore.textSizeKey();
      }).catch(() => {
        Logger.warn('could not read the settings preferences');
      });
    }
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
        this.phoneProjectOrder = this.listPrefs.phoneProjectOrderFor(this.pairing?.id ?? '');
        this.listPrefsLoaded = true;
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
    const pendingCompose = DeepLink.takeCompose();
    if (pendingCompose !== undefined) {
      this.pendingComposeText = pendingCompose;
    }
    this.threadLinkUnsubscribe = DeepLink.onThreadLink((id: string) => {
      this.pendingThreadFromLink = id;
      this.applyPendingLinks();
    });
    this.composeLinkUnsubscribe = DeepLink.onComposeLink((text: string) => {
      this.pendingComposeText = text;
      this.applyPendingLinks();
    });
  }

  aboutToDisappear(): void {
    this.back.handle = undefined;
    this.deepLinkUnsubscribe?.();
    this.deepLinkUnsubscribe = undefined;
    this.threadLinkUnsubscribe?.();
    this.threadLinkUnsubscribe = undefined;
    this.composeLinkUnsubscribe?.();
    this.composeLinkUnsubscribe = undefined;
    this.socketUnsubscribe?.();
    this.socketUnsubscribe = undefined;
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
        PairingView({
          themeMode: this.themeMode,
          onPair: (link: PairingLink) => {
            this.pair(link);
          }
        })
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
            this.updateHome();
          }
        })
        .bindContentCover(this.renameOpen, this.renameSheet(), { modalTransition: ModalTransition.DEFAULT })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private detailPage() {
    Column() {
      if (this.addingDevice) {
        // The pairing page opened from Settings: it has a close button and
        // hands back once a host is paired (`PairingView.onDone`).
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
        WorkspaceView({
          workspaceId: this.workspaceId,
          startPath: this.workspacePath,
          client: this.workspaceClient,
          transport: Dependencies.shared().getTransport(),
          threadId: this.openThread?.id ?? '',
          threadTitle: this.openThread?.title ?? '',
          hostSettings: this.settings,
          themeMode: this.themeMode,
          terminalNotice: this.terminalNotice,
          turnRevision: this.workspaceTurnRevision,
          canShowScreen: this.hostHasDisplay,
          screenOpen: this.showWorkspaceScreen,
          encrypted: this.pairing?.link.e2e === true,
          back: this.workspaceBack,
          onScreen: (open: boolean) => { this.showWorkspaceScreen = open; },
          onClose: () => {
            this.showWorkspace = false;
          }
        })
      } else if (this.showTrash) {
        RecentlyDeletedView({
          loadTrash: () => this.loadTrash(),
          onRestore: (id: string) => this.restoreFromTrash(id),
          onPurge: (id: string) => this.purgeFromTrash(id),
          onClose: () => {
            this.showTrash = false;
          }
        })
      } else if (this.showSessions) {
        BackgroundSessionsView({
          threads: this.threads,
          workspaces: this.workspaces,
          themeMode: this.themeMode,
          language: this.getUIContext().getHostContext()?.resourceManager.getConfigurationSync().locale ?? 'en',
          onClose: () => { this.showSessions = false; },
          onOpen: (thread: ThreadSummary) => {
            this.showSessions = false;
            this.showPersonal = false;
            this.openThread = thread;
          },
          onThreadActions: (thread: ThreadSummary) => this.threadActions(thread),
          onToggleFavorite: (thread: ThreadSummary) => this.toggleFavorite(thread)
        })
      } else if (this.showSettings) {
        SettingsView({
          pairings: this.pairings,
          activeId: this.pairing?.id,
          onForget: (id: string) => {
            this.forget(id);
          },
          onClose: () => {
            this.closeSettings();
          },
          onAddDevice: () => {
            this.addingDevice = true;
          },
          phoneUse: this.phoneUse,
          launchPage: this.launchPage,
          homeMode: this.homeMode,
          onPhoneUse: (value: string) => this.pickPhoneUse(value),
          onLaunchPage: (value: string) => this.pickLaunchPage(value),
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
          onSetAutoApproveToolRequests: (on: boolean) => {
            this.setAutoApproveToolRequests(on);
          }
        })
      } else if (this.showPersonal) {
        PersonalHomeView({
          getClient: () => this.botsClient,
          themeMode: this.themeMode,
          connected: this.connState === 'online',
          models: this.models,
          onOpenThreadId: (id: string, title?: string) => this.openThreadId(id, title),
          onOpenThreadMessage: (id: string, messageId: string, title?: string) => this.openThreadId(id, title, messageId),
          onOpenAgentPane: (paneID: string) => this.openPersonalAgentPane(paneID),
          onClose: () => { this.showPersonal = false; }
        })
      } else if (this.showAgents) {
        Column() {
          if (this.homeMode === 'herdr') {
            Row() {
              Blank()
              this.homeButton('Settings', () => this.openSettings())
            }
            .width('100%')
            .padding({ right: 12, top: 4 })
          }
          Column() {
            AgentsView({
              info: this.agentsInfo,
              themeMode: this.themeMode,
              loadTask: (id: string) => this.loadAgentTask(id),
              onResumeTask: (id: string) => this.resumeAgentTask(id),
              herdr: Dependencies.shared().getHerdr(),
              workspaceClient: this.workspaceClient,
              transport: Dependencies.shared().getTransport(),
              terminalNotice: this.terminalNotice,
              agentBack: this.agentBack,
              showGit: Feature.shows(this.settings.hiddenFeatures, Feature.Git.id),
              showTerminal: Feature.shows(this.settings.hiddenFeatures, Feature.Terminal.id),
              showOutputs: Feature.shows(this.settings.hiddenFeatures, Feature.Outputs.id),
              initialPaneID: this.initialAgentPage,
              onPaneRoute: (paneID: string) => {
                const context = this.getUIContext().getHostContext();
                const hostID = this.pairing?.id ?? '';
                this.initialAgentPage = '';
                if (paneID.length > 0 && context !== undefined && hostID.length > 0) {
                  this.listPrefs.setLastAgentPage(context as common.Context, hostID, paneID);
                }
              },
              boardsClient: this.boardsClient,
              leadClient: this.leadClient,
              legionClient: this.legionClient,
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
        // `@Watch` on ChatView.thread reloads when another thread is opened;
        // ArkTS reuses the component instance across threads otherwise.
        ChatView({
          thread: this.openThread,
          initialMessageId: this.pendingMessageId,
          onMessageJumped: (messageId: string) => {
            if (this.pendingMessageId === messageId) {
              this.pendingMessageId = '';
            }
          },
          leadClient: this.leadClient,
          onOpenLeadTarget: (open: LeadOpen) => this.openLeadTarget(open),
          initialDraft: this.pendingDraft,
          draftHostId: this.pairing?.id ?? '',
          themeMode: this.themeMode,
          api: (id: string) => this.loadThread(id),
          onLoadEarlierPage: (threadId: string, before: string, limit: number) => this.loadThreadPage(threadId, before, limit),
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
          onUploadVoice: (data: Uint8Array, mediaType: string) => this.uploadVoice(data, mediaType),
          onLoadVoice: (src: string) => this.loadImage(src),
          onPolishDictation: (text: string) => {
            const api = this.api;
            return api === undefined ? Promise.resolve(undefined) : api.polishDictation(text);
          },
          onGenerateTts: (text: string) => {
            const api = this.api;
            return api === undefined ? Promise.resolve(undefined) : api.ttsAudio(text);
          },
          pendingQuestions: this.pendingQuestions,
          pendingApprovals: this.pendingApprovals,
          onAnswerQuestion: (requestId: string, action: string, answers: QuestionAnswer[] | undefined) => {
            this.answerQuestion(requestId, action, answers);
          },
          onAnswerApproval: (requestId: string, action: string) => {
            this.answerApproval(requestId, action);
          },
          onApproveAllTools: (request: PendingApproval) => {
            this.approveAllTools(request);
          },
          onOpenWorkspace: () => {
            this.openWorkspace();
          },
          onBack: () => this.closeChat()
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private hostPage() {
    Column() {
      this.listHeader()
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
        Stack({ alignContent: Alignment.TopStart }) {
          Column() {
            this.threadList(false, this.showArchived ? this.activeSearch : this.searchQuery,
              this.showArchived ? this.activeSearchResults : this.searchResults)
          }
          .width('100%')
          .height('100%')
          .visibility(this.showArchived ? Visibility.Hidden : Visibility.Visible)
          if (this.showArchived) {
            Column() {
              this.threadList(true, this.searchQuery, this.searchResults)
            }
            .width('100%')
            .height('100%')
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private listHeader() {
    Column({ space: 6 }) {
      Row({ space: 4 }) {
        if (this.showArchived || this.personalIsRoot()) {
          this.homeButton('‹', () => this.backFromList())
        }
        if (this.showArchived) {
          Text('Archived')
            .fontSize(this.fs(Tokens.textTitle))
            .fontColor(this.fg())
            .fontWeight(FontWeight.Medium)
            .layoutWeight(1)
        } else {
          Text(this.pairings.length > 1 ? `${this.pairing?.title() ?? ''} ▾` : (this.pairing?.title() ?? 'Alma'))
            .fontSize(this.fs(Tokens.textTitle))
            .fontColor(this.fg())
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .onClick(() => this.openSwitcher())
          if (this.homeMode === 'both' || this.hasLegacyAgents()) {
            this.homeButton(this.homeMode === 'both' ? 'herdr' : 'Agents', () => this.openAgents())
          }
          this.homeButton('Settings', () => this.openSettings())
          if (this.connState === 'online') {
            this.homeButton('+ New', () => this.newThread())
          }
        }
      }
      .width('100%')
      if (this.connState === 'online') {
        Row({ space: 4 }) {
          TextInput({ placeholder: 'Search chats', text: this.searchQuery })
            .layoutWeight(1)
            .height(36)
            .borderRadius(10)
            .backgroundColor(this.inputColor())
            .fontColor(this.fg())
            .placeholderColor(this.secondary())
            .onChange((value: string) => {
              this.searchQuery = value;
              this.searchResults = [];
              this.runSearch(value);
            })
          if (!this.showArchived) {
            this.homeButton(this.refreshingList ? 'Refreshing…' : 'Refresh', () => this.refreshList())
          }
        }
        .width('100%')
      }
    }
    .padding({ left: 20, right: 12, top: 8, bottom: 8 })
    .width('100%')
  }

  @Builder
  private homeButton(label: string, action: () => void) {
    Button(label)
      .fontSize(this.fs(Tokens.textCaption))
      .height(36)
      .padding({ left: 6, right: 6 })
      .fontColor(this.secondary())
      .backgroundColor(Color.Transparent)
      .onClick(action)
  }

  @Builder
  private threadList(archived: boolean, query: string, results: ThreadSummary[]) {
    ThreadListView({
      threads: this.threads,
      showArchivedOnly: archived,
      workspaces: this.workspaces,
      labels: this.labels,
      searchResults: results,
      searchQuery: query,
      openThreadId: this.splitHome() ? this.openThread?.id : undefined,
      projectThreadSort: this.projectThreadSort,
      projectThreadOrder: this.projectThreadOrder,
      projectOrder: this.phoneProjectOrder ?? this.projectOrder,
      phoneProjectOrder: this.phoneProjectOrder,
      initialLayout: this.listPrefs.layout,
      initialProjectsSort: this.listPrefs.projectsSort,
      initialGtdSort: this.listPrefs.gtdSort,
      initialCollapsed: this.listPrefs.collapsed,
      themeMode: this.themeMode,
      compactTitles: this.splitHome() || (this.homeWidth > 0 && this.homeWidth < 360),
      language: this.getUIContext().getHostContext()?.resourceManager.getConfigurationSync().locale ?? 'en',
      searching: this.searching && archived === this.showArchived,
      bots: this.bots,
      rooms: this.rooms,
      showBots: Feature.shows(this.settings.hiddenFeatures, Feature.Bots.id),
      personalFace: this.regularWidth() && this.personalHome && this.personalAvailable,
      personalSelected: this.showPersonal || (this.openThread !== undefined && this.openThread.id === this.personalThreadId),
      personalThreadId: this.personalThreadId,
      onFace: (face: ThreadHomeFace) => this.openFace(face),
      onOpen: (id: string) => {
        const row = this.findThread(id);
        if (row !== undefined) {
          this.homePending = false;
          this.showPersonal = false;
          this.openThread = row;
        }
      },
      onToggleFavorite: (thread: ThreadSummary) => this.toggleFavorite(thread),
      onThreadActions: (thread: ThreadSummary) => this.threadActions(thread),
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
      onProjectOrderPicked: (ids: string[] | undefined) => {
        this.phoneProjectOrder = ids;
        const context = this.getUIContext().getHostContext();
        const hostId = this.pairing?.id ?? '';
        if (context !== undefined && hostId.length > 0) {
          this.listPrefs.setPhoneProjectOrder(context as common.Context, hostId, ids);
        }
      },
      onCollapsedChanged: (ids: string[]) => {
        const context = this.getUIContext().getHostContext();
        if (context !== undefined) {
          this.listPrefs.setCollapsed(context as common.Context, ids);
        }
      },
      onOpenArchived: () => this.openArchived(),
      onOpenTrash: () => { this.showTrash = true; },
      onOpenSessions: () => { this.showSessions = true; }
    })
  }

  private hasDetail(): boolean {
    return this.addingDevice || this.showWorkspace || this.showTrash || this.showSessions || this.showSettings ||
      this.showPersonal || this.showAgents || this.openThread !== undefined;
  }

  private splitHome(): boolean {
    return this.regularWidth() && this.homeMode !== 'herdr' && !this.showAgents &&
      !this.showSettings && !this.addingDevice && !this.showTrash && !this.showSessions && !this.showWorkspace &&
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

  private closeSettings(): void {
    this.showSettings = false;
    this.updateHome();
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
    if (this.pendingThreadFromLink !== undefined || this.pendingComposeText !== undefined || this.openThread !== undefined) {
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
    if (target === 'home' && this.personalProbing) {
      return;
    }
    this.homePending = false;
    if (target === 'home' && this.personalAvailable) {
      this.showPersonal = true;
    } else if (target === 'herdr' && this.herdrAvailable === true) {
      if (this.launchPage === 'herdr') {
        this.initialAgentPage = this.listPrefs.lastAgentPageFor(pairing.id);
      }
      this.showAgents = true;
    }
  }

  private goBack(): boolean {
    if (this.pairing === undefined || this.renameOpen) {
      return false;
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
    } else if (this.showSessions) {
      this.showSessions = false;
    } else if (this.showSettings) {
      return this.settingsBack.handle?.() ?? false;
    } else if (this.openThread !== undefined) {
      this.closeChat();
    } else if (this.showAgents) {
      return this.agentBack.handle?.() ?? false;
    } else if (this.showPersonal) {
      return false;
    } else if (this.showArchived || this.personalIsRoot()) {
      this.backFromList();
    } else {
      return false;
    }
    return true;
  }

  private closeChat(): void {
    this.openThread = undefined;
    this.pendingDraft = undefined;
    this.showPersonal = this.returnToPersonal && this.homeMode !== 'herdr';
    this.showAgents = this.homeMode === 'herdr' || this.returnToAgents;
    this.returnToPersonal = false;
    this.returnToAgents = false;
  }

  private openArchived(): void {
    this.homePending = false;
    this.activeSearch = this.searchQuery;
    this.activeSearchResults = this.searchResults;
    this.showArchived = true;
    this.searchQuery = '';
    this.searchResults = [];
    this.searching = false;
    this.searchRequest++;
  }

  private backFromList(): void {
    if (this.showArchived) {
      this.showArchived = false;
      this.searchQuery = this.activeSearch;
      this.searchResults = this.activeSearchResults;
      this.searching = false;
      this.searchRequest++;
    } else if (this.personalIsRoot()) {
      this.showPersonal = true;
    }
  }

  private openSwitcher(): void {
    const sheets: SheetInfo[] = this.pairings.map((pairing: Pairing): SheetInfo => {
      const active = pairing.id === this.pairing?.id;
      return {
        title: active ? `✓ ${pairing.title()}` : pairing.title(),
        action: () => {
          if (!active) {
            this.switchHost(pairing.id);
          }
        }
      };
    });
    sheets.push({ title: 'Add a Device', action: () => this.openAddDeviceFromList() });
    this.getUIContext().showActionSheet({
      title: 'Computers',
      message: '',
      autoCancel: true,
      confirm: { value: 'Cancel', action: () => {} },
      sheets: sheets
    });
  }

  private resetHome(switched: boolean): void {
    this.connectAttempt++;
    this.showWorkspace = false;
    this.showWorkspaceScreen = false;
    this.hostHasDisplay = false;
    this.homeMode = 'alma';
    this.homePending = true;
    this.switchedHost = switched;
    this.showPersonal = false;
    this.showAgents = false;
    this.showArchived = false;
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
  }

  private probePersonal(): void {
    const client = this.botsClient;
    if (client === undefined || !this.personalHome) {
      return;
    }
    this.personalProbing = true;
    client.personal().then((overview: PersonalOverview) => {
      if (this.botsClient === client) {
        this.personalAvailable = true;
        this.personalThreadId = overview.threadId;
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

  private refreshList(): void {
    const api = this.api;
    if (api === undefined || this.refreshingList) {
      return;
    }
    this.refreshingList = true;
    api.threads().then((threads: ThreadSummary[]) => {
      if (this.api === api) {
        this.threads = threads;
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
      Dependencies.shared().disconnect();
      this.resetHome(true);
      this.api = undefined;
      this.botsClient = undefined;
      this.boardsClient = undefined;
      this.workspaceClient = undefined;
      this.threads = [];
      this.workspaces = [];
      this.labels = [];
      this.models = [];
      this.searchQuery = '';
      this.searchResults = [];
      this.openThread = undefined;
      this.pairing = p;
      this.presence = HostPresence.Unknown;
      this.connect();
      return;
    }
  }

  /** "Add a Device" in the list's switcher: the pairing page over the list. */
  private openAddDeviceFromList(): void {
    this.addingDevice = true;
  }

  private loadTrash(): Promise<TrashedThread[]> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve([]);
    }
    return api.trashedThreads();
  }

  /** Puts a chat back from Recently Deleted and puts it on the list. */
  private restoreFromTrash(id: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.restoreThread(id)
      .then((thread: ThreadSummary | undefined) => {
        if (thread === undefined) {
          return false;
        }
        this.threads = [thread].concat(this.threads);
        return true;
      })
      .catch(() => {
        Logger.warn('could not restore the thread');
        return false;
      });
  }

  /** Deletes a Recently Deleted chat for good. */
  private purgeFromTrash(id: string): Promise<boolean> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(false);
    }
    return api.purgeThread(id);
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
      return;
    }
    const store = new PairingStore();
    store.loadAll(context as common.Context)
      .then(async (rows: Pairing[]) => {
        const activeId = await store.activeId(context as common.Context);
        this.pairings = rows;
        for (const row of rows) {
          if (row.id === activeId) {
            this.pairing = row;
            this.connect();
            return;
          }
        }
        if (rows.length > 0) {
          this.pairing = rows[0];
          this.connect();
        }
      })
      .catch(() => {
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
          Dependencies.shared().disconnect();
          this.resetHome(false);
          this.api = undefined;
          this.botsClient = undefined;
          this.boardsClient = undefined;
          this.workspaceClient = undefined;
          this.leadClient = undefined;
          this.legionClient = undefined;
          this.threads = [];
          this.workspaces = [];
          this.models = [];
          this.searchQuery = '';
          this.searchResults = [];
          this.openThread = undefined;
        }
        this.pairing = row;
        this.phoneProjectOrder = this.listPrefs.phoneProjectOrderFor(row.id);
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
          this.botsClient = new BotsClient(client, device);
          this.boardsClient = new BoardsClient(client, device);
          this.workspaceClient = new WorkspaceClient(client, device);
          this.leadClient = new LeadClient(client, device);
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
          this.workspaces = workspaces;
          this.labels = labels;
          if (listSettings !== undefined) {
            this.projectThreadSort = listSettings.projectThreadSort;
            this.projectThreadOrder = listSettings.projectThreadOrder;
            this.projectOrder = listSettings.projectOrder;
          }
          this.phoneProjectOrder = this.listPrefs.phoneProjectOrderFor(this.pairing?.id ?? '');
          this.models = models;
          this.providers = providers;
          this.skills = skills;
          await this.loadSettings(api);
          if (attempt !== this.connectAttempt) {
            return;
          }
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
          this.probePersonal();
          this.refreshHomeBots();
          this.updateHome();
          this.loadAutoApprove(api);
          this.startHandoffSockets(deps, client);
          Logger.info(`connected: ${threads.length} threads`);
          this.learnHostIdentity(api);
          this.applyPendingLinks();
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

  /**
   * Local notifications from the live thread socket: a reply that finishes
   * while the user is not looking at that chat, and a turn error. Mirrors
   * Android's `PushNotifications.noteGenerating` (a reset broadcast is not a
   * finished turn, postmortem/012; a turn never seen generating announces
   * nothing). Remote push is not ported — the server accepts only ios/android
   * registrations (see PARITY.md).
   */
  private watchNotifications(socket: ThreadSocket | undefined): void {
    if (socket === undefined || this.socketUnsubscribe !== undefined) {
      return;
    }
    this.socketUnsubscribe = socket.onEvent((event: ThreadEvent) => {
      if (event.type === 'bot_state_changed' || event.type === 'room_state_changed') {
        this.refreshHomeBots();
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
      if (threadId === undefined) {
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
          const reason = event.raw['reason'];
          if (typeof reason === 'string' && reason as string === 'reset') {
            return;
          }
          if (this.showWorkspace && this.openThread?.id === threadId) {
            this.workspaceTurnRevision += 1;
          }
          this.notifyReply(threadId);
        }
        return;
      }
      if (event.type === 'generation_error') {
        const thread = this.findThread(threadId);
        const title = thread !== undefined ? thread.title : '';
        Notifications.publish('reply', threadId, Notifications.replyContent(title, 'The turn failed.'));
      }
    });
  }

  /** The reply finished: a notification unless the chat is on screen. */
  private notifyReply(threadId: string): void {
    if (this.openThread?.id === threadId) {
      return;
    }
    const thread = this.findThread(threadId);
    const title = thread !== undefined ? thread.title : '';
    Notifications.publish('reply', threadId, Notifications.replyContent(title, ''));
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
            this.retireSuperseded(context as common.Context, pairing);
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
      return;
    }
    if (event.kind === HandoffEventKind.Resolved) {
      this.pendingApprovals = this.pendingApprovals.filter((a: PendingApproval) => a.requestId !== event.requestId);
    }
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
        return Promise.resolve([]);
      }
      return api.trashedThreads();
    };
    h.restoreThread = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.restoreThread(id).then((thread: ThreadSummary | undefined) => {
        if (thread !== undefined) {
          this.threads = [thread].concat(this.threads);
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
      return api.purgeThread(id);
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

  private uploadVoice(data: Uint8Array, mediaType: string): Promise<VoiceUploadResult> {
    const api = this.api;
    if (api === undefined) {
      const result = new VoiceUploadResult();
      result.error = 'Not connected to your computer.';
      return Promise.resolve(result);
    }
    return api.uploadVoiceNote(data, mediaType);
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
    deps.setHerdr(herdr);
    herdr.onEvent((event: HerdrEvent) => {
      if (deps.getHerdr() !== herdr) {
        return;
      }
      this.herdrAvailable = herdr.available;
      this.herdrOnline = herdr.herdrOnline;
    });
    herdr.start().then(() => {
      if (deps.getHerdr() !== herdr) {
        herdr.close();
        return;
      }
      this.herdrAvailable = herdr.available;
      this.herdrOnline = herdr.herdrOnline;
      this.updateHome();
      if (herdr.available === false) {
        this.loadLegacyAgents();
      }
      this.applyPendingLinks();
    }).catch(() => {
      Logger.warn('herdr start failed');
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
  private openThreadId(id: string, title?: string, messageId: string = ''): void {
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
    this.pendingMessageId = messageId;
    this.openThread = thread;
    this.showPersonal = false;
  }

  private openPersonalAgentPane(paneID: string): void {
    if (paneID.length === 0) {
      return;
    }
    this.returnToPersonal = true;
    this.initialAgentPage = paneID;
    this.showPersonal = false;
    this.showAgents = true;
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
    const store = new PairingStore();
    store.forget(context as common.Context, id)
      .then(() => {
        this.pairings = this.pairings.filter((p: Pairing) => p.id !== id);
        if (this.pairing?.id === id) {
          Dependencies.shared().disconnect();
          this.resetHome(false);
          this.api = undefined;
          this.botsClient = undefined;
          this.boardsClient = undefined;
          this.workspaceClient = undefined;
          this.leadClient = undefined;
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
            this.setArchived(thread, !thread.isArchived());
          }
        },
        {
          title: 'Set Status',
          action: () => {
            this.chooseGtdStatus(thread);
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
    if (api === undefined) {
      return;
    }
    api.setThreadGtdStatus(thread.id, status)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ThreadSummary[] = [];
        for (const row of this.threads) {
          if (row.id === thread.id) {
            const copy = row.copy();
            copy.gtdStatus = status;
            updated.push(copy);
          } else {
            updated.push(row);
          }
        }
        this.threads = updated;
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
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.setThreadArchived(thread.id, archived)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ThreadSummary[] = [];
        for (const row of this.threads) {
          if (row.id === thread.id) {
            const copy = new ThreadSummary();
            copy.id = row.id;
            copy.title = row.title;
            copy.isGenerating = row.isGenerating;
            copy.isFavorited = row.isFavorited;
            copy.workspaceId = row.workspaceId;
            copy.updatedAt = row.updatedAt;
            copy.createdAt = row.createdAt;
            copy.model = row.model;
            copy.gtdStatus = archived ? 'archived' : 'inbox';
            updated.push(copy);
          } else {
            updated.push(row);
          }
        }
        this.threads = updated;
        if (archived && this.openThread?.id === thread.id) {
          this.openThread = undefined;
        }
      })
      .catch(() => {
        Logger.warn('could not archive the thread');
      });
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
        if (this.openThread?.id === thread.id) {
          this.openThread = undefined;
        }
      })
      .catch(() => {
        Logger.warn('could not delete the thread');
      });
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
    if (this.openThread?.id === thread.id) {
      return;
    }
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
    const api = this.api;
    if (api === undefined) {
      return;
    }
    const next = !thread.isFavorited;
    api.setThreadFavorited(thread.id, next)
      .then((ok: boolean) => {
        if (!ok) {
          return;
        }
        const updated: ThreadSummary[] = [];
        for (const row of this.threads) {
          if (row.id === thread.id) {
            const copy = new ThreadSummary();
            copy.id = row.id;
            copy.title = row.title;
            copy.isGenerating = row.isGenerating;
            copy.isFavorited = next;
            copy.workspaceId = row.workspaceId;
            copy.updatedAt = row.updatedAt;
            copy.createdAt = row.createdAt;
            copy.model = row.model;
            updated.push(copy);
          } else {
            updated.push(row);
          }
        }
        this.threads = updated;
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

  private loadThreadPage(id: string, before: string, limit: number): Promise<ThreadPage | undefined> {
    const api = this.api;
    if (api === undefined) { return Promise.resolve(undefined); }
    return api.threadPage(id, before, limit);
  }

  /**
   * Opens the open chat's project workspace (Files / Changes). A chat with no
   * project has none; the view says so rather than showing an empty page.
   */
  private openWorkspace(): void {
    const thread = this.openThread;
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
    this.showWorkspaceScreen = false;
    this.showWorkspace = true;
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
   * `alma://thread/<id>` opens that conversation; `alma://compose?text=…`
   * opens a new chat with the text prefilled in the composer (never sent by
   * itself). Both wait until the host is online, then consume once.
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
    const compose = this.pendingComposeText;
    if (compose !== undefined) {
      this.homePending = false;
      this.pendingComposeText = undefined;
      this.openCompose(compose);
    }
    const leadOpen = this.pendingLeadOpen;
    if (leadOpen !== undefined) {
      if (leadOpen.pane.length > 0 && this.herdrAvailable === undefined) {
        return;
      }
      this.pendingLeadOpen = undefined;
      this.openLeadTarget(leadOpen);
    }
  }

  /** Opens a Lead conversation on this phone or a paired computer. */
  private openLeadTarget(open: LeadOpen): void {
    const computerId = open.computerId;
    if (computerId.length > 0) {
      const target = this.pairings.find((row: Pairing) => this.pairingPushKey(row) === computerId);
      if (target === undefined) {
        const label = open.computer.length > 0 ? open.computer : computerId;
        this.getUIContext().showAlertDialog({
          title: 'Could not open this conversation',
          message: `Pair ${label} with this phone to open it.`,
          autoCancel: true,
          confirm: { value: 'OK', action: () => {} }
        });
        return;
      }
      if (target.id !== this.pairing?.id) {
        this.pendingLeadOpen = open;
        this.switchHost(target.id);
        return;
      }
    }
    if (open.pane.length > 0) {
      if (this.herdrAvailable === undefined) {
        this.pendingLeadOpen = open;
        return;
      }
      if (this.herdrAvailable === false) {
        this.showLeadOpenError(open.computer.length > 0 ? open.computer : 'this computer');
        return;
      }
      this.homePending = false;
      this.pendingMessageId = '';
      this.openThread = undefined;
      this.showPersonal = false;
      this.showAgents = true;
      this.returnToPersonal = false;
      this.returnToAgents = false;
      this.initialAgentPage = open.pane;
      return;
    }
    if (open.threadId.length > 0) {
      this.openThreadById(open.threadId);
    }
  }

  private showLeadOpenError(computer: string): void {
    this.getUIContext().showAlertDialog({
      title: 'Could not open this conversation',
      message: `Herdr is not available on ${computer}.`,
      autoCancel: true,
      confirm: { value: 'OK', action: () => {} }
    });
  }

  private pairingPushKey(pairing: Pairing): string {
    if (!pairing.link.e2e || pairing.link.code.length === 0) {
      return '';
    }
    return Sha256.hexOf(pairing.link.code.trim()).substring(0, 16);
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
