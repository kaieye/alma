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

import { ChatListSort } from './ChatSort';

/** One thread's fields the grouping reads. */
export class GroupableThread {
  id: string = '';
  workspaceId: string | undefined = undefined;
  isFavorited: boolean = false;
  /** Whether a person explicitly renamed this chat (`metadata.titleByUser`). */
  titleByUser: boolean = false;
  isGenerating: boolean = false;
  /** ISO timestamps; compared lexicographically (both are UTC). */
  updatedAt: string = '';
  createdAt: string = '';
  /** The GTD status (`metadata.gtdStatus`): inbox when unset. */
  gtdStatus: string = 'inbox';
  /** Labels it carries (`metadata.labelIds`). */
  labelIds: string[] = [];
  /** Pinned among the favorites (the GTD sidebar's top). */
  isFavoritePinned: boolean = false;
  favoritePinnedOrder: number = 0;
  /** The Lead parent this chat nests under (`metadata.leadParentId`). */
  leadParentId: string | undefined = undefined;
  /** Desktop sidebar pin slot (1..3), for the Pinned section. */
  sidebarPinSlot: number | undefined = undefined;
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

/** One row of a Lead-nested list: a chat and its indentation depth. */
export class NestedThread {
  readonly thread: GroupableThread;
  readonly depth: number;
  /** How many chats nest right under it in the same list. */
  readonly kids: number;

  constructor(thread: GroupableThread, depth: number, kids: number) {
    this.thread = thread;
    this.depth = depth;
    this.kids = kids;
  }
}

/** A GTD status as the desktop sidebar lists it. */
export class GtdStatus {
  readonly id: string;
  readonly title: string;
  readonly symbol: string;

  constructor(id: string, title: string, symbol: string) {
    this.id = id;
    this.title = title;
    this.symbol = symbol;
  }
}

/** What a GTD section holds: favorites, a status, or a label with its colour. */
export enum GtdKindType {
  Favorites,
  Status,
  Label
}

export class GtdKind {
  readonly type: GtdKindType;
  /** The label's hex colour (empty for the other kinds). */
  readonly color: string;

  constructor(type: GtdKindType, color: string = '') {
    this.type = type;
    this.color = color;
  }

  static readonly favorites: GtdKind = new GtdKind(GtdKindType.Favorites);
  static readonly status: GtdKind = new GtdKind(GtdKindType.Status);
}

/** One section of the GTD layout. */
export class GtdSection {
  readonly id: string;
  readonly kind: GtdKind;
  readonly title: string;
  readonly symbol: string;
  readonly threads: GroupableThread[];

  constructor(id: string, kind: GtdKind, title: string, symbol: string, threads: GroupableThread[]) {
    this.id = id;
    this.kind = kind;
    this.title = title;
    this.symbol = symbol;
    this.threads = threads;
  }
}

/** The label fields GTD sections read (`GET /api/thread-labels`). */
export class ThreadLabelRef {
  id: string = '';
  name: string = '';
  color: string = '';
  sortOrder: number = 0;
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
  static dragOrdered(threads: GroupableThread[], order: string[] | undefined,
    favoritesFirst: boolean = true): GroupableThread[] {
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
      if (favoritesFirst && a.isFavorited !== b.isFavorited) {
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
  static groups(threads: GroupableThread[], workspaces: WorkspaceRef[], order: string[],
    threadOrder?: Map<string, string[]>, threadSort: string = 'recent',
    sort: ChatListSort | undefined = undefined): ThreadGroup[] {
    const pinnedFirst = sort !== ChatListSort.Recent;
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
        let ordered = pinnedFirst
          ? ThreadGrouping.projectOrdered(bucket)
          : bucket.slice().sort((a: GroupableThread, b: GroupableThread) =>
            ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
        if (threadSort === 'manual') {
          ordered = ThreadGrouping.dragOrdered(ordered, threadOrder?.get(id), pinnedFirst);
        }
        out.push(new ThreadGroup(id, map.get(id), ordered));
      }
    }
    const rest = buckets.get(ThreadGrouping.UNCATEGORIZED);
    if (rest !== undefined && rest.length > 0) {
      const ordered = sort === ChatListSort.Pinned
        ? ThreadGrouping.projectOrdered(rest)
        : rest.slice().sort((a: GroupableThread, b: GroupableThread) =>
          ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
      out.push(new ThreadGroup(ThreadGrouping.UNCATEGORIZED, undefined, ordered));
    }
    return out;
  }

  /** The desktop sidebar's pins (slots 1..3), in slot order. */
  static pinned(threads: GroupableThread[]): GroupableThread[] {
    const out: GroupableThread[] = [];
    for (const t of threads) {
      const slot = t.sidebarPinSlot;
      if (slot !== undefined && slot >= 1 && slot <= 3) {
        out.push(t);
      }
    }
    out.sort((a: GroupableThread, b: GroupableThread) => (a.sidebarPinSlot ?? 0) - (b.sidebarPinSlot ?? 0));
    return out;
  }

  /** One row in a Lead-nested list (depth 0 = top level, 1..MAX_NEST_DEPTH = child). */
  static readonly MAX_NEST_DEPTH: number = 4;

  /**
   * Places each thread whose `leadParentId` is present in `threads` right
   * under its Lead parent, indented by depth (cycle-safe). When no thread
   * nests under another in `threads`, the original order is preserved.
   */
  static nested(threads: GroupableThread[]): NestedThread[] {
    if (threads.length <= 1) {
      const out: NestedThread[] = [];
      for (const t of threads) {
        out.push(new NestedThread(t, 0, 0));
      }
      return out;
    }
    const shown = new Set<string>();
    for (const t of threads) {
      shown.add(t.id);
    }
    const kidsOf = new Map<string, GroupableThread[]>();
    const top: GroupableThread[] = [];
    for (const t of threads) {
      const pid = t.leadParentId;
      if (pid !== undefined && pid.length > 0 && pid !== t.id && shown.has(pid)) {
        const list = kidsOf.get(pid);
        if (list !== undefined) {
          list.push(t);
        } else {
          kidsOf.set(pid, [t]);
        }
      } else {
        top.push(t);
      }
    }
    if (kidsOf.size === 0) {
      const out: NestedThread[] = [];
      for (const t of threads) {
        out.push(new NestedThread(t, 0, 0));
      }
      return out;
    }
    const out: NestedThread[] = [];
    const seen = new Set<string>();
    const emit = (t: GroupableThread, depth: number): void => {
      if (seen.has(t.id)) {
        return;
      }
      seen.add(t.id);
      const kids = kidsOf.get(t.id);
      out.push(new NestedThread(t, depth, kids !== undefined ? kids.length : 0));
      if (kids !== undefined) {
        for (const k of kids) {
          emit(k, Math.min(depth + 1, ThreadGrouping.MAX_NEST_DEPTH));
        }
      }
    };
    for (const t of top) {
      emit(t, 0);
    }
    for (const t of threads) {
      if (!seen.has(t.id)) {
        emit(t, 0);
      }
    }
    return out;
  }

  /**
   * `items` with the chats under each folded Lead left out: the open chat
   * and the Leads above it stay, so the page beside the list keeps its row;
   * so do those in `kept`.
   */
  static foldLeads(items: NestedThread[], isFolded: (id: string) => boolean, openId: string | undefined,
    kept?: string[]): NestedThread[] {
    let anyKids = false;
    for (const it of items) {
      if (it.kids > 0) {
        anyKids = true;
        break;
      }
    }
    if (!anyKids) {
      return items;
    }
    const keep = new Set<string>();
    if (kept !== undefined) {
      for (const id of kept) {
        keep.add(id);
      }
    }
    if (openId !== undefined) {
      const byId = new Map<string, GroupableThread>();
      for (const it of items) {
        byId.set(it.thread.id, it.thread);
      }
      let id: string | undefined = openId;
      while (id !== undefined && byId.has(id) && !keep.has(id)) {
        keep.add(id);
        const t = byId.get(id);
        id = t !== undefined ? t.leadParentId : undefined;
      }
    }
    const out: NestedThread[] = [];
    let foldedAt = -1;
    for (const it of items) {
      if (foldedAt >= 0 && it.depth <= foldedAt) {
        foldedAt = -1;
      }
      if (foldedAt >= 0 && !keep.has(it.thread.id)) {
        continue;
      }
      out.push(it);
      if (foldedAt < 0 && it.kids > 0 && isFolded(it.thread.id)) {
        foldedAt = it.depth;
      }
    }
    return out;
  }

  /** The desktop GTD sidebar's statuses, in its order (`sidebar_gtd.go`). */
  static readonly GTD_STATUSES: GtdStatus[] = [
    new GtdStatus('inbox', 'Inbox', 'tray'),
    new GtdStatus('todo', 'To Do', 'list.bullet'),
    new GtdStatus('in_progress', 'In Progress', 'clock'),
    new GtdStatus('done', 'Done', 'checkmark.circle'),
    new GtdStatus('archived', 'Archived', 'archivebox')
  ];

  /** A GTD section lists this many before "Show all", as the desktop's. */
  static readonly GTD_LIMIT: number = 20;

  /**
   * Effective GTD status in the GTD view: persisted non-inbox statuses are
   * always respected; an inbox thread that is actively generating, running a
   * background subagent, actively leading, or a Lead child of a Lead whose
   * effective status is in_progress surfaces under `in_progress`.
   */
  static effectiveGtdStatus(thread: GroupableThread, byId: Map<string, GroupableThread>,
    activeLeadIds?: Set<string>, memo?: Map<string, string>, subagentWorkingIds?: Set<string>): string {
    const cache = memo ?? new Map<string, string>();
    const cached = cache.get(thread.id);
    if (cached !== undefined) {
      return cached;
    }
    if (thread.gtdStatus !== 'inbox') {
      cache.set(thread.id, thread.gtdStatus);
      return thread.gtdStatus;
    }
    if (thread.isGenerating || (subagentWorkingIds !== undefined && subagentWorkingIds.has(thread.id))
      || (activeLeadIds !== undefined && activeLeadIds.has(thread.id))) {
      cache.set(thread.id, 'in_progress');
      return 'in_progress';
    }
    cache.set(thread.id, 'inbox'); // cycle guard
    const pid = thread.leadParentId;
    if (pid !== undefined && pid.length > 0) {
      const parent = byId.get(pid);
      if (parent !== undefined
        && ThreadGrouping.effectiveGtdStatus(parent, byId, activeLeadIds, cache, subagentWorkingIds) === 'in_progress') {
        cache.set(thread.id, 'in_progress');
        return 'in_progress';
      }
    }
    return 'inbox';
  }

  /**
   * The GTD layout, as the desktop's GTD sidebar builds it: Favorites
   * (pinned ones by order, then the rest newest first), each status that
   * holds a chat (unset is Inbox), then every label in its order, empty or
   * not. Chats in a section are newest first, or favorites first with Pinned.
   */
  static gtdSections(threads: GroupableThread[], labels: ThreadLabelRef[],
    sort: ChatListSort = ChatListSort.Recent, activeLeadIds?: Set<string>,
    subagentWorkingIds?: Set<string>): GtdSection[] {
    const newest = threads.slice().sort((a: GroupableThread, b: GroupableThread) => {
      if (a.updatedAt !== b.updatedAt) {
        return ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt);
      }
      return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0);
    });
    const arranged = (list: GroupableThread[]): GroupableThread[] => {
      if (sort !== ChatListSort.Pinned) {
        return list;
      }
      const favs: GroupableThread[] = [];
      const rest: GroupableThread[] = [];
      for (const t of list) {
        if (t.isFavorited) {
          favs.push(t);
        } else {
          rest.push(t);
        }
      }
      return favs.concat(rest);
    };
    const byId = new Map<string, GroupableThread>();
    for (const t of newest) {
      byId.set(t.id, t);
    }
    const memo = new Map<string, string>();
    const out: GtdSection[] = [];
    const favs: GroupableThread[] = [];
    for (const t of newest) {
      if (t.isFavorited) {
        favs.push(t);
      }
    }
    if (favs.length > 0) {
      const pinnedFavs: GroupableThread[] = [];
      const restFavs: GroupableThread[] = [];
      for (const t of favs) {
        if (t.isFavoritePinned) {
          pinnedFavs.push(t);
        } else {
          restFavs.push(t);
        }
      }
      // Pinned favorites by their order (newest pinned first), ties keep list order.
      pinnedFavs.sort((a: GroupableThread, b: GroupableThread) => b.favoritePinnedOrder - a.favoritePinnedOrder);
      out.push(new GtdSection('favorites', GtdKind.favorites, 'Favorites', 'star.fill', pinnedFavs.concat(restFavs)));
    }
    for (const st of ThreadGrouping.GTD_STATUSES) {
      const list: GroupableThread[] = [];
      for (const t of newest) {
        if (ThreadGrouping.effectiveGtdStatus(t, byId, activeLeadIds, memo, subagentWorkingIds) === st.id) {
          list.push(t);
        }
      }
      if (list.length === 0) {
        continue;
      }
      out.push(new GtdSection(`status-${st.id}`, GtdKind.status, st.title, st.symbol, arranged(list)));
    }
    const sortedLabels = labels.slice().sort((a: ThreadLabelRef, b: ThreadLabelRef) => a.sortOrder - b.sortOrder);
    for (const lb of sortedLabels) {
      const list: GroupableThread[] = [];
      for (const t of newest) {
        if (t.labelIds.indexOf(lb.id) >= 0) {
          list.push(t);
        }
      }
      const title = lb.name.length > 0 ? lb.name : 'Label';
      const kind = new GtdKind(GtdKindType.Label, lb.color);
      out.push(new GtdSection(`label-${lb.id}`, kind, title, 'tag.fill', arranged(list)));
    }
    return out;
  }

  /** A group shows this many chats until "Show all" is tapped. */
  static readonly RECENT_LIMIT: number = 5;

  /**
   * The chats a group card lists, and how many "Show all" would add.
   *
   * Folded, the first `limit` show, plus the open chat when it sits further
   * down (so the page beside the list keeps its row), plus chats waiting for
   * the person. `hidden` is null when the group is too short to fold at all.
   */
  static folded(threads: GroupableThread[], revealed: boolean, openId: string | undefined,
    limit: number = ThreadGrouping.RECENT_LIMIT, kept: string[] = []): FoldedResult {
    if (threads.length <= limit) {
      return new FoldedResult(threads, undefined);
    }
    if (revealed) {
      return new FoldedResult(threads, threads.length - limit);
    }
    const shown = threads.slice(0, limit);
    const keep = new Set<string>(kept);
    if (openId !== undefined) {
      keep.add(openId);
    }
    if (keep.size > 0) {
      for (let i = limit; i < threads.length; i++) {
        if (keep.has(threads[i].id)) {
          shown.push(threads[i]);
        }
      }
    }
    const hidden = threads.length - shown.length;
    return new FoldedResult(shown, hidden > 0 ? hidden : undefined);
  }

  static compareDesc(a: string, b: string): number {
    if (a === b) {
      return 0;
    }
    return a > b ? -1 : 1;
  }
}

/** The three project filters shared by Android and iOS. Ticked filters narrow
 *  together; storage is a JSON object from project id to the same bit mask. */
export class ProjectChatFilter {
  static readonly UNRENAMED: number = 1;
  static readonly WAITING: number = 2;
  static readonly UNREAD: number = 4;
  static readonly KEY: string = 'alma.projectChatFilters';
  static readonly ALL: number = ProjectChatFilter.UNRENAMED | ProjectChatFilter.WAITING | ProjectChatFilter.UNREAD;

  static decode(raw: string): Map<string, number> {
    const out = new Map<string, number>();
    if (raw.length === 0) {
      return out;
    }
    try {
      const parsed = JSON.parse(raw) as Record<string, Object>;
      for (const key of Object.keys(parsed)) {
        const value = parsed[key];
        if (typeof value !== 'number' || !Number.isFinite(value)) {
          continue;
        }
        const mask = (Math.trunc(value as number) & ProjectChatFilter.ALL);
        if (mask !== 0) {
          out.set(key, mask);
        }
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  static encode(filters: Map<string, number>): string {
    const keys = Array.from(filters.keys()).sort();
    const plain: Record<string, Object> = {};
    for (const key of keys) {
      const mask = (Math.trunc(filters.get(key) ?? 0) & ProjectChatFilter.ALL);
      if (key.length > 0 && mask !== 0) {
        plain[key] = mask;
      }
    }
    return Object.keys(plain).length > 0 ? JSON.stringify(plain) : '';
  }

  static matches(mask: number, thread: GroupableThread, waiting: boolean, unread: boolean): boolean {
    if ((mask & ProjectChatFilter.UNRENAMED) !== 0 && thread.titleByUser) {
      return false;
    }
    if ((mask & ProjectChatFilter.WAITING) !== 0 && !waiting) {
      return false;
    }
    if ((mask & ProjectChatFilter.UNREAD) !== 0 && !unread) {
      return false;
    }
    return true;
  }

  /** Apply the selected filters and retain the open chat, as both phones do. */
  static filtered(threads: GroupableThread[], mask: number, waitingIds: Set<string>, unreadIds: Set<string>,
    openId: string | undefined, workingIds: Set<string> = new Set<string>()): GroupableThread[] {
    if (mask === 0) {
      return threads;
    }
    return threads.filter((thread: GroupableThread) => thread.id === openId ||
      ProjectChatFilter.matches(mask, thread, waitingIds.has(thread.id),
        !thread.isGenerating && !workingIds.has(thread.id) && unreadIds.has(thread.id)));
  }
}
