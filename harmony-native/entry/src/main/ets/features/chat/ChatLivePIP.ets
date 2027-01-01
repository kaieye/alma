import { Haptics } from '../../platform/Haptics';
import { Palette } from '../../design/Tokens';
import { ChatPipPreview } from '../../core/chat/ChatPip';

/** Draggable, corner-docking thumbnail shared by the screen and browser PIPs. */
@Component
export struct ChatLivePIP {
  preview: ChatPipPreview = new ChatPipPreview(undefined, 0, 0, false, false, false);
  label: string = '';
  closeLabel: string = '';
  dark: boolean = false;
  fallbackAspect: number = 4 / 3;
  onOpen: (() => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private corner: number = 3;
  @State private dragX: number = 0;
  @State private dragY: number = 0;
  private areaWidth: number = 0;
  private areaHeight: number = 0;
  private readonly thumbnailWidth: number = 160;
  private readonly inset: number = 12;
  build() {
    Stack({ alignContent: this.alignment() }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.preview.frame !== undefined) {
            Image(this.preview.frame)
              .width(this.thumbnailWidth)
              .aspectRatio(this.previewAspectRatio())
              .objectFit(ImageFit.Contain)
          } else {
            Stack({ alignContent: Alignment.Center }) {
              if (this.preview.failed && !this.preview.connected) {
                Text('!').fontSize(20).fontColor('#b8b8bd')
              } else if (this.preview.connected && !this.preview.bound) {
                Text('◎').fontSize(20).fontColor('#b8b8bd')
              } else {
                LoadingProgress().width(20).height(20)
              }
            }
            .width(this.thumbnailWidth)
            .aspectRatio(this.fallbackAspect)
            .backgroundColor(Color.Black)
          }
        }
        .onClick(() => {
          Haptics.selection();
          this.onOpen?.();
        })
        Button('×')
          .width(22)
          .height(22)
          .fontSize(18)
          .fontColor(Color.White)
          .backgroundColor('#99000000')
          .borderRadius(11)
          .margin(5)
          .accessibilityText(this.closeLabel)
          .onClick(() => {
            Haptics.selection();
            this.onClose?.();
          })
      }
      .borderRadius(10)
      .clip(true)
      .border({ width: 1, color: this.dark ? Palette.borderDark : Palette.border })
      .shadow({ radius: 10, color: '#2e000000', offsetX: 0, offsetY: 4 })
      .accessibilityText(this.label)
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
          .onActionStart(() => { this.dragX = 0; this.dragY = 0; })
          .onActionUpdate((event: GestureEvent) => {
            this.dragX = Number(event.offsetX);
            this.dragY = Number(event.offsetY);
          })
          .onActionEnd(() => { this.settle(); })
          .onActionCancel(() => { this.settle(); })
      )
      .translate({ x: this.dragX, y: this.dragY })
      .margin(this.inset)
    }
    .width('100%')
    .height('100%')
    .onAreaChange((before: Area, after: Area) => {
      this.areaWidth = Number(after.width);
      this.areaHeight = Number(after.height);
    })
  }

  private alignment(): Alignment {
    if (this.corner === 0) return Alignment.TopStart;
    if (this.corner === 1) return Alignment.TopEnd;
    if (this.corner === 2) return Alignment.BottomStart;
    return Alignment.BottomEnd;
  }

  private previewAspectRatio(): number {
    return this.preview.frameWidth > 0 && this.preview.frameHeight > 0
      ? this.preview.frameWidth / this.preview.frameHeight : this.fallbackAspect;
  }

  private settle(): void {
    const right = this.corner === 1 || this.corner === 3;
    const bottom = this.corner === 2 || this.corner === 3;
    const x = (right ? this.areaWidth : 0) + this.dragX;
    const y = (bottom ? this.areaHeight : 0) + this.dragY;
    const nextRight = x > this.areaWidth / 2;
    const nextBottom = y > this.areaHeight / 2;
    const next = !nextRight && !nextBottom ? 0 : nextRight && !nextBottom ? 1 : !nextRight ? 2 : 3;
    if (next !== this.corner) Haptics.selection();
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.corner = next;
      this.dragX = 0;
      this.dragY = 0;
    });
  }
}
