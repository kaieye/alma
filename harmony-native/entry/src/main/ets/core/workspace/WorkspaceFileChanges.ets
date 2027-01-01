import { Wire } from '../herdr/HerdrModels';
import { WorkspaceFilePath } from './WorkspaceFiles';

export class FileDiffLine {
  readonly mark: string;
  readonly text: string;
  readonly oldNumber: number;
  readonly newNumber: number;

  constructor(mark: string, text: string, oldNumber: number, newNumber: number) {
    this.mark = mark;
    this.text = text;
    this.oldNumber = oldNumber;
    this.newNumber = newNumber;
  }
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

  private static split(text: string): string[] {
    const lines = text.replace(/\r\n/g, '\n').split('\n');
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
    // Keep adversarial files from blocking the view. As in the mobile diff,
    // a search that exceeds the cap displays the changed middle verbatim.
    let remaining = 4000000;
    for (let d = 0; d <= limit; d++) {
      trace?.push(frontier.slice(offset - d, offset + d + 1));
      for (let k = -d; k <= d; k += 2) {
        let x = (k === -d || (k !== d && frontier[offset + k - 1] < frontier[offset + k + 1]))
          ? frontier[offset + k + 1] : frontier[offset + k - 1] + 1;
        let y = x - k;
        while (x < n && y < m && a[prefix + x] === b[prefix + y]) {
          x++;
          y++;
          if (--remaining === 0) {
            return -1;
          }
        }
        frontier[offset + k] = x;
        if (x >= n && y >= m) {
          return d;
        }
        if (--remaining === 0) {
          return -1;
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
    write.timestamp = Number.isFinite(time) ? time : 0;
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

  append(write: WorkspaceFileWrite): void {
    const counts = FileLineDiff.compare(write.before, write.after);
    this.writes.push(write);
    this.added += counts.added;
    this.removed += counts.removed;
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

  static group(raw: Record<string, Object>[]): WorkspaceChangeGroup[] {
    const byFile = new Map<string, WorkspaceChangeGroup>();
    raw.forEach((record: Record<string, Object>, index: number) => {
      const write = WorkspaceFileWrite.from(record, index);
      if (write !== undefined) {
        const group = byFile.get(write.path) ?? new WorkspaceChangeGroup(write.path);
        group.append(write);
        byFile.set(write.path, group);
      }
    });
    const groups = Array.from(byFile.values());
    groups.forEach((group: WorkspaceChangeGroup) => {
      group.writes.sort((a: WorkspaceFileWrite, b: WorkspaceFileWrite) => a.timestamp - b.timestamp);
    });
    return groups.sort((a: WorkspaceChangeGroup, b: WorkspaceChangeGroup) =>
      b.writes[b.writes.length - 1].timestamp - a.writes[a.writes.length - 1].timestamp);
  }
}
