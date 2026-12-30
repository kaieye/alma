import { Palette, Tokens } from '../../design/Tokens';

/** Compact find controls which take the composer's place while searching. */
@Component
export struct AgentFindBar {
  @Prop query: string = '';
  @Prop index: number = 0;
  @Prop count: number = 0;
  @Prop loadingOlder: boolean = false;
  @Prop hasOlder: boolean = false;
  @Prop dark: boolean = false;
  onQuery: ((value: string) => void) | undefined = undefined;
  onStep: ((delta: number) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  build() {
    Row({ space: 6 }) {
      TextInput({ text: this.query, placeholder: $r('app.string.agent_find_prompt') })
        .fontSize(Tokens.textBody).height(42).layoutWeight(1)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
        .placeholderColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
        .borderRadius(21).padding({ left: 14, right: 10 })
        .onChange((value: string) => { this.onQuery?.(value); })
        .onSubmit(() => { this.onStep?.(-1); })
      Text(this.query.trim().length === 0 ? '' : (this.loadingOlder ? '…' :
        (this.count === 0 ? $r('app.string.agent_find_no_matches') : `${this.index + 1}/${this.count}`)))
        .fontSize(Tokens.textCaption).fontColor(this.count === 0 && this.query.trim().length > 0
          ? (this.dark ? Palette.destructiveDark : Palette.destructive)
          : (this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground))
        .width(54).textAlign(TextAlign.Center)
      Button('↑').width(34).height(38).fontSize(18)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground).backgroundColor(Color.Transparent)
        .enabled(this.query.trim().length > 0 && (this.count > 0 || this.hasOlder) && !this.loadingOlder)
        .accessibilityText($r('app.string.agent_find_previous')).onClick(() => { this.onStep?.(-1); })
      Button('↓').width(34).height(38).fontSize(18)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground).backgroundColor(Color.Transparent)
        .enabled(this.query.trim().length > 0 && this.count > 0 && !this.loadingOlder)
        .accessibilityText($r('app.string.agent_find_next')).onClick(() => { this.onStep?.(1); })
      Button('×').width(34).height(38).fontSize(21)
        .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground).backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.agent_find_done')).onClick(() => { this.onClose?.(); })
    }
    .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 5, bottom: 7 })
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }
}
