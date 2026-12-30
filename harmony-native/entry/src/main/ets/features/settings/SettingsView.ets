import { i18n } from '@kit.LocalizationKit';
import { resourceText } from '../../design/SafeText';
import { common } from '@kit.AbilityKit';
import { Pairing } from '../pairing/Pairing';
import { ProvidersPage, ProviderDetailPage } from './ProvidersPages';
import { AppearanceTextSizePicker, AppearanceThemePicker } from './AppearanceControls';
import { BackgroundModelPage, CodingAgentsPage, FeaturesPage, SkillsPage } from './SettingsSubPages';
import { ConnectionLogPage } from './ConnectionLogPage';
import { TerminalFontPage, TerminalSchemePage, TerminalTextSizeRow } from './TerminalPages';
import {
  QuotaPage,
  QuotaLoadResult,
  UsagePage,
  UsageStatsModel,
  SharedWebPagesPage,
  SharedPagesSnapshot,
  SharedPageConfigModel
} from './ExtendedSettingsPages';
import { SettingsHandlers } from './SettingsHandlers';
import { SettingsStore } from './SettingsStore';
import { VoiceInputPage } from './VoiceInputPage';
import {
  SettingsRow,
  SettingsPageHeader,
  SettingsSectionFooter,
  SettingsSectionHeader,
  SettingsSegmented,
  SettingsStyle,
  SettingsToggleRow,
  systemDark
} from './SettingsTheme';
import { AppSettings, BackgroundModelInfo, BackgroundModelKind, DesktopUpdate, Feature, ModelLike } from '../../core/settings/AppSettings';
import { TerminalFont, TerminalSchemeStore } from '../../design/TerminalPrefs';
import { ApiRawResponse, ModelInfo, ProviderConfig, SkillInfo } from '../../core/networking/AlmaApi';
import { ConnectionLog } from '../../core/logging/ConnectionLog';
import { StatusColors, Tokens } from '../../design/Tokens';
import { SpeechPrefs } from '../../platform/Speech';
import { Notifications } from '../../platform/Notifications';
import { NotifyPrefs } from '../../core/settings/NotifyPrefs';
import { ThreadHome, ThreadHomeBack } from '../../core/threads/ThreadHome';
import { ChatListSort, ChatListSorts, ThreadsLayout } from '../../core/threads/ChatSort';
import { LiveTranslationLanguages, LiveTranslationMode } from '../../core/chat/LiveTranslation';
import { QuickPhrases } from '../../core/chat/QuickPhrases';
import { preferences } from '@kit.ArkData';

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
  static readonly MODEL_TOOL: string = 'model.tool';
  static readonly MODEL_TRANSLATION: string = 'model.translation';
  static readonly QUOTA: string = 'quota';
  static readonly USAGE: string = 'usage';
  static readonly SHARED_PAGES: string = 'shared.pages';
  static readonly QUICK_PHRASES: string = 'quick.phrases';
  static readonly VOICE_INPUT: string = 'voice.input';
  static readonly LANGUAGE: string = 'language';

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
  @Prop initialProjectsSort: string = '';
  @Prop initialGtdSort: string = '';
  onPhoneUse: ((value: string) => void) | undefined = undefined;
  onLaunchPage: ((value: string) => void) | undefined = undefined;
  onProjectsSortPicked: ((raw: string) => void) | undefined = undefined;
  onGtdSortPicked: ((raw: string) => void) | undefined = undefined;
  onProjectThreadSortPicked: ((mode: string) => void) | undefined = undefined;
  onOpenBots: (() => void) | undefined = undefined;
  botCount: number = 0;
  roomCount: number = 0;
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
  /** Push delivery capability returned by the active host. */
  @Prop pushCapable: boolean | undefined = undefined;
  @Prop pushBlocked: string = '';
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
  @State private projectsSortChoice: string = '';
  @State private gtdSortChoice: string = '';
  @State private visualEffects: boolean = SettingsStore.visualEffectsEnabled();
  @State private chatWater: boolean = SettingsStore.chatWaterEnabled();
  /** Local terminal preference revision, to re-read the pickers. */
  @State private terminalRevision: number = 0;
  /** The selected colour scheme's Settings-row title. */
  @State private schemeTitle: string = 'Same as Computer';
  @State private fontTitle: string = 'JetBrains Mono';
  @State private liveTranslationMode: string = 'off';
  @State private liveTranslationFirst: boolean = false;
  @State private quickDraft: string = '';
  @State private quickSends: boolean = false;
  @State private quickRevision: number = 0;

  // --- forget confirmation dialog state --------------------------------
  @State private forgetTarget: Pairing | undefined = undefined;
  @State private zh: boolean = false;
  /** Voice prefs exposed by the phone clients. */
  @State private readReplies: boolean = SpeechPrefs.readReplies();
  @State private phoneFirst: boolean = SpeechPrefs.phoneFirst();
  @State private dictationEngine: string = SpeechPrefs.dictationEngine();
  @State private notificationEnabled: boolean = false;
  @State private notificationRequesting: boolean = false;
  @State private notifyLevel: string = 'all';
  @State private notifySound: boolean = true;
  @State private notifyBatch: number = 0;
  @State private gamesHintOff: boolean = SettingsStore.gamesHintOffEnabled();
  @State private muteLeadChildNotifications: boolean = true;
  @State private notifyLeadChildNeedsYou: boolean = true;
  @State private leadNotificationBusy: boolean = false;
  @State private foldLeadThreads: boolean = false;
  @State private showLeadChildrenInUnread: boolean = false;
  @State private toolCardDefaultExpand: string = 'auto';
  @State private autoCollapseReasoning: boolean = false;
  @State private hostPreferenceBusy: boolean = false;
  /** Phone-local preferences shared with the thread list and remote screen. */
  @State private naturalScroll: boolean = true;
  @State private fitPhone: boolean = true;
  @State private fitPhoneSize: string = 'balanced';
  @State private appLanguage: string = 'system';
  @State private routePreference: string = 'automatic';
  @State private localRouteNotice: boolean = true;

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
    this.projectsSortChoice = this.initialProjectsSort;
    this.gtdSortChoice = this.initialGtdSort;
    this.visualEffects = SettingsStore.visualEffectsEnabled();
    this.chatWater = SettingsStore.chatWaterEnabled();
    this.liveTranslationMode = SettingsStore.liveTranslationModeKey();
    this.liveTranslationFirst = SettingsStore.liveTranslationEmphasizeTranslation();
    this.notificationEnabled = Notifications.isEnabled();
    this.notifyLevel = NotifyPrefs.level();
    this.notifySound = NotifyPrefs.sound();
    this.notifyBatch = NotifyPrefs.batch();
    this.gamesHintOff = SettingsStore.gamesHintOffEnabled();
    this.readReplies = SpeechPrefs.readReplies();
    this.phoneFirst = SpeechPrefs.phoneFirst();
    this.hostTheme = this.settingsKnown ? this.settings.theme : 'system';
    this.loadLocalSettings();
    this.syncHostPreferences(this.settings);
    this.refreshTerminalTitles();
    this.appearanceUnsub = SettingsStore.onChange(() => {
      this.themeMode = SettingsStore.themeMode();
      this.textSizeKey = SettingsStore.textSizeKey();
      this.visualEffects = SettingsStore.visualEffectsEnabled();
      this.chatWater = SettingsStore.chatWaterEnabled();
      this.readReplies = SpeechPrefs.readReplies();
      this.phoneFirst = SpeechPrefs.phoneFirst();
      this.gamesHintOff = SettingsStore.gamesHintOffEnabled();
      this.liveTranslationMode = SettingsStore.liveTranslationModeKey();
      this.liveTranslationFirst = SettingsStore.liveTranslationEmphasizeTranslation();
      this.loadLocalSettings();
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
        title: value === selected ? `✓ ${this.rootText(title)}` : this.rootText(title),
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
      title: this.rootText(use ? 'Use' : 'Open at Launch'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: items
    });
  }

  private chatSortTitle(sort: ChatListSort): string {
    return this.rootText(ChatListSorts.label(sort));
  }

  private projectsSortTitle(): string {
    return this.chatSortTitle(ChatListSorts.projects(this.projectsSortChoice, this.settings.projectThreadSort));
  }

  private gtdSortTitle(): string {
    return this.chatSortTitle(ChatListSorts.gtd(this.gtdSortChoice));
  }

  private pickChatSort(layout: ThreadsLayout): void {
    const isProjects = layout === ThreadsLayout.Projects;
    const options = ChatListSorts.options(layout, this.activeId !== undefined);
    const selected = isProjects
      ? ChatListSorts.projects(this.projectsSortChoice, this.settings.projectThreadSort)
      : ChatListSorts.gtd(this.gtdSortChoice);
    const sheets: SheetInfo[] = options.map((sort: ChatListSort): SheetInfo => ({
      title: `${sort === selected ? '✓ ' : ''}${this.chatSortTitle(sort)}`,
      action: () => {
        const raw = ChatListSorts.raw(sort);
        if (isProjects) {
          if (sort === ChatListSort.Manual) {
            this.onProjectThreadSortPicked?.('manual');
          } else {
            this.projectsSortChoice = raw;
            this.onProjectsSortPicked?.(raw);
            if (this.settings.projectThreadSort === 'manual') {
              this.onProjectThreadSortPicked?.('recent');
            }
          }
        } else {
          this.gtdSortChoice = raw;
          this.onGtdSortPicked?.(raw);
        }
      }
    }));
    this.getUIContext().showActionSheet({
      title: this.rootText(isProjects ? 'Projects' : 'GTD'),
      message: this.zh ? '选择此布局中的对话排序方式' : 'Choose how chats in this layout sort',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets
    });
  }

  /** Labels in the root settings list use the same Chinese wording as the
   *  Android/iOS settings screen when the system language is Chinese. */
  private rootText(value: string): string {
    if (!this.zh) {
      return value;
    }
    switch (value) {
      case 'Use': return '使用';
      case 'Open at Launch': return '启动时打开';
      case 'Games hint': return '游戏提示';
      case 'Bots & Rooms': return 'Bots 与 Rooms';
      case 'Chat Order': return '聊天顺序';
      case 'Projects': return '项目';
      case 'Pinned': return '置顶优先';
      case 'Recent': return '最近';
      case 'Manual order': return '手动排序';
      case 'Advanced': return '高级';
      case 'Quick Phrases': return '快捷短句';
      case 'Voice': return '语音';
      case 'Voice Input': return '语音输入';
      case 'Security': return '安全';
      case 'Tool calls': return '工具调用';
      case 'Automatic': return '自动';
      case 'Expanded': return '展开';
      case 'Folded': return '折叠';
      case 'Features to Show': return '显示哪些功能';
      case 'Quota Left': return '剩余额度';
      case 'Providers': return '模型提供商';
      case 'Coding Agents': return '编程智能体';
      case 'Skills': return '技能';
      case 'Recently Deleted': return '最近删除';
      case 'Appearance': return '外观';
      case 'Text Size': return '文字大小';
      case 'Visual effects': return '视觉特效';
      case 'Chat water': return '聊天水波';
      case 'Same as computer': return '跟随电脑';
      case 'Alma and herdr': return 'Alma 和 herdr';
      case 'Alma only': return '仅 Alma';
      case 'herdr only': return '仅 herdr';
      case 'Chats': return '对话';
      case 'All': return '全部';
      case 'Language': return '语言';
      case 'Connection route': return '连接线路';
      case 'Skip Tailscale / VPN': return '不走 Tailscale / VPN';
      case 'Relay only': return '仅中继';
      case 'Tailscale / VPN only': return '仅 Tailscale / VPN';
      case 'Local Wi-Fi notice': return '本地 Wi-Fi 提示';
      case 'Remote screen': return '远程屏幕';
      case 'Natural scrolling': return '自然滚动';
      case 'Remote screen in mouse mode': return '鼠标模式下的远程屏幕';
      case 'Fit to phone screen': return '适配手机屏幕';
      case 'Display size': return '显示大小';
      case 'Larger text': return '更大的文字';
      case 'Balanced': return '均衡';
      case 'More space': return '更多空间';
      case 'Line input': return '整行输入';
      case 'System font': return '系统字体';
      case 'Default': return '默认';
      case 'Dark': return '深色';
      case 'Swipe actions': return '滑动操作';
      case 'Tool Model': return '工具模型';
      case 'Translation Model': return '翻译模型';
      case 'Alma on the Computer': return '电脑上的 Alma';
      case 'Check for Updates': return '检查更新';
      case 'Up to date': return '已是最新版本';
      case 'Download Update': return '下载更新';
      case 'Downloading Update': return '正在下载更新';
      case 'Restart to Update': return '重新启动以更新';
      case 'Forget This Device': return '忘记此设备';
      case 'Host': return '主机';
      case 'Encryption': return '加密';
      case 'Paired': return '配对时间';
      case 'End-to-end': return '端到端';
      case 'Transport only': return '仅传输';
      case 'Connection': return '连接';
      case 'Personal Bots & Rooms': return '个人 Bots 与 Rooms';
      case 'Notifications': return '通知';
      case 'Mute Lead child threads': return '静音 Lead 子对话';
      case 'Still notify when a child needs me': return '子对话需要我时仍通知';
      case 'Approvals, questions and errors.': return '审批、问题和错误。';
      case 'Settings': return '设置';
      case 'Done': return '完成';
      case 'Forget': return '忘记';
      case 'Add a Device': return '添加设备';
      case 'Your Device': return '你的设备';
      case 'Your Devices': return '你的设备';
      case 'Terminal': return '终端';
      case 'Font': return '字体';
      case 'Color scheme': return '配色方案';
      case 'Live Translation': return '实时翻译';
      case 'Mode': return '模式';
      case 'Source language': return '源语言';
      case 'Target language': return '目标语言';
      case 'Emphasize': return '优先显示';
      case 'Translation Model': return '翻译模型';
      case 'Translation': return '仅译文';
      case 'Bilingual': return '双语';
      case 'On demand': return '按需翻译';
      case 'Off': return '关闭';
      case 'Original': return '原文';
      case 'Auto-detect': return '自动检测';
      default: {
        const hidden = /^(\d+) hidden$/.exec(value);
        if (hidden !== null) {
          return `已隐藏 ${hidden[1]} 个`;
        }
        const models = /^(\d+) models$/.exec(value);
        if (models !== null) {
          return `${models[1]} 个模型`;
        }
        return value;
      }
    }
  }

  private dictationEngineTitle(): string {
    switch (this.dictationEngine) {
      case 'alma': return 'Alma';
      case 'system': return 'System';
      case 'streaming': return 'Paraformer';
      case 'senseVoice': return 'SenseVoice';
      case 'fireRed': return 'FireRedASR';
      case 'doubao': return 'Doubao';
      default: return 'Alma';
    }
  }

  /** The shell loaded or saved the settings document: keep the host-theme row
   *  in step with it. */
  onSettingsChanged(): void {
    if (this.settingsKnown) {
      this.hostTheme = this.settings.theme;
      this.muteLeadChildNotifications = this.settings.muteLeadChildNotifications;
      this.notifyLeadChildNeedsYou = this.settings.notifyLeadChildNeedsYou;
      this.syncHostPreferences(this.settings);
    }
  }

  /** Read the host preferences that control how chats and their list open. */
  private syncHostPreferences(settings: AppSettings): void {
    this.foldLeadThreads = settings.foldLeadThreads;
    this.showLeadChildrenInUnread = settings.showLeadChildrenInUnread;
    this.toolCardDefaultExpand = settings.toolCardDefaultExpand;
    this.autoCollapseReasoning = settings.autoCollapseReasoning;
  }

  /** Games hint is a phone-local choice, like the two reference clients. */
  private setGamesHint(on: boolean): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    const off = !on;
    this.gamesHintOff = off;
    SettingsStore.setGamesHintOff(context as common.Context, off);
  }

  /** The two Lead-list switches share the host's `ui` settings object. */
  private setLeadListPreference(key: string, on: boolean): void {
    const save = this.handlers.saveSettings;
    if (save === undefined || this.hostPreferenceBusy) {
      return;
    }
    if (key === 'foldLeadThreads') {
      this.foldLeadThreads = on;
    } else {
      this.showLeadChildrenInUnread = on;
    }
    const ui: Record<string, Object> = {};
    ui[key] = on;
    const patch: Record<string, Object> = {};
    patch['ui'] = ui;
    this.saveHostPreference(patch);
  }

  private toolCardExpandTitle(): string {
    if (this.toolCardDefaultExpand === 'always') {
      return this.rootText('Expanded');
    }
    if (this.toolCardDefaultExpand === 'never') {
      return this.rootText('Folded');
    }
    return this.rootText('Automatic');
  }

  private pickToolCardExpand(): void {
    const choices: string[] = ['auto', 'always', 'never'];
    const labels: string[] = ['Automatic', 'Expanded', 'Folded'];
    const sheets: SheetInfo[] = choices.map((value: string, index: number): SheetInfo => ({
      title: `${value === this.toolCardDefaultExpand ? '✓ ' : ''}${this.rootText(labels[index])}`,
      action: () => this.setToolCardExpand(value)
    }));
    this.getUIContext().showActionSheet({
      title: this.rootText('Tool calls'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets
    });
  }

  private setToolCardExpand(value: string): void {
    if (value === this.toolCardDefaultExpand) {
      return;
    }
    this.toolCardDefaultExpand = value;
    const ui: Record<string, Object> = {};
    ui['toolCardDefaultExpand'] = value;
    const patch: Record<string, Object> = {};
    patch['ui'] = ui;
    this.saveHostPreference(patch);
  }

  private setFoldThinking(on: boolean): void {
    if (on === this.autoCollapseReasoning) {
      return;
    }
    this.autoCollapseReasoning = on;
    const chat: Record<string, Object> = {};
    chat['autoCollapseReasoning'] = on;
    const patch: Record<string, Object> = {};
    patch['chat'] = chat;
    this.saveHostPreference(patch);
  }

  /** Save one host setting and return to the last acknowledged document on failure. */
  private saveHostPreference(patch: Record<string, Object>): void {
    const save = this.handlers.saveSettings;
    if (save === undefined || this.hostPreferenceBusy) {
      this.syncHostPreferences(this.settings);
      return;
    }
    this.hostPreferenceBusy = true;
    save(patch)
      .then((settings: AppSettings | undefined) => {
        this.hostPreferenceBusy = false;
        this.syncHostPreferences(settings ?? this.settings);
      })
      .catch(() => {
        this.hostPreferenceBusy = false;
        this.syncHostPreferences(this.settings);
      });
  }

  /** Phone-local rows shared with the thread list and the remote screen. */
  private loadLocalSettings(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    try {
      const screen = preferences.getPreferencesSync(context, { name: 'alma.screen' });
      this.naturalScroll = screen.getSync('screen.naturalScroll', true) !== false;
      this.fitPhone = screen.getSync('screen.fitPhone', true) !== false;
      this.fitPhoneSize = String(screen.getSync('screen.fitPhoneSize', 'balanced'));
      const local = preferences.getPreferencesSync(context, { name: 'alma.settings' });
      this.appLanguage = String(local.getSync('general.language', 'system'));
      this.routePreference = String(local.getSync('relay.routePreference', 'automatic'));
      this.localRouteNotice = local.getSync('route.localNotice', true) !== false;
    } catch (_) {
    }
  }

  private writeLocalSetting(name: string, key: string, value: preferences.ValueType): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    try {
      const prefs = preferences.getPreferencesSync(context, { name });
      prefs.putSync(key, value);
      prefs.flush().catch(() => {});
    } catch (_) {
    }
  }

  private fitPhoneSizeTitle(): string {
    if (this.fitPhoneSize === 'larger') {
      return this.rootText('Larger text');
    }
    if (this.fitPhoneSize === 'more') {
      return this.rootText('More space');
    }
    return this.rootText('Balanced');
  }

  private pickNotifyLevel(): void {
    const values: string[] = ['all', 'needs', 'off'];
    const titles: string[] = [
      this.localized('notify_all', 'All'),
      this.localized('notify_needs', 'Only when needed'),
      this.localized('notify_off', 'Off')
    ];
    this.getUIContext().showActionSheet({
      title: this.localized('notify_level', 'Notify'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: values.map((value: string, index: number): SheetInfo => ({
        title: value === this.notifyLevel ? `✓ ${titles[index]}` : titles[index],
        action: () => { this.setNotifyLevel(value); }
      }))
    });
  }

  private pickNotifyBatch(): void {
    const values: number[] = NotifyPrefs.BATCHES;
    this.getUIContext().showActionSheet({
      title: this.localized('notify_frequency', 'Frequency'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: values.map((value: number): SheetInfo => {
        const title = value === 60 ? this.localized('notify_hour', '1h')
          : value === 15 ? this.localized('notify_fifteen', '15m')
          : value === 5 ? this.localized('notify_five', '5m')
          : this.localized('notify_now', 'Now');
        return {
          title: value === this.notifyBatch ? `✓ ${title}` : title,
          action: () => { this.setNotifyBatch(value); }
        };
      })
    });
  }

  private routePreferenceLabel(): string {
    switch (this.routePreference) {
      case 'noTailnet': return this.rootText('Skip Tailscale / VPN');
      case 'relayOnly': return this.rootText('Relay only');
      case 'tailnetOnly': return this.rootText('Tailscale / VPN only');
      default: return this.rootText('Automatic');
    }
  }

  private pickRoutePreference(): void {
    const values: string[] = ['automatic', 'noTailnet', 'relayOnly', 'tailnetOnly'];
    this.getUIContext().showActionSheet({
      title: this.rootText('Connection route'),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: values.map((value: string): SheetInfo => ({
        title: value === this.routePreference ? `✓ ${this.routePreferenceLabelFor(value)}` : this.routePreferenceLabelFor(value),
        action: () => {
          this.routePreference = value;
          this.writeLocalSetting('alma.settings', 'relay.routePreference', value);
        }
      }))
    });
  }

  private routePreferenceLabelFor(value: string): string {
    if (value === 'noTailnet') return this.rootText('Skip Tailscale / VPN');
    if (value === 'relayOnly') return this.rootText('Relay only');
    if (value === 'tailnetOnly') return this.rootText('Tailscale / VPN only');
    return this.rootText('Automatic');
  }

  private terminalFooter(): string {
    return this.zh
      ? '在手机上输入整行并按回车发送，适合慢速连接。关闭时，每次按键都会立即发送到电脑，适合 vim 等程序。'
      : 'Type a whole line on the phone and send it with Return, for slow connections. Off, every key goes to the computer as you press it, for programs like vim.';
  }

  private notificationsFooter(): string {
    if (!this.notificationEnabled) {
      return this.zh
        ? 'Alma 无法在回复完成或收到问题时提醒你。'
        : "Alma can't tell you when a reply finishes or it has a question while you're away from your computer.";
    }
    if (this.pushCapable === false && this.pushBlocked === 'relay') {
      return this.localized('notify_push_relay_footer',
        "Your computer uses a self-hosted relay without push keys, so it can't notify this phone. Notifications reach the Alma app only through the Alma relay.");
    }
    if (this.pushCapable === false) {
      return this.localized('notify_push_remote_footer',
        'Notifications travel through Remote Access. Turn it on in Alma on your computer (Settings → Remote Access) and pair again.');
    }
    return this.localized('notify_remote_footer', 'Remote computer notifications use the relay when its Push Kit connection is configured.');
  }

  /** Re-read the local terminal picks after a push changed them. */
  private refreshTerminalTitles(): void {
    const choice = SettingsStore.terminalSchemeChoice();
    this.schemeTitle = this.zh && choice.raw === 'mac' ? '与电脑相同' : TerminalSchemeStore.title(choice);
    this.fontTitle = TerminalFont.title(SettingsStore.terminalFontKey());
  }

  /** Settings → Quota Left (`GET /api/quotas`, refresh via POST). */
  private loadQuotas(refresh: boolean): Promise<QuotaLoadResult> {
    const request = this.handlers.requestApi;
    if (request === undefined) {
      return Promise.resolve(new QuotaLoadResult());
    }
    return request(refresh ? 'POST' : 'GET', refresh ? '/api/quotas/refresh' : '/api/quotas',
      refresh ? '{}' : undefined).then((response: ApiRawResponse) => {
      if (response.status === 400 || response.status === 404) {
        const unsupported = new QuotaLoadResult();
        unsupported.unsupported = true;
        return unsupported;
      }
      if (response.status < 200 || response.status > 299 || response.text.length === 0) {
        throw new Error(`Could not load quotas (HTTP ${response.status}).`);
      }
      const parsed = JSON.parse(response.text) as Object;
      return QuotaLoadResult.from(parsed);
    });
  }

  /** Settings → Usage (`GET /api/usage/stats?period=`). */
  private loadUsage(period: string): Promise<UsageStatsModel | undefined> {
    const request = this.handlers.requestApi;
    if (request === undefined) {
      return Promise.resolve(undefined);
    }
    return request('GET', `/api/usage/stats?period=${encodeURIComponent(period)}`, undefined)
      .then((response: ApiRawResponse) => {
        if (response.status === 400 || response.status === 404) {
          return undefined;
        }
        if (response.status < 200 || response.status > 299 || response.text.length === 0) {
          throw new Error(`Could not load usage (HTTP ${response.status}).`);
        }
        return UsageStatsModel.from(JSON.parse(response.text) as Object);
      });
  }

  /** Settings → Shared Web Pages: `/api/cards/shares` and `/api/cards/config`. */
  private loadSharedPages(refresh: boolean): Promise<SharedPagesSnapshot> {
    const request = this.handlers.requestApi;
    if (request === undefined) {
      return Promise.resolve(new SharedPagesSnapshot());
    }
    return Promise.all([
      request('GET', refresh ? '/api/cards/shares?refresh=1' : '/api/cards/shares', undefined),
      request('GET', '/api/cards/config', undefined)
    ]).then((responses: ApiRawResponse[]) => {
      const sharesResponse = responses[0];
      const configResponse = responses[1];
      if (sharesResponse.status < 200 || sharesResponse.status > 299) {
        throw new Error(`Could not load shared web pages (HTTP ${sharesResponse.status}).`);
      }
      const sharesValue: Record<string, Object> = sharesResponse.text.length > 0
        ? JSON.parse(sharesResponse.text) as Record<string, Object>
        : new EmptyJsonMap().values;
      const list = sharesValue['shares'];
      const configBody = configResponse.status >= 200 && configResponse.status <= 299 && configResponse.text.length > 0
        ? JSON.parse(configResponse.text) as Object
        : undefined;
      return SharedPagesSnapshot.from(Array.isArray(list) ? list as Object[] : [], configBody);
    });
  }

  /** `PUT /api/cards/config` — the share-server URL and optional token. */
  private saveSharedPageConfig(serverUrl: string, token: string, clearToken: boolean): Promise<SharedPageConfigModel | undefined> {
    const request = this.handlers.requestApi;
    if (request === undefined) {
      return Promise.resolve(undefined);
    }
    const body: Record<string, Object> = {};
    body['shareServerUrl'] = serverUrl;
    if (clearToken) {
      body['clearToken'] = true;
    } else if (token.length > 0) {
      body['shareToken'] = token;
    }
    return request('PUT', '/api/cards/config', JSON.stringify(body)).then((response: ApiRawResponse) => {
      if (response.status < 200 || response.status > 299 || response.text.length === 0) {
        return undefined;
      }
      return SharedPageConfigModel.from(JSON.parse(response.text) as Object);
    });
  }

  /** `DELETE /api/cards/share?sourceKey=&slug=` — stop sharing one page. */
  private stopSharingPage(sourceKey: string, slug: string): Promise<boolean> {
    const request = this.handlers.requestApi;
    if (request === undefined) {
      return Promise.resolve(false);
    }
    const query = `sourceKey=${encodeURIComponent(sourceKey)}&slug=${encodeURIComponent(slug)}`;
    return request('DELETE', `/api/cards/share?${query}`, undefined).then((response: ApiRawResponse) =>
      response.status >= 200 && response.status <= 299);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.rootPage()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark()))
    // Livo keeps the settings list mounted underneath each child page. The
    // child page is its own centered sheet, so Back or a downward swipe
    // returns to the same list instead of replacing the whole settings card.
    .bindSheet(this.path !== SettingsPage.ROOT, this.settingsSubpage(), {
      detents: [this.settingsSubpageHeight(), SheetSize.LARGE],
      dragBar: false,
      showClose: false,
      backgroundColor: SettingsStyle.bg(this.dark()),
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      preferType: SheetType.CENTER,
      onWillDismiss: () => {
        if (this.path !== SettingsPage.ROOT) {
          this.path = SettingsPage.ROOT;
        }
      }
    })
  }

  /** Livo's child settings sheets start between 420 and 600vp, then can grow. */
  private settingsSubpageHeight(): number {
    if (this.path === SettingsPage.FONT || this.path === SettingsPage.SCHEME) {
      return 460;
    }
    if (this.path === SettingsPage.LOG || this.path === SettingsPage.QUOTA ||
      this.path === SettingsPage.VOICE_INPUT || this.path === SettingsPage.QUICK_PHRASES ||
      this.path === SettingsPage.LANGUAGE) {
      return 500;
    }
    if (this.path === SettingsPage.PROVIDERS || this.path === SettingsPage.MODEL_TOOL ||
      this.path === SettingsPage.MODEL_TRANSLATION || this.path === SettingsPage.FEATURES) {
      return 540;
    }
    return 600;
  }

  @Builder
  private settingsSubpage() {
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
      } else if (this.path === SettingsPage.VOICE_INPUT) {
        VoiceInputPage({
          dark: this.dark(),
          zh: this.zh,
          engine: this.dictationEngine,
          onBack: () => { this.path = SettingsPage.ROOT; },
          onEngineChange: (engine: string) => {
            this.dictationEngine = engine;
            const context = this.getUIContext().getHostContext();
            if (context !== undefined) SettingsStore.setVoiceDictationEngine(context as common.Context, engine);
          }
        })
      } else if (this.path === SettingsPage.QUICK_PHRASES) {
        this.quickPhrasesPage()
      } else if (this.path === SettingsPage.QUOTA) {
        QuotaPage({
          dark: this.dark(),
          load: (refresh: boolean) => this.loadQuotas(refresh),
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.USAGE) {
        UsagePage({
          dark: this.dark(),
          load: (period: string) => this.loadUsage(period),
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.SHARED_PAGES) {
        SharedWebPagesPage({
          dark: this.dark(),
          load: (refresh: boolean) => this.loadSharedPages(refresh),
          saveConfig: (serverUrl: string, token: string, clearToken: boolean) =>
            this.saveSharedPageConfig(serverUrl, token, clearToken),
          stopSharing: (sourceKey: string, slug: string) => this.stopSharingPage(sourceKey, slug),
          onBack: () => {
            this.path = SettingsPage.ROOT;
          }
        })
      } else if (this.path === SettingsPage.LANGUAGE) {
        this.languagePage()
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
        Blank()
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
        Text(this.zh ? '设置' : 'Settings')
          .fontSize(SettingsStyle.text(Tokens.textHeadline + 1))
          .fontWeight(FontWeight.Medium)
          .fontColor(SettingsStyle.fg(this.dark()))
          .textAlign(TextAlign.Center)
          .lineHeight(SettingsStyle.text(Tokens.textHeadline + 1) * 1.2)
          .margin({ top: 0, bottom: 0 })
      }
      .width('100%')
      .height(58)
      .padding({ top: 18, bottom: 15 })
      .alignContent(Alignment.Center)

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

        if (this.activeId !== undefined) {
          ListItemGroup({ style: ListItemGroupStyle.CARD }) {
            ListItem() {
              SettingsRow({
                title: this.rootText('Connection route'),
                value: this.rootText(this.routePreferenceLabel()),
                dark: this.dark(),
                onTap: () => { this.pickRoutePreference(); }
              })
            }
            ListItem() {
              SettingsToggleRow({
                title: this.rootText('Local Wi-Fi notice'),
                checked: this.localRouteNotice,
                dark: this.dark(),
                onToggle: (on: boolean) => {
                  this.localRouteNotice = on;
                  this.writeLocalSetting('alma.settings', 'route.localNotice', on);
                }
              })
            }
          }
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        }

        // --- Notifications ----------------------------------------------
        ListItem() { this.header(this.zh ? '通知' : 'Notifications') }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          if (this.notificationEnabled) {
            ListItem() {
              SettingsRow({
                title: this.localized('notify_level', 'Notify'),
                value: this.notifyLevelTitle(),
                dark: this.dark(),
                onTap: () => { this.pickNotifyLevel(); }
              })
            }
            if (this.notifyLevel !== 'off') {
              ListItem() {
                SettingsToggleRow({
                  title: this.localized('notify_sound', 'Sound'),
                  checked: this.notifySound,
                  active: this.notifyLevel !== 'off',
                  dark: this.dark(),
                  onToggle: (on: boolean) => { this.setNotifySound(on); }
                })
              }
              ListItem() {
                SettingsRow({
                  title: this.localized('notify_frequency', 'Frequency'),
                  value: this.notifyBatchTitle(),
                  dark: this.dark(),
                  onTap: () => { this.pickNotifyBatch(); }
                })
              }
            }
          } else {
            ListItem() {
              Row() {
                Text(this.zh ? '启用通知' : 'Enable notifications')
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.accent(this.dark()))
                Blank()
                if (this.notificationRequesting) {
                  LoadingProgress().width(18).height(18)
                }
              }
              .width('100%')
              .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .onClick(() => { this.requestNotificationPermission(); })
            }
          }
          if (this.notificationEnabled && this.pushCapable === false) {
            ListItem() {
              SettingsRow({
                title: this.localized('notify_delivery', 'Delivery'),
                value: this.pushBlocked === 'relay'
                  ? this.localized('notify_not_supported_relay', 'Not supported by this relay')
                  : this.localized('notify_needs_remote_access', 'Needs Remote Access'),
                dark: this.dark()
              })
            }
          }
          if (this.activeId !== undefined && this.settingsKnown) {
            ListItem() {
              SettingsToggleRow({
                title: this.zh ? '静音 Lead 子对话' : 'Mute Lead child threads',
                checked: this.muteLeadChildNotifications,
                active: !this.leadNotificationBusy,
                dark: this.dark(),
                onToggle: (on: boolean) => { this.setLeadNotificationPreference('muteLeadChildNotifications', on); }
              })
            }
            if (this.muteLeadChildNotifications) {
              ListItem() {
                SettingsToggleRow({
                  title: this.zh ? '子对话需要我时仍通知' : 'Still notify when a child needs me',
                  subtitle: this.zh ? '审批、问题和错误。' : 'Approvals, questions and errors.',
                  checked: this.notifyLeadChildNeedsYou,
                  active: !this.leadNotificationBusy,
                  dark: this.dark(),
                  onToggle: (on: boolean) => { this.setLeadNotificationPreference('notifyLeadChildNeedsYou', on); }
                })
              }
            }
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        ListItem() {
          SettingsSectionFooter({
            text: this.notificationsFooter(),
            dark: this.dark()
          })
        }

        if (this.activeId !== undefined) {
          ListItemGroup({ header: this.header(this.zh ? '个人 Bots 与 Rooms' : 'Personal Bots & Rooms') }) {
            ListItem() { SettingsRow({
              title: this.rootText('Bots & Rooms'),
              value: this.zh ? `${this.botCount} 个 Bots · ${this.roomCount} 个 Rooms` : `${this.botCount} bots · ${this.roomCount} rooms`,
              showChevron: true, dark: this.dark(), onTap: () => this.onOpenBots?.()
            }) }
          }
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        }

        // --- Quick Phrases / Skills / Features / Providers / Agents -----
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsRow({
              title: this.rootText('Quick Phrases'),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.QUICK_PHRASES; }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Skills'),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.SKILLS; }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Features to Show'),
              value: this.settingsKnown ? this.rootText(Feature.summary(this.settings.hiddenFeatures)) : '',
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.FEATURES; }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Providers'),
              value: this.rootText(`${this.models.length} models`),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.PROVIDERS; }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Coding Agents'),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.AGENTS; }
            })
          }
          ListItem() {
            SettingsRow({
              title: BackgroundModelInfo.of(BackgroundModelKind.Tool).title,
              value: BackgroundModelInfo.value(BackgroundModelKind.Tool, this.settings, this.modelLikes()),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.MODEL_TOOL; }
            })
          }
          if (Feature.shows(this.settings.hiddenFeatures, Feature.Quota.id)) {
            ListItem() {
              SettingsRow({
                title: this.rootText('Quota Left'),
                showChevron: true,
                dark: this.dark(),
                onTap: () => { this.path = SettingsPage.QUOTA; }
              })
            }
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Usage'),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.USAGE; }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.rootText('Shared Web Pages'),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.SHARED_PAGES; }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .borderRadius(SettingsStyle.CARD_RADIUS)
        .margin({ top: 16 })
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

        // --- Chat Order --------------------------------------------------
        ListItem() { this.header(this.rootText('Chat Order')) }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() { SettingsRow({ title: this.rootText('Projects'), value: this.projectsSortTitle(), showChevron: true,
            dark: this.dark(), onTap: () => this.pickChatSort(ThreadsLayout.Projects) }) }
          ListItem() { SettingsRow({ title: 'GTD', value: this.gtdSortTitle(), showChevron: true,
            dark: this.dark(), onTap: () => this.pickChatSort(ThreadsLayout.Gtd) }) }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        if (this.settings.projectThreadSort === 'manual') {
          ListItem() { SettingsSectionFooter({
            text: this.zh ? '项目中的对话按你在电脑上拖动的顺序排列，并与电脑同步。' : 'Keep the order you dragged chats into on your computer. Synced with desktop.',
            dark: this.dark()
          }) }
        }

        if (this.settingsKnown) {
          ListItemGroup({ style: ListItemGroupStyle.CARD }) {
            ListItem() {
              SettingsToggleRow({
                title: this.zh ? '将 Lead 子对话折叠在主对话下' : "Fold a Lead's Chats Under It",
                checked: this.foldLeadThreads,
                active: !this.hostPreferenceBusy,
                dark: this.dark(),
                onToggle: (on: boolean) => { this.setLeadListPreference('foldLeadThreads', on); }
              })
            }
            ListItem() {
              SettingsToggleRow({
                title: this.zh ? '在未读中显示 Lead 子对话' : 'Show Lead child chats in Unread',
                checked: this.showLeadChildrenInUnread,
                active: !this.hostPreferenceBusy,
                dark: this.dark(),
                onToggle: (on: boolean) => { this.setLeadListPreference('showLeadChildrenInUnread', on); }
              })
            }
          }
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
          ListItem() {
            SettingsSectionFooter({
              text: this.zh
                ? '默认只显示 Lead 主对话，子对话仍可在主对话下展开，审批或问题提醒始终显示。这些偏好会同步到当前连接的电脑。'
                : 'By default, only the main Lead chat appears in Unread; child chats stay expandable under it, and approval or question alerts always show. Synced with desktop.',
              dark: this.dark()
            })
          }
        }

        if (this.activeId !== undefined && this.settingsKnown) {
          ListItemGroup({ style: ListItemGroupStyle.CARD }) {
            ListItem() {
              SettingsRow({
                title: this.rootText('Tool calls'),
                value: this.toolCardExpandTitle(),
                dark: this.dark(),
                onTap: () => { this.pickToolCardExpand(); }
              })
            }
            ListItem() {
              SettingsToggleRow({
                title: this.zh ? '折叠思考内容' : 'Fold thinking',
                checked: this.autoCollapseReasoning,
                active: !this.hostPreferenceBusy,
                dark: this.dark(),
                onToggle: (on: boolean) => { this.setFoldThinking(on); }
              })
            }
          }
          .backgroundColor(SettingsStyle.cell(this.dark()))
          .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        }

        // --- Appearance ------------------------------------------------
        ListItem() { this.header(this.rootText('Appearance')) }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            AppearanceThemePicker({
              dark: this.dark(),
              zh: this.zh,
              mode: this.themeMode,
              onPick: (mode: string) => {
                this.pickTheme(mode);
              }
            })
          }
          ListItem() {
            Column({ space: 4 }) {
              Text(this.rootText('Text Size'))
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.fg(this.dark()))
                .width('100%')
                .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8 })
              AppearanceTextSizePicker({
                dark: this.dark(),
                zh: this.zh,
                selected: this.textSizeKey,
                onPick: (key: string) => {
                  this.pickTextSize(key);
                }
              })
            }
          }
          ListItem() {
            SettingsToggleRow({
              title: this.rootText('Visual effects'),
              checked: this.visualEffects,
              dark: this.dark(),
              onToggle: (on: boolean) => { this.pickVisualEffects(on); }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: this.rootText('Chat water'),
              checked: this.chatWater,
              active: this.visualEffects,
              dark: this.dark(),
              onToggle: (on: boolean) => { this.pickChatWater(on); }
            })
          }
          ListItem() {
            SettingsRow({
              title: this.zh ? '电脑上的主题' : 'Theme on Computer',
              subtitle: this.zh ? '电脑自身的主题设置（跟随系统、浅色或深色）' : "The host's own general.theme (system, light or dark)",
              value: HostThemeTitle.of(this.hostTheme, this.zh),
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.pickHostTheme(HostThemeTitle.next(this.hostTheme));
              }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

        ListItem() { this.header(this.rootText('Language')) }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsRow({
              title: this.rootText('Language'),
              value: this.languageChoiceTitle(),
              dark: this.dark(),
              onTap: () => { this.pickLanguage(); }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

        // --- Live Translation -------------------------------------------
        ListItem() { this.header(this.localized('live_translation_title', 'Live Translation')) }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsRow({
              title: this.localized('live_translation_mode', 'Mode'),
              value: this.liveModeTitle(),
              showChevron: true,
              dark: this.dark(),
              onTap: () => this.pickLiveTranslationMode()
            })
          }
          ListItem() {
            SettingsRow({
              title: this.localized('live_translation_source', 'Source language'),
              value: this.languageTitle(this.settings.translationSource, true),
              showChevron: true,
              dark: this.dark(),
              onTap: () => this.pickLiveLanguage(true)
            })
          }
          ListItem() {
            SettingsRow({
              title: this.localized('live_translation_target', 'Target language'),
              value: this.languageTitle(this.settings.translationTarget, false),
              showChevron: true,
              dark: this.dark(),
              onTap: () => this.pickLiveLanguage(false)
            })
          }
          if (this.liveTranslationMode === LiveTranslationMode.Bilingual) {
            ListItem() {
              SettingsRow({
                title: this.localized('live_translation_emphasis', 'Emphasize'),
                value: this.localized(this.liveTranslationFirst ? 'live_translation_translation' : 'live_translation_original',
                  this.liveTranslationFirst ? 'Translation' : 'Original'),
                showChevron: true,
                dark: this.dark(),
                onTap: () => this.pickLiveTranslationEmphasis()
              })
            }
          }
          ListItem() {
            SettingsRow({
              title: this.localized('live_translation_model', 'Translation Model'),
              value: BackgroundModelInfo.value(BackgroundModelKind.Translation, this.settings, this.modelLikes()),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.MODEL_TRANSLATION; }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        ListItem() {
          SettingsSectionFooter({
            text: this.localized('live_translation_footer', 'Finished assistant paragraphs can be translated automatically or on request.'),
            dark: this.dark()
          })
        }

        // --- Terminal --------------------------------------------------
        ListItem() { this.header(this.zh ? '终端' : 'Terminal') }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsRow({
              title: this.zh ? '字体' : 'Font',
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
              title: this.zh ? '配色方案' : 'Color scheme',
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
              dark: this.dark(),
              zh: this.zh
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

        ListItem() {
          SettingsSectionFooter({
            text: this.terminalFooter(),
            dark: this.dark()
          })
        }

        // --- Advanced ----------------------------------------------------
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsToggleRow({
              title: this.rootText('Natural scrolling'),
              subtitle: this.rootText('Remote screen in mouse mode'),
              checked: this.naturalScroll,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.naturalScroll = on;
                this.writeLocalSetting('alma.screen', 'screen.naturalScroll', on);
              }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: this.rootText('Fit to phone screen'),
              checked: this.fitPhone,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.fitPhone = on;
                this.writeLocalSetting('alma.screen', 'screen.fitPhone', on);
              }
            })
          }
          if (this.fitPhone) {
            ListItem() {
              Column({ space: 6 }) {
                SettingsRow({
                  title: this.rootText('Display size'),
                  value: this.fitPhoneSizeTitle(),
                  dark: this.dark()
                })
                SettingsSegmented({
                  options: ['larger', 'balanced', 'more'],
                  titles: [
                    this.rootText('Larger text'),
                    this.rootText('Balanced'),
                    this.rootText('More space')
                  ],
                  selected: this.fitPhoneSize,
                  dark: this.dark(),
                  onSelect: (value: string) => {
                    this.fitPhoneSize = value;
                    this.writeLocalSetting('alma.screen', 'screen.fitPhoneSize', value);
                  }
                })
              }
              .width('100%')
            }
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

        // --- Voice -------------------------------------------------------
        ListItem() { this.header(this.rootText('Voice')) }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            SettingsRow({
              title: this.rootText('Voice Input'),
              value: this.dictationEngineTitle(),
              showChevron: true,
              dark: this.dark(),
              onTap: () => { this.path = SettingsPage.VOICE_INPUT; }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: "Read Alma's replies aloud",
              subtitle: 'When a turn finishes, read the reply out loud (Core Speech Kit).',
              checked: this.readReplies,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.readReplies = on;
                const context = this.getUIContext().getHostContext();
                if (context !== undefined) SettingsStore.setVoiceReadReplies(context as common.Context, on);
              }
            })
          }
          ListItem() {
            SettingsToggleRow({
              title: this.zh ? '优先使用手机语音' : "Read with the phone's voice",
              subtitle: this.zh ? '关闭时先使用电脑语音，无法连接时再使用手机语音。' : "Use the computer's voice first when this is off.",
              checked: this.phoneFirst,
              dark: this.dark(),
              onToggle: (on: boolean) => {
                this.phoneFirst = on;
                const context = this.getUIContext().getHostContext();
                if (context !== undefined) SettingsStore.setVoicePhoneFirst(context as common.Context, on);
              }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })
        ListItem() {
          SettingsSectionFooter({
            text: "On, her reply to each message you send is read out. Her speaker reads any reply.",
            dark: this.dark()
          })
        }
        // --- About -----------------------------------------------------
        ListItem() { this.header(this.zh ? '关于' : 'About') }
        ListItemGroup({ style: ListItemGroupStyle.CARD }) {
          ListItem() {
            this.labelled(this.zh ? '版本' : 'Version', AppVersion.display())
          }
          ListItem() {
            SettingsRow({
              title: this.zh ? '连接日志' : 'Connection log',
              showChevron: true,
              dark: this.dark(),
              onTap: () => {
                this.path = SettingsPage.LOG;
              }
            })
          }
        }
        .backgroundColor(SettingsStyle.cell(this.dark()))
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()), startMargin: SettingsStyle.PAGE_PAD_X * 2, endMargin: SettingsStyle.PAGE_PAD_X * 2 })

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
      // The first section header sits about 18vp lower on Android's settings
      // sheet than it did with the native list starting directly under the bar.
      .padding({ top: 18 })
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

  private pickVisualEffects(enabled: boolean): void {
    this.visualEffects = enabled;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setVisualEffects(context as common.Context, enabled);
    }
  }

  private pickChatWater(enabled: boolean): void {
    this.chatWater = enabled;
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setChatWater(context as common.Context, enabled);
    }
  }

  private requestNotificationPermission(): void {
    if (this.notificationRequesting) {
      return;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    this.notificationRequesting = true;
    Notifications.requestPermission(context as common.UIAbilityContext)
      .then((_ok: boolean) => {
        this.notificationEnabled = Notifications.isEnabled();
        this.notificationRequesting = false;
      })
      .catch(() => {
        this.notificationEnabled = Notifications.isEnabled();
        this.notificationRequesting = false;
      });
  }

  private openNotificationSettings(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    Notifications.openSettings(context as common.UIAbilityContext)
      .then(() => { this.notificationEnabled = Notifications.isEnabled(); })
      .catch(() => { this.notificationEnabled = Notifications.isEnabled(); });
  }

  private notifyLevelTitle(): string {
    if (this.notifyLevel === 'needs') {
      return this.localized('notify_needs', 'Only when needed');
    }
    if (this.notifyLevel === 'off') {
      return this.localized('notify_off', 'Off');
    }
    return this.localized('notify_all', 'All');
  }

  private notifyBatchTitle(): string {
    if (this.notifyBatch === 60) {
      return this.localized('notify_hour', '1h');
    }
    if (this.notifyBatch === 15) {
      return this.localized('notify_fifteen', '15m');
    }
    if (this.notifyBatch === 5) {
      return this.localized('notify_five', '5m');
    }
    return this.localized('notify_now', 'Now');
  }

  private saveNotifyPrefs(): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      NotifyPrefs.set(context as common.Context, this.notifyLevel, this.notifySound, this.notifyBatch);
    }
  }

  private setNotifyLevel(level: string): void {
    this.notifyLevel = level;
    this.saveNotifyPrefs();
  }

  private setNotifySound(sound: boolean): void {
    this.notifySound = sound;
    this.saveNotifyPrefs();
  }

  private setNotifyBatch(batch: number): void {
    this.notifyBatch = batch;
    this.saveNotifyPrefs();
  }

  private setLeadNotificationPreference(key: string, on: boolean): void {
    const save = this.handlers.saveSettings;
    if (save === undefined || this.leadNotificationBusy) {
      return;
    }
    if (key === 'muteLeadChildNotifications') {
      this.muteLeadChildNotifications = on;
    } else {
      this.notifyLeadChildNeedsYou = on;
    }
    const ui: Record<string, Object> = {};
    ui[key] = on;
    const patch: Record<string, Object> = {};
    patch['ui'] = ui;
    this.leadNotificationBusy = true;
    save(patch)
      .then((settings: AppSettings | undefined) => {
        this.leadNotificationBusy = false;
        if (settings === undefined) {
          this.muteLeadChildNotifications = this.settings.muteLeadChildNotifications;
          this.notifyLeadChildNeedsYou = this.settings.notifyLeadChildNeedsYou;
          return;
        }
        this.muteLeadChildNotifications = settings.muteLeadChildNotifications;
        this.notifyLeadChildNeedsYou = settings.notifyLeadChildNeedsYou;
      })
      .catch(() => {
        this.leadNotificationBusy = false;
        this.muteLeadChildNotifications = this.settings.muteLeadChildNotifications;
        this.notifyLeadChildNeedsYou = this.settings.notifyLeadChildNeedsYou;
      });
  }

  @Builder
  private languagePage() {
    Column() {
      SettingsPageHeader({ title: this.rootText('Language'), dark: this.dark(), onBack: () => { this.path = SettingsPage.ROOT; } })
      List() {
        ForEach(['system', 'zh-Hans', 'zh-Hant', 'en', 'ja', 'ko'], (code: string) => {
          ListItem() {
            SettingsRow({
              title: this.languageName(code),
              value: code === this.appLanguage ? '✓' : '',
              dark: this.dark(),
              onTap: () => {
                this.appLanguage = code;
                this.writeLocalSetting('alma.settings', 'general.language', code);
                const save = this.handlers.saveSettings;
                if (save !== undefined) {
                  const patch: Record<string, Object> = {};
                  const general: Record<string, Object> = {};
                  general['language'] = code;
                  patch['general'] = general;
                  save(patch).catch(() => {});
                }
                this.path = SettingsPage.ROOT;
              }
            })
          }
        }, (code: string) => code)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor(SettingsStyle.bg(this.dark()))
  }

  private languageChoiceTitle(): string {
    return this.languageName(this.appLanguage);
  }

  private languageName(code: string): string {
    if (code === 'zh-Hans') return '简体中文';
    if (code === 'zh-Hant') return '繁體中文';
    if (code === 'ja') return '日本語';
    if (code === 'ko') return '한국어';
    if (code === 'en') return 'English';
    return this.zh ? '跟随系统' : 'System';
  }

  private pickLanguage(): void {
    this.path = SettingsPage.LANGUAGE;
  }

  /** Settings → Quick Phrases: the list the hold on Send offers. */
  @Builder
  private quickPhrasesPage() {
    Column() {
      SettingsPageHeader({
        title: this.rootText('Quick Phrases'),
        dark: this.dark(),
        onBack: () => { this.path = SettingsPage.ROOT; }
      })
      List() {
        ListItemGroup({ header: this.header(this.rootText('Quick Phrases')) }) {
          ForEach(this.quickPhraseRows(), (phrase: string, index: number) => {
            ListItem() {
              Row({ space: 10 }) {
                TextInput({ text: phrase })
                  .layoutWeight(1)
                  .height(40)
                  .backgroundColor(Color.Transparent)
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.fg(this.dark()))
                  .onChange((value: string) => { this.saveQuickPhrase(index, value); })
                Button('−')
                  .fontSize(16)
                  .width(28)
                  .height(28)
                  .borderRadius(14)
                  .fontColor(SettingsStyle.fg(this.dark()))
                  .backgroundColor(SettingsStyle.danger(this.dark()))
                  .onClick(() => { this.deleteQuickPhrase(index); })
              }
              .width('100%')
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
            }
          }, (phrase: string, index: number) => `${index}-${phrase}`)
          if (this.quickPhraseRows().length < QuickPhrases.LIMIT) {
            ListItem() {
              TextInput({ text: this.quickDraft, placeholder: this.rootText('Add a phrase') })
                .height(40)
                .backgroundColor(Color.Transparent)
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.fg(this.dark()))
                .onChange((value: string) => { this.quickDraft = value; })
                .onSubmit(() => { this.addQuickPhrase(); })
            }
            .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(SettingsStyle.cell(this.dark()))
          }
        }
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()) })
        ListItemGroup() {
          ListItem() {
            SettingsToggleRow({
              title: this.rootText('Send Right Away'),
              checked: this.quickSends,
              dark: this.dark(),
              onToggle: (value: boolean) => { this.setQuickSends(value); }
            })
          }
        }
        .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark()) })
        if (this.quickEdited()) {
          ListItemGroup() {
            ListItem() {
              Row() {
                Text(this.rootText('Restore Defaults'))
                  .fontSize(SettingsStyle.text(Tokens.textBody))
                  .fontColor(SettingsStyle.accent(this.dark()))
              }
              .width('100%')
              .height(SettingsStyle.ROW_MIN_HEIGHT)
              .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
              .backgroundColor(SettingsStyle.cell(this.dark()))
              .onClick(() => { this.restoreQuickPhrases(); })
            }
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark()))
  }

  private quickStore(): QuickPhrases | undefined {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return undefined;
    }
    try {
      return new QuickPhrases(preferences.getPreferencesSync(context, { name: 'alma.composer' }));
    } catch (e) {
      return undefined;
    }
  }

  private quickPhraseRows(): string[] {
    const store = this.quickStore();
    if (store === undefined) {
      return [];
    }
    return store.phrases(this.quickDefaults());
  }

  private quickDefaults(): string[] {
    return QuickPhrases.defaults((english: string) => this.rootText(english));
  }

  private quickEdited(): boolean {
    const store = this.quickStore();
    if (store === undefined) {
      return false;
    }
    const saved = store.phrases(this.quickDefaults());
    const defaults = this.quickDefaults();
    return saved.length !== defaults.length || saved.some((phrase: string, index: number) => phrase !== defaults[index]);
  }

  private saveQuickPhrase(index: number, value: string): void {
    const store = this.quickStore();
    if (store === undefined) {
      return;
    }
    const list = this.quickPhraseRows();
    if (index < 0 || index >= list.length) {
      return;
    }
    list[index] = value.replace(/\r?\n/g, ' ');
    store.setPhrases(list).catch(() => {});
    this.quickRevision += 1;
  }

  private deleteQuickPhrase(index: number): void {
    const store = this.quickStore();
    if (store === undefined) {
      return;
    }
    const list = this.quickPhraseRows().filter((phrase: string, at: number) => at !== index);
    store.setPhrases(list).catch(() => {});
    this.quickRevision += 1;
  }

  private addQuickPhrase(): void {
    const store = this.quickStore();
    const phrase = this.quickDraft.trim();
    if (store === undefined || phrase.length === 0 || this.quickPhraseRows().length >= QuickPhrases.LIMIT) {
      return;
    }
    const list = this.quickPhraseRows().concat([phrase]);
    this.quickDraft = '';
    store.setPhrases(list).catch(() => {});
    this.quickRevision += 1;
  }

  private setQuickSends(value: boolean): void {
    const store = this.quickStore();
    if (store === undefined) {
      return;
    }
    this.quickSends = value;
    store.setSendsRightAway(value).catch(() => {});
  }

  private restoreQuickPhrases(): void {
    const store = this.quickStore();
    if (store === undefined) {
      return;
    }
    store.setPhrases(undefined).catch(() => {});
    this.quickRevision += 1;
  }

  private localized(key: string, fallback: string): string {
    try {
      const manager = this.getUIContext().getHostContext()?.resourceManager;
      if (manager === undefined) {
        return fallback;
      }
      switch (key) {
        case 'live_translation_title': return resourceText(manager, $r('app.string.live_translation_title'), fallback);
        case 'live_translation_mode': return resourceText(manager, $r('app.string.live_translation_mode'), fallback);
        case 'live_translation_source': return resourceText(manager, $r('app.string.live_translation_source'), fallback);
        case 'live_translation_target': return resourceText(manager, $r('app.string.live_translation_target'), fallback);
        case 'live_translation_emphasis': return resourceText(manager, $r('app.string.live_translation_emphasis'), fallback);
        case 'live_translation_model': return resourceText(manager, $r('app.string.live_translation_model'), fallback);
        case 'live_translation_footer': return resourceText(manager, $r('app.string.live_translation_footer'), fallback);
        case 'live_translation_off': return resourceText(manager, $r('app.string.live_translation_off'), fallback);
        case 'live_translation_translation': return resourceText(manager, $r('app.string.live_translation_translation'), fallback);
        case 'live_translation_bilingual': return resourceText(manager, $r('app.string.live_translation_bilingual'), fallback);
        case 'live_translation_on_demand': return resourceText(manager, $r('app.string.live_translation_on_demand'), fallback);
        case 'live_translation_original': return resourceText(manager, $r('app.string.live_translation_original'), fallback);
        case 'live_translation_auto': return resourceText(manager, $r('app.string.live_translation_auto'), fallback);
        case 'share_cancel': return resourceText(manager, $r('app.string.share_cancel'), fallback);
        case 'notify_level': return resourceText(manager, $r('app.string.notify_level'), fallback);
        case 'notify_all': return resourceText(manager, $r('app.string.notify_all'), fallback);
        case 'notify_needs': return resourceText(manager, $r('app.string.notify_needs'), fallback);
        case 'notify_off': return resourceText(manager, $r('app.string.notify_off'), fallback);
        case 'notify_sound': return resourceText(manager, $r('app.string.notify_sound'), fallback);
        case 'notify_frequency': return resourceText(manager, $r('app.string.notify_frequency'), fallback);
        case 'notify_now': return resourceText(manager, $r('app.string.notify_now'), fallback);
        case 'notify_five': return resourceText(manager, $r('app.string.notify_five'), fallback);
        case 'notify_fifteen': return resourceText(manager, $r('app.string.notify_fifteen'), fallback);
        case 'notify_hour': return resourceText(manager, $r('app.string.notify_hour'), fallback);
        case 'notify_remote_footer': return resourceText(manager, $r('app.string.notify_remote_footer'), fallback);
        default: return fallback;
      }
    } catch (e) {
      return fallback;
    }
  }

  private liveModeTitle(): string {
    switch (this.liveTranslationMode) {
      case LiveTranslationMode.Translation: return this.localized('live_translation_translation', 'Translation');
      case LiveTranslationMode.Bilingual: return this.localized('live_translation_bilingual', 'Bilingual');
      case LiveTranslationMode.OnDemand: return this.localized('live_translation_on_demand', 'On demand');
      default: return this.localized('live_translation_off', 'Off');
    }
  }

  private languageTitle(code: string, source: boolean): string {
    if (source && code === 'auto') {
      return this.localized('live_translation_auto', 'Auto-detect');
    }
    return LiveTranslationLanguages.title(code, source);
  }

  private pickLiveTranslationMode(): void {
    const rows: string[] = [
      LiveTranslationMode.Off,
      LiveTranslationMode.Translation,
      LiveTranslationMode.Bilingual,
      LiveTranslationMode.OnDemand
    ];
    const names: string[] = [
      this.localized('live_translation_off', 'Off'),
      this.localized('live_translation_translation', 'Translation'),
      this.localized('live_translation_bilingual', 'Bilingual'),
      this.localized('live_translation_on_demand', 'On demand')
    ];
    this.getUIContext().showActionSheet({
      title: this.localized('live_translation_mode', 'Mode'),
      message: '',
      autoCancel: true,
      confirm: { value: this.localized('share_cancel', 'Cancel'), action: () => {} },
      sheets: rows.map((mode: string, index: number): SheetInfo => ({
        title: mode === this.liveTranslationMode ? `✓ ${names[index]}` : names[index],
        action: () => this.setLiveTranslationMode(mode)
      }))
    });
  }

  private pickLiveLanguage(source: boolean): void {
    const rows = source ? LiveTranslationLanguages.sources : LiveTranslationLanguages.targets;
    const selected = source ? this.settings.translationSource : this.settings.translationTarget;
    this.getUIContext().showActionSheet({
      title: this.localized(source ? 'live_translation_source' : 'live_translation_target', source ? 'Source language' : 'Target language'),
      message: '',
      autoCancel: true,
      confirm: { value: this.localized('share_cancel', 'Cancel'), action: () => {} },
      sheets: rows.map((language): SheetInfo => ({
        title: language.code === selected ? `✓ ${this.languageTitle(language.code, source)}` : this.languageTitle(language.code, source),
        action: () => this.setLiveLanguage(source, language.code)
      }))
    });
  }

  private setLiveLanguage(source: boolean, code: string): void {
    const save = this.handlers.saveSettings;
    if (save === undefined) {
      return;
    }
    const values: Record<string, Object> = {};
    values['source'] = source ? code : this.settings.translationSource;
    values['target'] = source ? this.settings.translationTarget : code;
    const patch: Record<string, Object> = {};
    patch['liveTranslation'] = values;
    save(patch).catch(() => {});
  }

  private setLiveTranslationMode(mode: string): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setLiveTranslationMode(context as common.Context, mode);
    }
  }

  private pickLiveTranslationEmphasis(): void {
    const original = this.localized('live_translation_original', 'Original');
    const translation = this.localized('live_translation_translation', 'Translation');
    this.getUIContext().showActionSheet({
      title: this.localized('live_translation_emphasis', 'Emphasize'),
      message: '',
      autoCancel: true,
      confirm: { value: this.localized('share_cancel', 'Cancel'), action: () => {} },
      sheets: [
        { title: `${this.liveTranslationFirst ? '' : '✓ '}${original}`, action: () => this.setLiveTranslationEmphasis(false) },
        { title: `${this.liveTranslationFirst ? '✓ ' : ''}${translation}`, action: () => this.setLiveTranslationEmphasis(true) }
      ]
    });
  }

  private setLiveTranslationEmphasis(translation: boolean): void {
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      SettingsStore.setLiveTranslationEmphasis(context as common.Context, translation);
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
    return this.themeMode === 'dark' ? true : this.themeMode === 'light' ? false : systemDark(context);
  }
}

/** An empty JSON map without an untyped object literal (ArkTS rule). */
class EmptyJsonMap {
  readonly values: Record<string, Object> = {};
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
  static of(mode: string, zh: boolean = false): string {
    if (mode === 'light') {
      return zh ? '浅色' : 'Light';
    }
    if (mode === 'dark') {
      return zh ? '深色' : 'Dark';
    }
    return zh ? '跟随系统' : 'System';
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

