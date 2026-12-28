import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { BotRoutineDraft, BotRoutineMode, BotRoutineProblem } from '../../core/personal/BotRoutineDraft';
import { BotChannelBinding, PersonalBot, PersonalRoutine } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

@Component
export struct BotRoutineEditor {
  bot: PersonalBot = new PersonalBot();
  original: PersonalRoutine | undefined = undefined;
  client: BotsClient | undefined = undefined;
  models: ModelInfo[] = [];
  dark: boolean = false;
  zh: boolean = false;
  onClose: () => void = () => {};
  onSaved: (routine: PersonalRoutine) => void = () => {};
  onDeleted: (id: string) => void = () => {};

  @State private draft: BotRoutineDraft = new BotRoutineDraft();
  @State private advanced: boolean = false;
  @Link busy: boolean;
  @State private error: string = '';
  private readonly modes: BotRoutineMode[] = [BotRoutineMode.Daily, BotRoutineMode.Every, BotRoutineMode.Cron, BotRoutineMode.Once];

  aboutToAppear(): void {
    this.draft = BotRoutineDraft.from(this.original, i18n.getTimeZone().getID());
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button(this.zh ? '取消' : 'Cancel').fontColor(this.ink()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.onClose(); })
        Text(this.original?.name ?? (this.zh ? '新建例行任务' : 'New Routine'))
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
          .layoutWeight(1).textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(this.zh ? '保存' : 'Save')
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy && (this.draft.prompt.trim().length > 0 || this.original?.isCheckIn() === true))
          .onClick(() => { this.save(); })
      }.width('100%').padding(Tokens.spaceSm)
      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).padding(Tokens.spaceSm)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
      }
      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          TextInput({ placeholder: this.zh ? '名称' : 'Name', text: this.draft.name })
            .fontColor(this.ink()).backgroundColor(this.surface())
            .onChange((value: string) => { this.draft.name = value; })
          if (!this.original?.isCheckIn()) {
            TextArea({ placeholder: this.zh ? '要做什么' : 'What to do', text: this.draft.prompt })
              .height(96).fontColor(this.ink()).backgroundColor(this.surface())
              .onChange((value: string) => { this.draft.prompt = value; })
          }
          Text(this.zh ? '运行时间' : 'When').fontSize(Tokens.textCaption).fontColor(this.secondary())
          Row({ space: 4 }) {
            ForEach(this.modes, (mode: BotRoutineMode) => {
              Button(this.modeLabel(mode)).layoutWeight(1).height(40).fontSize(Tokens.textCaption).padding(4)
                .fontColor(this.draft.mode === mode ? this.primaryInk() : this.ink())
                .backgroundColor(this.draft.mode === mode ? this.primary() : this.surface())
                .onClick(() => { this.draft.mode = mode; this.error = ''; })
            }, (mode: BotRoutineMode) => mode.toString())
          }.width('100%')
          this.scheduleFields()
          if (this.bot.channels.length > 0 || this.original?.deliverTo) {
            Select(this.deliveryOptions()).value(this.deliveryLabel()).fontColor(this.ink())
              .accessibilityDescription(this.zh ? '发送到' : 'Deliver To')
              .onSelect((index: number) => { this.draft.channelId = this.channels()[index - 1]?.id ?? ''; })
          }
          Button(this.zh ? '高级' : 'Advanced').fontColor(this.ink()).backgroundColor(this.surface())
            .onClick(() => { this.advanced = !this.advanced; })
          if (this.advanced) {
            this.modelFields()
          }
          if (this.original !== undefined) {
            Button(this.zh ? '立即运行' : 'Run now').fontColor(this.ink()).backgroundColor(this.surface())
              .onClick(() => { this.run(); })
            Button(this.zh ? '删除例行任务' : 'Delete Routine')
              .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).backgroundColor(this.surface())
              .onClick(() => { this.confirmDelete(); })
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd).enabled(!this.busy)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private scheduleFields() {
    if (this.draft.mode === BotRoutineMode.Daily) {
      Button(this.timeLabel(this.draft.hour, this.draft.minute)).fontColor(this.ink()).backgroundColor(this.surface())
        .onClick(() => { this.pickTime(false); })
    } else if (this.draft.mode === BotRoutineMode.Every) {
      Row({ space: Tokens.spaceSm }) {
        TextInput({ placeholder: this.zh ? '间隔' : 'Interval', text: this.draft.count })
          .type(InputType.Number).layoutWeight(1).fontColor(this.ink()).backgroundColor(this.surface())
          .onChange((value: string) => { this.draft.count = value; })
        Select(this.intervalUnits().map((unit: string): SelectOption => ({ value: this.unitLabel(unit) })))
          .value(this.unitLabel(this.draft.unit)).fontColor(this.ink())
          .onSelect((index: number) => { this.draft.unit = this.intervalUnits()[index]; })
      }.width('100%')
    } else if (this.draft.mode === BotRoutineMode.Cron) {
      TextInput({ placeholder: '0 9 * * 1-5', text: this.draft.cron })
        .fontColor(this.ink()).backgroundColor(this.surface())
        .onChange((value: string) => { this.draft.cron = value; })
    } else {
      Row({ space: Tokens.spaceSm }) {
        Button(new Date(this.draft.once).toLocaleDateString()).fontColor(this.ink()).backgroundColor(this.surface())
          .onClick(() => { this.pickDate(); })
        Button(this.timeLabel(new Date(this.draft.once).getHours(), new Date(this.draft.once).getMinutes()))
          .fontColor(this.ink()).backgroundColor(this.surface()).onClick(() => { this.pickTime(true); })
      }
    }
  }

  @Builder
  private modelFields() {
    Text(this.zh ? '模型' : 'Model').fontSize(Tokens.textCaption).fontColor(this.secondary())
    Select(this.modelIds().map((id: string): SelectOption => ({ value: this.modelLabel(id) })))
      .value(this.modelLabel(this.draft.model)).fontColor(this.ink())
      .onSelect((index: number) => { this.draft.model = this.modelIds()[index]; })
    Text(this.zh ? '推理强度' : 'Thinking').fontSize(Tokens.textCaption).fontColor(this.secondary())
    Select(this.efforts().map((effort: string): SelectOption => ({ value: this.effortLabel(effort) })))
      .value(this.effortLabel(this.draft.effort)).fontColor(this.ink())
      .onSelect((index: number) => { this.draft.effort = this.efforts()[index]; })
  }

  private pickDate(): void {
    this.getUIContext().showDatePickerDialog({
      selected: new Date(this.draft.once),
      start: new Date(),
      onAccept: (value: DatePickerResult) => {
        if (value.year === undefined || value.month === undefined || value.day === undefined) { return; }
        const date = new Date(this.draft.once);
        date.setFullYear(value.year, value.month, value.day);
        this.draft.once = date.getTime();
      }
    });
  }

  private pickTime(once: boolean): void {
    const date = once ? new Date(this.draft.once) : new Date();
    if (!once) { date.setHours(this.draft.hour, this.draft.minute, 0, 0); }
    this.getUIContext().showTimePickerDialog({
      selected: date,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        if (value.hour === undefined || value.minute === undefined) { return; }
        if (once) {
          date.setHours(value.hour, value.minute, 0, 0);
          this.draft.once = date.getTime();
        } else {
          this.draft.hour = value.hour;
          this.draft.minute = value.minute;
        }
      }
    });
  }

  private channels(): BotChannelBinding[] {
    const channels = this.bot.channels;
    const saved = BotRoutineDraft.savedChannel(this.original);
    return saved !== undefined && !channels.some(row => row.id === saved.id) ? channels.concat(saved) : channels;
  }

  private deliveryOptions(): SelectOption[] {
    const direct: SelectOption[] = [{ value: this.directChat() }];
    return direct.concat(this.channels().map((channel: BotChannelBinding): SelectOption => ({ value: channel.label })));
  }

  private directChat(): string {
    return this.zh ? '一对一聊天' : '1:1 Chat';
  }

  private deliveryLabel(): string {
    return this.channels().find(row => row.id === this.draft.channelId)?.label ?? this.directChat();
  }

  private modelIds(): string[] {
    const ids = [''].concat(this.models.map((model: ModelInfo) => model.id));
    return ids.includes(this.draft.model) ? ids : ids.concat(this.draft.model);
  }

  private modelLabel(id: string): string {
    return id.length === 0 ? (this.zh ? '使用 Bot 的模型' : 'Bot’s Model') : this.models.find(model => model.id === id)?.name ?? id;
  }

  private efforts(): string[] {
    const levels = this.models.find(model => model.id === this.draft.model)?.reasoningLevels ?? [];
    const canonical = ['low', 'medium', 'high', 'xhigh', 'max', 'ultra', 'persistent'];
    return Array.from(new Set<string>(['', 'off'].concat(levels.length > 0 ? levels : canonical).concat(this.draft.effort)));
  }

  private effortLabel(value: string): string {
    return value.length === 0 ? (this.zh ? '自动' : 'Automatic') : value.charAt(0).toUpperCase() + value.slice(1);
  }

  private intervalUnits(): string[] {
    return this.original?.scheduleType === 'every' && this.original.schedule.endsWith('s') ? ['s', 'm', 'h', 'd'] : ['m', 'h', 'd'];
  }

  private unitLabel(unit: string): string {
    switch (unit) {
      case 's': return this.zh ? '秒' : 'Seconds';
      case 'm': return this.zh ? '分钟' : 'Minutes';
      case 'h': return this.zh ? '小时' : 'Hours';
      case 'd': return this.zh ? '天' : 'Days';
      default: return unit;
    }
  }

  private modeLabel(mode: BotRoutineMode): string {
    switch (mode) {
      case BotRoutineMode.Daily: return this.zh ? '每天' : 'Daily';
      case BotRoutineMode.Every: return this.zh ? '间隔' : 'Every';
      case BotRoutineMode.Cron: return 'Cron';
      case BotRoutineMode.Once: return this.zh ? '一次' : 'Once';
    }
  }

  private timeLabel(hour: number, minute: number): string {
    return hour.toString().padStart(2, '0') + ':' + minute.toString().padStart(2, '0');
  }

  private problemLabel(problem: BotRoutineProblem): string {
    switch (problem) {
      case BotRoutineProblem.Prompt: return this.zh ? '请填写要做什么' : 'Say what to do';
      case BotRoutineProblem.Interval: return this.zh ? '请输入大于零的间隔，且不足 25 天' : 'Enter a positive interval shorter than 25 days';
      case BotRoutineProblem.Cron: return this.zh ? '请输入有效的五段 Cron 表达式' : 'Enter a valid five-field cron expression';
      case BotRoutineProblem.FutureTime: return this.zh ? '请选择将来的时间' : 'Pick a time in the future';
    }
  }

  private async save(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    const problem = this.draft.problem(this.original);
    if (problem !== undefined) {
      this.error = this.problemLabel(problem);
      return;
    }
    const channel = this.channels().find(row => row.id === this.draft.channelId);
    await this.perform(async () => {
      const routine = await client.saveBotRoutine(this.draft.body(this.bot.id, this.original, channel), this.original?.id);
      this.onSaved(routine);
    });
  }

  private run(): void {
    const client = this.client;
    const id = this.original?.id;
    if (client === undefined || id === undefined) { return; }
    this.perform(async () => {
      await client.runRoutine(id);
      this.onClose();
    });
  }

  private confirmDelete(): void {
    const client = this.client;
    const routine = this.original;
    if (client === undefined || routine === undefined || this.busy) { return; }
    this.getUIContext().showAlertDialog({
      title: this.zh ? '删除「' + routine.name + '」？' : 'Delete “' + routine.name + '”?',
      message: '',
      primaryButton: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      secondaryButton: {
        value: this.zh ? '删除' : 'Delete',
        fontColor: this.dark ? Palette.destructiveDark : Palette.destructive,
        action: () => {
          this.perform(async () => {
            await client.deleteRoutine(routine.id);
            this.onDeleted(routine.id);
          });
        }
      }
    });
  }

  private async perform(action: () => Promise<void>): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    this.error = '';
    try {
      await action();
    } catch (error) {
      this.error = (error as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private primary(): string { return this.dark ? Palette.primaryDark : Palette.primary; }
  private primaryInk(): string { return this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
}
