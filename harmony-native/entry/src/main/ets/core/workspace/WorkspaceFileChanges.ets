import { taskpool } from '@kit.ArkTS';
import { WorkspaceCodeSpan } from './WorkspaceCodeHighlight';
import { workspaceChangeGroupsJson } from './WorkspaceGroupWorker';
import { Wire } from '../herdr/HerdrModels';
import { WorkspaceFilePath } from './WorkspaceFiles';

export class FileDiffLine {
  readonly mark: string;
  readonly text: string;
  readonly oldNumber: number;
  readonly newNumber: number;
  readonly gapCount: number;
  readonly parts: WorkspaceCodeSpan[] | undefined;

  constructor(mark: string, text: string, oldNumber: number, newNumber: number, gapCount: number = 0,
    parts: WorkspaceCodeSpan[] | undefined = undefined) {
    this.mark = mark;
    this.text = text;
    this.oldNumber = oldNumber;
    this.newNumber = newNumber;
    this.gapCount = gapCount;
    this.parts = parts;
  }
}

export class FileDiffPreview {
  lines: FileDiffLine[] = [];
  more: number = 0;
}

export class WorkspaceChangeWriteResult {
  id: string = '';
  path: string = '';
  timestamp: number = 0;
  edit: boolean = false;
  action: string = '';
  before: string = '';
  after: string = '';
}

export class WorkspaceChangeGroupResult {
  path: string = '';
  added: number = 0;
  removed: number = 0;
  writes: WorkspaceChangeWriteResult[] = [];
}

/** The mobile Changes viewer's bounded Myers line diff. */
export class FileLineDiff {
  added: number = 0;
  removed: number = 0;
  lines: FileDiffLine[] = [];

  static compare(oldText: string, newText: string, render: boolean = false): FileLineDiff {
    const oldLines = FileLineDiff.split(oldText);
    const newLines = FileLineDiff.split(newText);
    let prefix = 0;
    while (prefix < oldLines.length && prefix < newLines.length && oldLines[prefix] === newLines[prefix]) {
      prefix++;
    }
    let suffix = 0;
    while (suffix < oldLines.length - prefix && suffix < newLines.length - prefix &&
      oldLines[oldLines.length - suffix - 1] === newLines[newLines.length - suffix - 1]) {
      suffix++;
    }
    const before = oldLines.length - prefix - suffix;
    const after = newLines.length - prefix - suffix;
    const result = new FileLineDiff();
    const trace: Int32Array[] = [];
    const distance = before > 0 && after > 0
      ? FileLineDiff.distance(oldLines, newLines, prefix, before, after, render ? trace : undefined) : -1;
    result.added = distance >= 0 ? (distance + after - before) / 2 : after;
    result.removed = distance >= 0 ? distance - result.added : before;
    if (!render) {
      return result;
    }
    for (let i = 0; i < prefix; i++) {
      result.lines.push(new FileDiffLine(' ', oldLines[i], i + 1, i + 1));
    }
    if (distance < 0) {
      for (let i = prefix; i < prefix + before; i++) {
        result.lines.push(new FileDiffLine('-', oldLines[i], i + 1, 0));
      }
      for (let i = prefix; i < prefix + after; i++) {
        result.lines.push(new FileDiffLine('+', newLines[i], 0, i + 1));
      }
    } else {
      result.lines = result.lines.concat(FileLineDiff.backtrack(oldLines, newLines, prefix, before, after, trace));
    }
    for (let i = 0; i < suffix; i++) {
      const oldIndex = prefix + before + i;
      result.lines.push(new FileDiffLine(' ', oldLines[oldIndex], oldIndex + 1, prefix + after + i + 1));
    }
    return result;
  }

  /** Keep three context lines at either side of an edit and cap what the
   * mobile Changes list has to mount for one write. Counts stay from compare. */
  static visible(lines: FileDiffLine[], cap: number = 10000, context: number = 3): FileDiffPreview {
    const preview = new FileDiffPreview();
    if (lines.length === 0) return preview;
    const changed: boolean[] = new Array<boolean>(lines.length).fill(false);
    let hasChange = false;
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].mark !== ' ') {
        hasChange = true;
        const start = Math.max(0, i - context);
        const end = Math.min(lines.length - 1, i + context);
        for (let j = start; j <= end; j++) changed[j] = true;
      }
    }
    if (!hasChange) {
      preview.lines = lines.slice(0, cap);
      preview.more = Math.max(0, lines.length - cap);
      return preview;
    }
    let index = 0;
    const visible: FileDiffLine[] = [];
    while (index < lines.length) {
      if (changed[index]) {
        visible.push(lines[index]);
        index++;
        continue;
      }
      const start = index;
      while (index < lines.length && !changed[index]) index++;
      visible.push(new FileDiffLine('…', '', 0, 0, index - start));
    }
    preview.lines = visible.slice(0, cap);
    preview.more = Math.max(0, visible.length - cap);
    return preview;
  }

  private static split(text: string): string[] {
    // Keep CR in CRLF lines, like the mobile LineDiff implementations. A
    // change of line-ending style alone is therefore still a changed line.
    const lines = text.split('\n');
    if (lines[lines.length - 1] === '') {
      lines.pop();
    }
    return lines;
  }

  private static distance(a: string[], b: string[], prefix: number, n: number, m: number, trace?: Int32Array[]): number {
    const limit = Math.min(n + m, 2048);
    if (Math.abs(n - m) > limit) {
      return -1;
    }
    const frontier = new Int32Array(2 * limit + 3);
    const offset = limit + 1;
    for (let d = 0; d <= limit; d++) {
      trace?.push(frontier.slice(offset - d, offset + d + 1));
      for (let k = -d; k <= d; k += 2) {
        let x = (k === -d || (k !== d && frontier[offset + k - 1] < frontier[offset + k + 1]))
          ? frontier[offset + k + 1] : frontier[offset + k - 1] + 1;
        let y = x - k;
        while (x < n && y < m && a[prefix + x] === b[prefix + y]) {
          x++;
          y++;
        }
        frontier[offset + k] = x;
        if (x >= n && y >= m) {
          return d;
        }
      }
    }
    return -1;
  }

  private static backtrack(a: string[], b: string[], prefix: number, n: number, m: number, trace: Int32Array[]): FileDiffLine[] {
    const lines: FileDiffLine[] = [];
    let x = n;
    let y = m;
    for (let d = trace.length - 1; d > 0; d--) {
      const previous = trace[d];
      const k = x - y;
      const prevK = (k === -d || (k !== d && previous[d + k - 1] < previous[d + k + 1])) ? k + 1 : k - 1;
      const prevX = previous[d + prevK];
      const prevY = prevX - prevK;
      while (x > prevX && y > prevY) {
        lines.push(new FileDiffLine(' ', a[prefix + x - 1], prefix + x, prefix + y));
        x--;
        y--;
      }
      if (x === prevX) {
        lines.push(new FileDiffLine('+', b[prefix + y - 1], 0, prefix + y));
        y--;
      } else {
        lines.push(new FileDiffLine('-', a[prefix + x - 1], prefix + x, 0));
        x--;
      }
    }
    while (x > 0 && y > 0) {
      lines.push(new FileDiffLine(' ', a[prefix + x - 1], prefix + x, prefix + y));
      x--;
      y--;
    }
    return lines.reverse();
  }
}

/** A Git unified patch as the same numbered rows drawn by the Changes view. */
export class WorkspaceUnifiedDiff {
  static rows(text: string, cap: number = 10000): FileDiffPreview {
    const all: FileDiffLine[] = [];
    let oldNumber = 0;
    let newNumber = 0;
    let lastNew = 0;
    let inHunk = false;
    const lines = text.replace(/\r\n/g, '\n').split('\n');
    if (lines.length > 0 && lines[lines.length - 1] === '') lines.pop();
    for (const line of lines) {
      if (line.startsWith('@@')) {
        const header = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
        if (header === null) continue;
        const next = Number(header[2]);
        const skipped = next - 1 - lastNew;
        if (skipped > 0) all.push(new FileDiffLine('…', '', 0, 0, skipped));
        oldNumber = Math.max(1, Number(header[1]));
        newNumber = Math.max(1, next);
        inHunk = true;
        continue;
      }
      if (!inHunk || line.startsWith('\\')) continue;
      if (line.startsWith('+')) {
        all.push(new FileDiffLine('+', line.substring(1), 0, newNumber));
        lastNew = newNumber;
        newNumber++;
      } else if (line.startsWith('-')) {
        all.push(new FileDiffLine('-', line.substring(1), oldNumber, 0));
        oldNumber++;
      } else if (line.startsWith(' ') || line.length === 0 || line === '\r') {
        all.push(new FileDiffLine(' ', line.length > 0 ? line.substring(1) : '', oldNumber, newNumber));
        lastNew = newNumber;
        oldNumber++;
        newNumber++;
      } else {
        inHunk = false;
      }
    }
    const preview = new FileDiffPreview();
    preview.lines = all.slice(0, cap);
    preview.more = Math.max(0, all.length - cap);
    return preview;
  }
}

export class WorkspaceFileWrite {
  id: string = '';
  path: string = '';
  timestamp: number = 0;
  edit: boolean = false;
  action: string = '';
  before: string = '';
  after: string = '';

  static from(raw: Record<string, Object>, index: number): WorkspaceFileWrite | undefined {
    const type = Wire.str(raw, 'type');
    const path = Wire.str(raw, 'filePath');
    if (!path || (type !== 'write' && type !== 'edit')) {
      return undefined;
    }
    const write = new WorkspaceFileWrite();
    write.id = (Wire.str(raw, 'toolCallId') ?? '') + '#' + index;
    write.path = path.replace(/\\/g, '/');
    const time = Date.parse(Wire.str(raw, 'timestamp') ?? '');
    write.timestamp = Number.isFinite(time) ? time : Date.now();
    write.edit = type === 'edit';
    write.before = Wire.str(raw, write.edit ? 'oldString' : 'previousContent') ?? '';
    write.after = Wire.str(raw, write.edit ? 'newString' : 'content') ?? '';
    return write;
  }
}

export class WorkspaceChangeGroup {
  readonly path: string;
  writes: WorkspaceFileWrite[] = [];
  added: number = 0;
  removed: number = 0;

  constructor(path: string) {
    this.path = path;
  }

  relativePath(workspacePath: string): string {
    if (workspacePath.length === 0) {
      return '';
    }
    const root = workspacePath.replace(/\\/g, '/').replace(/\/+$/, '') + '/';
    const windows = /^[A-Za-z]:\//.test(root) || root.startsWith('//');
    const inside = windows ? this.path.toLowerCase().startsWith(root.toLowerCase()) : this.path.startsWith(root);
    const relative = inside ? this.path.substring(root.length) : '';
    return WorkspaceFilePath.encode(relative) === undefined ? '' : relative;
  }

  static async group(raw: Record<string, Object>[]): Promise<WorkspaceChangeGroup[]> {
    let payload: string;
    try {
      payload = await taskpool.execute(workspaceChangeGroupsJson, JSON.stringify(raw)) as string;
    } catch (error) {
      throw error instanceof Error ? error : new Error(String(error));
    }
    const output = JSON.parse(payload) as WorkspaceChangeGroupResult[];
    const groups: WorkspaceChangeGroup[] = [];
    for (const item of output) {
      const group = new WorkspaceChangeGroup(item.path);
      group.added = item.added;
      group.removed = item.removed;
      group.writes = item.writes.map((value) => {
        const write = new WorkspaceFileWrite();
        write.id = value.id;
        write.path = value.path;
        write.timestamp = value.timestamp;
        write.edit = value.edit;
        write.action = value.action;
        write.before = value.before;
        write.after = value.after;
        return write;
      });
      groups.push(group);
    }
    return groups;
  }
}
