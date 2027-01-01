/** The mobile Changes counter: peel common edges, then bounded Myers distance. */
export class WorkspaceFileChangeCount {
  added: number = 0;
  removed: number = 0;
}

export function workspaceFileChangeCounts(oldText: string, newText: string): WorkspaceFileChangeCount {
  // Match iOS/Android LineDiff: split on LF and retain a CR in CRLF lines.
  // That way a line-ending-only change counts as a replacement.
  const oldLines = oldText.split('\n');
  const newLines = newText.split('\n');
  if (oldLines.length > 0 && oldLines[oldLines.length - 1] === '') oldLines.pop();
  if (newLines.length > 0 && newLines[newLines.length - 1] === '') newLines.pop();
  let prefix = 0;
  while (prefix < oldLines.length && prefix < newLines.length && oldLines[prefix] === newLines[prefix]) prefix++;
  let suffix = 0;
  while (suffix < oldLines.length - prefix && suffix < newLines.length - prefix &&
    oldLines[oldLines.length - suffix - 1] === newLines[newLines.length - suffix - 1]) suffix++;
  const before = oldLines.length - prefix - suffix;
  const after = newLines.length - prefix - suffix;
  const result = new WorkspaceFileChangeCount();
  if (before === 0 || after === 0) {
    result.added = after;
    result.removed = before;
    return result;
  }
  const n = before;
  const m = after;
  const limit = Math.min(n + m, 2048);
  if (Math.abs(n - m) > limit) {
    result.added = after;
    result.removed = before;
    return result;
  }
  const frontier = new Int32Array(2 * limit + 3);
  const offset = limit + 1;
  let distance = -1;
  for (let d = 0; d <= limit; d++) {
    for (let k = -d; k <= d; k += 2) {
      let x = (k === -d || (k !== d && frontier[offset + k - 1] < frontier[offset + k + 1]))
        ? frontier[offset + k + 1] : frontier[offset + k - 1] + 1;
      let y = x - k;
      while (x < n && y < m && oldLines[prefix + x] === newLines[prefix + y]) {
        x++;
        y++;
      }
      frontier[offset + k] = x;
      if (x >= n && y >= m) {
        distance = d;
        break;
      }
    }
    if (distance >= 0) break;
  }
  if (distance >= 0) {
    result.added = (distance + after - before) / 2;
    result.removed = distance - result.added;
  } else {
    result.added = after;
    result.removed = before;
  }
  return result;
}
