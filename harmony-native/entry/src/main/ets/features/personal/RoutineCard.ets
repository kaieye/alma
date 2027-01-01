import { PersonalRoutine } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * One scheduled task in the personal routines list. The card follows the
 * Android `RoutineCard`: a coloured rounded-square tile, two lines of copy,
 * and a switch with the same 76dp minimum row height.
 *
 * `scheduleLine` is formatted by the owning page so it can include the
 * schedule and run state in the current locale. Opening the text area and
 * toggling the switch stay separate actions, matching the Android hit areas.
 */
@Component
export struct RoutineCard {
  @Prop routine: PersonalRoutine = new PersonalRoutine();
  scheduleLine: string = '';
  dark: boolean = false;
  working: boolean = false;
  onToggle: ((enabled: boolean) => void) | undefined = undefined;
  onOpen: (() => void) | undefined = undefined;

  build() {
    Row({ space: 12 }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Rect()
            .width(38).height(38).borderRadius(11)
            .fill(this.routine.enabled ? this.routineTint() : (this.dark ? '#515159' : '#b7b7be'))
          SymbolGlyph(this.routineIcon())
            .fontSize(17).fontColor(['#ffffff'])
        }
        .width(38).height(38)

        Column({ space: 3 }) {
          Text(this.routine.name)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.fg())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.scheduleLine)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      }
      .layoutWeight(1).constraintSize({ minHeight: 76 })
      .accessibilityText(this.zh ? '按钮' : 'Button')
      .onClick(() => { this.onOpen?.(); })

      Toggle({ type: ToggleType.Switch, isOn: this.routine.enabled })
        .selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
        .enabled(!this.working)
        .onChange((enabled: boolean) => { this.onToggle?.(enabled); })
    }
    .width('100%').constraintSize({ minHeight: 76 })
    .padding({ left: 12, right: 14, top: 10, bottom: 10 })
    .backgroundColor(this.dark ? '#232327' : '#ffffff')
    .border({ width: 0.5, color: this.dark ? '#333339' : '#e3e3e8' })
    .borderRadius(22)
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  /** Keep the icon and tint choice in step with Android's RoutineLook. */
  private routineIcon(): Resource {
    const subject = `${this.routine.name} ${this.routine.prompt}`.toLowerCase();
    if (this.contains(subject, ['morning', 'brief', 'digest', '早', '汇总', '日报'])) return $r('sys.symbol.sun_max');
    if (this.contains(subject, ['memory', 'sleep', 'night', '记忆', '整理', '夜'])) return $r('sys.symbol.moon');
    if (this.contains(subject, ['depend', 'update', 'upgrade', 'git', 'release', 'build', '依赖', '发布'])) return $r('sys.symbol.arrow_clockwise');
    if (this.contains(subject, ['read', 'article', 'news', 'rss', '读', '文章', '新闻'])) return $r('sys.symbol.doc_text');
    if (this.contains(subject, ['bill', 'invoice', 'archive', 'receipt', '账单', '归档', '发票'])) return $r('sys.symbol.folder');
    if (this.contains(subject, ['mail', 'email', 'inbox', '邮件'])) return $r('sys.symbol.envelope');
    if (this.contains(subject, ['calendar', 'meeting', '日历', '会议'])) return $r('sys.symbol.calendar');
    if (this.contains(subject, ['flight', 'travel', 'trip', '机票', '出行'])) return $r('sys.symbol.airplane');
    return this.routine.scheduleType === 'every' ? $r('sys.symbol.arrow_clockwise') : $r('sys.symbol.clock');
  }

  private routineTint(): string {
    const subject = `${this.routine.name} ${this.routine.prompt}`.toLowerCase();
    if (this.contains(subject, ['morning', 'brief', 'digest', '早', '汇总', '日报'])) return '#f0a531';
    if (this.contains(subject, ['memory', 'sleep', 'night', '记忆', '整理', '夜'])) return '#7a68de';
    if (this.contains(subject, ['depend', 'update', 'upgrade', 'git', 'release', 'build', '依赖', '发布'])) return '#4a525c';
    if (this.contains(subject, ['read', 'article', 'news', 'rss', '读', '文章', '新闻'])) return '#e3654a';
    if (this.contains(subject, ['bill', 'invoice', 'archive', 'receipt', '账单', '归档', '发票'])) return '#3fa796';
    if (this.contains(subject, ['mail', 'email', 'inbox', '邮件'])) return '#2f7bf6';
    if (this.contains(subject, ['calendar', 'meeting', '日历', '会议'])) return '#e5534b';
    if (this.contains(subject, ['flight', 'travel', 'trip', '机票', '出行'])) return '#1d3e8a';
    const palette: string[] = ['#2f7bf6', '#3fa796', '#7a68de', '#f0a531', '#e3654a'];
    let hash = 0;
    for (let index = 0; index < this.routine.id.length; index++) {
      hash = (hash * 31 + this.routine.id.charCodeAt(index)) & 0xffff;
    }
    return palette[hash % palette.length];
  }

  private contains(subject: string, words: string[]): boolean {
    for (let index = 0; index < words.length; index++) {
      if (subject.includes(words[index])) return true;
    }
    return false;
  }
}
