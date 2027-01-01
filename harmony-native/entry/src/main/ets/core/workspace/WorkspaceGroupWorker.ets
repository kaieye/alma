import { workspaceFileChangeCounts } from './WorkspaceFileChangeCounts';

interface WorkspaceGroupWrite {
  id: string;
  path: string;
  timestamp: number;
  edit: boolean;
  action: string;
  before: string;
  after: string;
}

interface WorkspaceGroupOutput {
  path: string;
  added: number;
  removed: number;
  writes: WorkspaceGroupWrite[];
}

/** Group a chat's writes and calculate its counts off the UI thread.
 *  The JSON boundary keeps ArkUI model instances out of TaskPool. */
@Concurrent
export function workspaceChangeGroupsJson(input: string): string {
  const stringField = (record: Record<string, Object>, key: string): string | undefined => {
    const value = record[key];
    return typeof value === 'string' ? value as string : undefined;
  };
  const raw = JSON.parse(input) as Array<Record<string, Object>>;
  const byPath = new Map<string, WorkspaceGroupOutput>();
  for (let index = 0; index < raw.length; index++) {
    const record = raw[index];
    const type = stringField(record, 'type');
    const pathValue = stringField(record, 'filePath');
    if (pathValue === undefined || pathValue.length === 0 || (type !== 'write' && type !== 'edit')) continue;
    const path = pathValue.replace(/\\/g, '/');
    const before = type === 'edit' ? (stringField(record, 'oldString') ?? '')
      : (stringField(record, 'previousContent') ?? '');
    const after = type === 'edit' ? (stringField(record, 'newString') ?? '')
      : (stringField(record, 'content') ?? '');
    const parsedTimestamp = Date.parse(stringField(record, 'timestamp') ?? '');
    const write: WorkspaceGroupWrite = {
      id: (stringField(record, 'toolCallId') ?? '') + '#' + index,
      path,
      timestamp: Number.isFinite(parsedTimestamp) ? parsedTimestamp : Date.now(),
      edit: type === 'edit',
      action: '',
      before,
      after
    };
    let group = byPath.get(path);
    if (group === undefined) {
      group = { path, added: 0, removed: 0, writes: [] };
      byPath.set(path, group);
    }
    const counts = workspaceFileChangeCounts(before, after);
    group.added += counts.added;
    group.removed += counts.removed;
    group.writes.push(write);
  }
  const groups = Array.from(byPath.values());
  for (const group of groups) {
    group.writes.sort((a: WorkspaceGroupWrite, b: WorkspaceGroupWrite) => a.timestamp - b.timestamp);
  }
  groups.sort((a: WorkspaceGroupOutput, b: WorkspaceGroupOutput) =>
    b.writes[b.writes.length - 1].timestamp - a.writes[a.writes.length - 1].timestamp);
  return JSON.stringify(groups);
}
