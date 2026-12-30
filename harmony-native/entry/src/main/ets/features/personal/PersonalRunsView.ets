import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import {
  FollowedHerdrChat,
  PersonalActivity,
  PersonalApproval,
  PersonalBudget,
  PersonalMoney,
  PersonalOverview,
  PersonalRules,
  PersonalRun,
  PersonalRuleMode,
  RunLookup
} from '../../core/personal/PersonalModels';
import { Palette, StatusColors, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';

/** One row of the running-tasks list: a background run or a herdr chat. */
class PersonalTaskRow {
  key: string = '';
  title: string = '';
  status: string = 'done';
  statusLabel: string = 'Done';
  detail: string = '';
  threadId: string = '';
  runId: string = '';
  paneId: string = '';
  startedAt: string = '';
  active: boolean = false;
}

/** Rows shown by the running-tasks list, built as they approach the viewport. */
class PersonalTaskRows implements IDataSource {
  private rows: PersonalTaskRow[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): PersonalTaskRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((row: DataChangeListener) => row !== listener);
  }

  replace(rows: PersonalTaskRow[]): void {
    this.rows = rows;
    for (const listener of this.listeners) {
      listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
    }
  }
}

/**
 * What the personal agent is doing right now — approval requests waiting on
 * the user with Approve / Decline, today's spend against the budget, the
 * background runs and followed herdr chats, and one run's detail. Port of iOS
 * `PersonalActivityView` + `PersonalRunsView` (`PersonalRunsSheet`) and the
 * Android twins. `GET /api/personal/runs`, `GET /api/personal/runs/:id`,
 * `POST /api/personal/approvals/:id`, `PUT /api/personal/settings`.
 */
@Component
export struct PersonalRunsView {
  client: BotsClient | undefined = undefined;
  @Prop @Watch('overviewChanged') overview: PersonalOverview = new PersonalOverview();
  dark: boolean = false;
  onClose: (() => void) | undefined = undefined;
  onOpenThread: ((threadId: string) => void) | undefined = undefined;
  onOverview: ((overview: PersonalOverview) => void) | undefined = undefined;

  @State private runs: PersonalRun[] = [];
  @State private approvals: PersonalApproval[] = [];
  @State private herdrChats: FollowedHerdrChat[] = [];
  @State private loaded: boolean = false;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private deciding: string = '';
  @State private openRun: PersonalRun | undefined = undefined;
  @State private showRules: boolean = false;
  @State private rulesBusy: boolean = false;
  @State private budgetText: string = '';
  private budgetDirty: boolean = false;
  private rulesWrite: number = 0;
  private zh: boolean = false;
  private visible: boolean = false;
  private readonly activeTaskRows: PersonalTaskRows = new PersonalTaskRows();
  private readonly recentTaskRows: PersonalTaskRows = new PersonalTaskRows();

  aboutToAppear(): void {
    this.visible = true;
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.load();
    this.refreshOverview();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true,
          dark: this.dark, label: 'Back', onTap: () => { this.back(); }
        })
        Text(this.openRun !== undefined ? (this.zh ? '运行详情' : 'Run')
          : (this.showRules ? (this.zh ? '规则' : 'Rules') : (this.zh ? '运行任务' : 'Running Tasks')))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.openRun === undefined && !this.showRules) {
          IconButton({
            icon: $r('sys.symbol.arrow_clockwise'), iconSize: 18, diameter: 36,
            immersive: true,
            tint: this.secondary(), dark: this.dark, label: this.zh ? '刷新' : 'Refresh',
            interactive: !this.loading, onTap: () => { this.load(); }
          })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.showRules) {
        this.rulesPage()
      } else if (this.openRun !== undefined) {
        this.runDetail(this.openRun)
      } else {
        this.tasksPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private tasksPage() {
    List() {
      if (this.error.length > 0) {
        ListItem() {
          Text(this.error).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        }.padding({ top: Tokens.spaceSm, bottom: Tokens.spaceXs })
      }
      if (this.notice.length > 0) {
        ListItem() {
          Text(this.notice).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.padding({ top: Tokens.spaceSm, bottom: Tokens.spaceXs })
      }

      // Approvals first, as both clients put what waits on the user on top.
      ForEach(this.approvals, (approval: PersonalApproval) => {
        ListItem() { this.approvalCard(approval) }
          .padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      }, (approval: PersonalApproval) => approval.id)

      // Today's spend, running count and the way into the rules.
      ListItem() {
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 3 }) {
            Text(this.spendLine()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(this.statusLine()).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.zh ? '规则' : 'Rules')
            .height(32).borderRadius(16).fontSize(Tokens.textCaption)
            .fontColor(this.fg()).backgroundColor(this.surface())
            .onClick(() => {
              this.resetBudget(this.overview);
              this.showRules = true;
            })
        }
        .width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
      }.padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })

      if (!this.loaded) {
        ListItem() {
          LoadingProgress().width(26).height(26).margin({ top: Tokens.spaceLg })
        }.padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      } else if (this.runs.length === 0 && this.herdrChats.length === 0) {
        ListItem() {
          Column({ space: 6 }) {
            Text(this.zh ? '没有正在运行的任务' : 'Nothing running')
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(this.zh ? '例行任务、交给 Alma 的工作和它跟进的 herdr 会话会出现在这里。'
              : 'Routines, work you hand to Alma and its herdr chats show here while they run.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
          }.width('100%').padding(Tokens.spaceLg)
        }.padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      } else {
        this.taskSection(this.zh ? '进行中' : 'In progress', this.activeTaskRows)
        this.taskSection(this.zh ? '最近' : 'Recent', this.recentTaskRows)
      }

      ListItem() {
        Button(this.zh ? '完成' : 'Done')
          .height(40).fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.onClose?.(); })
      }.padding({ top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
  }

  @Builder
  private approvalCard(approval: PersonalApproval) {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '等待你的确认' : 'Waiting for your OK').fontSize(Tokens.textCaption).fontColor(this.secondary())
      Text(approval.categoryLabel()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
      Text(approval.action).fontSize(Tokens.textCaption).fontColor(this.fg()).maxLines(4)
        .width('100%').padding(Tokens.spaceSm).backgroundColor(this.surface()).borderRadius(8)
      Row({ space: Tokens.spaceSm }) {
        Button(this.deciding === approval.id ? '…' : (this.zh ? '批准' : 'Approve'))
          .height(42).layoutWeight(1).borderRadius(12).fontSize(Tokens.textBody)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(this.deciding.length === 0)
          .onClick(() => { this.decide(approval, true); })
        Button(this.zh ? '拒绝' : 'Decline')
          .height(42).layoutWeight(1).borderRadius(12).fontSize(Tokens.textBody)
          .fontColor(this.fg()).backgroundColor(this.surface())
          .enabled(this.deciding.length === 0)
          .onClick(() => { this.decide(approval, false); })
      }.width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
    .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private taskSection(title: string, tasks: PersonalTaskRows) {
    if (tasks.totalCount() > 0) {
      ListItemGroup({ header: this.taskSectionHeader(title), style: ListItemGroupStyle.CARD }) {
        LazyForEach(tasks, (task: PersonalTaskRow) => {
          ListItem() { this.taskRow(task) }
        }, (task: PersonalTaskRow) => task.key)
      }
    }
  }

  @Builder
  private taskSectionHeader(title: string) {
    Text(title).fontSize(Tokens.textCaption).fontColor(this.secondary())
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceXs })
  }

  @Builder
  private taskRow(task: PersonalTaskRow) {
    Row({ space: Tokens.spaceSm }) {
      Text(this.statusDot(task.status)).fontSize(Tokens.textBody).width(18)
        .fontColor(this.statusTint(task.status)).textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Row({ space: 8 }) {
          Text(task.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
            .fontColor(this.fg()).layoutWeight(1).maxLines(2)
          Text(task.statusLabel).fontSize(Tokens.textCaption).fontColor(this.statusTint(task.status))
        }.width('100%')
        Text(task.detail).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(20).fontColor(this.secondary())
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .onClick(() => { this.openTask(task); })
  }

  @Builder
  private runDetail(run: PersonalRun) {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Row({ space: Tokens.spaceSm }) {
          Text(this.statusDot(run.status)).fontSize(Tokens.textTitle).fontColor(this.statusTint(run.status))
          Column({ space: 2 }) {
            Text(run.title).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(`${run.kindLabel()} · ${run.statusLabel()}`).fontSize(Tokens.textCaption).fontColor(this.statusTint(run.status))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
        if (run.startedAt.length > 0) {
          Text(`${this.zh ? '开始于' : 'Started'} ${this.dateText(run.startedAt)}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        if (run.progress.length > 0) {
          Text(run.progress).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
        }
        if (run.summary.length > 0) {
          Column({ space: 4 }) {
            Text(this.zh ? '结果' : 'Result').fontSize(Tokens.textCaption).fontColor(this.secondary())
            Text(run.summary).fontSize(Tokens.textBody).fontColor(this.fg()).copyOption(CopyOptions.LocalDevice)
          }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
          .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        }
        if (run.error.length > 0) {
          Column({ space: 4 }) {
            Text(this.zh ? '错误' : 'Error').fontSize(Tokens.textCaption).fontColor(this.secondary())
            Text(run.error).fontSize(Tokens.textBody)
              .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).copyOption(CopyOptions.LocalDevice)
          }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
          .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        }
        if (run.costUsd > 0) {
          Text(`${this.zh ? '花费' : 'Cost'} ${PersonalMoney.format(run.costUsd)}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        if (run.threadId.length > 0) {
          Button(this.zh ? '打开对话' : 'Open chat')
            .width('100%').height(44).borderRadius(12).fontSize(Tokens.textBody)
            .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
            .onClick(() => { this.onOpenThread?.(run.threadId); })
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private rulesPage() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Text(this.zh ? '后台运行可以做什么。“先问我”会暂停这一步，在这里和聊天里问你。'
          : 'What routines, dispatched work and routed messages may do in the background. “Ask first” holds the step and asks you here and in the chat.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
        Column({ space: Tokens.spaceXs }) {
          ForEach(PersonalRules.CATEGORIES, (category: string) => {
            Row({ space: Tokens.spaceSm }) {
              Column({ space: 2 }) {
                Text(PersonalRules.label(category)).fontSize(Tokens.textBody).fontColor(this.fg())
                Text(PersonalRules.hint(category)).fontSize(Tokens.textCaption).fontColor(this.secondary())
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Button(PersonalRuleMode.label(this.overview.rules.mode(category)))
                .fontSize(Tokens.textCaption).height(32).fontColor(this.fg()).backgroundColor(this.surface())
                .enabled(!this.rulesBusy)
                .onClick(() => { this.pickRuleMode(category); })
            }.width('100%').padding({ top: 6, bottom: 6 })
          }, (category: string) => category)
        }
        .width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        this.dailyBudget()
        Column({ space: Tokens.spaceSm }) {
          this.ruleToggle(this.zh ? '先发消息给你' : 'Text you first', this.zh ? '一天几次，Alma 看看有没有值得告诉你的事。'
            : 'A few times a day Alma looks around and texts you when something is worth saying.', () => this.overview.rules.proactive,
            (on: boolean) => { this.updateRules(this.patchBool('proactive', on)); })
          this.ruleToggle(this.zh ? '把结果报告到聊天' : 'Report results to the chat',
            this.zh ? 'Alma 在后台做完的事，以一条消息发给你。' : 'What came of work Alma did on the side, as a message from her.',
            () => this.overview.rules.reportResults, (on: boolean) => { this.updateRules(this.patchBool('reportResults', on)); })
          this.ruleToggle(this.zh ? '新邮件通过聊天转达' : 'Route new email through the chat',
            this.zh ? 'Alma 决定要不要告诉你，并把真正的工作交给一个会话。' : 'Alma decides whether to tell you, and hands real work to a thread.',
            () => this.overview.rules.routeEmail, (on: boolean) => { this.updateRules(this.patchRouting('email', on)); })
          this.ruleToggle(this.zh ? 'Telegram 消息通过聊天转达' : 'Route Telegram messages through the chat',
            this.zh ? 'Alma bot 不会自己回的消息：别人的私聊，以及群里回复或 @ 你。'
              : 'Messages the Alma bot won’t answer itself: DMs from others, and group replies or @-mentions for you.',
            () => this.overview.rules.routeTelegram, (on: boolean) => { this.updateRules(this.patchRouting('telegram', on)); })
          this.ruleToggle(this.zh ? '系统通知通过聊天转达' : 'Route computer notifications through the chat',
            this.zh ? '电脑上其他应用的通知，按应用成批处理。大多数只是记一笔。'
              : 'Other apps’ notifications on your computer, batched per app. Most are only noted.',
            () => this.overview.rules.routeNotifications, (on: boolean) => { this.updateRules(this.patchRouting('notifications', on)); })
          if (this.overview.rules.routeNotifications
            && (this.overview.notificationStatus === 'needs_access' || this.overview.notificationStatus === 'dbus_unavailable'
              || this.overview.notificationStatus === 'error')) {
            Text(this.notificationNotice()).fontSize(Tokens.textCaption)
              .fontColor(this.dark ? StatusColors.waitingDark : StatusColors.waiting)
          }
          this.ruleToggle(this.zh ? '允许转达的消息直接开工' : 'Let routed messages start work',
            this.zh ? '关闭时，消息只是记一笔。' : 'When off, messages are only noted.',
            () => this.overview.rules.autoHandle, (on: boolean) => { this.updateRules(this.patchRouting('autoHandle', on)); })
        }
        .width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private dailyBudget() {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 3 }) {
        Text(this.zh ? '每日预算' : 'Daily budget').fontSize(Tokens.textBody).fontColor(this.fg())
        Text(this.zh ? '后台运行的模型费用。留空表示不限。' : 'Model costs of background runs. Empty for no limit.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('$').fontSize(Tokens.textBody).fontColor(this.secondary())
      TextInput({ text: this.budgetText, placeholder: this.zh ? '不限' : 'No limit' })
        .type(InputType.NUMBER_DECIMAL).enterKeyType(EnterKeyType.Done)
        .width(92).height(36).fontSize(Tokens.textBody).textAlign(TextAlign.End)
        .fontColor(this.fg()).backgroundColor(this.surface())
        .enabled(!this.rulesBusy && this.client !== undefined)
        .accessibilityText(this.zh ? '每日预算（美元）' : 'Daily budget in US dollars')
        .onChange((value: string) => {
          this.budgetText = value;
          this.budgetDirty = true;
        })
        .onSubmit(() => { this.commitBudget(); })
        .onBlur(() => { this.commitBudget(); })
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private ruleToggle(title: string, hint: string, isOn: () => boolean, onChange: (on: boolean) => void) {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 2 }) {
        Text(title).fontSize(Tokens.textBody).fontColor(this.fg())
        Text(hint).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: isOn() })
        .selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
        .enabled(!this.rulesBusy)
        .onChange((next: boolean) => { onChange(next); })
    }.width('100%').padding({ top: 4, bottom: 4 })
  }

  private notificationNotice(): string {
    const isLinux = this.overview.notificationPlatform === 'linux';
    switch (this.overview.notificationStatus) {
      case 'needs_access':
        return this.zh ? '电脑上的 Alma 需要完全磁盘访问权限才能读取通知。请在系统设置 → 隐私与安全性 → 完全磁盘访问权限中开启。'
          : 'Alma on your computer needs Full Disk Access to read notifications. Turn it on in System Settings → Privacy & Security → Full Disk Access.';
      case 'dbus_unavailable':
        return this.zh ? 'Alma 无法连接电脑上的桌面 D-Bus 会话总线。' : 'Alma couldn’t connect to the desktop D-Bus session bus on your computer.';
      default:
        return isLinux
          ? (this.zh ? '电脑上的 Alma 无法读取通知，它会继续重试。' : 'Alma on your computer couldn’t read notifications. It will keep trying.')
          : (this.zh ? 'Mac 上的 Alma 无法读取通知，它会继续重试。' : 'Alma on your Mac couldn’t read notifications. It will keep trying.');
    }
  }

  /** Back from run detail / rules to the list, else out of the page. */
  private back(): void {
    if (this.openRun !== undefined) {
      this.openRun = undefined;
      this.error = '';
      return;
    }
    if (this.showRules) {
      this.commitBudget();
      this.showRules = false;
      this.error = '';
      return;
    }
    this.onClose?.();
  }

  private spendLine(): string {
    if (this.overview.budgetUsd !== undefined) {
      return this.zh ? `今天 ${PersonalMoney.format(this.overview.spentUsd)} / ${PersonalMoney.format(this.overview.budgetUsd)}`
        : `Today ${PersonalMoney.format(this.overview.spentUsd)} of ${PersonalMoney.format(this.overview.budgetUsd)}`;
    }
    return this.zh ? `今天 ${PersonalMoney.format(this.overview.spentUsd)}` : `Today ${PersonalMoney.format(this.overview.spentUsd)}`;
  }

  private statusLine(): string {
    if (this.overview.overBudget) {
      return this.zh ? '后台运行已暂停，明天恢复。' : 'Background runs are paused until tomorrow.';
    }
    if (this.overview.running === 0) {
      return this.zh ? '后台没有正在运行的任务' : 'Nothing running in the background';
    }
    return this.zh ? `${this.overview.running} 个任务在后台运行` : `${this.overview.running} running in the background`;
  }

  private statusDot(status: string): string {
    switch (status) {
      case 'running': return '●';
      case 'waiting': return '◷';
      case 'failed': return '!';
      default: return '•';
    }
  }

  private statusTint(status: string): string {
    switch (status) {
      case 'running': return this.dark ? StatusColors.doneDark : StatusColors.done;
      case 'waiting': return this.dark ? StatusColors.waitingDark : StatusColors.waiting;
      case 'failed': return this.dark ? Palette.destructiveDark : Palette.destructive;
      default: return this.secondary();
    }
  }

  private dateText(value: string): string {
    const date = new Date(value);
    return Number.isFinite(date.getTime()) ? date.toLocaleString() : value;
  }

  private whenText(value: string): string {
    const date = new Date(value);
    if (!Number.isFinite(date.getTime())) {
      return '';
    }
    const now = new Date();
    const sameDay = date.getFullYear() === now.getFullYear() && date.getMonth() === now.getMonth() && date.getDate() === now.getDate();
    return sameDay ? date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
      : date.toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  }

  /** Runs and followed herdr chats, newest first, as iOS `tasks(live:)` merges them. */
  private allTasks(): PersonalTaskRow[] {
    const now = Date.now();
    const rows: PersonalTaskRow[] = [];
    for (const run of this.runs) {
      const row = new PersonalTaskRow();
      row.key = `run:${run.id}`;
      row.runId = run.id;
      row.threadId = run.threadId;
      row.title = run.title;
      row.status = run.status;
      row.statusLabel = run.statusLabel();
      row.startedAt = run.startedAt;
      row.active = run.isActive();
      const bits: string[] = [run.kindLabel()];
      const when = this.whenText(run.startedAt);
      if (when.length > 0) {
        bits.push(when);
      }
      const head = bits.join(' · ');
      const text = run.detail();
      row.detail = text.length > 0 ? `${head} — ${text}` : head;
      rows.push(row);
    }
    for (const chat of this.herdrChats) {
      const row = new PersonalTaskRow();
      row.key = `herdr:${chat.paneId}`;
      row.paneId = chat.paneId;
      row.status = chat.runStatus(now);
      row.statusLabel = row.status === 'running' ? (this.zh ? '进行中' : 'Working')
        : (row.status === 'waiting' ? (this.zh ? '需要输入' : 'Needs input') : (this.zh ? '已停止' : 'Stopped'));
      row.title = chat.title.length > 0 ? chat.title : (chat.task.length > 0 ? chat.task : `${chat.agent} is on it`);
      row.active = chat.isActive(now);
      row.startedAt = chat.startedAt;
      row.detail = chat.detail(row.title, this.whenText(chat.startedAt));
      rows.push(row);
    }
    rows.sort((a: PersonalTaskRow, b: PersonalTaskRow) => {
      const ta = new Date(a.startedAt).getTime();
      const tb = new Date(b.startedAt).getTime();
      return (Number.isFinite(tb) ? tb : 0) - (Number.isFinite(ta) ? ta : 0);
    });
    const keyCounts = new Map<string, number>();
    for (const row of rows) {
      const count = (keyCounts.get(row.key) ?? 0) + 1;
      keyCounts.set(row.key, count);
      if (count > 1) row.key = `${row.key}#${count}`;
    }
    return rows;
  }

  private refreshTaskRows(): void {
    const tasks = this.allTasks();
    this.activeTaskRows.replace(tasks.filter((task: PersonalTaskRow) => task.active));
    this.recentTaskRows.replace(tasks.filter((task: PersonalTaskRow) => !task.active).slice(0, 30));
  }

  private load(): void {
    const client = this.client;
    if (client === undefined) {
      this.error = this.zh ? '没有连接到主机。' : 'The personal service is not connected.';
      return;
    }
    this.loading = true;
    this.error = '';
    client.personalActivity(50).then((activity: PersonalActivity) => {
      if (!this.visible) {
        return;
      }
      this.runs = activity.runs;
      this.approvals = activity.approvals;
      this.herdrChats = activity.herdrChats;
      this.refreshTaskRows();
      this.loaded = true;
      this.loading = false;
    }).catch((e: Error) => {
      if (this.visible) {
        this.loading = false;
        this.error = e.message;
      }
    });
  }

  private refreshOverview(): void {
    const client = this.client;
    if (client === undefined || this.rulesBusy) {
      return;
    }
    const observedWrite = this.rulesWrite;
    client.personal().then((overview: PersonalOverview) => {
      if (this.visible && this.rulesWrite === observedWrite) {
        this.onOverview?.(overview);
      }
    }).catch(() => {});
  }

  private decide(approval: PersonalApproval, approve: boolean): void {
    const client = this.client;
    if (client === undefined || this.deciding.length > 0) {
      return;
    }
    this.deciding = approval.id;
    this.error = '';
    this.notice = '';
    client.decidePersonal(approval.id, approve).then(() => {
      if (this.visible) {
        this.approvals = this.approvals.filter((row: PersonalApproval) => row.id !== approval.id);
        this.deciding = '';
        this.refreshOverview();
      }
    }).catch((e: Error) => {
      if (this.visible) {
        this.deciding = '';
        this.error = e.message;
        this.load();
      }
    });
  }

  private openTask(task: PersonalTaskRow): void {
    if (task.runId.length > 0) {
      this.openRunDetail(task.runId);
      return;
    }
    if (task.threadId.length > 0) {
      this.onOpenThread?.(task.threadId);
    }
  }

  /** `GET /api/personal/runs/:id`: the live row, or the host's 404. */
  private openRunDetail(id: string): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.error = '';
    client.personalRun(id).then((lookup: RunLookup) => {
      if (!this.visible) {
        return;
      }
      if (lookup.run !== undefined) {
        this.openRun = lookup.run;
      } else if (lookup.missing) {
        this.error = this.zh ? '主机不再保留这次运行。' : 'The computer no longer keeps this run.';
      } else {
        this.error = this.zh ? '读取运行详情失败。' : 'Couldn’t load the run.';
      }
    }).catch(() => {
      if (this.visible) {
        this.error = this.zh ? '读取运行详情失败。' : 'Couldn’t load the run.';
      }
    });
  }

  private patchBool(key: string, value: boolean): Record<string, Object> {
    const patch: Record<string, Object> = {};
    patch[key] = value;
    return patch;
  }

  private patchRouting(key: string, value: boolean): Record<string, Object> {
    const routing: Record<string, Object> = {};
    routing[key] = value;
    const patch: Record<string, Object> = {};
    patch['routing'] = routing;
    return patch;
  }

  private pickRuleMode(category: string): void {
    const sheets: SheetInfo[] = PersonalRuleMode.ALL.map((mode: string): SheetInfo => ({
      title: (mode === this.overview.rules.mode(category) ? '✓ ' : '') + PersonalRuleMode.label(mode),
      action: () => {
        const permissions: Record<string, Object> = {};
        permissions[category] = mode;
        const patch: Record<string, Object> = {};
        patch['permissions'] = permissions;
        this.updateRules(patch);
      }
    }));
    this.getUIContext().showActionSheet({
      title: PersonalRules.label(category),
      message: '',
      autoCancel: true,
      confirm: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      sheets: sheets
    });
  }

  private overviewChanged(): void {
    if (this.showRules && !this.budgetDirty) { this.resetBudget(this.overview); }
  }

  private resetBudget(overview: PersonalOverview): void {
    this.budgetText = overview.rules.dailyBudgetUsd?.toString() ?? '';
    this.budgetDirty = false;
  }

  private commitBudget(): void {
    if (!this.budgetDirty || this.rulesBusy || this.client === undefined) { return; }
    const patch = PersonalBudget.patch(this.budgetText, this.overview.rules.dailyBudgetUsd);
    if (patch === undefined) {
      this.resetBudget(this.overview);
    } else {
      this.updateRules(patch);
    }
  }

  private updateRules(patch: Record<string, Object>): void {
    const client = this.client;
    if (client === undefined || this.rulesBusy) {
      return;
    }
    const savesBudget = patch['dailyBudgetUsd'] !== undefined;
    this.rulesWrite++;
    this.rulesBusy = true;
    this.error = '';
    client.updatePersonalRules(patch).then((overview: PersonalOverview) => {
      if (this.visible) {
        this.rulesBusy = false;
        if (savesBudget) { this.resetBudget(overview); }
        this.onOverview?.(overview);
      }
    }).catch((e: Error) => {
      if (this.visible) {
        this.rulesBusy = false;
        if (savesBudget) { this.resetBudget(this.overview); }
        this.error = e.message;
      }
    });
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private card(): string {
    return this.dark ? '#242429' : '#f6f6f8';
  }

  private surface(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
