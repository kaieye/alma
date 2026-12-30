import { FileDiffLine } from '../../core/workspace/WorkspaceFileChanges';
import { WorkspaceCodeHighlighter, WorkspaceCodeSpan } from '../../core/workspace/WorkspaceCodeHighlight';
import { resourceText } from '../../design/SafeText';
import { Palette, Tokens } from '../../design/Tokens';

/** A numbered Changes or unified Git row, using the same row data as the
 * mobile diff pages. Unified Git rows leave syntax off, as the mobile patch view does. */
@Component
export struct WorkspaceDiffLineView {
  @Prop line: FileDiffLine = new FileDiffLine(' ', '', 0, 0);
  @Prop path: string = '';
  @Prop dark: boolean = false;
  @Prop syntax: boolean = false;

  build() {
    if (this.line.gapCount > 0) {
      Row({ space: Tokens.spaceXs }) {
        Text('…').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.unchangedLabel())
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 88, top: 6, bottom: 6, right: Tokens.spaceSm })
      .backgroundColor(this.dark ? '#24262A' : '#F4F5F7')
    } else {
      Row({ space: Tokens.spaceXs }) {
        Text(this.line.oldNumber > 0 ? String(this.line.oldNumber) : '')
          .width(34).textAlign(TextAlign.End).fontSize(10).fontFamily('monospace').fontColor(this.secondary())
        Text(this.line.newNumber > 0 ? String(this.line.newNumber) : '')
          .width(34).textAlign(TextAlign.End).fontSize(10).fontFamily('monospace').fontColor(this.secondary())
        Text(this.line.mark)
          .width(14).textAlign(TextAlign.Center).fontSize(11).fontFamily('monospace').fontColor(this.markColor())
        this.code(this.parts())
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ top: 3, bottom: 3, right: Tokens.spaceSm })
      .backgroundColor(this.lineColor())
    }
  }

  @Builder
  private code(parts: WorkspaceCodeSpan[]) {
    Text() {
      if (parts.length === 0) {
        Span(this.line.text.length > 0 ? this.line.text : ' ')
      } else {
        ForEach(parts, (part: WorkspaceCodeSpan, index: number) => {
          Span(part.text.length > 0 ? part.text : ' ').fontColor(part.color)
            .fontWeight(part.strong ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(part.emphasis ? FontStyle.Italic : FontStyle.Normal);
        }, (part: WorkspaceCodeSpan, index: number) => `${index}:${part.color}:${part.text.length}`)
      }
    }
    .layoutWeight(1)
    .fontSize(11)
    .fontFamily('monospace')
    .fontColor(this.ink())
    .lineHeight(16)
    .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  private parts(): WorkspaceCodeSpan[] {
    if (!this.syntax) return [];
    return this.line.parts ?? WorkspaceCodeHighlighter.spans(this.line.text,
      WorkspaceCodeHighlighter.language(this.path), this.dark);
  }

  private unchangedLabel(): string {
    const manager = this.getUIContext().getHostContext()?.resourceManager;
    const key = this.line.gapCount === 1 ? $r('app.string.workspace_diff_unchanged_line')
      : $r('app.string.workspace_diff_unchanged_lines');
    const fallback = this.line.gapCount === 1 ? '{count} unchanged line' : '{count} unchanged lines';
    return resourceText(manager, key, fallback).replace('{count}', String(this.line.gapCount));
  }

  private lineColor(): string {
    if (this.line.mark === '+') return this.dark ? '#183826' : '#E8F6EC';
    if (this.line.mark === '-') return this.dark ? '#40272A' : '#FCEBED';
    return '#00000000';
  }

  private markColor(): string {
    if (this.line.mark === '+') return this.dark ? '#79D599' : '#207843';
    if (this.line.mark === '-') return this.dark ? '#F28B82' : '#D64545';
    return this.secondary();
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

@Component
export struct WorkspaceDiffMoreLines {
  @Prop count: number = 0;
  @Prop dark: boolean = false;

  build() {
    if (this.count > 0) {
      Text(this.label())
        .fontSize(Tokens.textCaption)
        .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        .width('100%')
        .padding({ left: Tokens.spaceMd, top: 8, bottom: 8 })
    }
  }

  private label(): string {
    const manager = this.getUIContext().getHostContext()?.resourceManager;
    return resourceText(manager, $r('app.string.workspace_diff_more_lines'), '{count} more lines')
      .replace('{count}', String(this.count));
  }
}
