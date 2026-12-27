import {
  ThreadSummary,
  Workspace,
  ThreadLabel,
  ProjectThreadOrder
} from '../../core/networking/AlmaApi';
import {
  ThreadGrouping,
  GroupableThread,
  WorkspaceRef,
  ThreadGroup,
  GtdSection,
  ThreadLabelRef,
  NestedThread
} from '../../core/threads/ThreadGrouping';
import { ChatDays, DayRow } from '../../core/threads/ChatDays';
import { ChatListSort, ChatListSorts, ThreadsLayout, ThreadsLayouts } from '../../core/threads/ChatSort';
import { Pairing } from '../pairing/Pairing';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * One line of the list as it stands: a day heading, a project or GTD
 * section heading, a chat row, or "Show all".
 */
export class ListLine {
  /** 'day' | 'group' | 'thread' | 'more' */
  kind: string = '';
  key: string = '';
  title: string = '';
  /** The chat's row, or undefined for a heading. */
  thread: GroupableThread | undefined = undefined;
  /** A thread group heading's count / a section's count. */
  count: number = 0;
  /** A GTD label's colour (empty otherwise). */
  tint: string = '';
  /** A project heading (not "No project", not a GTD section). */
  isProject: boolean = false;
  /** How many chats "Show all" would add. */
  hidden: number = 0;
  /** The group a "Show all" row reveals. */
  groupKey: string = '';
  /** Indent under a label, at a Lead's depth. */
  depth: number = 0;
  /** Seconds when the row stands under a day heading (for ChatDays.short). */
  time: number = 0;
}

/**
 * The thread list: Recents (chats by day), Projects (a card per project) and
 * GTD (Favorites, statuses, labels), with the layout switch and sort at the
 * top and the Mac switcher on the host's name.
 *
 * Behaviour reference: `ios-native/Alma/Threads/ThreadsView.swift`,
 * `android-native/.../threads/ThreadsView.kt`, `ChatDays.kt`, `ChatSort.kt`,
 * `ComputerSwitcher.kt`, `ChatLines.kt`.
 */
@Component
export struct ThreadListView {
  /** The host's threads, as loaded (active and archived both). */
  threads: ThreadSummary[] = [];
  /** The header's Archived toggle: when on, `threads` holds archived rows. */
  showArchivedOnly: boolean = false;
  workspaces: Workspace[] = [];
  labels: ThreadLabel[] = [];
  /** Search results while a query is active. */
  searchResults: ThreadSummary[] = [];
  searchQuery: string = '';
  /** The open chat's id, so its row stays visible past a fold. */
  openThreadId: string | undefined = undefined;
  /** The paired computers, for the switcher; the active one is ticked. */
  pairings: Pairing[] = [];
  activePairingId: string | undefined = undefined;
  hostName: string = '';
  connLabel: string = '';
  online: boolean = true;
  /** The host's `ui.projectThreadSort` ("recent" | "manual"). */
  projectThreadSort: string = 'recent';
  /** The host's `ui.projectThreadOrder`. */
  projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  /** The host's `ui.projectSidebarOrder`. */
  projectOrder: string[] = [];

  /** Persisted choices, loaded before the first frame (ListPrefs). */
  initialLayout: string = 'recents';
  initialProjectsSort: string = '';
  initialGtdSort: string = '';
  initialCollapsed: string[] = [];

  // Actions the shell supplies.
  onOpen: ((id: string) => void) | undefined = undefined;
  onToggleFavorite: ((thread: ThreadSummary) => void) | undefined = undefined;
  /** Long press: the shell's action sheet (rename, archive, delete, status...). */
  onThreadActions: ((thread: ThreadSummary) => void) | undefined = undefined;
  /** Persist one choice (`threads.layout`, `threads.sort.*`, collapsed ids). */
  onLayoutPicked: ((key: string) => void) | undefined = undefined;
  onProjectsSortPicked: ((raw: string) => void) | undefined = undefined;
  onGtdSortPicked: ((raw: string) => void) | undefined = undefined;
  onMacSortPicked: ((mode: string) => void) | undefined = undefined;
  onCollapsedChanged: ((ids: string[]) => void) | undefined = undefined;
  /** Switcher: drive another paired computer, or add one. */
  onSwitchHost: ((id: string) => void) | undefined = undefined;
  onAddDevice: (() => void) | undefined = undefined;
  onOpenTrash: (() => void) | undefined = undefined;

  @State private layout: ThreadsLayout = ThreadsLayout.Recents;
  @State private projectsSort: ChatListSort = ChatListSort.Pinned;
  @State private gtdSort: ChatListSort = ChatListSort.Recent;
  @State private collapsed: string[] = [];
  /** Groups given "Show all" for this look at the list. */
  @State private revealed: string[] = [];
  @State private query: string = '';
  private initialized: boolean = false;

  aboutToAppear(): void {
    this.layout = ThreadsLayouts.of(this.initialLayout);
    this.projectsSort = ChatListSorts.projects(this.initialProjectsSort, this.projectThreadSort);
    this.gtdSort = ChatListSorts.gtd(this.initialGtdSort);
    this.collapsed = this.initialCollapsed.slice();
    this.query = this.searchQuery;
    this.initialized = true;
  }

  build() {
    Column() {
      this.topBar()
      if (!this.online) {
        Text('Offline — showing what this phone already has.')
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: 4 })
      }
      List() {
        ForEach(this.lines(), (line: ListLine) => {
          ListItem() {
            this.lineView(line)
          }
        }, (line: ListLine) => `${this.layout}|${line.key}`)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** The host's name (opens the Mac switcher), the layout titles, sort. */
  @Builder
  private topBar() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.pairings.length > 1 ? `${this.hostName} ▾` : this.hostName)
            .fontSize(Tokens.textTitle)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.fg())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.connLabel)
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .onClick(() => {
          this.openSwitcher();
        })

        if (this.layout !== ThreadsLayout.Recents) {
          Button('Sort')
            .fontSize(Tokens.textCaption)
            .height(30)
            .borderRadius(8)
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.openSortMenu();
            })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceSm })

      // Recents / Projects / GTD as the list's titles.
      Row({ space: 16 }) {
        ForEach(ThreadsLayouts.all(), (item: ThreadsLayout) => {
          Text(ThreadsLayouts.label(item))
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(item === this.layout ? this.fg() : this.secondary())
            .padding({ top: 4, bottom: 4 })
            .onClick(() => {
              if (item !== this.layout) {
                this.layout = item;
                this.onLayoutPicked?.(ThreadsLayouts.key(item));
              }
            })
        }, (item: ThreadsLayout) => `${item}`)
        Blank()
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: 4 })
    }
    .width('100%')
  }

  /** One row, picked by what the line is. */
  @Builder
  private lineView(line: ListLine) {
    if (line.kind === 'day' || line.kind === 'group') {
      Text(line.title)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
        .padding({
          left: Tokens.spaceMd + line.depth * 12,
          right: Tokens.spaceMd,
          top: 10,
          bottom: 4
        })
        .onClick(() => {
          if (line.kind === 'group' && line.groupKey.length > 0) {
            this.toggleCollapsed(line.groupKey);
          }
        })
    } else if (line.kind === 'foot') {
      Text(line.title)
        .fontSize(Tokens.textBody)
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 14, bottom: 14 })
        .onClick(() => {
          this.onOpenTrash?.();
        })
    } else if (line.kind === 'more') {
      Text(`Show all (${line.hidden} more)`)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd + 12, right: Tokens.spaceMd, top: 8, bottom: 8 })
        .onClick(() => {
          this.revealed = this.revealed.concat([line.groupKey]);
        })
    } else if (line.thread !== undefined) {
      this.threadRow(line)
    }
  }

  @Builder
  private threadRow(line: ListLine) {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        Text(this.titleOf(line.thread))
          .fontSize(Tokens.textBody)
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitleOf(line.thread).length > 0) {
          Text(this.subtitleOf(line.thread))
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ left: line.depth * 12 })

      // The tail: the hour/day, or Working… when the chat is generating.
      Text(this.tailOf(line))
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .maxLines(1)

      Button(this.isFavoriteOf(line) ? '★' : '☆')
        .fontSize(18)
        .width(36)
        .height(36)
        .borderRadius(18)
        .fontColor(this.isFavoriteOf(line) ? '#d19a66' : this.secondary())
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          const t = this.findThread(this.idOf(line));
          if (t !== undefined) {
            this.onToggleFavorite?.(t);
          }
        })
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 10, bottom: 10 })
    .onClick(() => {
      this.onOpen?.(this.idOf(line));
    })
    .gesture(LongPressGesture().onAction(() => {
      const t = this.findThread(this.idOf(line));
      if (t !== undefined) {
        this.onThreadActions?.(t);
      }
    }))
  }

  /** The chat's id on a line (empty for a heading). */
  private idOf(line: ListLine): string {
    return line.thread !== undefined ? line.thread.id : '';
  }

  private isFavoriteOf(line: ListLine): boolean {
    return line.thread !== undefined && line.thread.isFavorited;
  }

  /** The Mac switcher: every paired host (ticked), then Add a Device. */
  private openSwitcher(): void {
    const sheets: SheetInfo[] = [];
    for (const p of this.pairings) {
      const active = p.id === this.activePairingId;
      sheets.push({
        title: `${active ? '✓ ' : ''}${p.title()}`,
        action: () => {
          if (!active) {
            this.onSwitchHost?.(p.id);
          }
        }
      });
    }
    sheets.push({
      title: 'Add a Device',
      action: () => {
        this.onAddDevice?.();
      }
    });
    this.getUIContext().showActionSheet({
      title: 'Computers',
      message: this.pairings.length > 0 ? 'Choose the computer to drive' : 'No computer paired yet',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** "Sort Chats" for the layout on screen. */
  private openSortMenu(): void {
    const sheets: SheetInfo[] = [];
    if (this.layout === ThreadsLayout.Projects) {
      for (const s of ChatListSorts.options(ThreadsLayout.Projects, true)) {
        const on = s === this.projectsSort;
        sheets.push({
          title: `${on ? '✓ ' : ''}${ChatListSorts.label(s)}`,
          action: () => {
            this.pickProjectsSort(s);
          }
        });
      }
    } else {
      for (const s of ChatListSorts.options(ThreadsLayout.Gtd, true)) {
        const on = s === this.gtdSort;
        sheets.push({
          title: `${on ? '✓ ' : ''}${ChatListSorts.label(s)}`,
          action: () => {
            this.gtdSort = s;
            this.onGtdSortPicked?.(ChatListSorts.raw(s));
          }
        });
      }
    }
    this.getUIContext().showActionSheet({
      title: 'Sort Chats',
      message: 'Choose how chats in this layout sort',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** Picking a Projects sort, as both clients apply it. */
  private pickProjectsSort(sort: ChatListSort): void {
    this.projectsSort = sort;
    if (sort === ChatListSort.Manual) {
      if (this.projectThreadSort !== 'manual') {
        this.onMacSortPicked?.('manual');
      }
      return;
    }
    this.onProjectsSortPicked?.(ChatListSorts.raw(sort));
    if (this.projectThreadSort === 'manual') {
      this.onMacSortPicked?.('recent');
    }
  }

  private toggleCollapsed(key: string): void {
    const next: string[] = [];
    let removed = false;
    for (const id of this.collapsed) {
      if (id === key) {
        removed = true;
      } else {
        next.push(id);
      }
    }
    if (!removed) {
      next.push(key);
    }
    this.collapsed = next;
    this.onCollapsedChanged?.(next);
  }

  private isCollapsed(key: string): boolean {
    return this.collapsed.indexOf(key) >= 0;
  }

  private isRevealed(key: string): boolean {
    return this.revealed.indexOf(key) >= 0;
  }

  /** The chats the list shows: search results, or the active ones. */
  private shownThreads(): ThreadSummary[] {
    const q = this.query.trim();
    if (q.length > 0) {
      const out: ThreadSummary[] = [];
      for (const t of this.searchResults) {
        if (this.showArchivedOnly ? t.isArchived() : !t.isArchived()) {
          out.push(t);
        }
      }
      return out;
    }
    if (this.showArchivedOnly) {
      return this.threads;
    }
    const out: ThreadSummary[] = [];
    for (const t of this.threads) {
      if (!t.isArchived()) {
        out.push(t);
      }
    }
    return out;
  }

  /**
   * Every line the list draws, for the current layout: Recents by day,
   * Projects by project card, GTD by section, then "Recently Deleted".
   */
  private lines(): ListLine[] {
    const threads = this.shownThreads();
    const rows: GroupableThread[] = [];
    for (const t of threads) {
      rows.push(ThreadListView.groupable(t));
    }
    const out: ListLine[] = [];
    if (this.layout === ThreadsLayout.Gtd) {
      this.gtdLines(rows, out);
    } else if (this.layout === ThreadsLayout.Projects) {
      this.projectLines(rows, out);
    } else {
      this.dayLines(rows, out);
    }
    if (this.query.trim().length === 0) {
      const trash = new ListLine();
      trash.kind = 'foot';
      trash.key = '#trash';
      trash.title = 'Recently Deleted';
      out.push(trash);
    }
    return out;
  }

  /** Recents: chats grouped by calendar day, newest day first. */
  private dayLines(rows: GroupableThread[], out: ListLine[]): void {
    const newestFirst = rows.slice().sort((a: GroupableThread, b: GroupableThread) =>
      ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
    const nested = ThreadGrouping.nested(newestFirst);
    const dayRows: DayRow[] = [];
    for (const n of nested) {
      const ms = ChatDays.isoToMs(n.thread.updatedAt);
      const row = DayRow.chat(n.thread.id, ms !== undefined ? ms : 0, n.depth);
      dayRows.push(row);
    }
    const now = Date.now();
    for (const day of ChatDays.days(dayRows)) {
      const head = new ListLine();
      head.kind = 'day';
      head.key = `#d${day.start}`;
      head.title = this.dayTitle(day.start, now);
      out.push(head);
      for (const r of day.rows) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = r.id;
        line.time = r.time;
        line.depth = r.depth;
        for (const t of rows) {
          if (t.id === r.id) {
            line.thread = t;
            break;
          }
        }
        if (line.thread !== undefined) {
          out.push(line);
        }
      }
    }
  }

  /** Projects: one card per project, "No project" last. */
  private projectLines(rows: GroupableThread[], out: ListLine[]): void {
    const refs = ThreadListView.refs(this.workspaces);
    const order = this.projectThreadOrder;
    const threadOrder = new Map<string, string[]>();
    for (const projectId of order.projectIds()) {
      threadOrder.set(projectId, order.idsFor(projectId));
    }
    const groups = ThreadGrouping.groups(rows, refs, this.projectOrder, threadOrder,
      this.projectThreadSort, this.projectsSort);
    for (const g of groups) {
      const key = g.id;
      const folded = this.isCollapsed(key);
      const head = new ListLine();
      head.kind = 'group';
      head.key = `#g${key}`;
      head.groupKey = key;
      head.title = folded ? `${g.title()}  (${g.threads.length} ▸)` : g.title();
      head.count = g.threads.length;
      head.isProject = g.isProject();
      out.push(head);
      if (folded) {
        continue;
      }
      const result = ThreadGrouping.folded(g.threads, this.isRevealed(key), this.openThreadId, ThreadGrouping.RECENT_LIMIT);
      const shownIds: string[] = [];
      for (const t of result.shown) {
        shownIds.push(t.id);
      }
      const nested = ThreadGrouping.nested(result.shown);
      for (const n of nested) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = `${key}|${n.thread.id}`;
        line.thread = n.thread;
        line.depth = n.depth;
        const ms = ChatDays.isoToMs(n.thread.updatedAt);
        line.time = ms !== undefined ? ms : 0;
        out.push(line);
      }
      if (result.hidden !== undefined && result.hidden > 0) {
        const more = new ListLine();
        more.kind = 'more';
        more.key = `#more${key}`;
        more.title = `Show all (${result.hidden} more)`;
        more.hidden = result.hidden;
        more.groupKey = key;
        out.push(more);
      }
    }
  }

  /** GTD: Favorites, each status holding a chat, then every label. */
  private gtdLines(rows: GroupableThread[], out: ListLine[]): void {
    const labels: ThreadLabelRef[] = [];
    for (const l of this.labels) {
      const ref = new ThreadLabelRef();
      ref.id = l.id;
      ref.name = l.name;
      ref.color = l.color;
      ref.sortOrder = l.sortOrder;
      labels.push(ref);
    }
    const sections = ThreadGrouping.gtdSections(rows, labels, this.gtdSort);
    for (const sec of sections) {
      const key = `gtd:${sec.id}`;
      const folded = this.isCollapsed(key);
      const head = new ListLine();
      head.kind = 'group';
      head.key = `#g${key}`;
      head.groupKey = key;
      head.title = folded ? `${sec.title}  (${sec.threads.length} ▸)` : sec.title;
      head.count = sec.threads.length;
      head.tint = sec.kind.color;
      out.push(head);
      if (folded) {
        continue;
      }
      const result = ThreadGrouping.folded(sec.threads, this.isRevealed(key), this.openThreadId, ThreadGrouping.GTD_LIMIT);
      const nested = ThreadGrouping.nested(result.shown);
      for (const n of nested) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = `${key}|${n.thread.id}`;
        line.thread = n.thread;
        line.depth = n.depth;
        const ms = ChatDays.isoToMs(n.thread.updatedAt);
        line.time = ms !== undefined ? ms : 0;
        out.push(line);
      }
      if (result.hidden !== undefined && result.hidden > 0) {
        const more = new ListLine();
        more.kind = 'more';
        more.key = `#more${key}`;
        more.title = `Show all (${result.hidden} more)`;
        more.hidden = result.hidden;
        more.groupKey = key;
        out.push(more);
      }
    }
  }

  private static groupable(t: ThreadSummary): GroupableThread {
    const g = new GroupableThread();
    g.id = t.id;
    g.workspaceId = t.workspaceId;
    g.isFavorited = t.isFavorited;
    g.isGenerating = t.isGenerating;
    g.updatedAt = t.updatedAt;
    g.createdAt = t.createdAt;
    g.gtdStatus = t.gtdStatus.length > 0 ? t.gtdStatus : 'inbox';
    g.labelIds = t.labelIds.slice();
    g.isFavoritePinned = t.isFavoritePinned;
    g.favoritePinnedOrder = t.favoritePinnedOrder;
    g.leadParentId = t.leadParentId;
    g.sidebarPinSlot = t.sidebarPinSlot;
    return g;
  }

  private static refs(workspaces: Workspace[]): WorkspaceRef[] {
    const out: WorkspaceRef[] = [];
    for (const w of workspaces) {
      const ref = new WorkspaceRef();
      ref.id = w.id;
      ref.name = w.name;
      ref.path = w.path;
      ref.parentWorkspaceId = w.parentWorkspaceId;
      out.push(ref);
    }
    return out;
  }

  private titleOf(row: GroupableThread | undefined): string {
    if (row === undefined) {
      return '';
    }
    const t = this.findThread(row.id);
    if (t === undefined) {
      return row.id;
    }
    const trimmed = t.title.trim();
    if (trimmed.length === 0 || trimmed === 'New Chat') {
      return 'New chat';
    }
    return trimmed;
  }

  private subtitleOf(row: GroupableThread | undefined): string {
    if (row === undefined) {
      return '';
    }
    const t = this.findThread(row.id);
    if (t === undefined) {
      return '';
    }
    if (t.isGenerating) {
      return 'Working…';
    }
    return '';
  }

  /** The row's tail: hour/day under a day list, the hour in a card. */
  private tailOf(line: ListLine): string {
    const t = line.thread;
    if (t === undefined) {
      return '';
    }
    if (t.isGenerating) {
      return 'Working…';
    }
    if (line.kind !== 'thread') {
      return '';
    }
    const ms = line.time > 0 ? line.time : ChatDays.isoToMs(t.updatedAt);
    if (ms === undefined) {
      return '';
    }
    // Only rows under a day heading get ChatDays.short: the day is the
    // heading in Recents; a card row says its hour (or day).
    return ChatDays.short(ms, Date.now());
  }

  private dayTitle(start: number, now: number): string {
    return ChatDays.title(start, now);
  }

  private findThread(id: string): ThreadSummary | undefined {
    for (const t of this.threads) {
      if (t.id === id) {
        return t;
      }
    }
    for (const t of this.searchResults) {
      if (t.id === id) {
        return t;
      }
    }
    return undefined;
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
