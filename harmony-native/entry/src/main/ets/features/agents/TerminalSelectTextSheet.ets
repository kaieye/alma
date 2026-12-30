import { pasteboard } from '@kit.BasicServicesKit';
import { resourceText } from '../../design/SafeText';
import { Haptics } from '../../platform/Haptics';
import { Logger } from '../../platform/Logger';
import { Palette, Tokens } from '../../design/Tokens';

/** Full-screen plain text view for selecting or copying a terminal page. */
@Component
export struct TerminalSelectTextSheet {
  /** The complete terminal text, including lines outside the visible viewport. */
  @Prop text: string = '';
  @Prop dark: boolean = false;
  onClose: (() => void) | undefined = undefined;

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        Button(this.label($r('app.string.agent_terminal_copy_all'), 'Copy All'))
          .height(40)
          .fontSize(Tokens.textCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.copyAll(); })
        Text(this.label($r('app.string.agent_terminal_select_text'), 'Select Text'))
          .layoutWeight(1)
          .fontSize(Tokens.textHeadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(this.label($r('app.string.agent_terminal_select_done'), 'Done'))
          .height(40)
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.onClose?.(); })
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceXs })

      Scroll() {
        Text(this.text)
          .width('100%')
          .fontSize(Tokens.textBody)
          .fontFamily('monospace')
          .fontColor(this.ink())
          .copyOption(CopyOptions.InApp)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceMd })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  private async copyAll(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.text);
      await pasteboard.getSystemPasteboard().setData(data);
      Haptics.light();
      this.onClose?.();
    } catch (_) {
      Logger.warn('could not copy terminal text');
    }
  }

  private ink(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }
}
