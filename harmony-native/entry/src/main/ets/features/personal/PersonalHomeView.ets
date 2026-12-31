import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import {
  BotPastChat,
  BotRoom,
  BotTemplate,
  PersonalBot,
  PersonalMemory,
  PersonalOverview,
  PersonalRoutine,
  PersonalToday,
  PersonalTodayRow,
  PersonalTodayFile
} from '../../core/personal/PersonalModels';
import { WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';
import { BotAvatarView } from './BotAvatarView';
import { BotDetailView } from './BotDetailView';
import { MemoryView } from './MemoryView';
import { PersonalRunsView } from './PersonalRunsView';
import { RoutineDetailView } from './RoutineDetailView';
import { PastChatsView } from './PastChatsView';
import { CreateBotRoomView } from './CreateBotRoomView';
import { BotRoomDetailView } from './BotDetailView';

/** Alma's personal home, with the companion chat, Today and Bots & Rooms. */
@Component
export struct PersonalHomeView {
  // The transport owns live promises; keep it outside ArkUI's observed props.
  getClient: () => BotsClient | undefined = () => undefined;
  themeMode: string = 'system';
  @Prop @Watch('connectionChanged') connected: boolean = false;
  models: ModelInfo[] = [];
  onOpenThreadId: ((id: string, title?: string) => void) | undefined = undefined;
  onOpenThreadMessage: ((id: string, messageId: string, title?: string) => void) | undefined = undefined;
  onOpenAgentPane: ((paneID: string) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private page: string = 'home';
  @State private returnPage: string = 'home';
  @State private bots: PersonalBot[] = [];
  @State private rooms: BotRoom[] = [];
  @State private templates: BotTemplate[] = [];
  @State private memories: PersonalMemory[] = [];
  @State private routines: PersonalRoutine[] = [];
  @State private openRoutine: PersonalRoutine | undefined = undefined;
  @State private showDetailSheet: boolean = false;
  @State private creatingRoom: boolean = false;
  @State private roomWrite: boolean = false;
  @State private roomPreselected: string = '';
  @State private selectedRoom: BotRoom | undefined = undefined;
  @State private routineError: string = '';
  @State private overview: PersonalOverview = new PersonalOverview();
  @State private today: PersonalToday = new PersonalToday();
  @State private todaySpan: string = 'today';
  @State private todayYesterday: PersonalToday = new PersonalToday();
  @State private todayEarlier: PersonalToday = new PersonalToday();
  @State private todayLoadingSpan: string = '';
  @State private openBot: PersonalBot | undefined = undefined;
  @State private loading: boolean = true;
  @State private working: string = '';
  @State private error: string = '';
  private zh: boolean = false;
  private loadedTodaySpans: string[] = ['today'];

  private connectionChanged(): void {
    if (this.connected) {
      this.reload();
      if (this.page === 'routines') { this.loadRoutines(); }
    }
  }

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.reload();
  }

  build() {
    Column() {
      if (this.page === 'bot' && this.openBot !== undefined) {
        BotDetailView({
          bot: this.openBot,
          client: this.getClient(),
          models: this.models,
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
      onDisappear: () => { this.openRoutine = undefined; this.creatingRoom = false; this.selectedRoom = undefined; },
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.roomWrite) { action.dismiss(); }
      }
    })
  }

  @Builder
  private personalDetail() {
    if (this.selectedRoom !== undefined) {
      BotRoomDetailView({
        room: this.selectedRoom,
        bots: this.bots,
        client: this.getClient(),
        dark: this.dark(),
        zh: this.zh,
        busy: $roomWrite,
        onClose: () => { this.showDetailSheet = false; },
        onChanged: (room: BotRoom) => {
          this.rooms = this.rooms.map((entry: BotRoom) => entry.threadId === room.threadId ? room : entry);
          this.selectedRoom = room;
        }
      })
    } else if (this.creatingRoom) {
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

  private openRoomSettings(room: BotRoom): void {
    this.selectedRoom = room;
    this.creatingRoom = false;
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

  @Builder
  private header() {
    Column({ space: 4 }) {
      Row({ space: Tokens.spaceSm }) {
        Button('‹')
          .fontSize(22).width(36).height(36).borderRadius(18)
          .fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.page !== 'home') {
              this.page = 'home';
            } else {
              this.onClose?.();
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
          this.sectionHeader('Bots', 'Refresh', () => { this.reload(); })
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
  private todayPage() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Row({ space: Tokens.spaceXs }) {
          this.todaySpanButton('today', this.zh ? '今天' : 'Today')
          this.todaySpanButton('yesterday', this.zh ? '昨天' : 'Yesterday')
          this.todaySpanButton('earlier', this.zh ? '更早' : 'Earlier')
        }.width('100%')
        if (this.todayLoadingSpan === this.todaySpan) {
          LoadingProgress().width(20).height(20)
        }
        if (this.todaySpan === 'today' && this.todayPageData().running > 0) {
          Text(`${this.todayPageData().running} background runs are still in progress.`).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        this.todayList(this.zh ? '需要你处理' : 'Needs your attention', this.todayPageData().attention)
        this.todayList(this.todayMainSectionTitle(), this.todayPageData().items)
        this.todayList(this.zh ? '安静完成' : 'Quiet', this.todayPageData().quiet)
        if (this.todayPageIsEmpty()) {
          Text(this.todayEmptyText()).fontSize(Tokens.textBody).fontColor(this.secondary()).padding(Tokens.spaceLg)
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private routinesPage() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Column({ space: Tokens.spaceSm }) {
          if (this.routines.length === 0 && this.routineError.length === 0) {
            Text(this.zh ? '还没有例行任务。' : 'No routines yet.')
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(this.zh ? '让 Alma 定期做一件事，任务就会出现在这里。'
              : 'Ask Alma to do something on a schedule and it shows up here.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
          ForEach(this.routines, (routine: PersonalRoutine) => {
            Row({ space: Tokens.spaceSm }) {
              Column({ space: 3 }) {
                Text(routine.name).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
                Text(this.routineSchedule(routine))
                  .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start).constraintSize({ minHeight: 44 })
                .justifyContent(FlexAlign.Center).accessibilityRole(AccessibilityRoleType.BUTTON)
                .onClick(() => {
                  this.openRoutine = routine;
                  this.showDetailSheet = true;
                })
              Button(routine.enabled ? (this.zh ? '暂停' : 'Pause') : (this.zh ? '恢复' : 'Resume'))
                .fontSize(Tokens.textCaption).height(32).borderRadius(8)
                .fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .enabled(this.working.length === 0)
                .onClick(() => { this.toggleRoutine(routine); })
            }.width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
          }, (routine: PersonalRoutine) => `${routine.id}/${routine.enabled}/${routine.name}/${routine.schedule}`)
        }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.cardColor()).borderRadius(Tokens.radiusCard)
        if (this.routineError.length > 0) {
          Text(this.routineError).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        Button(this.zh ? '新建 · 在聊天中告诉 Alma' : 'New · Or just say it in the chat')
          .width('100%').height(46).fontSize(Tokens.textBody)
          .fontColor(this.fg()).backgroundColor(this.cardColor())
          .enabled(this.working.length === 0).onClick(() => { this.openAlma(); })
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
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
        when = date.toLocaleString();
      }
    }
    const status = routine.enabled ? '' : (this.zh ? '已暂停' : 'Paused');
    return [when, status].filter((value: string) => value.length > 0).join(' · ');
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

  /** A bot's row; `detailed` (the directory) opens its page, the home summary opens its chat. */
  @Builder
  private botRow(bot: PersonalBot, detailed: boolean) {
    Row({ space: Tokens.spaceSm }) {
      this.avatar(bot, 38)
      Column({ space: 2 }) {
        Text(bot.name).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
        if (detailed && bot.description.length > 0) {
          Text(bot.description).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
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
      Button(this.zh ? '管理' : 'Manage').fontSize(Tokens.textCaption).fontColor(this.secondary())
        .backgroundColor(Color.Transparent).enabled(this.connected)
        .onClick(() => { this.openRoomSettings(room); })
    }
    .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => { this.openThread(room.threadId, room.title); })
  }

  @Builder
  private todayRow(row: PersonalTodayRow) {
    Column({ space: 4 }) {
      Row({ space: Tokens.spaceSm }) {
        Text(row.status === 'failed' ? '!' : (row.status === 'waiting' || row.status === 'pending' ? '◷' : '•'))
          .fontSize(Tokens.textBody).fontColor(row.status === 'failed' ? '#c33a36' : this.secondary()).width(20).textAlign(TextAlign.Center)
        Column({ space: 2 }) {
          Text(row.title).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
          Text(row.summary.length > 0 ? row.summary : row.status)
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text('›').fontSize(20).fontColor(this.secondary())
      }.width('100%')
      if (row.files.length > 0) {
        // Files the run handed over: tap fetches the file from the computer and opens it.
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(row.files.slice(0, 3), (file: PersonalTodayFile) => {
            Text(file.name)
              .fontSize(Tokens.textCaption).fontColor(this.fg())
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .margin({ right: 6, bottom: 4 })
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .borderRadius(9)
              .maxLines(1)
              .onClick(() => { this.openHostFile(file.path); })
          }, (file: PersonalTodayFile) => file.path)
          if (row.files.length > 3) {
            Text(`+${row.files.length - 3}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }
        }.width('100%').padding({ left: 20 })
      }
    }
    .width('100%').padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
    .onClick(() => {
      if (row.messageId.length > 0 && row.threadId.length > 0) {
        this.onOpenThreadMessage?.(row.threadId, row.messageId, row.title);
      } else if (row.herdrPaneId.length > 0) {
        this.onOpenAgentPane?.(row.herdrPaneId);
      } else if (row.runThreadId.length > 0) {
        this.openThread(row.runThreadId, row.title);
      } else if (row.threadId.length > 0) {
        this.openThread(row.threadId, row.title);
      }
    })
  }

  @Builder
  private todaySpanButton(span: string, title: string) {
    Button(title).fontSize(Tokens.textCaption).height(32).borderRadius(9).layoutWeight(1)
      .fontColor(this.todaySpan === span ? Palette.primaryForeground : this.secondary())
      .backgroundColor(this.todaySpan === span ? (this.dark() ? Palette.primaryDark : Palette.primary) : Color.Transparent)
      .onClick(() => {
        this.todaySpan = span;
        this.loadTodaySpan(span);
      })
  }

  private todayPageData(): PersonalToday {
    if (this.todaySpan === 'yesterday') {
      return this.todayYesterday;
    }
    if (this.todaySpan === 'earlier') {
      return this.todayEarlier;
    }
    return this.today;
  }

  private todayMainSectionTitle(): string {
    if (this.todaySpan === 'yesterday') {
      return this.zh ? '昨天' : 'Yesterday';
    }
    if (this.todaySpan === 'earlier') {
      return this.zh ? '更早' : 'Earlier';
    }
    return this.zh ? '今天' : 'Today';
  }

  private todayPageIsEmpty(): boolean {
    const page = this.todayPageData();
    return page.attention.length + page.items.length + page.quiet.length === 0
      && this.todayLoadingSpan !== this.todaySpan;
  }

  private todayEmptyText(): string {
    if (this.todaySpan === 'yesterday') {
      return this.zh ? '昨天没有新动态' : 'Nothing yesterday';
    }
    if (this.todaySpan === 'earlier') {
      return this.zh ? '这几天没有新动态' : 'Nothing in these days';
    }
    return this.zh ? '今天还没有新动态' : 'Nothing yet today';
  }

  private loadTodaySpan(span: string): void {
    if (span === 'today' || this.loadedTodaySpans.includes(span)) {
      return;
    }
    const client = this.getClient();
    if (client === undefined) {
      return;
    }
    const daysBack = span === 'yesterday' ? 1 : 2;
    const date = new Date();
    const timezoneMinutes = -date.getTimezoneOffset();
    date.setHours(0, 0, 0, 0);
    date.setDate(date.getDate() - daysBack);
    const end = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    const days = span === 'earlier' ? 7 : 1;
    this.todayLoadingSpan = span;
    this.error = '';
    client.today(end, days, timezoneMinutes).then((today: PersonalToday) => {
      if (span === 'yesterday') {
        this.todayYesterday = today;
      } else {
        this.todayEarlier = today;
      }
      this.loadedTodaySpans = this.loadedTodaySpans.concat([span]);
    }).catch((error: Error) => {
      this.error = error.message;
    }).finally(() => {
      if (this.todayLoadingSpan === span) {
        this.todayLoadingSpan = '';
      }
    });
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
    client.bots().then((bots: PersonalBot[]) => { this.bots = bots; }).catch((e: Error) => { this.error = e.message; }).then(() => { primaryDone(); });
    client.rooms().then((rooms: BotRoom[]) => { this.rooms = rooms; }).catch((e: Error) => { this.error = e.message; }).then(() => { primaryDone(); });
    client.templates().then((templates: BotTemplate[]) => { this.templates = templates; }).catch(() => { this.templates = []; });
    client.personal().then((overview: PersonalOverview) => { this.overview = overview; }).catch(() => {}).then(() => { primaryDone(); });
    client.today().then((today: PersonalToday) => {
      this.today = today;
      this.loadedTodaySpans = ['today'];
    }).catch((e: Error) => { this.error = e.message; });
    client.memories().then((memories: PersonalMemory[]) => { this.memories = memories; }).catch(() => {});
  }

  private loadRoutines(): void {
    this.routineError = '';
    this.getClient()?.routines().then((routines: PersonalRoutine[]) => {
      this.routines = routines.sort((first: PersonalRoutine, next: PersonalRoutine) =>
        Number(next.enabled) - Number(first.enabled) || first.name.localeCompare(next.name));
    }).catch((error: Error) => { this.routineError = error.message; });
  }

  private toggleRoutine(routine: PersonalRoutine): void {
    const client = this.getClient();
    if (client === undefined) {
      return;
    }
    const enabled = !routine.enabled;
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
      this.openThread(id);
      return;
    }
    const client = this.getClient();
    if (client === undefined) { return; }
    this.working = 'alma';
    client.openBotChat(alma.id).then((threadId: string) => {
      this.working = '';
      if (this.getClient() !== client) { return; }
      client.setMainThread(threadId).catch(() => {});
      this.openThread(threadId);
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
