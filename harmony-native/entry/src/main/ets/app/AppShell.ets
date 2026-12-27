import { common } from '@kit.AbilityKit';
import { Dependencies } from './Dependencies';
import { PairingView } from '../features/pairing/PairingView';
import { Pairing } from '../features/pairing/Pairing';
import { PairingLink } from '../features/pairing/PairingLink';
import { PairingStore } from '../features/pairing/PairingStore';
import { HostPresence } from '../core/relay/HostProbe';
import { RelayClient } from '../core/relay/RelayClient';
import { DirectClient } from '../core/networking/DirectClient';
import { HostTransport } from '../core/networking/HostTransport';
import {
  AlmaApi,
  AgentsInfo,
  AgentTaskDetail,
  ContextUsage,
  ModelInfo,
  ProviderConfig,
  ProviderModelRow,
  ProviderTestResult,
  SkillInfo,
  ThreadSummary,
  ThreadWithMessages,
  UpdateCheckResult,
  Workspace
} from '../core/networking/AlmaApi';
import { AppSettings, CodingAgent, DesktopUpdate, TrashedThread, TrashList } from '../core/settings/AppSettings';
import { ConnectionLog, LogEntry } from '../core/logging/ConnectionLog';
import { SettingsHandlers } from '../features/settings/SettingsHandlers';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';
import { ThreadGrouping, GroupableThread, WorkspaceRef, ThreadGroup, FoldedResult } from '../core/threads/ThreadGrouping';
import { ThreadSocket } from '../core/networking/ThreadSocket';
import { ChatView } from '../features/chat/ChatView';
import { SettingsView } from '../features/settings/SettingsView';
import { AgentsView } from '../features/agents/AgentsView';
import { Logger } from '../platform/Logger';
import { DeepLink } from '../platform/DeepLink';
import { CryptoProbe } from '../platform/CryptoProbe';
import { Palette, Tokens } from '../design/Tokens';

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
  @State private showSettings: boolean = false;
  @State private addingDevice: boolean = false;
  @State private pairings: Pairing[] = [];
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
  private api: AlmaApi | undefined = undefined;
  private handlersObject: SettingsHandlers | undefined = undefined;
  private appearanceUnsub: (() => void) | undefined = undefined;
  private logTimer: number = -1;

  aboutToAppear(): void {
    Dependencies.shared().start();
    // Phone-local preferences (theme, text size, terminal font/scheme/size,
    // connection log) load before the first paint so the views resolve the
    // saved appearance instead of flashing the system default.
    const context = this.getUIContext().getHostContext();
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
    });
    // Persists the connection log buffer when lines were added.
    this.logTimer = setInterval(() => {
      const ctx = this.getUIContext().getHostContext();
      if (ctx !== undefined) {
        SettingsStore.persistLogIfChanged(ctx as common.Context);
      }
    }, 5000);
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
  }

  aboutToDisappear(): void {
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
      } else if (this.showAgents) {
        AgentsView({
          info: this.agentsInfo,
          themeMode: this.themeMode,
          loadTask: (id: string) => this.loadAgentTask(id),
          onResumeTask: (id: string) => this.resumeAgentTask(id),
          onClose: () => {
            this.showAgents = false;
          }
        })
      } else if (this.addingDevice) {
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
      } else if (this.showSettings) {
        SettingsView({
          pairings: this.pairings,
          activeId: this.pairing?.id,
          connState: this.connState,
          hostLabel: this.pairing?.title() ?? '',
          providers: this.providers,
          skills: this.skills,
          models: this.models,
          settings: this.settings,
          settingsKnown: this.settingsKnown,
          update: this.update,
          handlers: this.handlers(),
          onForget: (id: string) => {
            this.forget(id);
          },
          onAddDevice: () => {
            this.addingDevice = true;
          },
          onClose: () => {
            this.showSettings = false;
          }
        })
      } else if (this.openThread !== undefined) {
        // `@Watch` on ChatView.thread reloads when another thread is opened;
        // ArkTS reuses the component instance across threads otherwise.
        ChatView({
          thread: this.openThread,
          themeMode: this.themeMode,
          api: (id: string) => this.loadThread(id),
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
          onBack: () => {
            this.openThread = undefined;
          }
        })
      } else {
        this.hostPage()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private hostPage() {
    Column() {
      // Header: the host's name and the link state.
      Row() {
        Column({ space: 2 }) {
          Text(this.pairing?.title() ?? '')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.fg())
          Text(this.connLabel())
            .fontSize(this.fs(Tokens.textCaption))
            .fontColor(this.secondary())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button(this.showArchived ? 'Chats' : 'Archived')
          .fontSize(this.fs(Tokens.textCaption))
          .height(32)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.showArchived = !this.showArchived;
            this.searchQuery = '';
            this.searchResults = [];
          })
        Button('Agents')
          .fontSize(this.fs(Tokens.textCaption))
          .height(32)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.openAgents();
          })
        Button('Settings')
          .fontSize(this.fs(Tokens.textCaption))
          .height(32)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.openSettings();
          })
        Button('+ New')
          .fontSize(this.fs(Tokens.textCaption))
          .height(32)
          .borderRadius(8)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .onClick(() => {
            this.newThread();
          })
        Button('Refresh')
          .fontSize(this.fs(Tokens.textCaption))
          .height(32)
          .borderRadius(8)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.connect();
          })
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceMd, bottom: Tokens.spaceSm })

      // Search: a plain field; an empty query shows the whole list again.
      TextInput({ placeholder: 'Search conversations…', text: this.searchQuery })
        .width('100%')
        .height(36)
        .borderRadius(10)
        .backgroundColor(this.inputColor())
        .fontColor(this.fg())
        .placeholderColor(this.secondary())
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        .onChange((value: string) => {
          this.searchQuery = value;
          this.runSearch(value);
        })

      if (this.connState === 'connecting') {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(32)
            .height(32)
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
            .onClick(() => {
              this.connect();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.visibleThreads().length === 0) {
        Column({ space: 8 }) {
          Text(this.showArchived ? 'No archived chats.' : 'No conversations yet.')
            .fontSize(this.fs(Tokens.textBody))
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.groups(), (group: ThreadGroup) => {
            ListItemGroup({ header: this.groupHeader(group) }) {
              ForEach(this.foldedRows(group), (row: GroupableThread) => {
                ListItem() {
                  this.threadRow(row)
                }
              }, (row: GroupableThread) => row.id)
              if (this.hiddenCount(group) > 0) {
                ListItem() {
                  Text(`Show all (${this.hiddenCount(group)} more)`)
                    .fontSize(this.fs(Tokens.textCaption))
                    .fontColor(this.secondary())
                    .width('100%')
                    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.revealedGroups = this.revealedGroups.concat([group.id]);
                    })
                }
              }
            }
          }, (group: ThreadGroup) => group.id)
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindContentCover(this.renameOpen, this.renameSheet(), { modalTransition: ModalTransition.DEFAULT })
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

  /** The rows of one group after folding (5 by default, or all once revealed). */
  private foldedRows(group: ThreadGroup): GroupableThread[] {
    const revealed = this.revealedGroups.indexOf(group.id) >= 0;
    return ThreadGrouping.folded(group.threads, revealed, this.openThread?.id).shown;
  }

  /** How many rows of a group are hidden behind "Show all". */
  private hiddenCount(group: ThreadGroup): number {
    const revealed = this.revealedGroups.indexOf(group.id) >= 0;
    const result = ThreadGrouping.folded(group.threads, revealed, this.openThread?.id);
    return result.hidden ?? 0;
  }

  @Builder
  private groupHeader(group: ThreadGroup) {
    Text(group.title())
      .fontSize(this.fs(Tokens.textCaption))
      .fontColor(this.secondary())
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
  }

  @Builder
  private threadRow(row: GroupableThread) {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        Text(this.titleOf(row))
          .fontSize(this.fs(Tokens.textBody))
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subtitleOf(row))
          .fontSize(this.fs(Tokens.textCaption))
          .fontColor(this.secondary())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      // Favourite toggle: the star the other clients show on a thread row.
      Button(row.isFavorited ? '★' : '☆')
        .fontSize(18)
        .width(36)
        .height(36)
        .borderRadius(18)
        .fontColor(row.isFavorited ? '#d19a66' : this.secondary())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          const thread = this.findThread(row.id);
          if (thread !== undefined) {
            this.toggleFavorite(thread);
          }
        })
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 12, bottom: 12 })
    .onClick(() => {
      const thread = this.findThread(row.id);
      if (thread !== undefined) {
        this.openThread = thread;
      }
    })
    .gesture(LongPressGesture().onAction(() => {
      const thread = this.findThread(row.id);
      if (thread !== undefined) {
        this.threadActions(thread);
      }
    }))
  }

  private connLabel(): string {
    if (this.connState === 'online') {
      return this.pairing?.link.e2e === true ? 'End-to-end encrypted' : 'Connected';
    }
    if (this.connState === 'connecting') {
      return 'Connecting…';
    }
    if (this.connState === 'offline') {
      return 'Offline';
    }
    return 'Not connected';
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
          this.api = undefined;
          this.threads = [];
          this.workspaces = [];
          this.models = [];
          this.searchQuery = '';
          this.searchResults = [];
          this.openThread = undefined;
        }
        this.pairing = row;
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
    client.connect()
      .then(async () => {
        const api = new AlmaApi(client);
        this.api = api;
        const threads = await api.threads();
        this.threads = threads;
        this.workspaces = await api.workspaces();
        this.models = await api.models();
        this.providers = await api.providers();
        this.skills = await api.skills();
        await this.loadSettings(api);
        api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
          if (update !== undefined) {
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
        Logger.info(`connected: ${threads.length} threads`);
      })
      .catch((e: Error) => {
        this.connState = 'offline';
        this.connError = e.message;
        Logger.warn(`connect failed: ${e.message}`);
      });
  }

  /** Loads `GET /api/settings` and keeps the computer's theme names for the
   *  terminal's "Same as Computer" choice. */
  private async loadSettings(api: AlmaApi): Promise<void> {
    const settings = await api.settings();
    if (settings === undefined) {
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
        return Promise.resolve(new TrashList());
      }
      return api.trashedThreads();
    };
    h.restoreThread = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.restoreTrashedThread(id).then((ok: boolean) => {
        if (ok) {
          api.threads().then((rows: ThreadSummary[]) => {
            this.threads = rows;
          }).catch(() => {
          });
        }
        return ok;
      });
    };
    h.purgeThread = (id: string) => {
      const api = this.api;
      if (api === undefined) {
        return Promise.resolve(false);
      }
      return api.purgeTrashedThread(id);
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

  /** One agent task's detail, for the Agents screen. */
  private loadAgentTask(id: string): Promise<AgentTaskDetail | undefined> {
    const api = this.api;
    if (api === undefined) {
      return Promise.resolve(undefined);
    }
    return api.agentTaskDetail(id);
  }

  /** Loads the agents list and shows the agents screen. */
  private openAgents(): void {
    const api = this.api;
    if (api === undefined) {
      return;
    }
    api.agents()
      .then((info: AgentsInfo) => {
        this.agentsInfo = info;
        this.showAgents = true;
      })
      .catch(() => {
        this.showAgents = true;
      });
  }

  /** Loads the pairing list and shows the settings screen. */
  private openSettings(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const store = new PairingStore();
    // Settings shows the host's own document and update state: ask for fresh
    // ones as the page opens (Android's `refreshSettings`/`refreshDesktopUpdate`
    // do the same on the Settings LaunchedEffect).
    const api = this.api;
    if (api !== undefined) {
      this.loadSettings(api).catch(() => {
      });
      api.desktopUpdate().then((update: DesktopUpdate | undefined) => {
        if (update !== undefined) {
          this.update = update;
        }
      }).catch(() => {
      });
    }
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
          this.api = undefined;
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
          title: 'Delete',
          action: () => {
            this.deleteThread(thread);
          }
        }
      ]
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

  /** The list's groups: projects with their threads, "No project" last. */
  private groups(): ThreadGroup[] {
    const rows = this.visibleThreads();
    const groupable: GroupableThread[] = [];
    for (const row of rows) {
      const g = new GroupableThread();
      g.id = row.id;
      g.workspaceId = row.workspaceId;
      g.isFavorited = row.isFavorited;
      g.updatedAt = row.updatedAt;
      g.createdAt = row.createdAt;
      groupable.push(g);
    }
    const refs: WorkspaceRef[] = [];
    for (const w of this.workspaces) {
      const ref = new WorkspaceRef();
      ref.id = w.id;
      ref.name = w.name;
      ref.path = w.path;
      ref.parentWorkspaceId = w.parentWorkspaceId;
      refs.push(ref);
    }
    return ThreadGrouping.groups(groupable, refs, []);
  }

  /** The thread row's title. */
  private titleOf(row: GroupableThread): string {
    const thread = this.findThread(row.id);
    if (thread === undefined) {
      return row.id;
    }
    return thread.title.length > 0 ? thread.title : 'Untitled';
  }

  /** The thread row's second line: generating, else its timestamp. */
  private subtitleOf(row: GroupableThread): string {
    const thread = this.findThread(row.id);
    if (thread === undefined) {
      return '';
    }
    return thread.isGenerating ? 'Working…' : thread.updatedAt;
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

  /** The rows to show: search results while a query is active, else all. */
  private visibleThreads(): ThreadSummary[] {
    if (this.searchQuery.trim().length > 0) {
      // Search respects the current view: the Archived page searches archived
      // chats, the main list searches active ones.
      const filtered: ThreadSummary[] = [];
      for (const row of this.searchResults) {
        if (this.showArchived ? row.isArchived() : !row.isArchived()) {
          filtered.push(row);
        }
      }
      return filtered;
    }
    // Archived chats stay off the active list, as the desktop keeps them off
    // Chats and Projects (metadata.gtdStatus == "archived"); the Archived view
    // shows exactly those instead.
    const out: ThreadSummary[] = [];
    for (const row of this.threads) {
      if (this.showArchived ? row.isArchived() : !row.isArchived()) {
        out.push(row);
      }
    }
    return out;
  }

  /** Runs a host-side search, debounced to the last keystroke. */
  private runSearch(query: string): void {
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
        if (this.searchQuery.trim() !== trimmed) {
          return;
        }
        this.searchResults = rows;
        this.searching = false;
      })
      .catch(() => {
        this.searching = false;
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

  /** A font size scaled by Settings → Appearance → Text Size (Standard is 1x). */
  private fs(size: number): number {
    return Math.round(size * SettingsStore.textSizeScale() * 10) / 10;
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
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
