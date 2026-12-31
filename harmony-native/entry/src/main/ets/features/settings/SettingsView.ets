import { i18n } from '@kit.LocalizationKit';
import { common } from '@kit.AbilityKit';
import { Pairing } from '../pairing/Pairing';
import { ProvidersPage, ProviderDetailPage } from './ProvidersPages';
import { AppearanceTextSizePicker, AppearanceThemePicker } from './AppearanceControls';
import { BackgroundModelPage, CodingAgentsPage, FeaturesPage, RecentlyDeletedPage, SkillsPage } from './SettingsSubPages';
import { ConnectionLogPage } from './ConnectionLogPage';
import { TerminalFontPage, TerminalSchemePage, TerminalTextSizeRow } from './TerminalPages';
import { SettingsHandlers } from './SettingsHandlers';
import { SettingsStore } from './SettingsStore';
import {
  SettingsRow,
  SettingsSectionFooter,
  SettingsSectionHeader,
  SettingsStyle,
  SettingsToggleRow,
  systemDark
} from './SettingsTheme';
import { AppSettings, BackgroundModelInfo, BackgroundModelKind, DesktopUpdate, Feature, ModelLike } from '../../core/settings/AppSettings';
import { TerminalFont, TerminalSchemeStore } from '../../design/TerminalPrefs';
import { ModelInfo, ProviderConfig, SkillInfo } from '../../core/networking/AlmaApi';
import { ConnectionLog } from '../../core/logging/ConnectionLog';
import { StatusColors, Tokens } from '../../design/Tokens';
import { SpeechPrefs } from '../../platform/Speech';
import { ThreadHome, ThreadHomeBack } from '../../core/threads/ThreadHome';

/**
 * The Settings navigation stack, as the other clients name their pages
 * (Android's `SettingsPage`: "terminal.font", "connection.log" ...). The root
 * shows the grouped list; a pushed page replaces it and Back pops to the root.
 */
export class SettingsPage {
  static readonly ROOT: string = '';
  static readonly FONT: string = 'terminal.font';
  static readonly SCHEME: string = 'terminal.scheme';
  static readonly LOG: string = 'connection.log';
  static readonly FEATURES: string = 'features';
  static readonly AGENTS: string = 'coding.agents';
  static readonly SKILLS: string = 'skills';
  static readonly PROVIDERS: string = 'providers';
  static readonly PROVIDER_DETAIL: string = 'provider.';
  static readonly TRASH: string = 'trash';
  static readonly MODEL_TOOL: string = 'model.tool';
  static readonly MODEL_TRANSLATION: string = 'model.translation';

  static model(kind: BackgroundModelKind): string {
    return kind === BackgroundModelKind.Tool ? SettingsPage.MODEL_TOOL : SettingsPage.MODEL_TRANSLATION;
  }

  static modelKind(path: string): BackgroundModelKind {
    return path === SettingsPage.MODEL_TRANSLATION ? BackgroundModelKind.Translation : BackgroundModelKind.Tool;
  }
}

/**
 * Settings: the categorized list from iOS's `SettingsView.swift` and
 * Android's `SettingsView.kt`, plus its pushed pages (Providers, Skills,
 * Coding Agents, Terminal Font / Color Scheme, Features to Show, Connection
 * log, Recently Deleted, background models).
 *
 * The phone's own choices (theme, Text Size, terminal font/scheme/size) are
 * stored locally via `SettingsStore`; everything about the computer (host
 * theme, hidden features, background models, providers, skills, agents) is
 * read and written through the shell's `SettingsHandlers`.
 */
@Component
export struct SettingsView {
  /** Every pairing this phone holds. */
  pairings: Pairing[] = [];
  /** The one currently in use, if any. */
  activeId: string | undefined = undefined;
  onForget: ((id: string) => void) | undefined = undefined;
  onSelectDevice: ((id: string) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  /** Opens the pairing page to add another host. */
  onAddDevice: (() => void) | undefined = undefined;
  @Prop phoneUse: string = 'computer';
  @Prop launchPage: string = 'home';
  @Prop homeMode: string = 'alma';
  onPhoneUse: ((value: string) => void) | undefined = undefined;
  onLaunchPage: ((value: string) => void) | undefined = undefined;
  back: ThreadHomeBack | undefined = undefined;
  /** The current connection: 'online' | 'connecting' | 'offline' | 'idle'. */
  connState: string = 'idle';
  /** The host the active pairing dials. */
  hostLabel: string = '';
  /** The AI providers configured on the host. */
  providers: ProviderConfig[] = [];
  /** The skills the host has loaded. */
  skills: SkillInfo[] = [];
  /** The models the host offers (`GET /api/models`). */
  models: ModelInfo[] = [];
  /** The host's settings document (`GET /api/settings`). */
  @Prop @Watch('onSettingsChanged') settings: AppSettings = new AppSettings();
  /** Whether `settings` was actually loaded from the host. */
  @Prop settingsKnown: boolean = false;
  /** The computer's update state, when known. */
  @Prop update: DesktopUpdate | undefined = undefined;
  /** Everything the pages ask the shell to do. */
  handlers: SettingsHandlers = new SettingsHandlers();
  /** Settings › Security › "Auto-approve all tool requests" on the host. */
  autoApproveToolRequests: boolean = false;
  onSetAutoApproveToolRequests: ((on: boolean) => void) | undefined = undefined;

  /** The pushed page path (SettingsPage.*), or '' for the root. */
  @State private path: string = SettingsPage.ROOT;
  /** The provider whose detail page is open. */
  @State private openProviderId: string = '';
  /** Host theme (general.theme) shown while the PUT is in flight. */
  @State private hostTheme: string = 'system';
  /** Local theme (appearance) and text size. */
  @State private themeMode: string = 'system';
  @State private textSizeKey: string = 'standard';
  /** Local terminal preference revision, to re-read the pickers. */
  @State private terminalRevision: number = 0;
  /** The selected colour scheme's Settings-row title. */
  @State private schemeTitle: string = 'Same as Computer';
  @State private fontTitle: string = 'JetBrains Mono';

  // --- forget confirmation dialog state --------------------------------
  @State private forgetTarget: Pairing | undefined = undefined;
  @State private zh: boolean = false;
  /** Voice prefs, mirrored for the Settings toggles. */
  @State private readReplies: boolean = SpeechPrefs.readReplies;
  @State private phoneVoiceFirst: boolean = SpeechPrefs.phoneFirst;
  @State private dictationEnabled: boolean = SpeechPrefs.dictationEnabled;

  private appearanceUnsub: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    if (this.back !== undefined) {
      this.back.handle = () => {
        this.goBack();
        return true;
      };
    }
    this.themeMode = SettingsStore.themeMode();
    this.textSizeKey = SettingsStore.textSizeKey();
    this.hostTheme = this.settingsKnown ? this.settings.theme : 'system';
    this.refreshTerminalTitles();
    this.appearanceUnsub = SettingsStore.onChange(() => {
      this.themeMode = SettingsStore.themeMode();
      this.textSizeKey = SettingsStore.textSizeKey();
      this.refreshTerminalTitles();
    });
  }

  aboutToDisappear(): void {
    if (this.back !== undefined) {
      this.back.handle = undefined;
    }
    this.appearanceUnsub?.();
    this.appearanceUnsub = undefined;
  }

  private goBack(): void {
    if (this.path === SettingsPage.ROOT) {
      this.onClose?.();
    } else if (this.path.startsWith(SettingsPage.PROVIDER_DETAIL)) {
      this.path = SettingsPage.PROVIDERS;
    } else {
      this.refreshTerminalTitles();
      this.terminalRevision++;
      this.path = SettingsPage.ROOT;
    }
  }

  private pickHomeOption(use: boolean): void {
    const choices = use ? ThreadHome.useChoices() : (this.homeMode === 'both' ? ['home', 'chats', 'herdr'] : ['home', 'chats']);
    const selected = use ? this.phoneUse : this.launchPage;
    const items: SheetInfo[] = choices.map((value: string): SheetInfo => {
      const title = use ? ThreadHome.useTitle(value) : ThreadHome.launchTitle(value);
      return {
        title: value === selected ? `✓ ${title}` : title,
        action: () => {
          if (use) {
            this.onPhoneUse?.(value);
          } else {
            this.onLaunchPage?.(value);
          }
        }
      };
    });
    this.getUIContext().showActionSheet({
      title: use ? 'Use' : 'Open at Launch',
      message: '',
      autoCancel: true,
      confirm: { value: 'Cancel', action: () => {} },
      sheets: items
    });
  }

  /** The shell loaded or saved the settings document: keep the host-theme row
   *  in step with it. */
  onSettingsChanged(): void {
    if (this.settingsKnown) {
      this.hostTheme = this.settings.theme;
    }
  }

  /** Re-read the local terminal picks after a push changed them. */
  private refreshTerminalTitles(): void {
    const choice = SettingsStore.terminalSchemeChoice();
    this.schemeTitle = TerminalSchemeStore.title(choice);
    this.fontTitle = TerminalFont.title(SettingsStore.terminalFontKey());
  }

  build() {
    Column() {
      if (this.path === SettingsPage.FONT) {
        TerminalFontPage({
          revision: this.terminalRevision,
          onBack: () => {
            this.refreshTerminalTitles();
            this.terminalRevision++;
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.SCHEME) {
        TerminalSchemePage({
          revision: this.terminalRevision,
          onBack: () => {
            this.refreshTerminalTitles();
            this.terminalRevision++;
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.LOG) {
        ConnectionLogPage({
          dark: this.dark(),
          header: this.logHeader(),
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.FEATURES) {
        FeaturesPage({
          dark: this.dark(),
          handlers: this.handlers,
          initial: this.settings,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.AGENTS) {
        CodingAgentsPage({
          dark: this.dark(),
          handlers: this.handlers,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.SKILLS) {
        SkillsPage({
          dark: this.dark(),
          handlers: this.handlers,
          initialSettings: this.settings,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.PROVIDERS) {
        ProvidersPage({
          dark: this.dark(),
          handlers: this.handlers,
          initial: this.providers,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          },
          onOpenProvider: (provider: ProviderConfig) => {
            this.openProviderId = provider.id;
            this.path = SettingsPage.PROVIDER_DETAIL + provider.id;
          }
        })
      } else if (this.path.startsWith(SettingsPage.PROVIDER_DETAIL)) {
        ProviderDetailPage({
          dark: this.dark(),
          provider: this.providerById(this.openProviderId),
          handlers: this.handlers,
          onBack: () => {
            this.path = SettingsPage.PROVIDERS;
          },
          onDeleted: () => {
            this.openProviderId = '';
          }
        })
      } else if (this.path === SettingsPage.TRASH) {
        RecentlyDeletedPage({
          dark: this.dark(),
          handlers: this.handlers,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.MODEL_TOOL || this.path === SettingsPage.MODEL_TRANSLATION) {
        BackgroundModelPage({
          dark: this.dark(),
          kind: SettingsPage.modelKind(this.path),
          models: this.models,
          handlers: this.handlers,
          initialSettings: this.settings,
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else {
        this.rootPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark()))
    .borderRadius({ topLeft: SettingsStyle.CARD_RADIUS, topRight: SettingsStyle.CARD_RADIUS })
    .clip(true)
  }

  // ------------------------------------------------------------------ root

  @Builder
  private rootPage() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Row() {
          Blank().width(64)
          Blank().layoutWeight(1)
          Button(this.zh ? '完成' : 'Done')
            .fontSize(SettingsStyle.text(Tokens.textBody + 1))
            .fontWeight(FontWeight.Medium)
            .fontColor(SettingsStyle.fg(this.dark()))
            .backgroundColor(SettingsStyle.cell(this.dark()))
            .height(42)
            .padding({ left: 20, right: 20 })
            .borderRadius(22)
            .onClick(() => {
              this.onClose?.();
            })
        }
        .width('100%')
        .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd })
        Text(this.zh ? '设置' : 'Settings')
          .fontSize(SettingsStyle.text(Tokens.textHeadline + 1))
          .fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.fg(this.dark()))
      }
      .width('100%')
      .height(58)
      .padding({ top: 18, bottom: 15 })

      List() {
        // --- Your devices / Your Device --------------------------------
        ListItemGroup({ header: this.header(this.zh ? '你的设备' : (this.pairings.length > 1 ? 'Your Devices' : 'Your Device')) }) {
          ForEach(this.pairings, (pairing: Pairing) => {
            ListItem() {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.display'))
                  .fontSize(21)
                  .fontColor([SettingsStyle.secondary(this.dark())])
                  .width(24)
                  .height(24)
                Column({ space: 2 }) {
                  Text(pairing.title())
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.fg(this.dark()))
                    .maxLines(1)
                  if (pairing.id === this.activeId) {
                    Row({ space: 5 }) {
                      Circle()
                        .width(7)
                        .height(7)
                        .fill(this.connColor())
                      Text(this.connLabel())
                        .fontSize(SettingsStyle.text(Tokens.textCaption))
                        .fontColor(SettingsStyle.secondary(this.dark()))
                        .maxLines(1)
                    }
                    .alignItems(VerticalAlign.Center)
                  } else {
                    Text(this.pairedLabel(pairing))
                      .fontSize(SettingsStyle.text(Tokens.textCaption))
                      .fontColor(SettingsStyle.secondary(this.dark()))
                      .maxLines(1)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (pairing.id === this.activeId) {
                  Text('✓')
                    .fontSize(SettingsStyle.text(20))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(SettingsStyle.fg(this.dark()))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            }
            .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
            .borderRadius({
              topLeft: this.isFirstPairing(pairing) ? SettingsStyle.CARD_RADIUS : 0,
              topRight: this.isFirstPairing(pairing) ? SettingsStyle.CARD_RADIUS : 0,
              bottomLeft: 0,
              bottomRight: 0
            })
            .swipeAction({
              end: {
                builder: () => {
                  this.forgetSwipeAction(pairing);
                }
              }
            })
            .onClick(() => {
              if (pairing.id !== this.activeId) {
                this.onSelectDevice?.(pairing.id);
              }
            })
          }, (pairing: Pairing) => pairing.id)
          ListItem() {
            Row({ space: 8 }) {
              Text(this.zh ? '+ 添加设备' : '+ Add a Device')
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.accent(this.dark()))
              Blank()
            }
            .width('100%')
            .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
            .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .onClick(() => {
              this.onAddDevice?.();
            })
          }
          .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .borderRadius({
            topLeft: this.pairings.length === 0 ? SettingsStyle.CARD_RADIUS : 0,
            topRight: this.pairings.length === 0 ? SettingsStyle.CARD_RADIUS : 0,
            bottomLeft: SettingsStyle.CARD_RADIUS,
            bottomRight: SettingsStyle.CARD_RADIUS
          })
        }
        // Device rows have an icon column, so their rule starts below the
        // title column just like Android's SettingsGrid.iconRowRuleInset.
        .divider({
          strokeWidth: 0.5,
          color: SettingsStyle.border(this.dark()),
          startMargin: SettingsStyle.PAGE_PAD_X + 56,
          endMargin: SettingsStyle.PAGE_PAD_X * 2
        })
        if (this.pairings.length > 1) {
          ListItem() {
            SettingsSectionFooter({
              text: this.zh ? 'Alma 一次只显示一台设备。所有设备的通知都会送达，点通知会打开对应的设备。' : 'Alma shows one device at a time; notifications arrive from all of them; tapping one opens its device.',
              dark: this.dark()
            })
          }
        }

        // --- Connection -------------------------------------------------
        if (this.activeId !== undefined) {
          ListItemGroup({ header: this.header(this.pairings.length > 1 ? this.hostLabel : (this.zh ? '连接' : 'Connection')) }) {
            ListItem() {
              this.labelled(this.zh ? '主机' : 'Host', this.hostLabel)
            }
            .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
            .borderRadius({ topLeft: SettingsStyle.CARD_RADIUS, topRight: SettingsStyle.CARD_RADIUS, bottomLeft: 0, bottomRight: 0 })
            ListItem() {
              this.labelled(this.zh ? '加密' : 'Encryption', this.e2e() ? (this.zh ? '端到端' : 'End-to-end') : (this.zh ? '仅传输' : 'Transport only'))
            }
            .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
            ListItem() {
              this.labelled(this.zh ? '配对时间' : 'Paired', this.pairedDate())
            }
            .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
            if (this.update !== undefined && this.update.current !== undefined) {
              ListItem() {
                this.labelled(this.zh ? '电脑上的 Alma' : 'Alma on the Computer', this.update.current ?? '', true)
              }
              .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            }
            if (this.update !== undefined && this.update.ready()) {
              ListItem() {
                Row() {
                  Text(this.zh ? '重新启动以更新' : 'Restart to Update')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.accent(this.dark()))
                  Blank()
                  Text(this.update.version ?? '')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.secondary(this.dark()))
                }
                .width('100%')
                .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
                .onClick(() => {
                  this.installUpdate();
                })
              }
              .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            } else if (this.update !== undefined && this.update.available()) {
              ListItem() {
                Row() {
                  Text(this.zh ? '下载更新' : 'Download Update')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.accent(this.dark()))
                  Blank()
                  Text(this.update.version ?? '')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.secondary(this.dark()))
                }
                .width('100%')
                .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
                .onClick(() => {
                  this.downloadUpdate();
                })
              }
              .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            } else if (this.update !== undefined && this.update.downloading()) {
              ListItem() {
                Row() {
                  Text(this.zh ? '正在下载更新' : 'Downloading Update')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.fg(this.dark()))
                  Blank()
                  Text(this.update.percent !== undefined ? `${Math.floor(this.update.percent ?? 0)}%` : '')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.secondary(this.dark()))
                }
                .width('100%')
                .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              }
              .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            } else if (this.update !== undefined && this.update.canCheck()) {
              ListItem() {
                Row() {
                  Text(this.zh ? '检查更新' : 'Check for Updates')
                    .fontSize(SettingsStyle.text(Tokens.textBody))
                    .fontColor(SettingsStyle.accent(this.dark()))
                  Blank()
                  if (this.update.checking()) {
                    LoadingProgress()
                      .width(16)
                      .height(16)
                  } else if (this.update.upToDate()) {
                    Text(this.zh ? '已是最新版本' : 'Up to date')
                      .fontSize(SettingsStyle.text(Tokens.textBody))
                      .fontColor(SettingsStyle.secondary(this.dark()))
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
                .onClick(() => {
                  this.checkUpdate();
                })
              }
              .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            }
            ListItem() {
              Row() {
                Text(this.zh ? '忘记此设备' : 'Forget This Device')
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.danger(this.dark()))
              }
              .width('100%')
              .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .onClick(() => {
                const active = this.activePairing();
                if (active !== undefined) {
                  this.confirmForget(active);
                }
              })
            }
            .margin({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
            .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: SettingsStyle.CARD_RADIUS, bottomRight: SettingsStyle.CARD_RADIUS })
          }
          .divider({
            strokeWidth: 0.5,
            color: SettingsStyle.border(this.dark()),
            startMargin: SettingsStyle.PAGE_PAD_X * 2,
            endMargin: SettingsStyle.PAGE_PAD_X * 2
          })
        }

        ListItemGroup({ header: this.header('') }) {
          ListItem() {
            SettingsRow({
              title: 'Use',
              value: ThreadHome.useTitle(this.phoneUse),
              dark: this.dark(),
              onTap: () => this.pickHomeOption(true)
            })
          }
          if (this.homeMode !== 'herdr') {
            ListItem() {
              SettingsRow({
                title: 'Open at Launch',
                value: ThreadHome.launchTitle(this.homeMode === 'alma' && this.launchPage === 'herdr' ? 'home' : this.launchPage),
                dark: this.dark(),
                onTap: () => this.pickHomeOption(false)
              })
            }
          }
        }

        // --- Features to Show / Providers / Coding Agents / Tool Model ---
        ListItemGroup({ header: this.header('') }) {
          ListItem() {
            SettingsRow({
              title: 'Features to Show',
              value: this.settingsKnown ? Feature.summary(this.settings.hiddenFeatures) : '',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.FEATURES;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: 'Providers',
              value: `${this.models.length} models`,
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.PROVIDERS;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: 'Coding Agents',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.AGENTS;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: BackgroundModelInfo.of(BackgroundModelKind.Tool).title,
              value: BackgroundModelInfo.value(BackgroundModelKind.Tool, this.settings, this.modelLikes()),
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.MODEL_TOOL;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: 'Skills',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.SKILLS;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: 'Recently Deleted',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.TRASH;
              }
            })
          }
        }

        // --- Appearance ------------------------------------------------
        ListItemGroup({ header: this.header('Appearance') }) {
          ListItem() {
            AppearanceThemePicker({
              dark: this.dark(),
              mode: this.themeMode,
              onPick: (mode: string) => {
                this.pickTheme(mode);
              }
            })
          }
          ListItem() {
            Column({ space: 4 }) {
              Text('Text Size')
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.fg(this.dark()))
                .width('100%')
              AppearanceTextSizePicker({
                dark: this.dark(),
                selected: this.textSizeKey,
                onPick: (key: string) => {
                  this.pickTextSize(key);
                }
              })
            }
          }
          ListItem() {
            SettingsRow({
              title: 'Theme on Computer',
              subtitle: 'The host\'s own general.theme (system, light or dark)',
              value: HostThemeTitle.of(this.hostTheme),
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                const next = HostThemeTitle.next(this.hostTheme);
                this.pickHostTheme(next);
              }
            })
          }
        }

        // --- Terminal --------------------------------------------------
        ListItemGroup({ header: this.header('Terminal') }) {
          ListItem() {
            SettingsRow({
              title: 'Font',
              value: this.fontTitle,
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.FONT;
              }
            })
          }
          ListItem() {
            SettingsRow({
              title: 'Color scheme',
              value: this.schemeTitle,
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.SCHEME;
              }
            })
          }
          ListItem() {
            TerminalTextSizeRow({
              dark: this.dark()
            })
          }
        }
        ListItem() {
          SettingsSectionFooter({
            text: 'Type a whole line on the phone and send it with Return, for slow connections. Off, every key goes to the computer as you press it, for programs like vim.',
            dark: this.dark()
          })
        }

        // --- About -----------------------------------------------------
        ListItemGroup({ header: this.header('About') }) {
          ListItem() {
            this.labelled('Version', AppVersion.display())
          }
          ListItem() {
            SettingsRow({
              title: 'Connection log',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.LOG;
              }
            })
          }
        }

        // --- Voice -------------------------------------------------------
        ListItemGroup({ header: this.header('Voice') }) {
          ListItem() {
            SettingsToggleRow({
              title: "Read Alma's replies aloud",
              subtitle: 'When a turn finishes, read the reply out loud (Core Speech Kit).',
              checked: this.readReplies,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.readReplies = on;
                SpeechPrefs.readReplies = on;
              }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: this.zh ? '用手机自带的声音朗读' : "Read with the phone's voice",
              subtitle: this.zh ? '优先使用手机语音朗读。' : 'Use this device’s voice before the computer’s voice.',
              checked: this.phoneVoiceFirst,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.phoneVoiceFirst = on;
                SpeechPrefs.phoneFirst = on;
              }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: 'Dictation',
              subtitle: 'The composer microphone button fills the box with what you say.',
              checked: this.dictationEnabled,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.dictationEnabled = on;
                SpeechPrefs.dictationEnabled = on;
              }
            })
          }
        }
        ListItem() {
          SettingsSectionFooter({
            text: "On, her reply to each message you send is read out. Her speaker reads any reply.",
            dark: this.dark()
          })
        }
        // --- Security ----------------------------------------------------
        ListItemGroup({ header: this.header('Security') }) {
          ListItem() {
            SettingsToggleRow({
              title: 'Auto-approve all tool requests',
              subtitle: 'Run every tool without asking from now on (host setting).',
              checked: this.autoApproveToolRequests,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.onSetAutoApproveToolRequests?.(on);
              }
            })
          }
        }

        // --- About footer ----------------------------------------------
        ListItem() {
          Text('Alma for HarmonyOS')
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark()))
            .width('100%')
            .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: Tokens.spaceMd, bottom: Tokens.spaceMd })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      // ListItem backgrounds are inset by one page gutter. Inset the rule by
      // the same gutter again so separators stay inside the white cards.
      .divider({
        strokeWidth: 0.5,
        color: SettingsStyle.border(this.dark()),
        startMargin: SettingsStyle.PAGE_PAD_X * 2,
        endMargin: SettingsStyle.PAGE_PAD_X * 2
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private header(title: string) {
    if (title.length > 0) {
      SettingsSectionHeader({
        title: title,
        dark: this.dark()
      })
    } else {
      Row()
        .width('100%')
        .height(4)
    }
  }

  @Builder
  private forgetSwipeAction(pairing: Pairing) {
    Row() {
      Text('Forget')
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontWeight(FontWeight.Medium)
        .fontColor('#ffffff')
    }
    .width(84)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#d64545')
    .onClick(() => this.confirmForget(pairing))
  }

  private isFirstPairing(pairing: Pairing): boolean {
    return this.pairings.length > 0 && this.pairings[0].id === pairing.id;
  }

  @Builder
  private labelled(title: string, value: string, secondaryValue: boolean = false) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontColor(SettingsStyle.fg(this.dark()))
        .layoutWeight(1)
      Text(value)
        .fontSize(SettingsStyle.text(Tokens.textBody))
        .fontColor(secondaryValue ? SettingsStyle.secondary(this.dark()) : SettingsStyle.fg(this.dark()))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
  }

  // ------------------------------------------------------------ actions

  private pickTheme(mode: string): void {
    this.themeMode = mode;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setTheme(context as common.Context, mode);
    }
  }

  private pickTextSize(key: string): void {
    this.textSizeKey = key;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setTextSize(context as common.Context, key);
    }
  }

  private pickHostTheme(theme: string): void {
    const save = this.handlers.saveSettings;
    if (save === undefined) {
      return;
    }
    const before = this.hostTheme;
    this.hostTheme = theme;
    const patch: Record<string, Object> = {};
    const general: Record<string, Object> = {};
    general['theme'] = theme;
    patch['general'] = general;
    save(patch)
      .then((settings: AppSettings | undefined) => {
        if (settings === undefined) {
          this.hostTheme = before;
          return;
        }
        this.hostTheme = settings.theme;
      })
      .catch(() => {
        this.hostTheme = before;
      });
  }

  private checkUpdate(): void {
    const check = this.handlers.checkDesktopUpdate;
    if (check === undefined) {
      return;
    }
    check().catch(() => {
      // The shell refreshes `update` with whatever the host answered.
    });
  }

  private downloadUpdate(): void {
    const download = this.handlers.downloadDesktopUpdate;
    if (download === undefined) {
      return;
    }
    download().catch(() => {
    });
  }

  private installUpdate(): void {
    const install = this.handlers.installDesktopUpdate;
    if (install === undefined) {
      return;
    }
    install().catch(() => {
    });
  }

  private providerById(id: string): ProviderConfig {
    for (const provider of this.providers) {
      if (provider.id === id) {
        return provider;
      }
    }
    return new ProviderConfig();
  }

  private modelLikes(): ModelLike[] {
    const out: ModelLike[] = [];
    for (const model of this.models) {
      out.push(new ModelLike(model.id, model.name.length > 0 ? model.name : model.id));
    }
    return out;
  }

  private activePairing(): Pairing | undefined {
    for (const pairing of this.pairings) {
      if (pairing.id === this.activeId) {
        return pairing;
      }
    }
    return undefined;
  }

  private e2e(): boolean {
    const active = this.activePairing();
    return active !== undefined && active.link.e2e;
  }

  private pairedLabel(pairing: Pairing): string {
    if (pairing.id === this.activeId) {
      return this.connLabel();
    }
    return this.zh ? `已配对 ${this.pairedDateOnly(pairing.pairedAt)}` : `Paired ${this.pairedDateOnly(pairing.pairedAt)}`;
  }

  private pairedDate(): string {
    const active = this.activePairing();
    if (active === undefined) {
      return '';
    }
    const date = new Date(active.pairedAt);
    return date.toLocaleString(this.zh ? 'zh-CN' : undefined, {
      year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit'
    });
  }

  private pairedDateOnly(timestamp: number): string {
    return new Date(timestamp).toLocaleDateString(this.zh ? 'zh-CN' : undefined, {
      year: 'numeric', month: 'short', day: 'numeric'
    });
  }

  /** The header line for the copied connection log: device · status · now. */
  private logHeader(): string {
    const status = this.connState === 'online' ? 'connected' : (this.connState === 'connecting' ? 'connecting' : (this.connState === 'offline' ? 'offline' : 'unpaired'));
    return ConnectionLog.header('Alma HarmonyOS', status, Date.now());
  }

  private connLabel(): string {
    if (this.connState === 'online') {
      return this.zh ? '已连接' : 'Connected';
    }
    if (this.connState === 'connecting') {
      return this.zh ? '连接中…' : 'Connecting…';
    }
    if (this.connState === 'offline') {
      return this.zh ? '离线' : 'Offline';
    }
    return this.zh ? '未连接' : 'Not connected';
  }

  private connColor(): string {
    if (this.connState === 'online') {
      return this.dark() ? StatusColors.doneDark : StatusColors.done;
    }
    if (this.connState === 'connecting') {
      return this.dark() ? StatusColors.waitingDark : StatusColors.waiting;
    }
    return SettingsStyle.secondary(this.dark());
  }

  /** The confirmation both clients show before forgetting a device. */
  private confirmForget(pairing: Pairing): void {
    this.getUIContext().showAlertDialog({
      title: this.zh ? `忘记“${pairing.title()}”？` : `Forget ${pairing.title()}?`,
      message: this.zh ? '你需要重新扫描二维码才能连接。' : "You'll need to scan the QR code again to reconnect.",
      autoCancel: true,
      primaryButton: {
        value: this.zh ? '取消' : 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: this.zh ? '忘记' : 'Forget',
        action: () => {
          this.onForget?.(pairing.id);
        }
      }
    });
  }

  /** Dark mode from the saved Appearance choice over the device colour mode. */
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return SettingsStyle.dark(systemDark(context));
  }
}

/** The build's version string, as both clients' `versionString` shows it:
 *  "1.0.0 (1000000)" from AppScope/app.json5. */
export class AppVersion {
  static readonly NAME: string = '1.0.0';
  static readonly CODE: string = '1000000';

  static display(): string {
    return `${AppVersion.NAME} (${AppVersion.CODE})`;
  }
}

/** The label for the host theme (`general.theme`) row. */
class HostThemeTitle {
  static of(mode: string): string {
    if (mode === 'light') {
      return 'Light';
    }
    if (mode === 'dark') {
      return 'Dark';
    }
    return 'System';
  }

  static next(mode: string): string {
    if (mode === 'system') {
      return 'light';
    }
    if (mode === 'light') {
      return 'dark';
    }
    return 'system';
  }
}

/** The Settings-row value for the terminal color scheme choice. */
class TerminalSchemeTitle {
  static title(raw: string): string {
    if (raw === 'mac') {
      return 'Same as Computer';
    }
    if (raw === 'alma') {
      return 'Alma';
    }
    const id = raw.startsWith('scheme:') ? raw.substring(7) : '';
    for (const scheme of TerminalSchemeStore.base46()) {
      if (scheme.id === id) {
        return scheme.title;
      }
    }
    return 'Alma';
  }
}

