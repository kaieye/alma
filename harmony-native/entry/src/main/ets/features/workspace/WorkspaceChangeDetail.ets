import { FileDiffLine, FileLineDiff, WorkspaceFileWrite } from '../../core/workspace/WorkspaceFileChanges';
import { WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { Palette, Tokens } from '../../design/Tokens';

class ChangeDetailRow {
  id: string = '';
  title: string = '';
  time: string = '';
  line: FileDiffLine | undefined = undefined;
}

class ChangeDetailRows implements IDataSource {
  private rows: ChangeDetailRow[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): ChangeDetailRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener);
  }

  replace(writes: WorkspaceFileWrite[]): void {
    const rows: ChangeDetailRow[] = [];
    for (let index = 0; index < writes.length; index++) {
      const write = writes[index];
      const heading = new ChangeDetailRow();
      heading.id = write.id;
      heading.title = write.action || (write.edit ? 'Edited' : 'Wrote');
      if (writes.length > 1) {
        heading.title += ` · ${index + 1} of ${writes.length}`;
      }
      if (write.timestamp > 0) {
        heading.time = new Date(write.timestamp).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
      }
      rows.push(heading);
      const diff = FileLineDiff.compare(write.before, write.after, true);
      for (let i = 0; i < diff.lines.length; i++) {
        const row = new ChangeDetailRow();
        row.id = write.id + ':' + i;
        row.line = diff.lines[i];
        rows.push(row);
      }
    }
    this.rows = rows;
    for (const listener of this.listeners) {
      listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
    }
  }
}

@Component
export struct WorkspaceChangeDetail {
  @Prop path: string = '';
  @Prop dark: boolean = false;
  @Prop @Watch('writesChanged') writes: WorkspaceFileWrite[] = [];
  @Prop relativePath: string = '';
  onBack: (() => void) | undefined = undefined;
  onOpenFile: ((path: string) => void) | undefined = undefined;
  private readonly rows: ChangeDetailRows = new ChangeDetailRows();

  aboutToAppear(): void {
    this.writesChanged();
  }

  writesChanged(): void {
    this.rows.replace(this.writes);
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        Button('‹').width(36).height(36).fontSize(22).backgroundColor(Color.Transparent)
          .fontColor(this.ink()).accessibilityText('Back').onClick(() => { this.onBack?.(); })
        Text(WorkspaceFilePath.basename(this.path)).layoutWeight(1).fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.relativePath.length > 0) {
          Button('Open file').height(36).fontSize(Tokens.textCaption).backgroundColor(Color.Transparent)
            .fontColor(this.ink()).onClick(() => { this.onOpenFile?.(this.relativePath); })
        }
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })
      if (this.writes.length === 0) {
        Text('No changes').fontSize(Tokens.textBody).fontColor(this.secondary()).layoutWeight(1)
          .width('100%').textAlign(TextAlign.Center)
      } else {
        List() {
          LazyForEach(this.rows, (row: ChangeDetailRow) => {
            ListItem() {
              if (row.line !== undefined) {
                this.diffLine(row.line)
              } else {
                Row({ space: Tokens.spaceSm }) {
                  Text(row.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
                  Text(row.time).fontSize(Tokens.textCaption).fontColor(this.secondary())
                }.width('100%').padding({ left: Tokens.spaceMd, top: Tokens.spaceMd, bottom: Tokens.spaceSm })
              }
            }
          }, (row: ChangeDetailRow) => row.id)
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private diffLine(line: FileDiffLine) {
    Row({ space: Tokens.spaceXs }) {
      Text(line.oldNumber > 0 ? String(line.oldNumber) : '').width(34).textAlign(TextAlign.End)
        .fontSize(10).fontFamily('monospace').fontColor(this.secondary())
      Text(line.newNumber > 0 ? String(line.newNumber) : '').width(34).textAlign(TextAlign.End)
        .fontSize(10).fontFamily('monospace').fontColor(this.secondary())
      Text(line.mark + ' ' + line.text).layoutWeight(1).fontSize(11).fontFamily('monospace').fontColor(this.ink())
    }.width('100%').alignItems(VerticalAlign.Top).padding({ top: 3, bottom: 3, right: Tokens.spaceSm })
      .backgroundColor(this.lineColor(line.mark))
  }

  private lineColor(mark: string): string {
    if (mark === '+') {
      return this.dark ? '#183826' : '#e8f6ec';
    }
    if (mark === '-') {
      return this.dark ? '#40272a' : '#fcebed';
    }
    return '#00000000';
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}
