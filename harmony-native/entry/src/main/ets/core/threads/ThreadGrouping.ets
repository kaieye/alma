/**
 * How threads fall into projects.
 *
 * Port of `android-native/.../threads/ThreadGrouping.kt` (itself mirroring the
 * desktop's ProjectSidebar): threads bucket by their workspace's root (a
 * worktree belongs to its parent project), favorites lead inside a project,
 * and "No project" comes last.
 *
 * Pure logic, so it is tested; the list view consumes the groups.
 */

/** One thread's fields the grouping reads. */
export class GroupableThread {
  id: string = '';
  workspaceId: string | undefined = undefined;
  isFavorited: boolean = false;
  /** ISO timestamps; compared lexicographically (both are UTC). */
  updatedAt: string = '';
  createdAt: string = '';
}

/** One project's (or "No project"'s) threads. */
export class ThreadGroup {
  readonly id: string;
  readonly workspace: WorkspaceRef | undefined;
  readonly threads: GroupableThread[];

  constructor(id: string, workspace: WorkspaceRef | undefined, threads: GroupableThread[]) {
    this.id = id;
    this.workspace = workspace;
    this.threads = threads;
  }

  /** What the header shows: the project's display name, else "No project". */
  title(): string {
    return this.workspace !== undefined ? this.workspace.displayName() : 'No project';
  }

  isProject(): boolean {
    return this.workspace !== undefined;
  }
}

/** The workspace fields the grouping reads. */
export class WorkspaceRef {
  id: string = '';
  name: string = '';
  path: string = '';
  parentWorkspaceId: string | undefined = undefined;

  displayName(): string {
    if (this.path.length > 0) {
      const parts = this.path.split('/');
      for (let i = parts.length - 1; i >= 0; i--) {
        if (parts[i].length > 0) {
          return parts[i];
        }
      }
    }
    return this.name;
  }
}

/** A group's visible rows and how many "Show all" would add. */
export class FoldedResult {
  readonly shown: GroupableThread[];
  /** How many rows are hidden; undefined when the group cannot fold. */
  readonly hidden: number | undefined;

  constructor(shown: GroupableThread[], hidden: number | undefined) {
    this.shown = shown;
    this.hidden = hidden;
  }
}

export class ThreadGrouping {
  static readonly UNCATEGORIZED: string = '__uncategorized__';

  /**
   * The project a thread belongs to: the root of its workspace's worktree
   * chain (a worktree is filed under the project it came from).
   */
  static project(thread: GroupableThread, workspaces: WorkspaceRef[]): WorkspaceRef | undefined {
    const wid = thread.workspaceId;
    if (wid === undefined || wid.length === 0) {
      return undefined;
    }
    const map = new Map<string, WorkspaceRef>();
    for (const w of workspaces) {
      map.set(w.id, w);
    }
    const root = ThreadGrouping.rootId(wid, map);
    return map.get(root);
  }

  static rootId(id: string, map: Map<string, WorkspaceRef>): string {
    let current = id;
    const seen = new Set<string>();
    while (true) {
      const entry = map.get(current);
      if (entry === undefined) {
        break;
      }
      const parent = entry.parentWorkspaceId;
      if (parent === undefined || parent.length === 0) {
        break;
      }
      if (seen.has(current)) {
        break;
      }
      seen.add(current);
      current = parent;
    }
    return current;
  }

  /** A project's threads: favorites first, then newest first. */
  static projectOrdered(threads: GroupableThread[]): GroupableThread[] {
    return threads.slice().sort((a: GroupableThread, b: GroupableThread) => {
      if (a.isFavorited !== b.isFavorited) {
        return a.isFavorited ? -1 : 1;
      }
      return ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt);
    });
  }

  /**
   * A project's chats in the order they were dragged to on the computer:
   * chats the order does not know lead (starred first, then newest), the rest
   * follow in the dragged order.
   */
  static dragOrdered(threads: GroupableThread[], order: string[] | undefined): GroupableThread[] {
    if (threads.length < 2) {
      return threads;
    }
    const rank = new Map<string, number>();
    if (order !== undefined) {
      for (let i = 0; i < order.length; i++) {
        if (!rank.has(order[i])) {
          rank.set(order[i], i);
        }
      }
    }
    const known: GroupableThread[] = [];
    const unknown: GroupableThread[] = [];
    for (const t of threads) {
      if (rank.has(t.id)) {
        known.push(t);
      } else {
        unknown.push(t);
      }
    }
    unknown.sort((a: GroupableThread, b: GroupableThread) => {
      if (a.isFavorited !== b.isFavorited) {
        return a.isFavorited ? -1 : 1;
      }
      return ThreadGrouping.compareDesc(a.createdAt, b.createdAt);
    });
    known.sort((a: GroupableThread, b: GroupableThread) => (rank.get(a.id) ?? 0) - (rank.get(b.id) ?? 0));
    return unknown.concat(known);
  }

  /**
   * Non-empty groups: projects in `order` (then A→Z by name), "No project"
   * last. Threads inside a project are favorites first, then newest first;
   * "No project" is newest first.
   */
  static groups(threads: GroupableThread[], workspaces: WorkspaceRef[], order: string[]): ThreadGroup[] {
    const map = new Map<string, WorkspaceRef>();
    for (const w of workspaces) {
      map.set(w.id, w);
    }
    const buckets = new Map<string, GroupableThread[]>();
    for (const t of threads) {
      const wid = t.workspaceId;
      const key = wid !== undefined && map.has(wid) ? ThreadGrouping.rootId(wid, map) : ThreadGrouping.UNCATEGORIZED;
      const bucket = buckets.get(key);
      if (bucket !== undefined) {
        bucket.push(t);
      } else {
        buckets.set(key, [t]);
      }
    }

    const out: ThreadGroup[] = [];
    const ids: string[] = [];
    for (const key of buckets.keys()) {
      if (key !== ThreadGrouping.UNCATEGORIZED) {
        ids.push(key);
      }
    }
    // Projects in `order`, then A→Z by name.
    const rank = new Map<string, number>();
    for (let i = 0; i < order.length; i++) {
      if (!rank.has(order[i])) {
        rank.set(order[i], i);
      }
    }
    ids.sort((a: string, b: string) => {
      const x = rank.get(a);
      const y = rank.get(b);
      if (x !== undefined && y !== undefined) {
        return x - y;
      }
      if (x !== undefined) {
        return -1;
      }
      if (y !== undefined) {
        return 1;
      }
      const an = map.get(a)?.name ?? '';
      const bn = map.get(b)?.name ?? '';
      return an.toLowerCase().localeCompare(bn.toLowerCase());
    });
    for (const id of ids) {
      const bucket = buckets.get(id);
      if (bucket !== undefined) {
        out.push(new ThreadGroup(id, map.get(id), ThreadGrouping.projectOrdered(bucket)));
      }
    }
    const rest = buckets.get(ThreadGrouping.UNCATEGORIZED);
    if (rest !== undefined && rest.length > 0) {
      const ordered = rest.slice().sort((a: GroupableThread, b: GroupableThread) =>
        ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
      out.push(new ThreadGroup(ThreadGrouping.UNCATEGORIZED, undefined, ordered));
    }
    return out;
  }

  /** A group shows this many chats until "Show all" is tapped. */
  static readonly RECENT_LIMIT: number = 5;

  /**
   * The chats a group card lists, and how many "Show all" would add.
   *
   * Folded, the first `limit` show, plus the open chat when it sits further
   * down (so the page beside the list keeps its row). `hidden` is null when
   * the group is too short to fold at all.
   */
  static folded(threads: GroupableThread[], revealed: boolean, openId: string | undefined,
    limit: number = ThreadGrouping.RECENT_LIMIT): FoldedResult {
    if (threads.length <= limit) {
      return new FoldedResult(threads, undefined);
    }
    if (revealed) {
      return new FoldedResult(threads, threads.length - limit);
    }
    const shown = threads.slice(0, limit);
    if (openId !== undefined) {
      for (let i = limit; i < threads.length; i++) {
        if (threads[i].id === openId) {
          shown.push(threads[i]);
          break;
        }
      }
    }
    const hidden = threads.length - shown.length;
    return new FoldedResult(shown, hidden > 0 ? hidden : undefined);
  }

  private static compareDesc(a: string, b: string): number {
    if (a === b) {
      return 0;
    }
    return a > b ? -1 : 1;
  }
}
