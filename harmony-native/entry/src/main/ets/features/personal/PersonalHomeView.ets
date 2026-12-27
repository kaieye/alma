import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { BotRoom, BotTemplate, PersonalBot, PersonalMemory, PersonalOverview, PersonalRoutine, PersonalToday, PersonalTodayRow, AvatarStyle } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';
import { RoutineDetailView } from './RoutineDetailView';

/** Alma's personal home, with the companion chat, Today and Bots & Rooms. */
@Component
export struct PersonalHomeView {
  client: BotsClient | undefined = undefined;
  themeMode: string = 'system';
  models: ModelInfo[] = [];
  onOpenThreadId: ((id: string) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private page: string = 'home';
  @State private bots: PersonalBot[] = [];
  @State private rooms: BotRoom[] = [];
  @State private templates: BotTemplate[] = [];
  @State private memories: PersonalMemory[] = [];
  @State private routines: PersonalRoutine[] = [];
  @State private openRoutine: PersonalRoutine | undefined = undefined;
  @State private showRoutineDetail: boolean = false;
  @State private routineError: string = '';
  @State private overview: PersonalOverview = new PersonalOverview();
  @State private today: PersonalToday = new PersonalToday();
  @State private loading: boolean = true;
  @State private working: string = '';
  @State private error: string = '';
  private zh: boolean = false;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.reload();
  }

  build() {
    Column() {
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
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindSheet($$this.showRoutineDetail, this.routineDetail(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.openRoutine = undefined; }
    })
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
      Text('About you').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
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
          Text('Rooms').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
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
        if (this.today.running > 0) {
          Text(`${this.today.running} background runs are still in progress.`).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        this.todayList('Needs your attention', this.today.attention)
        this.todayList('Today', this.today.items)
        this.todayList('Quiet', this.today.quiet)
        if (this.today.attention.length + this.today.items.length + this.today.quiet.length === 0) {
          Text('Nothing yet today').fontSize(Tokens.textBody).fontColor(this.secondary()).padding(Tokens.spaceLg)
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
                  this.showRoutineDetail = true;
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
          client: this.client,
          models: this.models,
          dark: this.dark(),
          onUpdate: (routine: PersonalRoutine) => {
            this.routines = this.routines.map((row: PersonalRoutine) => row.id === routine.id ? routine : row);
          },
          onClose: () => {
            this.showRoutineDetail = false;
            this.loadRoutines();
          },
          onDelete: () => {
            const id = this.openRoutine?.id;
            this.showRoutineDetail = false;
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

  @Builder
  private botRow(bot: PersonalBot, detailed: boolean) {
    Row({ space: Tokens.spaceSm }) {
      this.avatar(bot, 38)
      Column({ space: 2 }) {
        Text(bot.name).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
        if (detailed && bot.description.length > 0) {
          Text(bot.description).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
        } else {
          Text(bot.isDefault ? 'Personal companion' : 'Bot · opens its chat')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(22).fontColor(this.secondary())
    }
    .width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => { this.openBot(bot); })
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
  private todayRow(row: PersonalTodayRow) {
    Row({ space: Tokens.spaceSm }) {
      Text(row.status === 'failed' ? '!' : (row.status === 'waiting' || row.status === 'pending' ? '◷' : '•'))
        .fontSize(Tokens.textBody).fontColor(row.status === 'failed' ? '#c33a36' : this.secondary()).width(20).textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(row.title).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
        Text(row.summary.length > 0 ? row.summary : row.status)
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(20).fontColor(this.secondary())
    }
    .width('100%').padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
    .onClick(() => {
      const threadId = row.threadId.length > 0 ? row.threadId : row.runThreadId;
      if (threadId.length > 0) {
        this.openThread(threadId);
      }
    })
  }

  @Builder
  private avatar(bot: PersonalBot, size: number) {
    Text(AvatarStyle.label(bot.avatar, bot.name))
      .fontSize(size > 40 ? 24 : 17).fontWeight(FontWeight.Medium)
      .fontColor(this.avatarInk(bot.color)).textAlign(TextAlign.Center)
      .width(size).height(size).borderRadius(size / 2)
      .backgroundColor(bot.color.length > 0 ? bot.color : this.avatarColor())
      // A deeply tinted avatar needs a rim or it melts into a dark page, as
      // iOS strokes a dark face (BotAvatar.swift:305).
      .border({
        width: AvatarStyle.luminance(bot.color) >= 0 && AvatarStyle.luminance(bot.color) < 0.22 ? 1 : 0,
        color: this.dark() ? '#faf9f657' : 'transparent'
      })
  }

  /**
   * The letter's colour on an avatar: whichever ink the tint contrasts with
   * more. On a mid-tone like the plum `#735f84` neither extreme is relaxed, so
   * the further one wins by contrast ratio rather than by a fixed threshold —
   * the same choice iOS makes when it colours a face's eyes from the body's
   * luminance (`BotAvatar.swift:309`).
   */
  private avatarInk(color: string): string {
    const lum = AvatarStyle.luminance(color);
    if (lum < 0) {
      return this.fg();
    }
    // Contrast ratio against near-white (#faf9f6, lum ≈ 0.975) and near-black
    // (#1f1f23, lum ≈ 0.012), by the WCAG relative-luminance form.
    const ratioTo = (other: number): number => {
      const a = Math.max(lum, other);
      const b = Math.min(lum, other);
      return (a + 0.05) / (b + 0.05);
    };
    return ratioTo(0.975) >= ratioTo(0.012) ? '#faf9f6' : '#1f1f23';
  }

  private reload(): void {
    const client = this.client;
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
    client.today().then((today: PersonalToday) => { this.today = today; }).catch((e: Error) => { this.error = e.message; });
    client.memories().then((memories: PersonalMemory[]) => { this.memories = memories; }).catch(() => {});
  }

  private loadRoutines(): void {
    this.routineError = '';
    this.client?.routines().then((routines: PersonalRoutine[]) => {
      this.routines = routines.sort((first: PersonalRoutine, next: PersonalRoutine) =>
        Number(next.enabled) - Number(first.enabled) || first.name.localeCompare(next.name));
    }).catch((error: Error) => { this.routineError = error.message; });
  }

  private toggleRoutine(routine: PersonalRoutine): void {
    const client = this.client;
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
    this.working = 'alma';
    this.client?.openBotChat(alma.id).then((threadId: string) => {
      this.client?.setMainThread(threadId).catch(() => {});
      this.working = '';
      this.openThread(threadId);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
  }

  private openBot(bot: PersonalBot): void {
    if (bot.threadId.length > 0) {
      this.openThread(bot.threadId);
      return;
    }
    this.working = bot.id;
    this.client?.openBotChat(bot.id).then((threadId: string) => {
      this.working = '';
      this.openThread(threadId);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
  }

  private openThread(threadId: string): void {
    if (threadId.length > 0) {
      this.onOpenThreadId?.(threadId);
    }
  }

  private addTemplate(template: BotTemplate): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.working = template.id;
    client.createFromTemplate(template.id).then((bot: PersonalBot) => {
      this.working = '';
      this.bots = this.bots.concat([bot]);
      this.openBot(bot);
    }).catch((e: Error) => {
      this.working = '';
      this.error = e.message;
    });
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
