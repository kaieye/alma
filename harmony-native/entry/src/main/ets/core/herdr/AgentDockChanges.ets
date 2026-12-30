import { FileLineDiff, WorkspaceChangeGroup, WorkspaceFileWrite } from '../workspace/WorkspaceFileChanges';
import { AgentChatItem, AgentChatKind, Wire } from './HerdrModels';

/** Publishes only tool rows to the dock, without copying the displayed chat
 *  or recomputing its changes on text-only updates. */
export class AgentDockLiveTools {
  items: AgentChatItem[] = [];
  onChange: (() => void) | undefined = undefined;

  update(items: AgentChatItem[]): void {
    const tools = items.filter((item: AgentChatItem) => item.kind === AgentChatKind.Tool && item.tool !== undefined);
    if (tools.length === this.items.length && tools.every((item: AgentChatItem, i: number) => item === this.items[i])) {
      return;
    }
    this.items = tools;
    this.onChange?.();
  }
}

export class AgentDockPaths {
  static resolve(raw: string, cwd: string): string {
    const path = raw.replace(/\\/g, '/');
    const root = cwd.replace(/\\/g, '/').replace(/\/+$/, '');
    if (path.startsWith('~/')) {
      const home = /^\/(Users|home)\/[^/]+/.exec(root);
      return home === null ? path : home[0] + path.substring(1);
    }
    if (path.length === 0 || path.startsWith('/') || /^[A-Za-z]:\//.test(path) || cwd.length === 0) {
      return path;
    }
    return root + '/' + path.replace(/^(\.\/)+/, '');
  }
}

/** The successful file operations recorded in a pane transcript. */
export class AgentDockChanges {
  static collect(items: AgentChatItem[], cwd: string): WorkspaceChangeGroup[] {
    const files = new Map<string, WorkspaceChangeGroup>();
    const contents = new Map<string, string>();
    for (const item of items) {
      const tool = item.tool;
      if (tool === undefined || !tool.done || tool.isError) {
        continue;
      }
      const input = tool.input;
      const toolPath = Wire.str(input, 'file_path') ?? '';
      if (tool.name === 'Write') {
        const path = AgentDockPaths.resolve(toolPath, cwd);
        const after = Wire.str(input, 'content');
        if (path.length > 0 && after !== undefined) {
          const before = contents.get(path);
          AgentDockChanges.record(files, item, 0, path, before ?? '', after, before === undefined ? 'Wrote' : 'Rewrote');
          contents.set(path, after);
        }
      } else if (tool.name === 'Edit' || tool.name === 'MultiEdit') {
        const edits = tool.name === 'Edit' ? [input] : Wire.list(input, 'edits');
        edits.forEach((edit: Record<string, Object>, index: number) => {
          const path = AgentDockPaths.resolve(Wire.str(edit, 'file_path') ?? toolPath, cwd);
          const before = Wire.str(edit, 'old_string');
          const after = Wire.str(edit, 'new_string');
          if (path.length === 0 || before === undefined || after === undefined) {
            return;
          }
          AgentDockChanges.record(files, item, index, path, before, after, 'Edited');
          const current = contents.get(path);
          const at = current?.indexOf(before) ?? -1;
          if (current !== undefined && at >= 0 && before.length > 0) {
            const next = Wire.bool(edit, 'replace_all') === true
              ? current.split(before).join(after)
              : current.substring(0, at) + after + current.substring(at + before.length);
            contents.set(path, next);
          } else {
            contents.delete(path);
          }
        });
      } else if (tool.name === 'apply_patch') {
        AgentDockChanges.patch(files, contents, item, cwd, Wire.str(input, 'patch') ?? '');
      }
    }
    return Array.from(files.values());
  }

  private static record(files: Map<string, WorkspaceChangeGroup>, item: AgentChatItem, index: number,
    path: string, before: string, after: string, action: string): void {
    const write = new WorkspaceFileWrite();
    write.id = item.id + '#' + index;
    write.path = path;
    write.before = before;
    write.after = after;
    write.action = action;
    write.timestamp = item.time;
    const file = files.get(path) ?? new WorkspaceChangeGroup(path);
    file.writes.push(write);
    const counts = FileLineDiff.compare(before, after);
    file.added += counts.added;
    file.removed += counts.removed;
    files.set(path, file);
  }

  /** Codex patches carry the affected lines of each hunk and file markers. */
  private static patch(files: Map<string, WorkspaceChangeGroup>, contents: Map<string, string>, item: AgentChatItem,
    cwd: string, patch: string): void {
    let path = '';
    let action = '';
    let index = 0;
    let before: string[] = [];
    let after: string[] = [];
    const flush = (): void => {
      if (path.length > 0 && (before.length > 0 || after.length > 0 || action === 'Deleted' || action === 'Moved')) {
        const oldText = before.length > 0 ? before.join('\n') + '\n' : action === 'Deleted' ? contents.get(path) ?? '' : '';
        const newText = after.length > 0 ? after.join('\n') + '\n' : '';
        AgentDockChanges.record(files, item, index++, path, oldText, newText, action);
        contents.delete(path);
        if (action === 'Wrote') {
          contents.set(path, newText);
        }
        action = 'Edited';
      }
      before = [];
      after = [];
    };
    for (const line of patch.replace(/\r\n/g, '\n').split('\n')) {
      const header = /^\*\*\* (Add File|Update File|Delete File|Move to): (.+)$/.exec(line);
      if (header !== null) {
        const prior = path;
        flush();
        path = AgentDockPaths.resolve(header[2].trim(), cwd);
        action = header[1] === 'Add File' ? 'Wrote' : header[1] === 'Delete File' ? 'Deleted' :
          header[1] === 'Move to' ? 'Moved' : 'Edited';
        if (action === 'Moved') {
          contents.delete(prior);
        }
      } else if (line.startsWith('@@')) {
        if (before.length > 0 || after.length > 0) {
          flush();
        }
      } else if (line === '*** End Patch') {
        break;
      } else if (line.startsWith('+')) {
        after.push(line.substring(1));
      } else if (line.startsWith('-')) {
        before.push(line.substring(1));
      } else if (line.startsWith(' ')) {
        before.push(line.substring(1));
        after.push(line.substring(1));
      }
    }
    flush();
  }
}
