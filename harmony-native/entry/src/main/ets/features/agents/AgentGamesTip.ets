import { barGlass } from '../../design/Glass';
import { Palette, Tokens } from '../../design/Tokens';

/** The one day dismissible tip above the working bar (iOS/Android BubbleWrapTip). */
@Component
export struct AgentGamesTip {
  @Prop tip: Resource = $r('app.string.agent_game_tip_bubbles');
  @Prop dark: boolean = false;
  onOpen: (() => void) | undefined = undefined;
  onDismiss: (() => void) | undefined = undefined;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Canvas(this.context)
        .width(40).height(36)
        .hitTestBehavior(HitTestMode.None)
        .onReady(() => { this.ready = true; this.paint(); })
        .onAreaChange((_before: Area, _after: Area) => { this.paint(); })
      Row() {
        Button() {
          Text(this.tip)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            .maxLines(1)
        }
        .height(26).padding({ left: 9, right: 4 })
        .backgroundColor(Color.Transparent)
        .onClick(() => { this.onOpen?.(); })

        Button('×')
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .width(30).height(26).padding(0)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
          .backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.screen_hint_dismiss'))
          .onClick(() => { this.onDismiss?.(); })
      }
      .height(31)
      .padding({ bottom: 5, right: 4 })
      .backgroundColor(barGlass(this.dark).fill)
      .backdropBlur(barGlass(this.dark).blur)
      .border({ width: 0.8, color: barGlass(this.dark).rim })
      .borderRadius(16)
      .shadow({ radius: barGlass(this.dark).shadowRadius, color: barGlass(this.dark).shadowColor, offsetX: 0, offsetY: 2 })
    }
    .height(36)
    .accessibilityGroup(true)
    .accessibilityText(this.tip)
  }

  private paint(): void {
    if (!this.ready || this.context.width <= 0 || this.context.height <= 0) return;
    const width = this.context.width;
    const height = this.context.height;
    const scale = width / 40;
    const bottom = 31 * scale;
    const x = 26 * scale;
    const base = 6 * scale;
    this.context.clearRect(0, 0, width, height);
    this.context.beginPath();
    this.context.moveTo(x - base, bottom);
    this.context.quadraticCurveTo(x - 2 * scale, bottom + scale, x, height);
    this.context.quadraticCurveTo(x + 2 * scale, bottom + scale, x + base, bottom);
    this.context.closePath();
    this.context.fillStyle = barGlass(this.dark).fill;
    this.context.fill();
    this.context.strokeStyle = barGlass(this.dark).rim;
    this.context.lineWidth = 0.8 * scale;
    this.context.beginPath();
    this.context.moveTo(x - base, bottom);
    this.context.quadraticCurveTo(x - 2 * scale, bottom + scale, x, height);
    this.context.quadraticCurveTo(x + 2 * scale, bottom + scale, x + base, bottom);
    this.context.stroke();
  }
}
