import { FileLineDiff, WorkspaceUnifiedDiff } from './WorkspaceFileChanges';
import { WorkspaceCodeHighlighter, WorkspaceCodeLine, WorkspaceCodeSpan } from './WorkspaceCodeHighlight';

interface WorkspaceWriteInput {
  id: string;
  title: string;
  time: string;
  before: string;
  after: string;
}

interface WorkspaceChangeLineOutput {
  mark: string;
  text: string;
  oldNumber: number;
  newNumber: number;
  gapCount: number;
  parts: WorkspaceCodeSpan[];
}

interface WorkspaceWriteOutput {
  id: string;
  title: string;
  time: string;
  added: number;
  removed: number;
  more: number;
  lines: WorkspaceChangeLineOutput[];
}

/** Source file tokenization and line splitting run in TaskPool so the file
 * preview can appear while a large source is prepared. */
@Concurrent
export function workspaceSourceRowsJson(content: string, path: string, dark: boolean): string {
  return JSON.stringify(WorkspaceCodeHighlighter.lines(content, path, dark));
}

/** Full change counts and visible, syntax-coloured blocks run in TaskPool.
 * Only JSON crosses the task boundary; file-write and diff objects stay local. */
@Concurrent
export function workspaceChangeRowsJson(input: string, path: string, dark: boolean): string {
  const writes = JSON.parse(input) as WorkspaceWriteInput[];
  const output: WorkspaceWriteOutput[] = [];
  for (const write of writes) {
    const result = FileLineDiff.compare(write.before, write.after, true);
    const visible = FileLineDiff.visible(result.lines);
    const beforeLines = WorkspaceCodeHighlighter.lines(write.before, path, dark);
    const afterLines = WorkspaceCodeHighlighter.lines(write.after, path, dark);
    const lines: WorkspaceChangeLineOutput[] = [];
    for (const line of visible.lines) {
      let parts: WorkspaceCodeSpan[] = [];
      if (line.gapCount === 0) {
        const source: WorkspaceCodeLine | undefined = line.mark === '-' ? beforeLines[line.oldNumber - 1]
          : afterLines[line.newNumber - 1];
        parts = source?.parts ?? WorkspaceCodeHighlighter.spans(line.text, WorkspaceCodeHighlighter.language(path), dark);
      }
      lines.push({
        mark: line.mark,
        text: line.text,
        oldNumber: line.oldNumber,
        newNumber: line.newNumber,
        gapCount: line.gapCount,
        parts
      });
    }
    output.push({
      id: write.id,
      title: write.title,
      time: write.time,
      added: result.added,
      removed: result.removed,
      more: visible.more,
      lines
    });
  }
  return JSON.stringify(output);
}

/** Parse a full Git unified patch away from the UI thread. */
@Concurrent
export function workspaceUnifiedDiffJson(text: string): string {
  return JSON.stringify(WorkspaceUnifiedDiff.rows(text));
}
