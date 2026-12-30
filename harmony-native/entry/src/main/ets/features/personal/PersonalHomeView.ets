import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import {
  BotPastChat,
  BotRoom,
  BotTemplate,
  PersonalActivity,
  PersonalApproval,
  PersonalBot,
  PersonalBotOrdering,
  PersonalBotOverview,
  PersonalBotRunContext,
  BotRoomModels,
  PersonalMemory,
  PersonalMoney,
  PersonalOverview,
  PersonalRun,
  PersonalRoutine,
  PersonalToday,
  PersonalTodayRow,
  PersonalTodayFile
} from '../../core/personal/PersonalModels';
import { WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { Palette, StatusColors, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';
import { barGlass } from '../../design/Glass';
import { systemDark } from '../settings/SettingsTheme';
import { BotAvatarView } from './BotAvatarView';
import { BotDetailView } from './BotDetailView';
import { MemoryView } from './MemoryView';
import { PersonalRunsView } from './PersonalRunsView';
import { RoutineDetailView } from './RoutineDetailView';
import { PastChatsView } from './PastChatsView';
import { CreateBotRoomView } from './CreateBotRoomView';

/** Height of the floating mascot and tab switcher, including its outer inset. */
const PERSONAL_HEADER_HEIGHT: number = 112;

/** One Today span: its anchor day and how many days it covers. */
interface TodayWindow {
  date: Date;
  days: number;
}

/** Rows within one Today group, constructed only as their List items approach. */
class PersonalTodayRows implements IDataSource {
  private rows: PersonalTodayRow[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): PersonalTodayRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((row: DataChangeListener) => row !== listener);
  }

  replace(rows: PersonalTodayRow[]): void {
    this.rows = rows;
    for (const listener of this.listeners) {
      listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
    }
  }
}

/** Alma's personal home, with the companion chat, Today and Bots & Rooms. */
@Component
export struct PersonalHomeView {
  // The transport owns live promises; keep it outside ArkUI's observed props.
  getClient: () => BotsClient | undefined = () => undefined;
  themeMode: string = 'system';
  @Prop @Watch('connectionChanged') connected: boolean = false;
  models: ModelInfo[] = [];
  onOpenThreadId: ((id: string, title?: string, messageId?: string,
    fallbackThreadId?: string, fallbackPaneId?: string) => void) | undefined = undefined;
  onOpenHerdrPane: ((paneId: string, title?: string) => void) | undefined = undefined;
  onPersonalThreadReady: ((id: string) => void) | undefined = undefined;
  @Prop personalThreadId: string = '';
  /** Initial page requested by the list's Bots / Manage controls. */
  @Prop initialPage: string = 'home';
  onSearch: (() => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  @BuilderParam chatContent: () => void = this.emptyChatContent;

  @State private page: string = 'home';
  @State private returnPage: string = 'home';
  @State private bots: PersonalBot[] = [];
  @State private botRunContext: PersonalBotRunContext = new PersonalBotRunContext();
  @State private botsArranged: boolean | undefined = undefined;
  @State private showBotsOrder: boolean = false;
  @State private orderedBotIds: string[] = [];
  @State private draggingBotId: string = '';
  @State private botOrderError: string = '';
  private botOrderGeneration: number = 0;
  @State private rooms: BotRoom[] = [];
  @State private templates: BotTemplate[] = [];
  @State private memories: PersonalMemory[] = [];
  @State private routines: PersonalRoutine[] = [];
  @State private routinesLoading: boolean = false;
  @State private activity: PersonalActivity = new PersonalActivity();
  @State private activityAvailable: boolean = false;
  @State private decidingApproval: string = '';
  @State private quietExpanded: boolean = false;
  @State private openRoutine: PersonalRoutine | undefined = undefined;
  @State private showDetailSheet: boolean = false;
  @State private creatingRoom: boolean = false;
  @State private roomWrite: boolean = false;
  @State private roomPreselected: string = '';
  @State private routineError: string = '';
  @State private overview: PersonalOverview = new PersonalOverview();
  @State private today: PersonalToday = new PersonalToday();
  @State private todaySpan: string = 'today';
  @State private todayLoadingSpan: string = '';
  private todayPages: Map<string, PersonalToday> = new Map<string, PersonalToday>();
  private todayCacheDay: string = '';
  private readonly todayAttentionRows: PersonalTodayRows = new PersonalTodayRows();
  private readonly todayQuietRows: PersonalTodayRows = new PersonalTodayRows();
  private readonly todayPartRows: PersonalTodayRows[] = [
    new PersonalTodayRows(), new PersonalTodayRows(), new PersonalTodayRows(), new PersonalTodayRows()
  ];
  @State private openBot: PersonalBot | undefined = undefined;
  @State private loading: boolean = true;
  @State private working: string = '';
  @State private error: string = '';
  private zh: boolean = false;

  @Builder
  private emptyChatContent() {
  }

  private connectionChanged(): void {
    if (this.connected) {
      this.reload();
      if (this.page === 'routines') { this.loadRoutines(); }
    }
  }

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.page = this.initialPage;
    this.reload();
    this.refreshTodayRows();
    if (this.initialPage === 'routines') {
      this.loadRoutines();
    }
  }

  build() {
    Column() {
      if (this.page === 'bot' && this.openBot !== undefined) {
        BotDetailView({
          bot: this.openBot,
          client: this.getClient(),
          bots: this.bots,
          models: this.models,
          runContext: this.botRunContext,
          dark: this.dark(),
          onBack: () => { this.closeBot(); },
          onUpdated: (bot: PersonalBot) => { this.onBotUpdated(bot); },
          onNewRoom: (id: string) => { this.openRoomCreator(id); },
          onOpenThread: (id: string, title?: string) => { this.openThread(id, title); }
        })
      } else if (this.page === 'memory') {
        MemoryView({
          client: this.getClient(),
          dark: this.dark(),
          onClose: () => { this.page = this.returnPage; }
        })
      } else if (this.page === 'runs') {
        PersonalRunsView({
          client: this.getClient(),
          overview: this.overview,
          dark: this.dark(),
          onOpenThread: (id: string) => { this.openThread(id); },
          onOverview: (overview: PersonalOverview) => { this.overview = overview; },
          onClose: () => { this.page = this.returnPage; }
        })
      } else if (this.page === 'home' || this.page === 'today' || this.page === 'routines') {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.page === 'home') {
            // The iOS home is an empty Alma conversation until its first
            // message. ChatView creates the server thread only on that send.
            this.chatContent()
          } else if (this.loading) {
            Column() {
              LoadingProgress().width(30).height(30)
            }
            .width('100%').height('100%').justifyContent(FlexAlign.Center)
          } else if (this.page === 'today') {
            this.todayPage()
          } else {
            this.routinesPage()
          }
          Column() {
            this.personalHeader()
          }
          .width('100%')
          .align(Alignment.TopStart)
        }
        .width('100%').height('100%')
      } else {
        this.header()
        if (this.loading) {
          Column() {
            LoadingProgress().width(30).height(30)
            Text('Loading your personal home…').fontSize(Tokens.textBody).fontColor(this.secondary())
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (this.page === 'bots') {
          this.directory()
        } else if (this.page === 'today') {
          this.todayPage()
        } else if (this.page === 'routines') {
          this.routinesPage()
        } else if (this.page === 'overview') {
          this.homePage()
        } else {
          this.homePage()
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindSheet($$this.showDetailSheet, this.personalDetail(), {
      detents: this.creatingRoom ? [SheetSize.LARGE] : [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: !this.creatingRoom,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.openRoutine = undefined; this.creatingRoom = false; },
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.roomWrite) { action.dismiss(); }
      }
    })
  }

  @Builder
  private personalDetail() {
    if (this.creatingRoom) {
      CreateBotRoomView({
        client: this.getClient(),
        bots: this.bots,
        preselected: this.roomPreselected,
        dark: this.dark(),
        zh: this.zh,
        busy: $roomWrite,
        onCancel: () => { this.showDetailSheet = false; },
        onCreated: (room: BotRoom) => {
          this.rooms = this.rooms.filter((entry: BotRoom) => entry.threadId !== room.threadId).concat(room);
          this.showDetailSheet = false;
          this.openThread(room.threadId, room.title);
        }
      })
    } else if (this.openRoutine !== undefined) {
      this.routineDetail()
    } else {
      this.pastChats()
    }
  }

  private openRoomCreator(preselected: string = ''): void {
    if (!this.connected || !this.bots.some((bot: PersonalBot) => bot.enabled)) { return; }
    this.roomPreselected = preselected;
    this.creatingRoom = true;
    this.showDetailSheet = true;
  }

  @Builder
  private pastChats() {
    PastChatsView({
      bot: PersonalBot.companion(this.bots),
      currentId: this.overview.threadId,
      client: this.getClient(),
      dark: this.dark(),
      zh: this.zh,
      onOpen: (chat: BotPastChat) => {
        this.showDetailSheet = false;
        this.openThread(chat.id, chat.title);
      }
    })
  }

  private openPastChats(): void {
    this.openRoutine = undefined;
    this.showDetailSheet = true;
  }

  /** Alma's chat is the phone's home, with her face and page switch floating above it. */
  @Builder
  private personalHeader() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Row({ space: 8 }) {
          IconButton({
            doubleMessage: true, iconSize: 20, diameter: 48, filled: true,
            rimColor: this.dark() ? 'rgba(255, 255, 255, 0.16)' : '#e7e7e9',
            dark: this.dark(), label: this.zh ? '聊天' : 'Chats', onTap: () => { this.onSearch?.(); }
          })
          Blank()
          IconButton({
            icon: $r('sys.symbol.timer'), iconSize: 21, diameter: 48, filled: true,
            rimColor: this.dark() ? 'rgba(255, 255, 255, 0.16)' : '#e7e7e9',
            dark: this.dark(), label: this.zh ? '例行任务' : 'Routines',
            onTap: () => { this.returnPage = this.page; this.page = 'runs'; }
          })
          IconButton({
            icon: $r('sys.symbol.ellipsis_circle'), iconSize: 21, diameter: 48, filled: true,
            rimColor: this.dark() ? 'rgba(255, 255, 255, 0.16)' : '#e7e7e9',
            dark: this.dark(), label: 'Personal options', onTap: () => { this.personalMenu(); }
          })
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })

        this.personalMascot(72)
      }
      .width('100%').height(72)

      Row({ space: 4 }) {
        Blank().layoutWeight(1)
        Row({ space: 0 }) {
          this.homeTab(this.zh ? '对话' : 'Chat', 'home')
          this.homeTab(this.zh ? '今日' : 'Today', 'today')
          this.homeTab(this.zh ? '例行任务' : 'Routines', 'routines')
        }
        .height(36)
        .padding({ left: 4, right: 4, top: 3, bottom: 3 })
        .backgroundColor(barGlass(this.dark()).fill)
        .backdropBlur(barGlass(this.dark()).blur)
        .borderRadius(22)
        .border({ width: 0.9, color: this.dark() ? 'rgba(255, 255, 255, 0.20)' : '#e5e5e8' })
        Blank().layoutWeight(1)
      }
      .width('100%')
      .height(36)
      .margin({ top: 0 })
    }
    .width('100%')
    .padding({ top: 2, bottom: 2 })
    .backgroundColor(this.dark() ? 'rgba(26, 26, 30, 0.22)' : 'rgba(255, 255, 255, 0.22)')
    .backdropBlur(20)
  }

  @Builder
  private startPersonalChat() {
    Column({ space: Tokens.spaceMd }) {
      this.avatar(PersonalBot.companion(this.bots), 72)
      Text(this.zh ? '和 Alma 开始聊天' : 'Start a conversation with Alma')
        .fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center)
      Button(this.zh ? '打开聊天' : 'Open Alma chat')
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
        .height(42).borderRadius(21)
        .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
        .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
        .onClick(() => { this.openAlma(); })
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center)
    .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, top: 106 })
  }

  @Builder
  private homeTab(title: string, destination: string) {
    Button(title)
      .fontSize(this.zh ? 15 : Tokens.textCaption)
      .fontWeight(this.page === destination ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.page === destination ? this.fg() : this.secondary())
      .backgroundColor(Color.Transparent)
      .borderRadius(18)
      .height(30)
      .padding({ left: 13, right: 13 })
      .onClick(() => {
        this.page = destination;
        if (destination === 'routines') {
          this.loadRoutines();
        }
      })
  }

  private personalMenu(): void {
    this.getUIContext().showActionSheet({
      title: this.zh ? 'Alma' : 'Alma',
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: [
        { title: this.zh ? '过往对话' : 'Past Chats', action: () => { this.openPastChats(); } },
        { title: this.zh ? 'Bots 与 Rooms' : 'Bots & Rooms', action: () => { this.page = 'bots'; } },
        { title: this.zh ? '关于你' : 'About you', action: () => { this.openMemory(); } },
        { title: this.zh ? '首页概览' : 'Home overview', action: () => { this.page = 'overview'; } }
      ]
    });
  }

  @Builder
  private header() {
    Column({ space: 4 }) {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true,
          dark: this.dark(), label: 'Back', onTap: () => {
            if (this.page !== 'home') {
              this.page = 'home';
            } else {
              this.onClose?.();
            }
          }
        })
        // The title owns the whole row: squeezed against three tab buttons it
        // clipped to "Bots & ..." at phone width.
        Text(this.page === 'routines' ? (this.zh ? '例行任务' : 'Routines')
          : (this.page === 'bots' ? 'Bots & Rooms' : (this.page === 'today' ? 'Today' : 'Personal')))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.page !== 'bots' && this.page !== 'today') {
          Button(this.zh ? '运行任务' : 'Runs')
            .fontSize(Tokens.textCaption).height(32).borderRadius(9)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => {
              this.returnPage = this.page;
              this.page = 'runs';
            })
        }
      }
      .width('100%')
      // The page switch: Today / Routines / Bots, as its own row under the
      // title so each label keeps its full word.
      Row({ space: Tokens.spaceSm }) {
        Button('Today').fontSize(Tokens.textCaption).height(32).borderRadius(9).layoutWeight(1)
          .fontColor(this.page === 'today' ? Palette.primaryForeground : this.secondary())
          .backgroundColor(this.page === 'today' ? (this.dark() ? Palette.primaryDark : Palette.primary) : Color.Transparent)
          .onClick(() => { this.page = this.page === 'today' ? 'home' : 'today'; })
        Button(this.zh ? '例行任务' : 'Routines').fontSize(Tokens.textCaption).height(32).borderRadius(9).layoutWeight(1)
          .fontColor(this.page === 'routines' ? Palette.primaryForeground : this.secondary())
          .backgroundColor(this.page === 'routines' ? (this.dark() ? Palette.primaryDark : Palette.primary) : Color.Transparent)
          .onClick(() => {
            this.page = this.page === 'routines' ? 'home' : 'routines';
            if (this.page === 'routines') {
              this.loadRoutines();
            }
          })
        Button('Bots').fontSize(Tokens.textCaption).height(32).borderRadius(9).layoutWeight(1)
          .fontColor(this.page === 'bots' ? Palette.primaryForeground : this.secondary())
          .backgroundColor(this.page === 'bots' ? (this.dark() ? Palette.primaryDark : Palette.primary) : Color.Transparent)
          .onClick(() => { this.page = this.page === 'bots' ? 'home' : 'bots'; })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private homePage() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        this.companionCard()
        this.todayCard()
        this.botSection()
        this.roomSection()
        this.memorySection()
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd)
        }
        Button('Refresh personal home')
          .fontSize(Tokens.textCaption).height(34).borderRadius(9)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.reload(); })
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private companionCard() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceMd }) {
        this.avatar(PersonalBot.companion(this.bots), 56)
        Column({ space: 3 }) {
          Text('Alma').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
          Text(PersonalBot.companion(this.bots).description.length > 0 ? PersonalBot.companion(this.bots).description : 'Your personal companion')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      Button(this.working === 'alma' ? 'Opening…' : 'Open Alma chat')
        .width('100%').height(42).borderRadius(12)
        .fontSize(Tokens.textBody).fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
        .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
        .enabled(this.working.length === 0)
        .onClick(() => { this.openAlma(); })
      Button(this.zh ? '过往对话' : 'Past Chats')
        .height(36).fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
        .enabled(this.connected).onClick(() => { this.openPastChats(); })
      if (this.overview.running > 0 || this.overview.pendingApprovals > 0) {
        Text(`${this.overview.running} running · ${this.overview.pendingApprovals} waiting for you`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private todayCard() {
    Column({ space: Tokens.spaceSm }) {
      Row() {
        Text('Today').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Button('See all').fontSize(Tokens.textCaption).height(28).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.page = 'today'; })
      }.width('100%')
      if (this.today.attention.length === 0 && this.today.items.length === 0 && this.today.running === 0) {
        Text('Nothing yet today').fontSize(Tokens.textCaption).fontColor(this.secondary())
      } else {
        if (this.today.running > 0) {
          Text(`${this.today.running} background ${this.today.running === 1 ? 'run' : 'runs'} in progress`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        ForEach(this.today.attention.slice(0, 2).concat(this.today.items.slice(0, 3)), (row: PersonalTodayRow) => {
          this.todayRow(row)
        }, (row: PersonalTodayRow) => row.id)
      }
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private botSection() {
    Column({ space: Tokens.spaceSm }) {
      this.sectionHeader('Bots', 'All bots', () => { this.page = 'bots'; })
      if (this.bots.length === 0) {
        Text('No bots yet').fontSize(Tokens.textCaption).fontColor(this.secondary())
      } else {
        ForEach(this.bots.slice(0, 4), (bot: PersonalBot) => {
          this.botRow(bot, false)
        }, (bot: PersonalBot) => bot.id)
      }
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private roomSection() {
    Column({ space: Tokens.spaceSm }) {
      this.sectionHeader('Rooms', 'Manage', () => { this.page = 'bots'; })
      if (this.rooms.length === 0) {
        Text('No rooms yet').fontSize(Tokens.textCaption).fontColor(this.secondary())
      } else {
        ForEach(this.rooms.slice(0, 4), (room: BotRoom) => {
          this.roomRow(room)
        }, (room: BotRoom) => room.threadId)
      }
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private memorySection() {
    Column({ space: Tokens.spaceSm }) {
      this.sectionHeader('About you', 'See all', () => { this.openMemory(); })
      if (this.memories.length === 0) {
        Text('Alma’s saved memories will appear here.').fontSize(Tokens.textCaption).fontColor(this.secondary())
      } else {
        ForEach(this.memories.slice(0, 3), (memory: PersonalMemory) => {
          Text(memory.content).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2).width('100%')
        }, (memory: PersonalMemory) => memory.id)
      }
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private directory() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Column({ space: Tokens.spaceSm }) {
          Row({ space: Tokens.spaceSm }) {
            Text('Bots').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
            if (this.canOrderBots()) {
              Button($r('app.string.personal_bots_arrange'))
                .fontSize(Tokens.textCaption).height(28).fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .onClick(() => { this.openBotsOrder(); })
                .bindSheet($$this.showBotsOrder, this.botOrderSheet(), {
                  detents: [SheetSize.MEDIUM, SheetSize.LARGE],
                  showClose: true,
                  backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
                  onWillDismiss: (action: DismissSheetAction) => {
                    if (this.draggingBotId.length === 0) { action.dismiss(); }
                  }
                })
            }
            Button('Refresh').fontSize(Tokens.textCaption).height(28).fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .onClick(() => { this.reload(); })
          }.width('100%')
          ForEach(this.bots, (bot: PersonalBot) => {
            this.botRow(bot, true)
          }, (bot: PersonalBot) => bot.id)
          if (this.bots.length === 0) {
            Text('No bots found.').fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
        }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
        Column({ space: Tokens.spaceSm }) {
          Row({ space: Tokens.spaceSm }) {
            Text('Rooms').layoutWeight(1).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            if (this.bots.some((bot: PersonalBot) => bot.enabled)) {
              Button(this.zh ? '新建房间' : 'New Room')
                .height(32).fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .enabled(this.connected).onClick(() => { this.openRoomCreator(); })
            }
          }.width('100%')
          ForEach(this.rooms, (room: BotRoom) => {
            this.roomRow(room)
          }, (room: BotRoom) => room.threadId)
          if (this.rooms.length === 0) {
            Text('No rooms yet.').fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
        }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
        if (this.templates.length > 0) {
          Column({ space: Tokens.spaceSm }) {
            Text('Create from a template').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            ForEach(this.templates, (template: BotTemplate) => {
              Row({ space: Tokens.spaceSm }) {
                Column({ space: 2 }) {
                  Text(template.name).fontSize(Tokens.textBody).fontColor(this.fg())
                  Text(template.summary).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button('Add').fontSize(Tokens.textCaption).height(32).borderRadius(8)
                  .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                  .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                  .onClick(() => { this.addTemplate(template); })
              }.width('100%').padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
            }, (template: BotTemplate) => template.id)
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd)
        }
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private botOrderSheet() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Text($r('app.string.personal_bots_arrange'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Button($r('app.string.boards_done'))
          .height(34).fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.showBotsOrder = false; })
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceXs })
      if (this.botOrderError.length > 0) {
        Text(this.botOrderError).fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive)
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }
      List() {
        ForEach(this.orderedBotIds, (id: string, index: number) => {
          ListItem() {
            Row({ space: Tokens.spaceSm }) {
              this.avatar(this.botForOrder(id), 28)
              Text(this.botForOrder(id).name).fontSize(Tokens.textBody).fontColor(this.fg())
                .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(16).fontColor([this.secondary()])
            }
            .width('100%').height(52).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
            .backgroundColor(this.draggingBotId === id ? this.avatarColor() : this.cardColor())
          }
          .onDragStart(() => { this.draggingBotId = id; })
          .onDrop(() => {
            if (this.draggingBotId.length > 0 && this.draggingBotId !== id) {
              const from = this.orderedBotIds.indexOf(this.draggingBotId);
              if (from >= 0) {
                this.orderedBotIds = this.moveBotId(this.orderedBotIds, from, index);
                this.saveBotOrder(this.orderedBotIds);
              }
            }
            this.draggingBotId = '';
            return true;
          })
        }, (id: string) => id)
        ListItem() {
          Row() {
            Text($r('app.string.personal_bots_restore_order'))
              .fontSize(Tokens.textBody)
              .fontColor(this.botsArranged === true ? this.dark() ? Palette.primaryDark : Palette.primary : this.secondary())
              .layoutWeight(1)
          }
          .width('100%').height(52).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
          .backgroundColor(this.cardColor())
          .onClick(() => { if (this.botsArranged === true) this.saveBotOrder([]); })
        }
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      .divider({ strokeWidth: 0.5, color: this.dark() ? '#3c3c42' : '#e5e5e8' })
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private canOrderBots(): boolean {
    return this.connected && this.botsArranged !== undefined && PersonalBotOrdering.orderable(this.bots).length > 1;
  }

  private openBotsOrder(): void {
    this.orderedBotIds = PersonalBotOrdering.orderable(this.bots).map((bot: PersonalBot) => bot.id);
    this.botOrderError = '';
    this.showBotsOrder = true;
  }

  private botForOrder(id: string): PersonalBot {
    return this.bots.find((bot: PersonalBot) => bot.id === id) ?? new PersonalBot();
  }

  private moveBotId(ids: string[], from: number, to: number): string[] {
    if (from < 0 || from >= ids.length || to < 0 || to >= ids.length || from === to) return ids;
    const next = ids.slice();
    const moved = next.splice(from, 1)[0];
    next.splice(to, 0, moved);
    return next;
  }

  /** Optimistically mirror the mobile order, restoring both fields on failure. */
  private saveBotOrder(ids: string[]): void {
    const client = this.getClient();
    if (client === undefined) return;
    const beforeBots = this.bots.slice();
    const beforeArranged = this.botsArranged;
    const beforeIds = this.orderedBotIds.slice();
    const request = ++this.botOrderGeneration;
    this.botOrderError = '';
    if (ids.length > 0) this.bots = PersonalBotOrdering.inOrder(this.bots, ids);
    this.botsArranged = ids.length > 0;
    client.orderBots(ids).then(() => {
      if (request !== this.botOrderGeneration) return;
      client.botsOverview().then((overview: PersonalBotOverview) => {
        if (request !== this.botOrderGeneration) return;
        this.bots = overview.bots;
        this.templates = overview.templates;
        this.botsArranged = overview.arranged;
        this.orderedBotIds = PersonalBotOrdering.orderable(overview.bots).map((bot: PersonalBot) => bot.id);
      }).catch(() => {});
    }).catch((error: Error) => {
      if (request !== this.botOrderGeneration) return;
      this.bots = beforeBots;
      this.botsArranged = beforeArranged;
      this.orderedBotIds = beforeIds;
      this.botOrderError = error.message;
      client.botsOverview().then((overview: PersonalBotOverview) => {
        if (request !== this.botOrderGeneration) return;
        this.bots = overview.bots;
        this.templates = overview.templates;
        this.botsArranged = overview.arranged;
        this.orderedBotIds = PersonalBotOrdering.orderable(overview.bots).map((bot: PersonalBot) => bot.id);
      }).catch(() => {});
    });
  }

  @Builder
  private todayPage() {
    List() {
      ListItem() {
        this.todayHeading()
      }
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: PERSONAL_HEADER_HEIGHT + 14, bottom: Tokens.spaceXs })

      if (this.today.attention.length > 0) {
        ListItemGroup({ header: this.todaySectionHeader(this.zh ? '需要你' : 'Needs you', this.today.attention.length, true),
          style: ListItemGroupStyle.CARD }) {
          LazyForEach(this.todayAttentionRows, (row: PersonalTodayRow, index: number) => {
            ListItem() { this.todayLazyRow(row, index < this.todayAttentionRows.totalCount() - 1) }
          }, (row: PersonalTodayRow) => row.id)
        }
      }
      ForEach([0, 1, 2, 3], (part: number) => {
        if (this.todayRowsForPart(part).length > 0) {
          ListItemGroup({ header: this.todaySectionHeader(this.todayPartTitle(part),
            this.todayRowsForPart(part).length, false),
            style: ListItemGroupStyle.CARD }) {
            LazyForEach(this.todayPartRows[part], (row: PersonalTodayRow, index: number) => {
              ListItem() { this.todayLazyRow(row, index < this.todayPartRows[part].totalCount() - 1) }
            }, (row: PersonalTodayRow) => row.id)
          }
        }
      }, (part: number) => `${part}`)
      if (this.today.quiet.length > 0) {
        ListItem() { this.quietTodayRow() }
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
        if (this.quietExpanded) {
          ListItemGroup({ header: this.todaySectionHeader(this.zh ? '安静' : 'Quiet', this.today.quiet.length, false),
            style: ListItemGroupStyle.CARD }) {
            LazyForEach(this.todayQuietRows, (row: PersonalTodayRow, index: number) => {
              ListItem() { this.todayLazyRow(row, index < this.todayQuietRows.totalCount() - 1) }
            }, (row: PersonalTodayRow) => row.id)
          }
        }
      }
      if (this.today.attention.length + this.today.items.length + this.today.quiet.length === 0) {
        ListItem() {
          Column({ space: Tokens.spaceSm }) {
            if (this.todayLoadingSpan === this.todaySpan) {
              LoadingProgress().width(24).height(24)
            } else {
              SymbolGlyph($r('sys.symbol.clock')).fontSize(22).fontColor([this.secondary()])
              Text(this.todayEmptyText()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.secondary())
            }
          }
          .width('100%').padding({ top: 28, bottom: 28 }).justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center).backgroundColor(this.cardColor()).borderRadius(20)
        }
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      }
      if (this.error.length > 0) {
        ListItem() {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: 40 })
      } else {
        ListItem() {
          Row() { Blank().height(40) }
        }
      }
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private routinesPage() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        this.routinesHeading()
        this.routineActivity()
        if (this.routinesLoading && this.routines.length === 0) {
          ForEach([0, 1, 2], (index: number) => {
            Row({ space: Tokens.spaceMd }) {
              Circle().width(32).height(32).fill(this.dark() ? '#34343a' : '#ededf1')
              Column({ space: Tokens.spaceSm }) {
                Row().width(120).height(10).borderRadius(5).backgroundColor(this.avatarColor())
                Row().width('65%').height(8).borderRadius(4).backgroundColor(this.avatarColor())
              }
            }
            .width('100%').height(76).padding(Tokens.spaceMd)
            .backgroundColor(this.cardColor()).borderRadius(20)
          }, (index: number) => `${index}`)
        } else {
          ForEach(this.routines, (routine: PersonalRoutine) => {
            this.routineCard(routine)
          }, (routine: PersonalRoutine) => `${routine.id}/${routine.enabled}/${routine.name}/${routine.schedule}`)
        }
        if (this.routineError.length > 0) {
          Text(this.routineError).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd)
        }
        this.newRoutineCard()
      }
      .width('100%')
      // Match the Android / iOS routine page inset below the floating header.
      // Index already applies the system status and navigation safe areas.
      .padding({
        left: Tokens.spaceMd,
        right: Tokens.spaceMd,
        top: PERSONAL_HEADER_HEIGHT + 12,
        bottom: 32
      })
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
  }

  @Builder
  private todayHeading() {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 3 }) {
        Text(this.todayHeadingTitle())
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg()).maxLines(1)
        Text(this.todaySummary())
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Row({ space: 2 }) {
        this.todaySpanButton('today', this.zh ? '今天' : 'Today')
        this.todaySpanButton('yesterday', this.zh ? '昨天' : 'Yesterday')
        this.todaySpanButton('earlier', this.zh ? '更早' : 'Earlier')
      }
      .padding(3)
      .backgroundColor(this.cardColor())
      .borderRadius(16)
    }
    .width('100%').padding({ left: 4, right: 4, bottom: 2 })
  }

  @Builder
  private todaySpanButton(span: string, label: string) {
    Button(label)
      .fontSize(11)
      .fontWeight(this.todaySpan === span ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.todaySpan === span ? Palette.primaryForeground : this.secondary())
      .height(28)
      .padding({ left: 8, right: 8 })
      .borderRadius(13)
      .backgroundColor(this.todaySpan === span
        ? (this.dark() ? Palette.primaryDark : Palette.primary)
        : Color.Transparent)
      .onClick(() => { this.selectTodaySpan(span); })
  }

  private selectTodaySpan(span: string): void {
    if (this.todaySpan === span) return;
    this.todaySpan = span;
    this.error = '';
    const cached = this.todayPages.get(span);
    this.today = cached ?? new PersonalToday();
    this.refreshTodayRows();
    if (cached === undefined) {
      this.loadToday(span);
    } else {
      this.todayLoadingSpan = '';
    }
  }

  private todayWindow(span: string): TodayWindow {
    const date = new Date();
    date.setHours(12, 0, 0, 0);
    if (span === 'yesterday') {
      date.setDate(date.getDate() - 1);
    } else if (span === 'earlier') {
      date.setDate(date.getDate() - 2);
    }
    const window: TodayWindow = { date: date, days: span === 'earlier' ? 7 : 1 };
    return window;
  }

  private todayDateString(date: Date): string {
    const year = `${date.getFullYear()}`.padStart(4, '0');
    const month = `${date.getMonth() + 1}`.padStart(2, '0');
    const day = `${date.getDate()}`.padStart(2, '0');
    return `${year}-${month}-${day}`;
  }

  private todayHeadingTitle(): string {
    const locale = this.zh ? 'zh-CN' : 'en-US';
    const window = this.todayWindow(this.todaySpan);
    if (this.todaySpan !== 'earlier') {
      return window.date.toLocaleDateString(locale, { month: 'short', day: 'numeric', weekday: 'short' });
    }
    const from = new Date(window.date.getTime());
    from.setDate(from.getDate() - 6);
    return `${from.toLocaleDateString(locale, { month: 'short', day: 'numeric' })} – ${window.date.toLocaleDateString(locale, { month: 'short', day: 'numeric' })}`;
  }

  private todayEmptyText(): string {
    if (this.todaySpan === 'yesterday') return this.zh ? '昨天还没有活动' : 'Nothing yesterday';
    if (this.todaySpan === 'earlier') return this.zh ? '这几天还没有活动' : 'Nothing in these days';
    return this.zh ? '今天还没有活动' : 'Nothing yet today';
  }

  @Builder
  private todaySectionHeader(title: string, count: number, needsYou: boolean) {
    Row({ space: Tokens.spaceXs }) {
      Text(title).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
        .fontColor(needsYou ? this.fg() : this.secondary()).maxLines(1)
      if (needsYou) {
        Text(`${count}`).fontSize(10).fontWeight(FontWeight.Bold)
          .fontColor(this.dark() ? Palette.foregroundDark : '#ffffff')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(this.dark() ? StatusColors.waitingDark : StatusColors.waiting).borderRadius(10)
      }
    }
    .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceXs })
  }

  @Builder
  private todayLazyRow(row: PersonalTodayRow, divider: boolean) {
    Column() {
      this.todayRow(row)
      if (divider) {
        Divider().color(this.dark() ? '#3d3d44' : '#e5e5e8').strokeWidth(0.5).margin({ left: 42 })
      }
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
    .backgroundColor(this.cardColor())
  }

  @Builder
  private quietTodayRow() {
    Row({ space: Tokens.spaceSm }) {
      SymbolGlyph($r('sys.symbol.moon')).fontSize(15).fontColor([this.secondary()])
      Text(this.zh ? `${this.today.quiet.length} 项没有新消息` : `${this.today.quiet.length} more with nothing to report`)
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.secondary()).layoutWeight(1).maxLines(1)
      Text(this.quietExpanded ? '⌃' : '⌄').fontSize(Tokens.textCaption).fontColor(this.secondary())
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .backgroundColor(this.cardColor()).borderRadius(18)
    .onClick(() => { this.quietExpanded = !this.quietExpanded; })
  }

  private refreshTodayRows(): void {
    this.todayAttentionRows.replace(this.today.attention);
    this.todayQuietRows.replace(this.today.quiet);
    for (let part = 0; part < this.todayPartRows.length; part++) {
      this.todayPartRows[part].replace(this.todayRowsForPart(part));
    }
  }

  @Builder
  private unusedTodaySection(title: string, rows: PersonalTodayRow[], needsYou: boolean) {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceXs }) {
        Text(title).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(needsYou ? this.fg() : this.secondary()).maxLines(1)
        if (needsYou) {
          Text(`${rows.length}`).fontSize(10).fontWeight(FontWeight.Bold)
            .fontColor(this.dark() ? Palette.foregroundDark : '#ffffff')
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor(this.dark() ? StatusColors.waitingDark : StatusColors.waiting).borderRadius(10)
        }
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
      Column() {
        ForEach(rows, (row: PersonalTodayRow, index: number) => {
          this.todayRow(row)
          if (index < rows.length - 1) {
            Divider().color(this.dark() ? '#3d3d44' : '#e5e5e8').strokeWidth(0.5).margin({ left: 42 })
          }
        }, (row: PersonalTodayRow) => row.id)
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      .backgroundColor(this.cardColor()).borderRadius(20)
    }.width('100%')
  }

  @Builder
  private todayRow(row: PersonalTodayRow) {
    Row({ space: Tokens.spaceSm }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle().width(30).height(30).fill(this.todayTileTint(row))
        if (row.kind === 'approval') {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(13).fontColor([this.todayStatusTint(row.status)])
        } else if (row.kind === 'herdr') {
          SymbolGlyph($r('sys.symbol.code')).fontSize(13).fontColor([this.todayStatusTint(row.status)])
        } else if (row.kind === 'dispatch') {
          SymbolGlyph($r('sys.symbol.paperplane')).fontSize(13).fontColor([this.todayStatusTint(row.status)])
        } else if (row.kind === 'inbound') {
          SymbolGlyph($r('sys.symbol.envelope')).fontSize(13).fontColor([this.todayStatusTint(row.status)])
        } else {
          SymbolGlyph($r('sys.symbol.clock')).fontSize(13).fontColor([this.todayStatusTint(row.status)])
        }
      }.width(30).height(30)
      Column({ space: 3 }) {
        Row({ space: Tokens.spaceSm }) {
          Text(row.title.length > 0 ? row.title : row.kindLabel())
            .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            .maxLines(1).layoutWeight(1)
          if (row.at.length > 0) {
            Text(this.todayTime(row.at)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
          }
        }.width('100%')
        Text(this.todayDetail(row)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        if (row.files.length > 0) {
          Row({ space: Tokens.spaceXs }) {
            ForEach(row.files.slice(0, 3), (file: PersonalTodayFile) => {
              Text(file.name).fontSize(10).fontColor(this.fg()).maxLines(1)
                .padding({ left: 7, right: 7, top: 4, bottom: 4 })
                .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill).borderRadius(9)
                .onClick(() => { this.openHostFile(file.path); })
            }, (file: PersonalTodayFile) => file.path)
            if (row.files.length > 3) {
              Text(`+${row.files.length - 3}`).fontSize(10).fontColor(this.secondary())
            }
          }.width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(20).fontColor(this.secondary())
    }
    .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => {
      const target = row.openTarget(this.personalThreadId);
      if (target === undefined) return;
      if (target.kind === 'herdr') {
        this.onOpenHerdrPane?.(target.id, row.title);
      } else {
        this.onOpenThreadId?.(target.threadId, row.title,
          target.messageId.length > 0 ? target.messageId : undefined,
          target.messageId.length > 0 ? row.runThreadId : undefined,
          target.messageId.length > 0 ? row.herdrPaneId : undefined);
      }
    })
  }

  @Builder
  private quietTodaySection() {
    Row({ space: Tokens.spaceSm }) {
      SymbolGlyph($r('sys.symbol.moon')).fontSize(15).fontColor([this.secondary()])
      Text(this.zh ? `${this.today.quiet.length} 项没有新消息` : `${this.today.quiet.length} more with nothing to report`)
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.secondary()).layoutWeight(1).maxLines(1)
      Text(this.quietExpanded ? '⌃' : '⌄').fontSize(Tokens.textCaption).fontColor(this.secondary())
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .backgroundColor(this.cardColor()).borderRadius(18)
    .onClick(() => { this.quietExpanded = !this.quietExpanded; })
  }

  @Builder
  private routinesHeading() {
    Column({ space: 3 }) {
      Text(this.routinesLoading && this.routines.length === 0
        ? (this.zh ? '例行任务' : 'Routines')
        : this.routines.length === 1
        ? (this.zh ? '1 个例行任务' : '1 routine.')
        : (this.zh ? `${this.routines.length} 个例行任务` : `${this.routines.length} routines.`))
        .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg()).maxLines(1)
      Text(this.routinesLoading && this.routines.length === 0
        ? '' : this.routines.length === 0
        ? (this.zh ? '让 Alma 定期做一件事，任务就会出现在这里。' : 'Ask Alma to do something on a schedule and it shows up here.')
        : (this.zh ? 'Alma 完成后会在聊天中告诉你。' : 'Alma tells you in the chat when one is done.'))
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
    }
    .width('100%').padding({ left: 4, right: 4, bottom: 4 })
  }

  @Builder
  private routineActivity() {
    if (this.activityAvailable) {
      Column({ space: Tokens.spaceSm }) {
        ForEach(this.activity.approvals, (approval: PersonalApproval) => {
          Column({ space: Tokens.spaceSm }) {
            Row({ space: Tokens.spaceSm }) {
              SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([StatusColors.waiting])
              Column({ space: 2 }) {
                Text(this.zh ? '等待你的确认' : 'Waiting for your OK').fontSize(Tokens.textCaption).fontColor(this.secondary())
                Text(approval.categoryLabel()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%')
            Text(approval.action).fontSize(Tokens.textCaption).fontColor(this.fg()).maxLines(4)
              .width('100%').padding(Tokens.spaceSm).backgroundColor(this.avatarColor()).borderRadius(12)
            Row({ space: Tokens.spaceSm }) {
              Button(this.decidingApproval === approval.id ? '…' : (this.zh ? '批准' : 'Approve'))
                .height(42).layoutWeight(1).borderRadius(21).fontSize(Tokens.textBody)
                .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .enabled(this.decidingApproval.length === 0)
                .onClick(() => { this.decideApproval(approval, true); })
              Button(this.zh ? '拒绝' : 'Decline').height(42).layoutWeight(1).borderRadius(21)
                .fontSize(Tokens.textBody).fontColor(this.fg()).backgroundColor(this.avatarColor())
                .enabled(this.decidingApproval.length === 0)
                .onClick(() => { this.decideApproval(approval, false); })
            }.width('100%')
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(20)
        }, (approval: PersonalApproval) => approval.id)
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 3 }) {
            Text(this.spendLine()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(this.statusLine()).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.zh ? '任务' : 'Tasks').height(32).borderRadius(16).fontSize(Tokens.textCaption)
            .fontColor(this.fg()).backgroundColor(this.avatarColor())
            .onClick(() => { this.returnPage = 'routines'; this.page = 'runs'; })
        }
        .width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(20)
        if (this.activity.runs.length > 0) {
          Column({ space: Tokens.spaceXs }) {
            Text(this.zh ? '后台任务' : 'Background runs').fontSize(Tokens.textCaption).fontColor(this.secondary())
            ForEach(this.activity.runs.slice(0, 6), (run: PersonalRun, index: number) => {
              Column() {
                Row({ space: Tokens.spaceSm }) {
                  Text(run.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
                    .layoutWeight(1).maxLines(1)
                  Text(this.zh ? this.runStatusZh(run) : run.statusLabel())
                    .fontSize(Tokens.textCaption).fontColor(this.runTint(run.status)).maxLines(1)
                }.width('100%')
                Text(this.runDetailLine(run)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
              }
              .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
              .onClick(() => { if (run.threadId.length > 0) this.openThread(run.threadId); })
              if (index < Math.min(this.activity.runs.length, 6) - 1) {
                Divider().color(this.dark() ? '#3d3d44' : '#e5e5e8').strokeWidth(0.5)
              }
            }, (run: PersonalRun) => run.id)
          }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
            .backgroundColor(this.cardColor()).borderRadius(20)
        }
      }.width('100%')
    }
  }

  @Builder
  private routineCard(routine: PersonalRoutine) {
    Row({ space: Tokens.spaceSm }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle().width(32).height(32).fill(this.dark() ? '#34343a' : '#ededf1')
        SymbolGlyph(routine.scheduleType === 'every' ? $r('sys.symbol.arrow_clockwise') : $r('sys.symbol.clock'))
          .fontSize(14).fontColor([this.routineIconTint(routine)])
      }.width(32).height(32)
      Column({ space: 3 }) {
        Text(routine.name).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).maxLines(1)
        Text(this.routineSchedule(routine)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start).constraintSize({ minHeight: 44 })
      .justifyContent(FlexAlign.Center).accessibilityText(this.zh ? '按钮' : 'Button')
      .onClick(() => { this.openRoutine = routine; this.showDetailSheet = true; })
      Toggle({ type: ToggleType.Switch, isOn: routine.enabled })
        .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
        .enabled(this.working.length === 0)
        .onChange((on: boolean) => { this.toggleRoutine(routine, on); })
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .backgroundColor(this.cardColor()).borderRadius(20)
  }

  @Builder
  private newRoutineCard() {
    Row({ space: Tokens.spaceSm }) {
      Text(this.zh ? '新建' : 'New').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
        .padding({ left: 12, right: 12, top: 8, bottom: 8 }).backgroundColor(this.avatarColor()).borderRadius(12)
      Text(this.zh ? '也可以直接在聊天中告诉 Alma' : 'Or just say it in the chat')
        .fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1).maxLines(1)
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .backgroundColor(this.cardColor()).borderRadius(20)
    .onClick(() => { if (this.working.length === 0) this.openAlma(); })
  }

  private todaySummary(): string {
    const bits: string[] = [];
    if (this.today.attention.length > 0) {
      bits.push(this.zh ? `${this.today.attention.length} 项等你` : `${this.today.attention.length} waiting on you`);
    }
    bits.push(this.zh ? `${this.today.items.length} 项已完成` : `${this.today.items.length} done`);
    if (this.today.running > 0) {
      bits.push(this.zh ? `${this.today.running} 项进行中` : `${this.today.running} in progress`);
    }
    return bits.join(' · ');
  }

  private todayRowsForPart(part: number): PersonalTodayRow[] {
    return this.today.items.filter((row: PersonalTodayRow) => this.todayPart(row) === part);
  }

  private todayPart(row: PersonalTodayRow): number {
    const date = row.at.length > 0 ? new Date(row.at) : new Date();
    const hour = Number.isFinite(date.getTime()) ? date.getHours() : 12;
    if (hour < 6) return 0;
    if (hour < 12) return 1;
    if (hour < 18) return 2;
    return 3;
  }

  private todayPartTitle(part: number): string {
    if (this.zh) {
      return part === 0 ? '深夜' : (part === 1 ? '上午' : (part === 2 ? '下午' : '晚上'));
    }
    return part === 0 ? 'Late night' : (part === 1 ? 'Morning' : (part === 2 ? 'Afternoon' : 'Evening'));
  }

  private todayTime(value: string): string {
    const date = new Date(value);
    return Number.isFinite(date.getTime())
      ? date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : '';
  }

  private todayDetail(row: PersonalTodayRow): string {
    const label = this.todayStatusLabel(row.status);
    const detail = row.failure.length > 0 ? row.failure : row.summary;
    if (detail.length > 0) {
      return label.length > 0 ? `${label} · ${detail}` : detail;
    }
    return label.length > 0 ? label : row.kindLabel();
  }

  private todayStatusLabel(status: string): string {
    switch (status) {
      case 'running': return this.zh ? '进行中' : 'Running';
      case 'waiting':
      case 'pending':
      case 'blocked': return this.zh ? '等你处理' : 'Waiting for you';
      case 'failed': return this.zh ? '失败' : 'Failed';
      case 'skipped': return this.zh ? '已跳过' : 'Skipped';
      case 'done': return this.zh ? '已完成' : 'Done';
      default: return '';
    }
  }

  private todayStatusTint(status: string): string {
    if (status === 'failed') return this.dark() ? StatusColors.failedDark : StatusColors.failed;
    if (status === 'waiting' || status === 'pending' || status === 'blocked') {
      return this.dark() ? StatusColors.waitingDark : StatusColors.waiting;
    }
    if (status === 'done') return this.dark() ? StatusColors.doneDark : StatusColors.done;
    return this.secondary();
  }

  private todayTileTint(row: PersonalTodayRow): string {
    return this.avatarColor();
  }

  private spendLine(): string {
    const spent = PersonalMoney.format(this.overview.spentUsd);
    if (this.overview.budgetUsd !== undefined) {
      return this.zh
        ? `今天 ${spent} / ${PersonalMoney.format(this.overview.budgetUsd)}`
        : `Today ${spent} of ${PersonalMoney.format(this.overview.budgetUsd)}`;
    }
    return this.zh ? `今天 ${spent}` : `Today ${spent}`;
  }

  private statusLine(): string {
    if (this.overview.overBudget) {
      return this.zh ? '后台任务明天前已暂停。' : 'Background runs are paused until tomorrow.';
    }
    if (this.overview.running === 0) {
      return this.zh ? '没有后台任务正在运行' : 'Nothing running in the background';
    }
    return this.zh ? `${this.overview.running} 项后台任务正在运行` : `${this.overview.running} running in the background`;
  }

  private runStatusZh(run: PersonalRun): string {
    switch (run.status) {
      case 'running': return '进行中';
      case 'waiting': return '等你处理';
      case 'failed': return '失败';
      case 'skipped': return '已跳过';
      default: return '已完成';
    }
  }

  private runTint(status: string): string {
    if (status === 'failed') return this.dark() ? Palette.destructiveDark : Palette.destructive;
    if (status === 'waiting') return this.dark() ? StatusColors.waitingDark : StatusColors.waiting;
    if (status === 'running') return this.dark() ? StatusColors.doneDark : StatusColors.done;
    return this.secondary();
  }

  private runDetailLine(run: PersonalRun): string {
    const when = run.startedAt.length > 0 ? new Date(run.startedAt).toLocaleString() : '';
    const detail = run.detail();
    return [run.kindLabel(), when, detail].filter((part: string) => part.length > 0).join(' · ');
  }

  private routineIconTint(routine: PersonalRoutine): string {
    return routine.enabled
      ? (this.dark() ? StatusColors.doneDark : StatusColors.done)
      : this.secondary();
  }

  private decideApproval(approval: PersonalApproval, accept: boolean): void {
    const client = this.getClient();
    if (client === undefined || this.decidingApproval.length > 0) return;
    this.decidingApproval = approval.id;
    client.decidePersonal(approval.id, accept).then(() => {
      this.decidingApproval = '';
      this.loadRoutineActivity();
    }).catch(() => {
      this.decidingApproval = '';
      this.routineError = this.zh ? '无法更新确认状态。' : 'The approval could not be updated.';
    });
  }

  private loadRoutineActivity(): void {
    const client = this.getClient();
    if (client === undefined) return;
    this.loadActivity(client);
  }

  private async loadActivity(client: BotsClient): Promise<void> {
    try {
      const activity = await client.personalActivity(20);
      this.activity = activity;
      this.activityAvailable = true;
    } catch (e) {
      this.activityAvailable = false;
    }
  }

  @Builder
  private routineDetail() {
    if (this.openRoutine !== undefined) {
      Column() {
        RoutineDetailView({
          routine: this.openRoutine,
          client: this.getClient(),
          models: this.models,
          dark: this.dark(),
          onUpdate: (routine: PersonalRoutine) => {
            this.routines = this.routines.map((row: PersonalRoutine) => row.id === routine.id ? routine : row);
          },
          onClose: () => {
            this.showDetailSheet = false;
            this.loadRoutines();
          },
          onDelete: () => {
            const id = this.openRoutine?.id;
            this.showDetailSheet = false;
            this.routines = this.routines.filter((row: PersonalRoutine) => row.id !== id);
          }
        })
      }.width('100%').height('100%')
    }
  }

  private routineSchedule(routine: PersonalRoutine): string {
    let when = routine.schedule;
    if (routine.scheduleType === 'at' && when.length > 0) {
      const date = new Date(when);
      if (Number.isFinite(date.getTime())) {
        when = date.toLocaleString(this.zh ? 'zh-CN' : 'en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
      }
    } else if (routine.scheduleType === 'every') {
      const match = /^(\d+)([smhd])$/.exec(when);
      if (match !== null) {
        const amount = Number(match[1]);
        const unit = match[2];
        const unitLabel = this.zh
          ? (unit === 'm' ? '分钟' : (unit === 'h' ? '小时' : (unit === 'd' ? '天' : '秒')))
          : (unit === 'm' ? (amount === 1 ? 'minute' : 'min') : (unit === 'h' ? (amount === 1 ? 'hour' : 'hours') : (unit === 'd' ? (amount === 1 ? 'day' : 'days') : 'sec')));
        when = this.zh ? `每 ${amount} ${unitLabel}` : (unit === 'm' && amount > 1 ? `Every ${amount} ${unitLabel}` : `Every ${amount} ${unitLabel}`);
      }
    } else if (routine.scheduleType === 'cron') {
      const fields = routine.schedule.trim().split(/\s+/);
      if (fields.length === 5 && /^\d+$/.test(fields[0]) && /^\d+$/.test(fields[1]) && fields[2] === '*' && fields[3] === '*') {
        const minute = Number(fields[0]);
        const hour = Number(fields[1]);
        if (minute >= 0 && minute < 60 && hour >= 0 && hour < 24) {
          const time = `${hour.toString().padStart(2, '0')}:${minute.toString().padStart(2, '0')}`;
          const day = fields[4] === '1-5'
            ? (this.zh ? '工作日' : 'Weekdays')
            : (fields[4] === '0,6' || fields[4] === '6,0' ? (this.zh ? '周末' : 'Weekends') : (this.zh ? '每天' : 'Daily'));
          when = `${day} ${time}`;
        }
      }
    }
    const status = !routine.enabled
      ? (this.zh ? '已暂停' : 'Paused')
      : (routine.lastRunAt.length === 0
        ? (this.zh ? '尚未运行' : 'Not run yet')
        : this.routineLastRun(routine.lastRunAt));
    return [when, status].filter((value: string) => value.length > 0).join(' · ');
  }

  private routineLastRun(value: string): string {
    const at = new Date(value).getTime();
    if (!Number.isFinite(at)) return value;
    const minutes = Math.max(0, Math.floor((Date.now() - at) / 60000));
    if (this.zh) {
      if (minutes < 1) return '刚刚运行';
      if (minutes < 60) return `${minutes} 分钟前运行`;
      const hours = Math.floor(minutes / 60);
      if (hours < 24) return `${hours} 小时前运行`;
      return `${Math.floor(hours / 24)} 天前运行`;
    }
    if (minutes < 1) return 'Ran just now';
    if (minutes < 60) return `Ran ${minutes} min. ago`;
    const hours = Math.floor(minutes / 60);
    if (hours < 24) return `Ran ${hours} hr. ago`;
    return `Ran ${Math.floor(hours / 24)} days ago`;
  }

  @Builder
  private todayList(title: string, rows: PersonalTodayRow[]) {
    if (rows.length > 0) {
      Column({ space: Tokens.spaceSm }) {
        Text(title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
        ForEach(rows, (row: PersonalTodayRow) => {
          this.todayRow(row)
        }, (row: PersonalTodayRow) => row.id)
      }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
    }
  }

  @Builder
  private sectionHeader(title: string, action: string, onTap: () => void) {
    Row() {
      Text(title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
      Button(action).fontSize(Tokens.textCaption).height(28).fontColor(this.secondary()).backgroundColor(Color.Transparent).onClick(onTap)
    }.width('100%')
  }

  private botRunsCaption(bot: PersonalBot): string {
    const threadModel = this.botRunContext.threadModels.get(bot.threadId);
    const key = BotRoomModels.key(bot.model, threadModel, this.botRunContext.defaultModel);
    return BotRoomModels.caption(bot.slug, undefined, BotRoomModels.runs(bot.name, key, this.models));
  }

  /** A bot's row; `detailed` (the directory) opens its page, the home summary opens its chat. */
  @Builder
  private botRow(bot: PersonalBot, detailed: boolean) {
    Row({ space: Tokens.spaceSm }) {
      this.avatar(bot, 38)
      Column({ space: 2 }) {
        Text(bot.name).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
        if (detailed) {
          Text(this.botRunsCaption(bot)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
          if (bot.description.length > 0) {
            Text(bot.description).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
          }
        } else {
          Text(bot.isDefault ? 'Personal companion' : `@${bot.slug} · Bot`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (detailed) {
        Button(bot.enabled ? (this.zh ? '聊天' : 'Chat') : (this.zh ? '已停用' : 'Off'))
          .fontSize(Tokens.textCaption).height(30).borderRadius(8)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(this.working.length === 0 && bot.enabled)
          .onClick(() => { this.openBotChat(bot); })
        Text('›').fontSize(22).fontColor(this.secondary())
      } else {
        Text('›').fontSize(22).fontColor(this.secondary())
      }
    }
    .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => {
      if (detailed) {
        this.openBot = bot;
        this.page = 'bot';
      } else {
        this.openBotChat(bot);
      }
    })
  }

  @Builder
  private roomRow(room: BotRoom) {
    Row({ space: Tokens.spaceSm }) {
      Text('◉').fontSize(22).fontColor(this.secondary()).width(38).textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(room.title).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
        Text(room.memberNames.length > 0 ? room.memberNames.join(' · ') : 'Room chat')
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(22).fontColor(this.secondary())
    }
    .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => { this.openThread(room.threadId); })
  }

  @Builder
  private avatar(bot: PersonalBot, size: number) {
    BotAvatarView({
      avatar: bot.avatar,
      name: bot.name,
      color: bot.color,
      diameter: size,
      dark: this.dark(),
      client: this.getClient(),
      fallbackBg: this.avatarColor(),
      ink: this.fg()
    })
  }

  /** The personal header uses Alma's illustrated face, as on Android and iOS. */
  @Builder
  private personalMascot(size: number) {
    Stack({ alignContent: Alignment.Center }) {
      Circle()
        .width(size)
        .height(size)
        .fill(this.dark() ? '#313138' : '#efeff2')
      Image($r('app.media.app_icon_display'))
        .width(size)
        .height(size)
        .borderRadius(size / 2)
        .objectFit(ImageFit.Cover)
        .blendMode(BlendMode.MODULATE)
        .clip(true)
    }
    .width(size)
    .height(size)
    .borderRadius(size / 2)
    .clip(true)
  }

  private reload(): void {
    const client = this.getClient();
    if (client === undefined) {
      this.loading = false;
      this.error = 'The personal service is not connected.';
      return;
    }
    this.loading = true;
    this.error = '';
    let primaryLoads = 3;
    const primaryDone = (): void => {
      primaryLoads -= 1;
      if (primaryLoads === 0) {
        this.loading = false;
      }
    };
    client.botsOverview().then((overview: PersonalBotOverview) => {
      this.bots = overview.bots;
      this.templates = overview.templates;
      this.botsArranged = overview.arranged;
    }).catch((e: Error) => { this.error = e.message; }).then(() => { primaryDone(); });
    client.rooms().then((rooms: BotRoom[]) => { this.rooms = rooms; }).catch((e: Error) => { this.error = e.message; }).then(() => { primaryDone(); });
    client.personal().then((overview: PersonalOverview) => { this.overview = overview; }).catch(() => {}).then(() => { primaryDone(); });
    client.botRunContext().then((context: PersonalBotRunContext) => { this.botRunContext = context; }).catch(() => {});
    this.loadToday();
    client.memories().then((memories: PersonalMemory[]) => { this.memories = memories; }).catch(() => {});
  }

  private loadRoutines(): void {
    this.routinesLoading = true;
    this.routineError = '';
    this.loadRoutineActivity();
    const client = this.getClient();
    if (client === undefined) {
      this.routinesLoading = false;
      return;
    }
    client.routines().then((routines: PersonalRoutine[]) => {
      this.routines = routines.sort((first: PersonalRoutine, next: PersonalRoutine) =>
        Number(next.enabled) - Number(first.enabled) || first.name.localeCompare(next.name));
      this.routinesLoading = false;
    }).catch((error: Error) => { this.routineError = error.message; this.routinesLoading = false; });
  }

  /** Read one span and keep the last answer per span, as the mobile clients do. */
  private async loadToday(span: string = this.todaySpan): Promise<void> {
    const client = this.getClient();
    if (client === undefined) return;
    const todayKey = this.todayDateString(new Date());
    if (this.todayCacheDay !== todayKey) {
      this.todayPages.clear();
      this.todayCacheDay = todayKey;
    }
    const window = this.todayWindow(span);
    this.todayLoadingSpan = span;
    try {
      const page = await client.today(this.todayDateString(window.date), window.days, -window.date.getTimezoneOffset());
      if (this.todayCacheDay === todayKey) {
        this.todayPages.set(span, page);
        if (this.todaySpan === span) {
          this.today = page;
          this.refreshTodayRows();
        }
      }
      if (this.todayLoadingSpan === span) this.todayLoadingSpan = '';
    } catch (e) {
      if (this.todayLoadingSpan === span) this.todayLoadingSpan = '';
      if (this.todaySpan === span && this.todayPages.get(span) === undefined) {
        this.error = (e as Error).message;
      }
    }
  }

  private toggleRoutine(routine: PersonalRoutine, enabled: boolean = !routine.enabled): void {
    const client = this.getClient();
    if (client === undefined) {
      return;
    }
    this.routineError = '';
    this.working = `routine:${routine.id}`;
    client.toggleRoutine(routine.id, enabled).then(() => {
      this.routines = this.routines.map((row: PersonalRoutine) => row.id === routine.id ? row.copyEnabled(enabled) : row);
      this.working = '';
    }).catch((e: Error) => {
      this.working = '';
      this.routineError = e.message;
    });
  }

  private openAlma(): void {
    const alma = PersonalBot.companion(this.bots);
    const id = this.overview.companionThread(alma);
    if (id.length > 0) {
      this.page = 'home';
      this.onPersonalThreadReady?.(id);
      return;
    }
    const client = this.getClient();
    if (client === undefined) { return; }
    this.working = 'alma';
    client.openBotChat(alma.id).then((threadId: string) => {
      this.working = '';
      if (this.getClient() !== client) { return; }
      client.setMainThread(threadId).catch(() => {});
      this.page = 'home';
      this.onPersonalThreadReady?.(threadId);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
  }

  private openBotChat(bot: PersonalBot): void {
    if (bot.threadId.length > 0) {
      this.openThread(bot.threadId);
      return;
    }
    this.working = bot.id;
    this.getClient()?.openBotChat(bot.id).then((threadId: string) => {
      this.working = '';
      this.openThread(threadId);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
  }

  private openMemory(): void {
    this.returnPage = this.page;
    this.page = 'memory';
  }

  private closeBot(): void {
    const id = this.openBot?.id;
    this.page = 'bots';
    this.openBot = undefined;
    if (id !== undefined) {
      this.getClient()?.bots().then((bots: PersonalBot[]) => {
        const fresh = bots.find((row: PersonalBot) => row.id === id);
        if (fresh !== undefined) {
          this.bots = bots;
        }
      }).catch(() => {});
    }
  }

  private onBotUpdated(bot: PersonalBot): void {
    this.bots = this.bots.map((row: PersonalBot) => row.id === bot.id ? bot : row);
    if (this.openBot !== undefined && this.openBot.id === bot.id) {
      this.openBot = bot;
    }
  }

  private openThread(threadId: string, title?: string): void {
    if (threadId.length > 0) {
      this.onOpenThreadId?.(threadId, title);
    }
  }

  private addTemplate(template: BotTemplate): void {
    const client = this.getClient();
    if (client === undefined) {
      return;
    }
    this.working = template.id;
    client.createFromTemplate(template.id).then((bot: PersonalBot) => {
      this.working = '';
      this.bots = this.bots.concat([bot]);
      this.openBotChat(bot);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
  }

  /**
   * Fetches a file a run handed over through the paired transport
   * (`/api/files-abs-binary?path=…`, as iOS `SentFileCard` routes it) into
   * the app cache and opens it with the system viewer.
   */
  private async openHostFile(path: string): Promise<void> {
    const client = this.getClient();
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (client === undefined || context === undefined) {
      return;
    }
    try {
      const bytes = await client.fileBytes(path);
      if (bytes === undefined || bytes.length === 0) {
        this.error = this.zh ? '无法读取文件。' : 'Could not read the file.';
        return;
      }
      const name = WorkspaceFilePath.basename(path) || 'file';
      const dir = `${context.cacheDir}/personal-files`;
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
      const target = `${dir}/${name}`;
      const file = fileIo.openSync(target, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      } finally {
        fileIo.closeSync(file);
      }
      await context.startAbility({
        action: 'ohos.want.action.viewData',
        uri: fileUri.getUriFromPath(target),
        flags: 1
      });
    } catch (e) {
      this.error = this.zh ? '无法打开文件。' : 'Could not open the file.';
    }
  }

  private cardColor(): string {
    return this.dark() ? '#242429' : '#f6f6f8';
  }

  private avatarColor(): string {
    return this.dark() ? '#393940' : '#e8e8ec';
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return this.themeMode === 'dark' ? true : (this.themeMode === 'light' ? false : systemDark(context));
  }
}
