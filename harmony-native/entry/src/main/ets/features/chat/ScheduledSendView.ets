import { ScheduledSend } from '../../core/chat/ScheduledSend';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';

/** One-line status and the actions for a server-held scheduled send. */
@Component
export struct ScheduledSendStrip {
  send: ScheduledSend = new ScheduledSend('', 0);
  dark: boolean = false;
  zh: boolean = false;
  onEdit: (() => void) | undefined = undefined;
  onSendNow: (() => void) | undefined = undefined;
  onCancel: (() => void) | undefined = undefined;

  build() {
    Row({ space: 7 }) {
      SymbolGlyph($r('sys.symbol.clock'))
        .fontSize(13)
        .fontColor([this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground])
      Text(this.zh
        ? `将在 ${ScheduledSend.whenText(this.send.at)} 发送：“${this.send.text.replace(/\n/g, ' ')}”`
        : `Sends “${this.send.text.replace(/\n/g, ' ')}” at ${ScheduledSend.whenText(this.send.at)}`)
        .fontSize(Tokens.textCaption)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .onClick(() => { this.onEdit?.(); })
      Button(this.zh ? '立即发送' : 'Send Now')
        .fontSize(Tokens.textCaption)
        .fontWeight(FontWeight.Medium)
        .height(30)
        .padding({ left: 5, right: 5 })
        .fontColor(this.dark ? Palette.primaryDark : Palette.primary)
        .backgroundColor(Color.Transparent)
        .onClick(() => { this.onSendNow?.(); })
      IconButton({
        icon: $r('sys.symbol.xmark'),
        iconSize: 12,
        diameter: 28,
        tint: this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground,
        dark: this.dark,
        label: this.zh ? '取消计划发送' : 'Cancel Scheduled Send',
        onTap: () => { this.onCancel?.(); }
      })
    }
    .width('100%')
    .height(38)
    .padding({ left: 12, right: 6 })
    .borderRadius(19)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
    .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
  }
}

/** Composer sheet for changing the words and time held by the host. */
@Component
export struct ScheduledSendSheet {
  @Prop current: ScheduledSend | undefined = undefined;
  @Prop initialText: string = '';
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  schedule: ((text: string, at: number) => Promise<boolean>) | undefined = undefined;
  cancel: (() => Promise<boolean>) | undefined = undefined;
  onDismiss: (() => void) | undefined = undefined;

  @State private text: string = '';
  @State private at: number = 0;
  @State private busy: boolean = false;
  @State private error: string = '';

  aboutToAppear(): void {
    this.text = this.initialText.trim().length > 0
      ? this.initialText : (this.current?.text ?? (this.zh ? '继续' : 'Continue'));
    this.at = this.current?.at ?? Date.now() + 60 * 60 * 1000;
  }

  build() {
    Column({ space: Tokens.spaceMd }) {
      Row({ space: Tokens.spaceSm }) {
        Button(this.zh ? '取消' : 'Cancel')
          .height(40)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .backgroundColor(Color.Transparent)
          .enabled(!this.busy)
          .onClick(() => { this.onDismiss?.(); })
        Text(this.zh ? '计划发送' : 'Schedule a Send')
          .fontSize(Tokens.textHeadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button(this.zh ? '安排' : 'Schedule')
          .height(40)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy && this.text.trim().length > 0)
          .onClick(() => { this.save(); })
      }
      .width('100%')
      TextArea({ placeholder: this.zh ? '消息' : 'Message', text: this.text })
        .constraintSize({ minHeight: 48, maxHeight: 130 })
        .fontSize(Tokens.textBody)
        .fontColor(this.ink())
        .placeholderColor(this.secondary())
        .borderRadius(12)
        .backgroundColor(this.cell())
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .enabled(!this.busy)
        .onChange((value: string) => { this.text = value; })
      Button() {
        Row() {
          Text(this.zh ? '时间' : 'Time')
            .fontSize(Tokens.textBody)
            .fontColor(this.ink())
            .layoutWeight(1)
          Text(ScheduledSend.whenText(this.at))
            .fontSize(Tokens.textBody)
            .fontColor(this.dark ? Palette.primaryDark : Palette.primary)
            .maxLines(1)
        }
        .width('100%')
      }
      .height(48)
      .padding({ left: 12, right: 12 })
      .borderRadius(12)
      .backgroundColor(this.cell())
      .enabled(!this.busy)
      .onClick(() => { this.pickDate(); })
      Row({ space: 6 }) {
        this.preset(this.zh ? '30 分钟' : '30 min', 30 * 60 * 1000)
        this.preset(this.zh ? '1 小时' : '1 hour', 60 * 60 * 1000)
        this.preset(this.zh ? '3 小时' : '3 hours', 3 * 60 * 60 * 1000)
        this.preset(this.zh ? '5 小时' : '5 hours', 5 * 60 * 60 * 1000)
      }
      .width('100%')
      if (this.current !== undefined) {
        Button(this.zh ? '取消计划发送' : 'Cancel Scheduled Send')
          .width('100%')
          .height(46)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .backgroundColor(this.cell())
          .enabled(!this.busy)
          .onClick(() => { this.remove(); })
      }
      if (this.error.length > 0) {
        Text(this.error)
          .width('100%')
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
      }
    }
    .width('100%')
    .padding(Tokens.spaceLg)
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private preset(label: string, delay: number) {
    Button(label)
      .layoutWeight(1)
      .height(34)
      .padding({ left: 5, right: 5 })
      .fontSize(Tokens.textCaption)
      .fontColor(this.ink())
      .backgroundColor(this.cell())
      .enabled(!this.busy)
      .onClick(() => { this.at = ScheduledSend.pickerTime(Date.now() + delay); })
  }

  private pickDate(): void {
    const now = Date.now();
    this.getUIContext().showDatePickerDialog({
      selected: new Date(this.at),
      start: new Date(now),
      end: new Date(now + ScheduledSend.MAX_AHEAD_MS),
      onAccept: (value: DatePickerResult) => {
        if (value.year === undefined || value.month === undefined || value.day === undefined) {
          return;
        }
        const selected = new Date(this.at);
        selected.setFullYear(value.year, value.month, value.day);
        this.at = ScheduledSend.pickerTime(selected.getTime());
        this.pickTime();
      }
    });
  }

  private pickTime(): void {
    const selected = new Date(this.at);
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        if (value.hour === undefined || value.minute === undefined) {
          return;
        }
        selected.setHours(value.hour, value.minute, 0, 0);
        this.at = ScheduledSend.pickerTime(selected.getTime());
      }
    });
  }

  private save(): void {
    const schedule = this.schedule;
    const text = this.text.trim();
    if (schedule === undefined || text.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    schedule(text, this.at).then((ok: boolean) => {
      this.busy = false;
      if (ok) {
        this.onDismiss?.();
      } else {
        this.error = this.zh ? '无法安排发送，请重试。' : 'Could not schedule the send. Try again.';
      }
    }).catch(() => {
      this.busy = false;
      this.error = this.zh ? '无法安排发送，请重试。' : 'Could not schedule the send. Try again.';
    });
  }

  private remove(): void {
    const cancel = this.cancel;
    if (cancel === undefined || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    cancel().then((ok: boolean) => {
      this.busy = false;
      if (ok) {
        this.onDismiss?.();
      } else {
        this.error = this.zh ? '无法取消计划发送，请重试。' : 'Could not cancel the scheduled send. Try again.';
      }
    }).catch(() => {
      this.busy = false;
      this.error = this.zh ? '无法取消计划发送，请重试。' : 'Could not cancel the scheduled send. Try again.';
    });
  }

  private ink(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private cell(): string {
    return this.dark ? Palette.cardDark : Palette.card;
  }
}
