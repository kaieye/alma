import { Palette, Tokens } from '../../design/Tokens';
import { resourceText } from '../../design/SafeText';

/** Video and document cards shown in a chat bubble. */
@Component
export struct ChatVideoCard {
  filename: string = '';
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onTap: (() => void) | undefined = undefined;

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private playLabel(): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, $r('app.string.chat_video_play'), 'Play video');
  }

  build() {
    Button() {
      Row({ space: Tokens.spaceSm }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 42, height: 42 }).fill(this.dark ? '#3a3a40' : '#e7e7eb')
          Text('▶').fontSize(15).fontColor(this.fg())
        }.width(42).height(42)
        Column({ space: 2 }) {
          Text(this.filename.length > 0 ? this.filename : 'video.mp4')
            .fontSize(Tokens.textCaption)
            .fontColor(this.fg())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.playLabel())
            .fontSize(Tokens.textCaption - 2)
            .fontColor(this.secondary())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding(8)
    }
    .width('100%')
    .borderRadius(14)
    .backgroundColor(this.dark ? '#232327' : '#f0f0f3')
    .onClick(() => { this.onTap?.(); })
    .accessibilityText(this.playLabel())
  }
}

@Component
export struct ChatFileCard {
  filename: string = '';
  @Prop mediaType: string = '';
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onTap: (() => void) | undefined = undefined;

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  build() {
    Button() {
      Row({ space: Tokens.spaceSm }) {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize(20)
          .fontColor([this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground])
        Column({ space: 2 }) {
          Text(this.filename.length > 0 ? this.filename : (this.mediaType.length > 0 ? this.mediaType : 'file'))
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.label($r('app.string.chat_file_open_with_app'), 'Open with another app'))
            .fontSize(Tokens.textCaption - 2)
            .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding(8)
    }
    .width('100%')
    .borderRadius(6)
    .backgroundColor(this.dark ? '#232327' : '#f0f0f3')
    .onClick(() => { this.onTap?.(); })
    .accessibilityText(this.label($r('app.string.chat_file_open'), 'Open file'))
  }
}
