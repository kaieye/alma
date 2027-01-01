import { GoalLoopCommands, HerdrGoal, HerdrGoalCheck, HerdrGoalLoop, HerdrLoop, LoopPace } from '../../core/herdr/GoalLoopModels';
import { Palette, Tokens } from '../../design/Tokens';

/** The quiet goal/loop mark shown under an agent chat's title. */
@Component
export struct GoalLoopChip {
  detail: HerdrGoalLoop = new HerdrGoalLoop();
  skew: number = 0;
  dark: boolean = false;
  zh: boolean = false;
  onActivate: (() => void) | undefined = undefined;

  build() {
    Row({ space: 7 }) {
      if (this.detail.goal !== undefined) {
        Text(this.detail.goal.isHeld() ? 'Ⅱ' : '◎').fontSize(Tokens.textCaption)
          .fontColor(this.detail.goal.isHeld() ? (this.dark ? '#f6a35c' : '#d9822b') : this.ink())
        Text(this.goalChip(this.detail.goal)).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.detail.goal.isHeld() ? (this.dark ? '#f6a35c' : '#d9822b') : this.ink()).maxLines(1)
        if (this.detail.goal.isActive()) {
          Text(this.span(Date.now() + this.skew - this.detail.goal.since)).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).maxLines(1)
        }
      }
      if (this.detail.goal !== undefined && this.detail.loop !== undefined) {
        Text('│').fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.borderDark : Palette.border)
      }
      if (this.detail.loop !== undefined) {
        Text('↻').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.loopChip(this.detail.loop)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }
    }
    .height(28).padding({ left: 10, right: 10 }).borderRadius(15)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .onClick(() => { this.onActivate?.(); })
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private goalChip(goal: HerdrGoal): string {
    switch (goal.status) {
      case 'met': case 'complete': return this.label('Goal met', '目标已完成');
      case 'failed': return this.label('Goal failed', '目标失败');
      case 'paused': return this.label('Paused', '已暂停');
      case 'blocked': return this.label('Blocked', '受阻');
      case 'usage_limited': return this.label('Usage limit', '用量受限');
      case 'budget_limited': return this.label('Budget used up', '预算已用完');
      default: return this.label('Goal', '目标');
    }
  }
  private loopChip(loop: HerdrLoop): string {
    return loop.next !== undefined ? new Date(loop.next - this.skew).toLocaleTimeString() :
      loop.every !== undefined ? `${this.label('Every', '每隔')} ${this.interval(loop.every)}` : this.label('Loop', '循环');
  }
  private interval(seconds: number): string {
    if (seconds < 60) return `${seconds}s`;
    if (seconds % 3600 === 0) return `${seconds / 3600}h`;
    if (seconds >= 3600) return `${Math.floor(seconds / 3600)}h ${Math.floor((seconds % 3600) / 60)}m`;
    return `${Math.floor(seconds / 60)}m`;
  }
  private span(ms: number): string {
    const minutes = Math.max(0, Math.floor(ms / 60000));
    if (minutes < 60) return `${minutes}m`;
    const hours = Math.floor(minutes / 60);
    return hours < 24 ? `${hours}h ${minutes % 60}m` : `${Math.floor(hours / 24)}d ${hours % 24}h`;
  }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

/** Goal and loop details, with edits sent as the agent's own prompt commands. */
@Component
export struct GoalLoopPanel {
  @Prop detail: HerdrGoalLoop | undefined = undefined;
  @Prop agent: string = '';
  @Prop working: boolean = false;
  @Prop skew: number = 0;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  send: ((command: string) => void) | undefined = undefined;
  onDismiss: (() => void) | undefined = undefined;

  @State private editorShown: boolean = false;
  @State private editorKind: string = 'goal';
  @State private draft: string = '';
  @State private pace: string = LoopPace.HalfHour;
  @State private earlierShown: boolean = false;
  @State private lastExpanded: boolean = false;

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Button(this.label('Close', '关闭')).height(40).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.onDismiss?.(); })
        Text(this.label('Goal and Loop', '目标与循环')).fontSize(Tokens.textHeadline).fontWeight(FontWeight.Medium)
          .fontColor(this.ink()).layoutWeight(1).textAlign(TextAlign.Center)
        Blank().width(40)
      }.width('100%')
      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          this.goalSection()
          if (GoalLoopCommands.loops(this.agent) || this.detail?.loop !== undefined) {
            Divider().color(this.dark ? Palette.borderDark : Palette.border)
            this.loopSection()
          }
        }.width('100%').padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, bottom: Tokens.spaceLg })
      }.layoutWeight(1).scrollBar(BarState.Off)
    }
    .width('100%').height('100%').padding({ top: Tokens.spaceSm })
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    .bindSheet(this.editorShown, this.editor(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.editorShown = false; }
    })
  }

  private goalValue(): HerdrGoal | undefined { return this.detail?.goal; }
  private goalLast(): HerdrGoalCheck | undefined { return this.goalValue()?.last; }
  private goalLastMet(): boolean { return this.goalLast()?.met === true; }
  private goalLastAt(): number { return this.goalLast()?.at ?? 0; }
  private goalLastReason(): string { return this.goalLast()?.reason ?? ''; }

  private loopValue(): HerdrLoop | undefined { return this.detail?.loop; }
  private earlierCheck(value: Object): HerdrGoalCheck { return value as HerdrGoalCheck; }
  private paceTitle(value: string): string {
    return value.length === 0 ? this.label('Self-paced', '自行安排') : value;
  }

  @Builder
  private goalSection() {
    if (this.goalValue() !== undefined) {
      Column({ space: Tokens.spaceSm }) {
        Row({ space: Tokens.spaceXs }) {
          Text(this.goalValue()!.isHeld() ? 'Ⅱ' : '◎').fontSize(Tokens.textBody).fontColor(this.goalTint(this.goalValue()!))
          Text(this.label('Goal', '目标')).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
          Text(this.goalState(this.goalValue()!)).fontSize(Tokens.textCaption).fontColor(this.goalTint(this.goalValue()!)).maxLines(1)
        }.width('100%')
        Text(this.goalValue()!.objective).fontSize(Tokens.textBody).fontColor(this.ink()).width('100%')
        Text(this.goalMeta(this.goalValue()!)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        if (this.goalLast() !== undefined) {
          Column({ space: Tokens.spaceXs }) {
            Text(`${this.goalLastMet() ? '✓' : '×'} ${this.label('Last check', '最近检查')} · ${this.clock(this.goalLastAt())}`)
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            Text(this.goalLastReason()).fontSize(Tokens.textCaption).fontColor(this.ink()).maxLines(this.lastExpanded ? 20 : 3)
              .width('100%').onClick(() => { if (this.goalLastReason().length > 0) this.lastExpanded = !this.lastExpanded; })
          }.padding(Tokens.spaceSm).borderRadius(10).backgroundColor(this.cell()).width('100%')
        }
        if (this.goalValue()!.earlier.length > 0) {
          Button(this.earlierShown ? this.label('Hide earlier checks', '收起之前的检查') :
            `${this.goalValue()!.earlier.length} ${this.label('earlier checks', '条之前的检查')}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => { this.earlierShown = !this.earlierShown; })
          if (this.earlierShown) {
            ForEach(this.goalValue()!.earlier, (check: Object) => {
              Row({ space: Tokens.spaceXs }) {
                Text(this.earlierCheck(check).met ? '✓' : '×').fontSize(Tokens.textCaption).fontColor(this.secondary())
                Text(this.clock(this.earlierCheck(check).at)).fontSize(Tokens.textCaption).fontColor(this.secondary())
                Text(this.earlierCheck(check).reason.split('\n')[0] ?? '').fontSize(Tokens.textCaption).fontColor(this.ink()).layoutWeight(1).maxLines(1)
              }.width('100%')
            }, (check: Object) => `${(check as HerdrGoalCheck).at}`)
          }
        }
        Row({ space: Tokens.spaceXs }) {
          this.actionButton(this.label('Edit', '编辑'), () => { this.openEditor('goal', this.goalValue()!.objective); })
          if (GoalLoopCommands.pauses(this.agent) && !this.goalValue()!.isOver()) {
            this.actionButton(this.goalValue()!.isHeld() ? this.label('Resume', '继续') : this.label('Pause', '暂停'), () => {
              this.send?.(this.goalValue()!.isHeld() ? GoalLoopCommands.ResumeGoal : GoalLoopCommands.PauseGoal);
              this.onDismiss?.();
            })
          }
          Blank().layoutWeight(1)
          if (GoalLoopCommands.supports(this.agent)) {
            this.actionButton(this.label('Clear goal', '清除目标'), () => { this.send?.(GoalLoopCommands.ClearGoal); this.onDismiss?.(); })
          }
        }.width('100%')
      }.width('100%')
    } else if (GoalLoopCommands.supports(this.agent)) {
      this.startRow('◎', this.label('Set a goal…', '设定目标…'), () => { this.openEditor('goal', ''); })
    }
  }

  @Builder
  private loopSection() {
    if (this.loopValue() !== undefined) {
      Column({ space: Tokens.spaceSm }) {
        Row({ space: Tokens.spaceXs }) {
          Text('↻').fontSize(Tokens.textBody).fontColor(this.ink())
          Text(this.label('Loop', '循环')).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
          Text(this.loopMeta(this.loopValue()!)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        }.width('100%')
        if (this.loopValue()!.prompt.length > 0) Text(this.loopValue()!.prompt).fontSize(Tokens.textCaption).fontColor(this.ink()).width('100%')
        Text(this.loopRuns(this.loopValue()!)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        Row({ space: Tokens.spaceXs }) {
          this.actionButton(this.label('Edit', '编辑'), () => { this.openEditor('loop', this.loopValue()!.prompt); })
          this.actionButton(this.label('Run now', '立即运行'), () => {
            if (!this.working && this.loopValue()!.prompt.length > 0) { this.send?.(this.loopValue()!.prompt); this.onDismiss?.(); }
          }, !this.working && this.loopValue()!.prompt.length > 0)
          Blank().layoutWeight(1)
          this.actionButton(this.label('Stop loop', '停止循环'), () => { this.send?.(GoalLoopCommands.StopLoop); this.onDismiss?.(); })
        }.width('100%')
      }.width('100%')
    } else if (GoalLoopCommands.loops(this.agent)) {
      this.startRow('↻', this.label('Start a loop…', '开始循环…'), () => { this.openEditor('loop', ''); })
    }
  }

  @Builder
  private startRow(symbol: string, title: string, action: () => void) {
    Button() {
      Row({ space: Tokens.spaceSm }) {
        Text(symbol).fontSize(Tokens.textBody).fontColor(this.secondary())
        Text(title).fontSize(Tokens.textBody).fontColor(this.secondary()).layoutWeight(1)
      }.width('100%')
    }.width('100%').height(44).backgroundColor(Color.Transparent).onClick(action)
  }

  @Builder
  private actionButton(title: string, action: () => void, enabled: boolean = true) {
    Button(title).height(34).fontSize(Tokens.textCaption).fontColor(this.ink())
      .backgroundColor(this.cell()).borderRadius(9).enabled(enabled).onClick(action)
  }

  @Builder
  private editor() {
    Column({ space: Tokens.spaceMd }) {
      Row({ space: Tokens.spaceSm }) {
        Button(this.label('Cancel', '取消')).height(40).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.editorShown = false; })
        Text(this.agent === 'claude' ? this.label('Goal or Loop', '目标或循环') : this.label('Goal', '目标'))
          .fontSize(Tokens.textHeadline).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1).textAlign(TextAlign.Center)
        Button(this.label('Send', '发送')).height(40).fontColor(this.dark ? Palette.primaryDark : Palette.primary).backgroundColor(Color.Transparent)
          .enabled(this.draft.trim().length > 0).onClick(() => { this.submitEditor(); })
      }.width('100%')
      if (this.agent === 'claude') {
        Row({ space: Tokens.spaceXs }) {
          this.kindButton('goal', this.label('Goal', '目标'))
          this.kindButton('loop', this.label('Loop', '循环'))
        }.width('100%')
      }
      TextArea({ text: this.draft, placeholder: this.editorKind === 'goal' ? this.label('Keep going until…', '持续执行直到…') : this.label('What to run each time', '每次执行什么') })
        .fontSize(Tokens.textBody).fontColor(this.ink()).placeholderColor(this.secondary())
        .backgroundColor(this.cell()).borderRadius(12).constraintSize({ minHeight: 100, maxHeight: 220 })
        .onChange((value: string) => { this.draft = value; })
      if (this.editorKind === 'loop') {
        Row({ space: Tokens.spaceXs }) {
          this.paceButton(LoopPace.TenMinutes)
          this.paceButton(LoopPace.HalfHour)
          this.paceButton(LoopPace.Hour)
          this.paceButton(LoopPace.SelfPaced)
        }.width('100%')
      }
      Text(`${this.label('Sends', '发送')}  ${this.previewCommand()}`).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
    }.width('100%').padding(Tokens.spaceLg).backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private kindButton(kind: string, title: string) {
    Button(title).layoutWeight(1).height(34).fontSize(Tokens.textCaption)
      .fontColor(this.editorKind === kind ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary())
      .backgroundColor(this.cell()).onClick(() => { this.editorKind = kind; })
  }

  @Builder
  private paceButton(value: string) {
    Button(this.paceTitle(value)).layoutWeight(1).height(32).fontSize(Tokens.textCaption)
      .fontColor(this.pace === value ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary())
      .backgroundColor(this.cell()).onClick(() => { this.pace = value; })
  }

  private openEditor(kind: string, text: string): void {
    this.editorKind = GoalLoopCommands.loops(this.agent) ? kind : 'goal';
    this.draft = text;
    this.pace = LoopPace.HalfHour;
    this.editorShown = true;
  }

  private submitEditor(): void {
    const body = this.draft.trim();
    if (body.length === 0) return;
    const command = this.editorKind === 'goal' ? GoalLoopCommands.goal(body) : GoalLoopCommands.loop(body, this.pace);
    this.editorShown = false;
    this.send?.(command);
    this.onDismiss?.();
  }

  private previewCommand(): string {
    const body = this.draft.trim();
    if (this.editorKind === 'goal') return body.length > 0 ? GoalLoopCommands.goal(body) : '/goal …';
    const preview = body.length > 0 ? body : '…';
    return GoalLoopCommands.loop(preview, this.pace);
  }

  private goalState(goal: HerdrGoal): string {
    if (goal.status === 'met' || goal.status === 'complete') return this.label('Met', '已达成');
    if (goal.status === 'failed') return this.label('Failed', '失败');
    if (goal.isHeld()) return this.goalChip(goal);
    return `${this.label('Working', '执行中')} · ${this.span(Date.now() + this.skew - goal.since)}`;
  }
  private goalMeta(goal: HerdrGoal): string {
    if (goal.tokensUsed !== undefined) {
      const budget = goal.tokenBudget !== undefined ? ` / ${this.compact(goal.tokenBudget)}` : '';
      const time = goal.timeUsedSeconds !== undefined ? ` · ${this.span(goal.timeUsedSeconds * 1000)}` : '';
      return `${this.compact(goal.tokensUsed)}${budget} ${this.label('tokens', '令牌')}${time}`;
    }
    const since = goal.since > 0 ? this.clock(goal.since) : '';
    return `${since}${goal.checks > 0 ? ` · ${goal.checks} ${this.label('checks', '次检查')}` : ''}`;
  }
  private loopMeta(loop: HerdrLoop): string {
    const pace = loop.every !== undefined ? `${this.label('Every', '每隔')} ${this.interval(loop.every)}` :
      loop.cron.length > 0 ? loop.cron : this.label('Self-paced', '自行安排');
    return loop.next !== undefined ? `${pace} · ${this.label('next', '下次')} ${this.clock(loop.next)}` : pace;
  }
  private loopRuns(loop: HerdrLoop): string {
    const parts: string[] = [];
    if (loop.runs > 0) parts.push(`${this.label('Run', '运行')} ${loop.runs}`);
    if (loop.since > 0) parts.push(`${this.label('since', '从')} ${this.clock(loop.since)}`);
    return parts.join(' · ');
  }
  private goalChip(goal: HerdrGoal): string {
    switch (goal.status) {
      case 'met': case 'complete': return this.label('Goal met', '目标已完成');
      case 'failed': return this.label('Goal failed', '目标失败');
      case 'paused': return this.label('Paused', '已暂停');
      case 'blocked': return this.label('Blocked', '受阻');
      case 'usage_limited': return this.label('Usage limit', '用量受限');
      case 'budget_limited': return this.label('Budget used up', '预算已用完');
      default: return this.label('Goal', '目标');
    }
  }
  private interval(seconds: number): string {
    if (seconds < 60) return `${seconds}s`;
    if (seconds % 3600 === 0) return `${seconds / 3600}h`;
    if (seconds >= 3600) return `${Math.floor(seconds / 3600)}h ${Math.floor((seconds % 3600) / 60)}m`;
    return `${Math.floor(seconds / 60)}m`;
  }
  private span(ms: number): string {
    const minutes = Math.max(0, Math.floor(ms / 60000));
    if (minutes < 60) return `${minutes}m`;
    const hours = Math.floor(minutes / 60);
    return hours < 24 ? `${hours}h ${minutes % 60}m` : `${Math.floor(hours / 24)}d ${hours % 24}h`;
  }
  private compact(value: number): string {
    if (value >= 1000000) return `${Math.round(value / 100000) / 10}M`;
    if (value >= 1000) return `${Math.round(value / 100) / 10}K`;
    return `${value}`;
  }
  private clock(ms: number): string { return new Date(ms - this.skew).toLocaleTimeString(); }
  private goalTint(goal: HerdrGoal): string { return goal.isHeld() ? (this.dark ? '#f6a35c' : '#d9822b') : this.ink(); }
  private cell(): string { return this.dark ? Palette.cardDark : Palette.card; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private label(en: string, zh: string): string { return this.zh ? zh : en; }
}
