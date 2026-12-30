import { taskpool } from '@kit.ArkTS';
import { WorkspaceCodeLine, WorkspaceCodeSpan } from '../../core/workspace/WorkspaceCodeHighlight';
import { workspaceSourceRowsJson } from '../../core/workspace/WorkspacePreviewWorker';
import { Palette, Tokens } from '../../design/Tokens';

class WorkspaceSourceRows implements IDataSource {
  private rows: WorkspaceCodeLine[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): WorkspaceCodeLine { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener);
  }

  replace(rows: WorkspaceCodeLine[]): void {
    this.rows = rows;
    for (const listener of this.listeners) listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
  }
}

/** Numbered source with mobile syntax colours, wrapped long lines, selection,
 * and a lazy list of source lines. The costly syntax pass runs in TaskPool. */
@Component
export struct WorkspaceSourceView {
  @Prop @Watch('refresh') path: string = '';
  @Prop @Watch('refresh') content: string = '';
  @Prop @Watch('refresh') dark: boolean = false;
  private readonly rows: WorkspaceSourceRows = new WorkspaceSourceRows();
  private request: number = 0;

  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void { this.request += 1; }

  async refresh(): Promise<void> {
    const request = ++this.request;
    const content = this.content;
    const path = this.path;
    const dark = this.dark;
    try {
      const result = await taskpool.execute(workspaceSourceRowsJson, content, path, dark) as string;
      if (request === this.request) this.rows.replace(JSON.parse(result) as WorkspaceCodeLine[]);
    } catch (_) {
      if (request === this.request) {
        const plain = content.split('\n');
        if (plain.length > 1 && plain[plain.length - 1] === '') plain.pop();
        const fallback: WorkspaceCodeLine[] = [];
        for (let i = 0; i < plain.length; i++) {
          fallback.push(new WorkspaceCodeLine(i + 1, plain[i].length > 0
            ? [new WorkspaceCodeSpan(plain[i], this.fg())] : []));
        }
        if (fallback.length === 0) fallback.push(new WorkspaceCodeLine(1, []));
        this.rows.replace(fallback);
      }
    }
  }

  build() {
    List() {
      LazyForEach(this.rows, (row: WorkspaceCodeLine) => {
        ListItem() {
          Row({ space: 8 }) {
            Text(String(row.number))
              .fontSize(10)
              .fontFamily('monospace')
              .fontColor(this.secondary())
              .width(this.numberWidth())
              .textAlign(TextAlign.End)
              .textSelectable(TextSelectableMode.UNSELECTABLE)
            this.code(row.parts)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding({ top: 1, bottom: 1 })
        }.width('100%')
      }, (row: WorkspaceCodeLine) => `${row.number}:${row.parts.length}`)
    }
    .width('100%')
    .layoutWeight(1)
    .listDirection(Axis.Vertical)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.None)
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private code(parts: WorkspaceCodeSpan[]) {
    Text() {
      if (parts.length === 0) {
        Span(' ')
      } else {
        ForEach(parts, (part: WorkspaceCodeSpan, index: number) => {
          Span(part.text.length > 0 ? part.text : ' ').fontColor(part.color)
            .fontWeight(part.strong ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(part.emphasis ? FontStyle.Italic : FontStyle.Normal);
        }, (part: WorkspaceCodeSpan, index: number) => `${index}:${part.color}:${part.text.length}`)
      }
    }
    .fontSize(12)
    .fontFamily('monospace')
    .fontColor(this.fg())
    .lineHeight(17)
    .layoutWeight(1)
    .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  private numberWidth(): number {
    return Math.max(30, String(Math.max(1, this.rows.totalCount())).length * 8 + 8);
  }

  private fg(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}
