import { taskpool } from '@kit.ArkTS';
import { WorkspaceCodeSpan } from '../../core/workspace/WorkspaceCodeHighlight';
import { FileDiffLine, WorkspaceFileWrite } from '../../core/workspace/WorkspaceFileChanges';
import { workspaceChangeRowsJson } from '../../core/workspace/WorkspacePreviewWorker';
import { WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { WorkspaceDiffLineView, WorkspaceDiffMoreLines } from './WorkspaceDiffLineView';

interface ChangeDetailWriteResult {
  id: string;
  title: string;
  time: string;
  added: number;
  removed: number;
  more: number;
  lines: ChangeDetailLineResult[];
}

class ChangeDetailLineResult {
  mark: string = '';
  text: string = '';
  oldNumber: number = 0;
  newNumber: number = 0;
  gapCount: number = 0;
  parts: WorkspaceCodeSpan[] = [];
}

class ChangeDetailWriteInput {
  id: string = '';
  title: string = '';
  time: string = '';
  before: string = '';
  after: string = '';
  order: number = 0;

  constructor(id: string, title: string, time: string, before: string, after: string, order: number) {
    this.id = id;
    this.title = title;
    this.time = time;
    this.before = before;
    this.after = after;
    this.order = order;
  }
}

class ChangeDetailRow {
  id: string = '';
  title: string = '';
  time: string = '';
  lines: FileDiffLine[] | undefined = undefined;
  more: number = 0;
}

class ChangeLineCounts {
  added: number = 0;
  removed: number = 0;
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

  replace(writes: ChangeDetailWriteResult[]): ChangeLineCounts {
    const rows: ChangeDetailRow[] = [];
    const counts = new ChangeLineCounts();
    for (let index = 0; index < writes.length; index++) {
      const write = writes[index];
      const heading = new ChangeDetailRow();
      heading.id = write.id;
      heading.title = write.title;
      if (writes.length > 1) {
        heading.title += ` · ${index + 1} of ${writes.length}`;
      }
      heading.time = write.time;
      rows.push(heading);
      counts.added += write.added;
      counts.removed += write.removed;
      let block: FileDiffLine[] = [];
      let blockNumber = 0;
      const closeBlock = (): void => {
        if (block.length === 0) return;
        const row = new ChangeDetailRow();
        row.id = write.id + ':block:' + blockNumber;
        row.lines = block;
        rows.push(row);
        block = [];
        blockNumber++;
      };
      for (let i = 0; i < write.lines.length; i++) {
        const value = write.lines[i];
        const line = new FileDiffLine(value.mark, value.text, value.oldNumber, value.newNumber, value.gapCount, value.parts);
        if (line.gapCount > 0) {
          closeBlock();
          const row = new ChangeDetailRow();
          row.id = write.id + ':gap:' + i;
          row.lines = [line];
          rows.push(row);
        } else {
          block.push(line);
          if (block.length === 8) closeBlock();
        }
      }
      closeBlock();
      if (write.more > 0) {
        const row = new ChangeDetailRow();
        row.id = write.id + ':more';
        row.more = write.more;
        rows.push(row);
      }
    }
    this.rows = rows;
    for (const listener of this.listeners) {
      listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
    }
    return counts;
  }
}

@Component
export struct WorkspaceChangeDetail {
  @Prop path: string = '';
  @Prop @Watch('writesChanged') writes: WorkspaceFileWrite[] = [];
  @Prop @Watch('writesChanged') dark: boolean = false;
  @Prop relativePath: string = '';
  onBack: (() => void) | undefined = undefined;
  onOpenFile: ((path: string) => void) | undefined = undefined;
  @State private addedLines: number = 0;
  @State private removedLines: number = 0;
  private readonly rows: ChangeDetailRows = new ChangeDetailRows();
  private request: number = 0;

  aboutToAppear(): void {
    this.writesChanged();
  }

  aboutToDisappear(): void {
    this.request += 1;
  }

  async writesChanged(): Promise<void> {
    const request = ++this.request;
    const inputs = this.writes.map((write: WorkspaceFileWrite, index: number) => new ChangeDetailWriteInput(
      write.id,
      write.action || (write.edit ? 'Edited' : 'Wrote'),
      write.timestamp > 0
        ? new Date(write.timestamp).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : '',
      write.before,
      write.after,
      index
    ));
    try {
      const result = await taskpool.execute(workspaceChangeRowsJson, JSON.stringify(inputs), this.path, this.dark) as string;
      if (request !== this.request) return;
      const counts = this.rows.replace(JSON.parse(result) as ChangeDetailWriteResult[]);
      this.addedLines = counts.added;
      this.removedLines = counts.removed;
    } catch (_) {
      if (request === this.request) {
        this.rows.replace([]);
        this.addedLines = 0;
        this.removedLines = 0;
      }
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 20, immersive: true, label: 'Back', dark: this.dark,
          onTap: () => { this.onBack?.(); } })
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
        Row({ space: Tokens.spaceSm }) {
          Text('+' + this.addedLines).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? '#79d599' : '#207843')
          Text('−' + this.removedLines).fontSize(Tokens.textCaption).fontColor(this.danger())
          if (this.relativeFolder().length > 0) {
            Text(this.relativeFolder()).fontSize(Tokens.textCaption).fontColor(this.secondary())
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 8, bottom: 8 })
        List() {
          LazyForEach(this.rows, (row: ChangeDetailRow) => {
            ListItem() {
              if (row.lines !== undefined) {
                Column() {
                  ForEach(row.lines, (line: FileDiffLine, index: number) => {
                    WorkspaceDiffLineView({ line: line, path: this.path, dark: this.dark, syntax: true })
                  }, (line: FileDiffLine, index: number) => `${index}:${line.mark}:${line.oldNumber}:${line.newNumber}:${line.gapCount}`)
                }.width('100%')
              } else if (row.more > 0) {
                WorkspaceDiffMoreLines({ count: row.more, dark: this.dark })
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

  private relativeFolder(): string {
    return WorkspaceFilePath.parent(this.relativePath);
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private danger(): string { return this.dark ? Palette.destructiveDark : Palette.destructive; }
}
