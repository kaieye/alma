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
  NestedThread,
  ThreadLabelRef
} from '../../core/threads/ThreadGrouping';
import { ChatDays, DayRow } from '../../core/threads/ChatDays';
import { ChatListSort, ChatListSorts, ThreadsLayout, ThreadsLayouts } from '../../core/threads/ChatSort';
import { Palette, Tokens } from '../../design/Tokens';
import { common } from '@kit.AbilityKit';
import { systemDark } from '../settings/SettingsTheme';
import { BotRoom, PersonalBot } from '../../core/personal/PersonalModels';
import { ThreadHomeBots, ThreadHomeFace } from '../../core/threads/ThreadHomeBots';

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
  /** The group a "Show all" row reveals. */
  groupKey: string = '';
  /** Indent under a label, at a Lead's depth. */
  depth: number = 0;
  /** Milliseconds since the epoch, for grouped row timestamps. */
  time: number = 0;
}

/**
 * The thread list: Recents (chats by day), Projects (a card per project) and
 * GTD (Favorites, statuses, labels), with the layout switch and sort at the
 * top.
 *
 * Behaviour reference: `ios-native/Alma/Threads/ThreadsView.swift`,
 * `android-native/.../threads/ThreadsView.kt`, `ChatDays.kt`, `ChatSort.kt`,
 * `ComputerSwitcher.kt`, `ChatLines.kt`.
 */
@Component
export struct ThreadListView {
  /** The host's threads, as loaded (active and archived both). */
  @Prop threads: ThreadSummary[] = [];
  /** The header's Archived toggle: when on, `threads` holds archived rows. */
  showArchivedOnly: boolean = false;
  @Prop workspaces: Workspace[] = [];
  @Prop labels: ThreadLabel[] = [];
  /** Search results while a query is active. */
  @Prop searchResults: ThreadSummary[] = [];
  @Prop searching: boolean = false;
  @Prop @Watch('queryChanged') searchQuery: string = '';
  /** The open chat's id, so its row stays visible past a fold. */
  @Prop openThreadId: string | undefined = undefined;
  @Prop themeMode: string = 'system';
  @Prop compactTitles: boolean = false;
  @Prop language: string = 'en';
  @Prop bots: PersonalBot[] = [];
  @Prop rooms: BotRoom[] = [];
  @Prop showBots: boolean = true;
  @Prop personalFace: boolean = false;
  @Prop personalThreadId: string = '';
  @Prop personalSelected: boolean = false;
  /** The host's `ui.projectThreadSort` ("recent" | "manual"). */
  @Prop projectThreadSort: string = 'recent';
  /** The host's `ui.projectThreadOrder`. */
  @Prop projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  /** The host's `ui.projectSidebarOrder`. */
  @Prop projectOrder: string[] = [];
  /** This phone's override, absent while it follows the computer's order. */
  @Prop phoneProjectOrder: string[] | undefined = undefined;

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
  onProjectOrderPicked: ((ids: string[] | undefined) => void) | undefined = undefined;
  onCollapsedChanged: ((ids: string[]) => void) | undefined = undefined;
  onOpenTrash: (() => void) | undefined = undefined;
  onOpenArchived: (() => void) | undefined = undefined;
  onOpenSessions: (() => void) | undefined = undefined;
  onFace: ((face: ThreadHomeFace) => void) | undefined = undefined;

  @State private layout: ThreadsLayout = ThreadsLayout.Recents;
  @State private projectsSort: ChatListSort = ChatListSort.Pinned;
  @State private gtdSort: ChatListSort = ChatListSort.Recent;
  @State private collapsed: string[] = [];
  /** Groups given "Show all" for this look at the list. */
  @State private revealed: string[] = [];
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.layout = ThreadsLayouts.of(this.initialLayout);
    this.projectsSort = ChatListSorts.projects(this.initialProjectsSort, this.projectThreadSort);
    this.gtdSort = ChatListSorts.gtd(this.initialGtdSort);
    this.collapsed = this.initialCollapsed.slice();
  }

  queryChanged(): void {
    this.scroller.scrollToIndex(0, false);
  }

  build() {
    Column() {
      List({ scroller: this.scroller }) {
        if (!this.showArchivedOnly && !this.isSearching() &&
          (this.personalFace || (this.showBots && ThreadHomeBots.listed(this.bots)))) {
          ListItem() {
            this.faces()
          }
        }
        ListItemGroup({ header: this.layoutTitles() }) {
          ForEach(this.lines(), (line: ListLine) => {
            ListItem() {
              this.lineView(line)
            }
          }, (line: ListLine) => `${this.layout}|${line.key}`)
        }
      }
      .sticky(StickyStyle.Header)
      .scrollBar(BarState.Off)
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** The bot and room faces scroll sideways above the layout titles. */
  @Builder
  private faces() {
    Scroll() {
      Row() {
        ForEach(this.faceItems(), (face: ThreadHomeFace) => {
          Column({ space: 4 }) {
            Text(face.mark)
              .width(46)
              .height(46)
              .borderRadius(23)
              .fontSize(21)
              .fontWeight(FontWeight.Medium)
              .textAlign(TextAlign.Center)
              .fontColor(this.fg())
              .backgroundColor(face.color || (this.dark() ? Palette.borderDark : Palette.border))
            Text(face.name)
              .width('100%')
              .fontSize(11.5)
              .fontColor(this.faceSelected(face) ? this.fg() : this.secondary())
              .fontWeight(this.faceSelected(face) ? FontWeight.Medium : FontWeight.Normal)
              .maxLines(1)
              .textAlign(TextAlign.Center)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width(66)
          .accessibilityGroup(true)
          .accessibilityText(this.faceSelected(face) ? `${face.name}, selected` : face.name)
          .onClick(() => this.onFace?.(face))
        }, (face: ThreadHomeFace) => face.key)
      }
      .padding({ left: 10, right: 12, bottom: 8 })
    }
    .width('100%')
    .height(76)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
  }

  private isSearching(): boolean {
    return this.searchQuery.trim().length > 0;
  }

  private faceItems(): ThreadHomeFace[] {
    const activity = new Map<string, number>();
    for (const thread of this.threads) {
      const time = ChatDays.isoToMs(thread.updatedAt);
      if (time !== undefined) {
        activity.set(thread.id, time);
      }
    }
    return ThreadHomeBots.faces(this.bots, this.rooms, activity, this.personalFace,
      this.showBots && ThreadHomeBots.listed(this.bots));
  }

  private faceSelected(face: ThreadHomeFace): boolean {
    return face.personal ? this.personalSelected : face.threadId.length > 0 && face.threadId === this.openThreadId;
  }

  @Builder
  private layoutTitles() {
    if (!this.showArchivedOnly) {
      Row({ space: 12 }) {
        ForEach(ThreadsLayouts.all(), (item: ThreadsLayout) => {
          Text(ThreadsLayouts.label(item))
            .fontSize(this.compactTitles ? 19 : 23)
            .fontWeight(FontWeight.Bold)
            .fontColor(item === this.layout ? this.fg() : this.secondary())
            .padding({ top: 8, bottom: 8 })
            .accessibilityText(item === this.layout ? `${ThreadsLayouts.label(item)}, selected` : ThreadsLayouts.label(item))
            .onClick(() => {
              if (item !== this.layout) {
                this.layout = item;
                this.scroller.scrollToIndex(0, false);
                this.onLayoutPicked?.(ThreadsLayouts.key(item));
              }
            })
        }, (item: ThreadsLayout) => `${item}`)
        Blank()
        if (this.layout !== ThreadsLayout.Recents) {
          Button('Sort')
            .fontSize(Tokens.textCaption)
            .height(32)
            .padding({ left: 5, right: 5 })
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => this.openSortMenu())
        }
      }
      .width('100%')
      .padding({ left: 20, right: 12, bottom: 4 })
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    }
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
    } else if (line.kind === 'foot' || line.kind === 'empty') {
      Text(line.title)
        .fontSize(Tokens.textBody)
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 14, bottom: 14 })
        .onClick(() => {
          if (line.key === '#archive') {
            this.onOpenArchived?.();
          } else if (line.key === '#trash') {
            this.onOpenTrash?.();
          } else if (line.key === '#sessions') {
            this.onOpenSessions?.();
          }
        })
    } else if (line.kind === 'more') {
      Text(line.title)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd + 12, right: Tokens.spaceMd, top: 8, bottom: 8 })
        .onClick(() => {
          this.revealed = this.isRevealed(line.groupKey)
            ? this.revealed.filter((key: string) => key !== line.groupKey)
            : this.revealed.concat([line.groupKey]);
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
        .width(40)
        .height(40)
        .padding(0)
        .borderRadius(20)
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
    .padding({ left: 20, right: Tokens.spaceSm, top: 2, bottom: 2 })
    .backgroundColor(this.idOf(line) === this.openThreadId
      ? (this.dark() ? Palette.borderDark : Palette.border) : Color.Transparent)
    .accessibilityDescription(this.idOf(line) === this.openThreadId ? 'Selected' : '')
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
      if (this.projectIds().length > 1) {
        sheets.push({
          title: this.zh() ? '排列项目…' : 'Reorder Projects…',
          action: () => { this.openProjectOrderMenu(); }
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

  /** Project sidebar order is device-local, like iOS and Android's sheet. */
  private openProjectOrderMenu(): void {
    const ids = this.projectIds();
    const sheets: SheetInfo[] = [];
    for (let index = 0; index < ids.length; index++) {
      const id = ids[index];
      const name = this.projectName(id);
      if (index > 0) {
        sheets.push({
          title: this.zh() ? `上移 ${name}` : `Move ${name} up`,
          action: () => { this.moveProject(ids, index, -1); }
        });
      }
      if (index + 1 < ids.length) {
        sheets.push({
          title: this.zh() ? `下移 ${name}` : `Move ${name} down`,
          action: () => { this.moveProject(ids, index, 1); }
        });
      }
    }
    if (this.phoneProjectOrder !== undefined) {
      sheets.push({
        title: this.zh() ? '恢复电脑顺序' : 'Restore Computer Order',
        action: () => { this.onProjectOrderPicked?.(undefined); }
      });
    }
    this.getUIContext().showActionSheet({
      title: this.zh() ? '项目顺序' : 'Projects',
      message: this.phoneProjectOrder === undefined
        ? (this.zh() ? '当前跟随电脑顺序。调整后仅影响此设备。' : 'Following your computer. Changes apply to this device only.')
        : (this.zh() ? '此设备使用自己的项目顺序。' : 'This device keeps its own project order.'),
      autoCancel: true,
      confirm: { value: this.zh() ? '取消' : 'Cancel', action: () => {} },
      sheets: sheets
    });
  }

  private projectIds(): string[] {
    const ids: string[] = [];
    for (const workspace of this.workspaces) {
      if ((workspace.parentWorkspaceId === undefined || workspace.parentWorkspaceId.length === 0) && !workspace.isTemporary) {
        ids.push(workspace.id);
      }
    }
    const rank = new Map<string, number>();
    for (let index = 0; index < this.projectOrder.length; index++) {
      rank.set(this.projectOrder[index], index);
    }
    ids.sort((left: string, right: string) => {
      const leftRank = rank.get(left);
      const rightRank = rank.get(right);
      if (leftRank !== undefined && rightRank !== undefined) { return leftRank - rightRank; }
      if (leftRank !== undefined) { return -1; }
      if (rightRank !== undefined) { return 1; }
      return this.projectName(left).toLowerCase().localeCompare(this.projectName(right).toLowerCase());
    });
    return ids;
  }

  private projectName(id: string): string {
    const workspace = this.workspaces.find((item: Workspace) => item.id === id);
    return workspace?.displayName() ?? id;
  }

  private moveProject(ids: string[], index: number, delta: number): void {
    const target = index + delta;
    if (target < 0 || target >= ids.length) { return; }
    const moved = ids.slice();
    const current = moved[index];
    moved[index] = moved[target];
    moved[target] = current;
    this.onProjectOrderPicked?.(moved);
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
    return !this.isSearching() && this.collapsed.indexOf(key) >= 0;
  }

  private isRevealed(key: string): boolean {
    return this.isSearching() || this.revealed.indexOf(key) >= 0;
  }

  /** Search also finds archived chats and chats normally reached from faces. */
  private shownThreads(): ThreadSummary[] {
    const search = this.isSearching();
    const rows = search ? this.searchResults : this.threads;
    if (this.showArchivedOnly) {
      return rows.filter((t: ThreadSummary) => t.isArchived());
    }
    if (search) {
      return rows;
    }
    const cards = ThreadHomeBots.cardIds(this.bots, this.rooms);
    return rows.filter((t: ThreadSummary) => (this.layout === ThreadsLayout.Gtd || !t.isArchived())
      && (!this.personalFace || t.id !== this.personalThreadId) && !cards.has(t.id) && !this.isTuckedSession(t));
  }

  private isTuckedSession(thread: ThreadSummary): boolean {
    return thread.isBackgroundRun && !thread.isFavorited && thread.sidebarPinSlot === undefined;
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
    if (rows.length === 0) {
      const empty = new ListLine();
      empty.kind = 'empty';
      empty.key = '#empty';
      empty.title = this.isSearching() ? (this.searching ? 'Searching…' : 'No matching chats.') :
        (this.showArchivedOnly ? 'No archived chats.' : 'No conversations yet.');
      out.push(empty);
    } else if (this.showArchivedOnly) {
      this.dayLines(rows, out);
    } else if (this.layout === ThreadsLayout.Gtd) {
      this.gtdLines(rows, out);
    } else if (this.layout === ThreadsLayout.Projects) {
      this.projectLines(rows, out);
    } else {
      this.dayLines(rows, out);
    }
    if (!this.showArchivedOnly && !this.isSearching()) {
      const archived = this.threads.filter((t: ThreadSummary) => t.isArchived()).length;
      if (archived > 0) {
        const link = new ListLine();
        link.kind = 'foot';
        link.key = '#archive';
        link.title = `Archived (${archived})`;
        out.push(link);
      }
      const sessions = this.threads.filter((thread: ThreadSummary) => this.isTuckedSession(thread)).length;
      if (sessions > 0) {
        const link = new ListLine();
        link.kind = 'foot';
        link.key = '#sessions';
        link.title = `${this.language.toLowerCase().startsWith('zh') ? '后台会话' : 'Background sessions'} (${sessions})`;
        out.push(link);
      }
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
    const byId = new Map<string, GroupableThread>();
    for (const row of rows) {
      byId.set(row.id, row);
    }
    const newestFirst = rows.slice().sort((a: GroupableThread, b: GroupableThread) =>
      ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
    const nested = ThreadGrouping.nested(newestFirst);
    const dayRows: DayRow[] = [];
    for (const n of nested) {
      const ms = ChatDays.isoToMs(n.thread.updatedAt) ?? ChatDays.isoToMs(n.thread.createdAt);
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
        line.thread = byId.get(r.id);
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
    if (!groups.some((g: ThreadGroup) => g.isProject())) {
      this.dayLines(rows, out);
      return;
    }
    for (const g of groups) {
      const key = g.id;
      const folded = this.isCollapsed(key) && !g.threads.some((t: GroupableThread) => t.id === this.openThreadId);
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
      this.appendGroup(g.threads, key, ThreadGrouping.RECENT_LIMIT, out);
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
      const folded = this.isCollapsed(key) && !sec.threads.some((t: GroupableThread) => t.id === this.openThreadId);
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
      this.appendGroup(sec.threads, key, ThreadGrouping.GTD_LIMIT, out);
    }
  }

  private appendGroup(rows: GroupableThread[], key: string, limit: number, out: ListLine[]): void {
    const nested = ThreadGrouping.nested(rows);
    const revealed = this.isRevealed(key);
    const result = ThreadGrouping.folded(nested.map((n: NestedThread) => n.thread), revealed, this.openThreadId, limit);
    const shown = new Set<string>(result.shown.map((thread: GroupableThread) => thread.id));
    for (const n of nested) {
      if (shown.has(n.thread.id)) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = `${key}|${n.thread.id}`;
        line.groupKey = key;
        line.thread = n.thread;
        line.depth = n.depth;
        line.time = ChatDays.isoToMs(n.thread.updatedAt) ?? 0;
        out.push(line);
      }
    }
    if (!this.isSearching() && result.hidden !== undefined && result.hidden > 0) {
      const more = new ListLine();
      more.kind = 'more';
      more.key = `#more${key}`;
      more.title = revealed ? 'Show less' : `Show all (${result.hidden} more)`;
      more.groupKey = key;
      out.push(more);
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

  /** The row's tail: hour/day under a day list, the hour in a card. */
  private tailOf(line: ListLine): string {
    const t = line.thread;
    if (t === undefined) {
      return '';
    }
    if (t.isGenerating) {
      return 'Working…';
    }
    if (this.isSearching()) {
      return ThreadGrouping.project(t, ThreadListView.refs(this.workspaces))?.displayName() ?? '';
    }
    if (line.groupKey.length === 0) {
      return '';
    }
    const ms = line.time > 0 ? line.time : ChatDays.isoToMs(t.updatedAt);
    if (ms === undefined) {
      return '';
    }
    return ChatDays.short(ms, Date.now(), undefined, this.language);
  }

  private dayTitle(start: number, now: number): string {
    return ChatDays.title(start, now, undefined, this.language);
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

  private zh(): boolean {
    return this.language.toLowerCase().startsWith('zh');
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context as common.Context | undefined));
  }
}
@Component
export struct BackgroundSessionsView {
  threads: ThreadSummary[] = [];
  workspaces: Workspace[] = [];
  themeMode: string = 'system';
  language: string = 'en';
  onClose: (() => void) | undefined = undefined;
  onOpen: ((thread: ThreadSummary) => void) | undefined = undefined;
  onThreadActions: ((thread: ThreadSummary) => void) | undefined = undefined;
  onToggleFavorite: ((thread: ThreadSummary) => void) | undefined = undefined;

  @State private query: string = '';

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹').fontSize(22).width(36).height(36).borderRadius(18)
          .fontColor(this.fg()).backgroundColor(Color.Transparent).onClick(() => { this.onClose?.(); })
        Text(this.zh() ? '后台会话' : 'Background Sessions').fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      TextInput({ placeholder: this.zh() ? '搜索' : 'Search', text: this.query })
        .width('100%').height(42).borderRadius(11).fontSize(Tokens.textBody)
        .fontColor(this.fg()).backgroundColor(this.surface())
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        .onChange((value: string) => { this.query = value; })

      if (this.filtered().length === 0) {
        Column({ space: Tokens.spaceSm }) {
          Text(this.query.trim().length > 0 ? (this.zh() ? '没有搜索结果' : 'No results')
            : (this.zh() ? '没有后台会话' : 'No background sessions'))
            .fontSize(Tokens.textBody).fontColor(this.secondary())
          if (this.query.trim().length === 0) {
            Text(this.zh() ? '为后台任务启动的聊天会显示在这里。' : 'Chats Alma starts for background tasks show up here.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        List() {
          ForEach(this.filtered(), (thread: ThreadSummary) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                Column({ space: 3 }) {
                  Text(thread.title.trim().length > 0 ? thread.title : (this.zh() ? '新聊天' : 'New Chat'))
                    .fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(thread.isGenerating ? (this.zh() ? '正在工作…' : 'Working…') : this.projectName(thread))
                    .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button('☆').fontSize(20).width(36).height(36).borderRadius(18)
                  .fontColor(this.secondary()).backgroundColor(Color.Transparent)
                  .onClick(() => { this.onToggleFavorite?.(thread); })
              }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 9, bottom: 9 })
                .onClick(() => { this.onOpen?.(thread); })
                .gesture(LongPressGesture().onAction(() => { this.onThreadActions?.(thread); }))
            }
          }, (thread: ThreadSummary) => thread.id)
          ListItem() {
            Text(this.zh() ? 'Alma 为后台任务和 herdr 跟进启动的聊天会显示在这里。收藏后会保留在主列表中。'
              : 'Chats Alma started for background tasks and herdr follow-ups. Favorite one to keep it on the main list.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceMd })
          }
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }
    }.width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private filtered(): ThreadSummary[] {
    const query = this.query.trim().toLowerCase();
    return this.threads.filter((thread: ThreadSummary) => thread.isBackgroundRun && !thread.isFavorited && thread.sidebarPinSlot === undefined)
      .filter((thread: ThreadSummary) => query.length === 0 || thread.title.toLowerCase().includes(query)
        || this.projectName(thread).toLowerCase().includes(query))
      .sort((a: ThreadSummary, b: ThreadSummary) => (Date.parse(b.updatedAt) || 0) - (Date.parse(a.updatedAt) || 0));
  }

  private projectName(thread: ThreadSummary): string {
    if (thread.workspaceId === undefined) { return ''; }
    const workspace = this.workspaces.find((item: Workspace) => item.id === thread.workspaceId);
    return workspace !== undefined ? workspace.displayName() : '';
  }

  private zh(): boolean { return this.language.toLowerCase().startsWith('zh'); }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context as common.Context | undefined));
  }
  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark() ? Palette.pillDark : Palette.pill; }
}
