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
  ThreadLabelRef,
  ProjectChatFilter
} from '../../core/threads/ThreadGrouping';
import { ChatDays, DayRow } from '../../core/threads/ChatDays';
import { ChatListSort, ChatListSorts, ThreadsLayout, ThreadsLayouts } from '../../core/threads/ChatSort';
import { ListPlaces, ListPlace } from '../../core/threads/ListPlaces';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton, scaledFont } from '../../design/Controls';
import { common } from '@kit.AbilityKit';
import { systemDark } from '../settings/SettingsTheme';
import { BotRoom, BotRoomMember, PersonalBot } from '../../core/personal/PersonalModels';
import { BotsClient } from '../../core/networking/BotsClient';
import { BotAvatarView } from '../personal/BotAvatarView';
import { ThreadHomeBots, ThreadHomeFace } from '../../core/threads/ThreadHomeBots';

/**
 * One line of the list as it stands: a day heading, a project or GTD
 * section heading, a chat row, or "Show all".
 */
export class ListLine {
  /** 'day' | 'pinned' | 'group' | 'thread' | 'more' | 'note' | 'filter-empty' */
  kind: string = '';
  key: string = '';
  title: string = '';
  /** The chat's row, or undefined for a heading. */
  thread: GroupableThread | undefined = undefined;
  /** A thread group heading's count / a section's count. */
  count: number = 0;
  /** A GTD label's colour (empty otherwise). */
  tint: string = '';
  /** Whether the visible project / GTD group is folded. */
  collapsed: boolean = false;
  /** A project heading (not "No project", not a GTD section). */
  isProject: boolean = false;
  /** The selected project-filter bits for a project heading. */
  filterMask: number = 0;
  /** The group a "Show all" row reveals. */
  groupKey: string = '';
  /** Indent under a label, at a Lead's depth. */
  depth: number = 0;
  /** Number of immediate Lead child chats, for its fold control. */
  kids: number = 0;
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
  @Prop @Watch('threadsChanged') threads: ThreadSummary[] = [];
  /** The header's Archived toggle: when on, `threads` holds archived rows. */
  @Prop @Watch('listScopeChanged') showArchivedOnly: boolean = false;
  /** Whether the list shows chats Alma started for background work. */
  @Prop @Watch('listScopeChanged') showBackgroundOnly: boolean = false;
  @Prop workspaces: Workspace[] = [];
  @Prop labels: ThreadLabel[] = [];
  /** Search results while a query is active. */
  @Prop searchResults: ThreadSummary[] = [];
  @Prop searching: boolean = false;
  @Prop @Watch('queryChanged') searchQuery: string = '';
  /** The open chat's id, so its row stays visible past a fold. */
  @Prop openThreadId: string | undefined = undefined;
  /** Host default for folding Lead child chats under their parent. */
  @Prop foldLeadThreads: boolean = false;
  /** Per-project filter bits encoded as `ProjectChatFilter`'s shared JSON map. */
  @Prop @Watch('projectFiltersChanged') projectFiltersRaw: string = '';
  /** Current pending question / approval thread ids. */
  @Prop @Watch('waitingIdsChanged') waitingThreadIds: string[] = [];
  /** Current unread reply thread ids, after the shell's suppression rules. */
  @Prop @Watch('unreadIdsChanged') unreadThreadIds: string[] = [];
  /** Lead ids used by the phones' effective GTD status. */
  @Prop @Watch('gtdActivityChanged') activeLeadThreadIds: string[] = [];
  /** Subagent work ids used by the phones' effective GTD status. */
  @Prop @Watch('gtdActivityChanged') subagentWorkingThreadIds: string[] = [];
  /** Chats whose rows should say Working and suppress unread marks. */
  @Prop @Watch('gtdActivityChanged') workingThreadIds: string[] = [];
  @Prop themeMode: string = 'system';
  @Prop compactTitles: boolean = false;
  @Prop language: string = 'en';
  @Prop bots: PersonalBot[] = [];
  @Prop rooms: BotRoom[] = [];
  /** The host has a person-arranged order for the enabled bots. */
  @Prop botsArranged: boolean = false;
  /** Plain property: ArkUI @Prop would deep-copy the client's methods. */
  botsClient: BotsClient | undefined = undefined;
  @Prop showBots: boolean = true;
  @Prop @Watch('hiddenFeaturesChanged') hiddenFeatures: string[] = [];
  @Prop personalFace: boolean = false;
  @Prop personalThreadId: string = '';
  @Prop personalSelected: boolean = false;
  /** The host's `ui.projectThreadSort` ("recent" | "manual"). */
  @Prop projectThreadSort: string = 'recent';
  /** The host's `ui.projectThreadOrder`. */
  @Prop projectThreadOrder: ProjectThreadOrder = new ProjectThreadOrder();
  /** The host's `ui.projectSidebarOrder`. */
  @Prop projectOrder: string[] = [];

  /** Persisted choices, loaded before the first frame (ListPrefs). */
  initialLayout: string = 'recents';
  initialProjectsSort: string = '';
  initialGtdSort: string = '';
  initialCollapsed: string[] = [];

  // Actions the shell supplies.
  onOpen: ((id: string) => void) | undefined = undefined;
  /** Save one project's visible rows after the user drags them into order. */
  onProjectOrderChanged: ((projectId: string, visibleIds: string[]) => void) | undefined = undefined;
  onToggleFavorite: ((thread: ThreadSummary) => void) | undefined = undefined;
  /** Batch favorite toggle; `favorite` is the target state for every selected chat. */
  onFavoritePicked: ((ids: string[], favorite: boolean) => void) | undefined = undefined;
  onArchivePicked: ((ids: string[]) => void) | undefined = undefined;
  /** Request that one archived chat be returned to the active list. */
  onUnarchive: ((threadId: string) => void) | undefined = undefined;
  onDeletePicked: ((ids: string[]) => void) | undefined = undefined;
  /** Long press: the shell's action sheet (rename, archive, delete, status...). */
  onThreadActions: ((thread: ThreadSummary) => void) | undefined = undefined;
  /** Mark this chat read on this device and the paired computer. */
  onMarkRead: ((threadId: string) => void) | undefined = undefined;
  /** Save a changed project-filter JSON map. */
  onProjectFiltersChanged: ((raw: string) => void) | undefined = undefined;
  /** Persist one choice (`threads.layout`, `threads.sort.*`, collapsed ids). */
  onLayoutPicked: ((key: string) => void) | undefined = undefined;
  onProjectsSortPicked: ((raw: string) => void) | undefined = undefined;
  onGtdSortPicked: ((raw: string) => void) | undefined = undefined;
  onMacSortPicked: ((mode: string) => void) | undefined = undefined;
  onCollapsedChanged: ((ids: string[]) => void) | undefined = undefined;
  /** Opens this phone's project order page (`ProjectOrderView`). */
  onReorderProjects: (() => void) | undefined = undefined;
  onOpenTrash: (() => void) | undefined = undefined;
  onOpenArchived: (() => void) | undefined = undefined;
  onOpenBackgroundSessions: (() => void) | undefined = undefined;
  onFace: ((face: ThreadHomeFace) => void) | undefined = undefined;
  onStartSearch: (() => void) | undefined = undefined;
  onNewBot: (() => void) | undefined = undefined;
  onManageBots: (() => void) | undefined = undefined;

  @State private layout: ThreadsLayout = ThreadsLayout.Recents;
  @State private projectsSort: ChatListSort = ChatListSort.Pinned;
  @State private gtdSort: ChatListSort = ChatListSort.Recent;
  @State private collapsed: string[] = [];
  /** Multi-select mode is local to this list; mutations are carried by the shell. */
  @State private picking: boolean = false;
  @State private pickedIds: string[] = [];
  /** Groups given "Show all" for this look at the list. */
  @State private revealed: string[] = [];
  /** Per-Lead overrides of the host default, kept for this list visit. */
  @State private foldedLeads: string[] = [];
  @State private expandedLeads: string[] = [];
  @State private localProjectFiltersRaw: string = '';
  private scroller: Scroller = new Scroller();
  /** Where each layout was left, so a switch returns to that place. */
  private readonly places: ListPlaces = new ListPlaces();
  /** The first visible item's index, kept from `onScrollIndex`. */
  private visibleIndex: number = 0;
  private waitingIdSet: Set<string> = new Set<string>();
  private unreadIdSet: Set<string> = new Set<string>();
  private activeLeadIdSet: Set<string> = new Set<string>();
  private subagentWorkingIdSet: Set<string> = new Set<string>();
  private workingIdSet: Set<string> = new Set<string>();

  aboutToAppear(): void {
    this.layout = ThreadsLayouts.resolve(this.hiddenFeatures, ThreadsLayouts.of(this.initialLayout));
    this.projectsSort = ChatListSorts.projects(this.initialProjectsSort, this.projectThreadSort);
    this.gtdSort = ChatListSorts.gtd(this.initialGtdSort);
    this.collapsed = this.initialCollapsed.slice();
    this.localProjectFiltersRaw = this.projectFiltersRaw;
    this.waitingIdSet = new Set<string>(this.waitingThreadIds);
    this.unreadIdSet = new Set<string>(this.unreadThreadIds);
    this.gtdActivityChanged();
  }

  private shownLayouts(): ThreadsLayout[] {
    return ThreadsLayouts.shown(this.hiddenFeatures);
  }

  private hiddenFeaturesChanged(): void {
    const resolved = ThreadsLayouts.resolve(this.hiddenFeatures, this.layout);
    if (resolved === this.layout) return;
    this.layout = resolved;
    this.onLayoutPicked?.(ThreadsLayouts.key(resolved));
  }

  projectFiltersChanged(): void {
    this.localProjectFiltersRaw = this.projectFiltersRaw;
  }

  waitingIdsChanged(): void {
    this.waitingIdSet = new Set<string>(this.waitingThreadIds);
  }

  unreadIdsChanged(): void {
    this.unreadIdSet = new Set<string>(this.unreadThreadIds);
  }

  gtdActivityChanged(): void {
    this.activeLeadIdSet = new Set<string>(this.activeLeadThreadIds);
    this.subagentWorkingIdSet = new Set<string>(this.subagentWorkingThreadIds);
    this.workingIdSet = new Set<string>(this.workingThreadIds);
    for (const id of this.subagentWorkingThreadIds) {
      this.workingIdSet.add(id);
    }
  }

  threadsChanged(): void {
    if (!this.picking || this.pickedIds.length === 0) {
      return;
    }
    const available = new Set<string>();
    for (const thread of this.threads) {
      available.add(thread.id);
    }
    const next = this.pickedIds.filter((id: string) => available.has(id));
    if (next.length !== this.pickedIds.length) {
      this.pickedIds = next;
    }
  }

  listScopeChanged(): void {
    if (this.showArchivedOnly || this.showBackgroundOnly) {
      this.endPicking();
    }
  }

  queryChanged(): void {
    this.scroller.scrollToIndex(0, false);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      List({ scroller: this.scroller }) {
        if (!this.showArchivedOnly && !this.showBackgroundOnly && !this.isSearching() &&
          (this.personalFace || (this.showBots && ThreadHomeBots.listed(this.bots)))) {
          ListItem() {
            this.faces()
          }
        }
        // Keep the reorderable ForEach directly under List. ArkUI's list
        // reorder support does not bind reliably when ForEach is nested in a
        // ListItemGroup. The group remains just for its sticky layout header.
        ListItemGroup({ header: this.layoutTitles() }) {
        }
        ForEach(this.lines(), (line: ListLine) => {
          if (line.kind === 'thread' && !this.picking && !this.canDragProjectLine(line)) {
            ListItem() {
              this.lineView(line)
            }
            .swipeAction({
              start: { builder: () => { this.threadLeadingSwipe(line); } },
              end: { builder: () => { this.threadTrailingSwipe(line); } }
            })
          } else {
            ListItem() {
              this.lineView(line)
            }
          }
        }, (line: ListLine) => `${this.layout}|${line.key}`)
        .onMove((from: number, to: number) => this.moveProjectLine(from, to))
      }
      .sticky(StickyStyle.Header)
      .scrollBar(BarState.Off)
      .onDidScroll(() => {
        this.places.scrolled();
      })
      .onScrollIndex((start: number) => {
        this.visibleIndex = start;
      })
      .width('100%')
      .padding({ bottom: this.showArchivedOnly || this.showBackgroundOnly ? 8 : 92 })
      .layoutWeight(1)
      .backgroundColor(this.pageBackground())
      if (this.picking && !this.showArchivedOnly && !this.showBackgroundOnly) {
        this.pickBar()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(this.pageBackground())
  }

  /** Alma, bots and rooms sit above the three list layouts. */
  @Builder
  private faces() {
    Scroll() {
      Row() {
        ForEach(this.faceItems(), (face: ThreadHomeFace) => {
          Column({ space: 5 }) {
            Stack({ alignContent: Alignment.Center }) {
              if (face.bot !== undefined) {
                BotAvatarView({
                  avatar: face.bot.avatar,
                  name: face.name,
                  color: face.bot.color,
                  diameter: 46,
                  dark: this.dark(),
                  client: this.botsClient,
                  fallbackBg: this.dark() ? Palette.borderDark : Palette.border,
                  ink: this.fg(),
                  secondaryInk: this.secondary()
                })
              } else if (face.room !== undefined) {
                this.roomFace(face.room)
              } else {
                Circle().width(46).height(46)
                  .fill(this.dark() ? '#313138' : '#efeff2')
                Image($r('app.media.app_icon_display')).width(46).height(46).borderRadius(23).objectFit(ImageFit.Cover).blendMode(BlendMode.MODULATE).clip(true)
              }
              if (this.faceMark(face) !== '') {
                Stack() {
                  Circle({ width: 16, height: 16 }).fill(this.pageBackground())
                  Circle({ width: 11, height: 11 }).fill(this.faceMarkColor(face))
                }.width(16).height(16).offset({ x: 18, y: -18 }) // 50x48 face: place the 16-point mark at top-end with a (1, -2) offset.
              }
            }
            .width(50)
            .height(48)
            Text(face.name)
              .width(66).padding({ left: 3, right: 3 })
              .fontSize(scaledFont(11.5))
              .fontColor(this.faceStrong(face) ? this.fg() : this.secondary())
              .fontWeight(this.faceStrong(face) ? FontWeight.Medium : FontWeight.Normal)
              .maxLines(1)
              .textAlign(TextAlign.Center)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width(66)
          .constraintSize({ minHeight: 76 })
          .accessibilityGroup(true)
          .accessibilityText(this.faceAccessibility(face))
          .onClick(() => this.onFace?.(face))
        }, (face: ThreadHomeFace) => face.key)
        if (this.showBots) {
          Column({ space: 5 }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle().width(46).height(46)
                .fill(Color.Transparent)
                .border({ width: 1, color: this.dark() ? Palette.borderDark : Palette.border })
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(17)
                .fontColor([this.secondary()])
            }
            .width(50)
            .height(48)
            Text(this.isChinese() ? '新建' : 'New')
              .width(66).padding({ left: 3, right: 3 })
              .fontSize(scaledFont(11.5))
              .fontColor(this.secondary())
              .maxLines(1)
              .textAlign(TextAlign.Center)
          }
          .width(66)
          .constraintSize({ minHeight: 76 })
          .accessibilityGroup(true)
          .accessibilityText(this.isChinese() ? '新建机器人或房间' : 'New Bot or Room')
          .bindMenu(this.faceAddMenu)
        }
      }
      .padding({ left: 10, right: 12, top: 10, bottom: 8 })
    }
    .width('100%')
    .constraintSize({ minHeight: 94 })
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
  }

  @Builder
  private roomFace(room: BotRoom) {
    Stack({ alignContent: Alignment.Center }) {
      Circle().width(46).height(46)
        .fill(this.dark() ? Palette.pillDark : Palette.pill)
      if (room.members.length === 0) {
        Text('#').fontSize(17).fontColor(this.secondary()).fontWeight(FontWeight.Medium)
      } else {
        ForEach(room.members.slice(0, 3), (member: BotRoomMember, index: number) => {
          BotAvatarView({
            avatar: member.avatar,
            name: member.name,
            color: member.color,
            diameter: room.members.length === 1 ? 28 : 18,
            dark: this.dark(),
            client: this.botsClient,
            fallbackBg: this.dark() ? Palette.borderDark : Palette.border,
            ink: this.fg(),
            secondaryInk: this.secondary()
          })
            .offset({
              x: room.members.length === 1 ? 0 : (room.members.length === 2 ? (index === 0 ? -10 : 10) : (index === 0 ? 0 : (index === 1 ? -9.5 : 9.5))),
              y: room.members.length <= 2 ? 0 : (index === 0 ? -9 : 6.5)
            })
        }, (member: BotRoomMember) => member.botId)
      }
    }
    .width(46)
    .height(46)
  }

  @Builder
  private faceAddMenu() {
    Menu() {
      MenuItem({ content: this.isChinese() ? '新建机器人' : 'New Bot' })
        .onClick(() => this.onNewBot?.())
      MenuItem({ content: this.isChinese() ? '管理 Bots 与 Rooms' : 'Manage Bots & Rooms' })
        .onClick(() => this.onManageBots?.())
    }
  }

  @Builder
  private projectFilterMenu(projectId: string, mask: number) {
    Menu() {
      MenuItem({ content: $r('app.string.threads_filter_not_renamed') })
        .selectIcon(true)
        .selected((mask & ProjectChatFilter.UNRENAMED) !== 0)
        .onClick(() => this.toggleProjectFilter(projectId, ProjectChatFilter.UNRENAMED))
      MenuItem({ content: $r('app.string.threads_filter_waiting') })
        .selectIcon(true)
        .selected((mask & ProjectChatFilter.WAITING) !== 0)
        .onClick(() => this.toggleProjectFilter(projectId, ProjectChatFilter.WAITING))
      MenuItem({ content: $r('app.string.threads_filter_unread') })
        .selectIcon(true)
        .selected((mask & ProjectChatFilter.UNREAD) !== 0)
        .onClick(() => this.toggleProjectFilter(projectId, ProjectChatFilter.UNREAD))
      if (mask !== 0) {
        MenuItem({ content: $r('app.string.threads_show_all_chats') })
          .onClick(() => this.setProjectFilter(projectId, 0))
      }
    }
  }

  private toggleProjectFilter(projectId: string, bit: number): void {
    const filters = ProjectChatFilter.decode(this.localProjectFiltersRaw);
    const next = (filters.get(projectId) ?? 0) ^ bit;
    this.setProjectFilter(projectId, next);
  }

  private setProjectFilter(projectId: string, mask: number): void {
    const knownProjects = new Set<string>(this.workspaces.map((workspace: Workspace) => workspace.id));
    if (!knownProjects.has(projectId)) {
      return;
    }
    const filters = ProjectChatFilter.decode(this.localProjectFiltersRaw);
    if (mask === 0) {
      filters.delete(projectId);
    } else {
      filters.set(projectId, mask);
    }
    for (const id of Array.from(filters.keys())) {
      if (!knownProjects.has(id)) {
        filters.delete(id);
      }
    }
    const raw = ProjectChatFilter.encode(filters);
    this.localProjectFiltersRaw = raw;
    this.onProjectFiltersChanged?.(raw);
  }

  private faceWorking(face: ThreadHomeFace): boolean {
    const id = face.threadId;
    if (id.length === 0) {
      return false;
    }
    const thread = this.findThread(id);
    return thread?.isGenerating === true;
  }

  private faceMark(face: ThreadHomeFace): string {
      const id = face.threadId;
      if (id.length === 0) { return ''; }
      if (this.waitingIdSet.has(id)) { return 'waiting'; }
      if (!this.faceWorking(face) && !this.faceSelected(face) && this.unreadIdSet.has(id)) { return 'unread'; }
      return face.room !== undefined && this.faceWorking(face) ? 'working' : '';
  }
  private faceMarkColor(face: ThreadHomeFace): string {
      const mark = this.faceMark(face);
      if (mark === 'waiting') { return this.dark() ? '#cba887' : '#ae7d53'; }
      if (mark === 'unread') { return this.dark() ? '#6f8fcc' : '#5b7fbf'; }
      return this.dark() ? '#5ea597' : '#4e9a8c';
  }

  private faceStrong(face: ThreadHomeFace): boolean {
      const mark = this.faceMark(face);
      return this.faceSelected(face) || mark === 'waiting' || mark === 'unread';
  }

  private faceAccessibility(face: ThreadHomeFace): string {
      const mark = this.faceMark(face);
      let label = face.name;
      if (this.faceSelected(face)) { label += this.isChinese() ? ', 已选择' : ', selected'; }
      if (mark === 'waiting') { return label + (this.isChinese() ? ', 需要批准' : ', Needs approval'); }
      if (mark === 'unread') { return label + (this.isChinese() ? ', 未读' : ', Unread'); }
      if (mark === 'working') { return label + (this.isChinese() ? ', 工作中' : ', Working'); }
      return label;
  }
  private isChinese(): boolean {
    return this.language.toLowerCase().startsWith('zh');
  }

  /** Background runs stay off the list unless kept or pinned. */
  private tuckedBackground(thread: ThreadSummary): boolean {
    return thread.isBackgroundRun && !thread.isFavorited && thread.sidebarPinSlot === undefined;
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
      this.showBots && ThreadHomeBots.listed(this.bots), this.botsArranged);
  }

  private faceSelected(face: ThreadHomeFace): boolean {
    return face.personal ? this.personalSelected : face.threadId.length > 0 && face.threadId === this.openThreadId;
  }

  @Builder
  private layoutTitles() {
    if (!this.showArchivedOnly && !this.showBackgroundOnly) {
      if (this.picking) {
        Row({ space: 8 }) {
          Button($r('app.string.threads_cancel_selection'))
            .fontSize(scaledFont(Tokens.textCaption)).height(34)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => this.endPicking())
          Text(`${this.selectedThreads().length} ${this.isChinese() ? '项已选' : 'selected'}`)
            .fontSize(scaledFont(Tokens.textBody)).fontWeight(FontWeight.Medium)
            .fontColor(this.fg()).layoutWeight(1).maxLines(1)
          Button(this.allVisiblePicked() ? $r('app.string.threads_deselect_all') : $r('app.string.threads_select_all'))
            .fontSize(scaledFont(Tokens.textCaption)).height(34)
            .fontColor(this.visiblePickCount() === 0 ? this.secondary() : Palette.primary)
            .backgroundColor(Color.Transparent).enabled(this.visiblePickCount() > 0)
            .onClick(() => this.toggleAllVisible())
        }
        .width('100%').height(42).padding({ left: 14, right: 12, bottom: 2 })
        .backgroundColor(this.pageBackground())
      } else {
        Row({ space: 12 }) {
          ForEach(this.shownLayouts(), (item: ThreadsLayout) => {
            Text(ThreadsLayouts.label(item))
              .fontSize(scaledFont(this.compactTitles ? 16 : 21))
              .fontWeight(item === this.layout ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(item === this.layout ? this.fg() : this.secondary())
              .padding({ top: 8, bottom: 8 })
              .accessibilityText(item === this.layout ? `${ThreadsLayouts.label(item)}, selected` : ThreadsLayouts.label(item))
              .onClick(() => {
                if (item !== this.layout) {
                  const next = this.places.next(`${this.layout}`, `${item}`,
                    new ListPlace(this.visibleIndex, 0), 2);
                  this.layout = item;
                  this.scroller.scrollToIndex(next.index, false);
                  this.onLayoutPicked?.(ThreadsLayouts.key(item));
                }
              })
          }, (item: ThreadsLayout) => `${item}`)
          Blank()
          if (this.layout === ThreadsLayout.Recents) {
            IconButton({
              icon: $r('sys.symbol.magnifyingglass'),
              iconSize: 18,
              diameter: 36,
              dark: this.dark(),
              immersive: true,
              label: this.isChinese() ? '搜索对话' : 'Search chats',
              onTap: () => this.onStartSearch?.()
            })
          } else {
            IconButton({
              icon: $r('sys.symbol.ellipsis_circle'),
              iconSize: 19,
              diameter: 36,
              dark: this.dark(),
              immersive: true,
              label: this.isChinese() ? '排序对话' : 'Sort chats',
              onTap: () => this.openSortMenu()
            })
          }
          IconButton({
            icon: $r('sys.symbol.checkmark_circle'),
            iconSize: 18,
            diameter: 36,
            dark: this.dark(),
            immersive: true,
            label: this.isChinese() ? '选择对话' : 'Select chats',
            onTap: () => { this.picking = true; this.pickedIds = []; }
          })
        }
        .width('100%')
        .height(42)
        .padding({ left: 20, right: 12, bottom: 2 })
        .backgroundColor(this.pageBackground())
      }
    }
  }

  /** One row, picked by what the line is. */
  @Builder
  private lineView(line: ListLine) {
    if (line.kind === 'pinned') {
      Text($r('app.string.threads_pinned_section'))
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .fontWeight(FontWeight.Medium)
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 12, bottom: 3 })
    } else if (line.kind === 'day') {
      Text(line.title)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .width('100%')
        .padding({
          left: Tokens.spaceMd,
          right: Tokens.spaceMd,
          top: 12,
          bottom: 3
        })
    } else if (line.kind === 'group') {
      Row({ space: 7 }) {
        if (line.tint.length > 0) {
          Circle({ width: 7, height: 7 }).fill(line.tint)
        }
        Text(line.title)
          .fontSize(scaledFont(Tokens.textCaption))
          .fontColor(this.secondary())
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
        if (line.collapsed) {
          Text(`${line.count}`)
            .fontSize(scaledFont(Tokens.textCaption))
            .fontColor(this.secondary())
        }
        if (line.isProject) {
          IconButton({
            icon: $r('sys.symbol.ellipsis_circle'),
            iconSize: 17,
            diameter: 30,
            tint: line.filterMask !== 0 ? Palette.primary : '',
            dark: this.dark(),
            label: this.isChinese() ? '项目筛选' : 'Project filters'
          }).bindMenu(this.projectFilterMenu(line.groupKey, line.filterMask))
        }
        SymbolGlyph(line.collapsed
          ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
          .fontSize(11)
          .fontColor([this.secondary()])
      }
      .width('100%')
      .height(28)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 7, bottom: 2 })
      .onClick(() => this.toggleCollapsed(line.groupKey))
    } else if (line.kind === 'filter-empty') {
      Row({ space: 7 }) {
        Text($r('app.string.threads_no_matching_chats'))
          .fontSize(scaledFont(Tokens.textCaption))
          .fontColor(this.secondary())
        Text($r('app.string.threads_show_all_chats'))
          .fontSize(scaledFont(Tokens.textCaption))
          .fontColor(Palette.primary)
          .onClick(() => this.setProjectFilter(line.groupKey, 0))
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd + 8, right: Tokens.spaceMd, top: 10, bottom: 10 })
    } else if (line.kind === 'note') {
      Text(line.title)
        .fontSize(scaledFont(Tokens.textCaption))
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 16 })
    } else if (line.kind === 'foot' || line.kind === 'empty') {
      if (line.kind === 'foot' && (line.key === '#trash' || line.key === '#sessions')) {
        Row({ space: 14 }) {
          SymbolGlyph(line.key === '#sessions' ? $r('sys.symbol.clock') : $r('sys.symbol.trash'))
            .fontSize(20)
            .fontColor([this.secondary()])
          Text(line.title)
            .fontSize(scaledFont(Tokens.textBody))
            .fontColor(this.secondary())
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(13)
            .fontColor([this.secondary()])
        }
        .width('100%')
        .height(54)
        .padding({ left: 20, right: 20, top: 4, bottom: 4 })
        .accessibilityText(line.title)
        .onClick(() => {
          if (line.key === '#sessions') {
            this.onOpenBackgroundSessions?.();
          } else {
            this.onOpenTrash?.();
          }
        })
      } else {
        Text(line.title)
          .fontSize(Tokens.textBody)
          .fontColor(this.secondary())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 14, bottom: 14 })
          .onClick(() => {
            if (line.key === '#sessions') {
              this.onOpenBackgroundSessions?.();
            } else if (line.key === '#archive') {
              this.onOpenArchived?.();
            } else if (line.key === '#trash') {
              this.onOpenTrash?.();
            }
          })
      }
    } else if (line.kind === 'more') {
      Text(line.title)
        .fontSize(scaledFont(Tokens.textBody))
        .fontColor(this.secondary())
        .width('100%')
        .padding({ left: Tokens.spaceMd + 12, right: Tokens.spaceMd, top: 9, bottom: 9 })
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
    if (this.canDragProjectLine(line)) {
      Row({ space: 7 }) {
        this.threadRowContent(line, true)
      }
      .width('100%')
      .constraintSize({ minHeight: this.metaOf(line).length > 0 ? 58 : 48 })
      .padding({ left: 20, right: 12, top: 6, bottom: 6 })
      .backgroundColor(this.idOf(line) === this.openThreadId
        ? (this.dark() ? Palette.pillHoverDark : Palette.pillHover) : Color.Transparent)
      .accessibilityDescription(this.rowAccessibility(line))
      .onClick(() => this.openOrPick(line))
    } else {
      Row({ space: 7 }) {
        this.threadRowContent(line, false)
      }
      .width('100%')
      .constraintSize({ minHeight: this.metaOf(line).length > 0 ? 58 : 48 })
      .padding({ left: 20, right: 20, top: 6, bottom: 6 })
      .backgroundColor(this.idOf(line) === this.openThreadId
        ? (this.dark() ? Palette.pillHoverDark : Palette.pillHover) : Color.Transparent)
      .accessibilityDescription(this.rowAccessibility(line))
      .onClick(() => this.openOrPick(line))
      .gesture(LongPressGesture().onAction(() => {
        if (this.picking) {
          return;
        }
        const t = this.findThread(this.idOf(line));
        if (t !== undefined) {
          this.onThreadActions?.(t);
        }
      }))
    }
  }

  @Builder
  private threadRowContent(line: ListLine, reorderable: boolean) {
    if (this.picking) {
      SymbolGlyph(this.isPicked(this.idOf(line)) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
        .fontSize(22)
        .fontColor([this.isPicked(this.idOf(line)) ? Palette.primary : this.secondary()])
        .accessibilityText(this.isPicked(this.idOf(line)) ? 'Selected' : 'Not selected')
    }
    if (reorderable) {
      Text('⠿')
        .fontSize(18)
        .fontColor(this.secondary())
        .width(16)
        .accessibilityText(this.isChinese() ? '按住并拖动以调整顺序' : 'Hold and drag to reorder')
    }
    if (this.isFavoriteOf(line)) {
      if (this.picking) {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .fontSize(13)
          .fontColor(['#d19a66'])
      } else {
        Button() {
          SymbolGlyph($r('sys.symbol.star_fill'))
            .fontSize(13)
            .fontColor(['#d19a66'])
        }
          .width(22)
          .height(30)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .accessibilityText(this.isChinese() ? '取消收藏' : 'Unfavorite')
          .onClick(() => {
            const thread = this.findThread(this.idOf(line));
            if (thread !== undefined) {
              this.onToggleFavorite?.(thread);
            }
          })
      }
    }
    Column({ space: 2 }) {
      Text(this.titleOf(line.thread))
        .fontSize(scaledFont(16.5))
        .fontColor(this.fg())
        .fontWeight(this.lineWorking(line) ? FontWeight.Medium : FontWeight.Normal)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.metaOf(line).length > 0) {
        Text(this.metaOf(line))
          .fontSize(scaledFont(Tokens.textCaption))
          .fontColor(this.lineWorking(line) ? (this.dark() ? '#7ba791' : '#5b8a74') : this.secondary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .padding({ left: line.depth * 12 })
    if (this.isUnread(line) && this.onMarkRead !== undefined) {
      IconButton({
        icon: $r('sys.symbol.checkmark_circle'),
        iconSize: 18,
        diameter: 34,
        dark: this.dark(),
        label: this.isChinese() ? '标为已读' : 'Mark as Read',
        onTap: () => this.onMarkRead?.(this.idOf(line))
      })
    }
    if (this.canFoldLead(line)) {
      IconButton({
        icon: this.leadFolded(this.leadId(line)) ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_up'),
        iconSize: 15,
        diameter: 30,
        dark: this.dark(),
        label: this.leadFolded(this.leadId(line))
          ? (this.isChinese() ? '显示子对话' : 'Show its threads')
          : (this.isChinese() ? '隐藏子对话' : 'Hide its threads'),
        onTap: () => this.toggleLead(this.leadId(line))
      })
    }
    if (reorderable) {
      IconButton({
        icon: $r('sys.symbol.ellipsis_circle'),
        iconSize: 17,
        diameter: 34,
        dark: this.dark(),
        label: this.isChinese() ? '对话操作' : 'Chat actions',
        onTap: () => {
          const thread = this.findThread(this.idOf(line));
          if (thread !== undefined) {
            this.onThreadActions?.(thread);
          }
        }
      })
    }
  }

  /** Mark unread chats read and toggle favorites, matching both phone lists. */
  @Builder
  private threadLeadingSwipe(line: ListLine) {
    Row() {
      if (this.isUnread(line) && this.onMarkRead !== undefined) {
        this.threadSwipeButton($r('sys.symbol.checkmark_circle'), $r('app.string.threads_swipe_mark_read'),
          this.isChinese() ? '标为已读' : 'Mark as Read', '#63748f',
          () => this.onMarkRead?.(this.idOf(line)))
      }
      if (this.onToggleFavorite !== undefined) {
        this.threadSwipeButton($r('sys.symbol.star_fill'),
          this.isFavoriteOf(line) ? $r('app.string.threads_swipe_unfavorite') : $r('app.string.threads_swipe_favorite'),
          this.isFavoriteOf(line) ? (this.isChinese() ? '取消收藏' : 'Unfavorite') : (this.isChinese() ? '收藏' : 'Favorite'), '#88704f', () => {
            const thread = this.findThread(this.idOf(line));
            if (thread !== undefined) {
              this.onToggleFavorite?.(thread);
            }
          })
      }
    }
    .height('100%')
  }

  /** Delete a chat from the list through the shell's existing undo flow. */
  @Builder
  private threadTrailingSwipe(line: ListLine) {
    Row() {
      if (this.showArchivedOnly && this.onUnarchive !== undefined) {
        this.threadSwipeButton($r('sys.symbol.archivebox'), $r('app.string.threads_swipe_unarchive'),
          this.isChinese() ? '取消归档' : 'Unarchive', '#88704f', () => this.onUnarchive?.(this.idOf(line)))
      }
      if (this.onDeletePicked !== undefined) {
        this.threadSwipeButton($r('sys.symbol.trash'), $r('app.string.threads_swipe_delete'),
          this.isChinese() ? '删除' : 'Delete', Palette.destructive, () => this.onDeletePicked?.([this.idOf(line)]))
      }
    }
    .height('100%')
  }

  @Builder
  private threadSwipeButton(icon: Resource, copy: Resource, label: string, background: string, action: () => void) {
    Column() {
      SymbolGlyph(icon).fontSize(19).fontColor(['#ffffff'])
      Text(copy).fontSize(10).fontColor('#ffffff').maxLines(1)
    }
    .width(84)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(background)
    .accessibilityGroup(true)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  private pickBar() {
    Row({ space: 1 }) {
      Text(`${this.selectedThreads().length} ${this.isChinese() ? '项已选' : 'selected'}`)
        .fontSize(scaledFont(Tokens.textCaption)).fontColor(this.secondary())
        .maxLines(1).layoutWeight(1).padding({ left: 13, right: 2 })
      this.pickBarButton(this.allSelectedFavorited() ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'),
        this.allSelectedFavorited() ? 'Unfavorite' : 'Favorite', this.fg(),
        this.selectedThreads().length > 0 && this.onFavoritePicked !== undefined,
        () => this.favoritePicked())
      this.pickBarButton($r('sys.symbol.archivebox'), 'Archive', this.fg(),
        this.selectedHasArchivable() && this.onArchivePicked !== undefined, () => this.archivePicked())
      this.pickBarButton($r('sys.symbol.trash'), 'Delete', Palette.destructive,
        this.selectedThreads().length > 0 && this.onDeletePicked !== undefined, () => this.deletePicked())
      this.pickBarButton($r('sys.symbol.xmark'), 'Done', this.fg(), true, () => this.endPicking())
    }
    .height(48).padding({ left: 2, right: 2 })
    .borderRadius(26)
    .backgroundColor(this.dark() ? '#2b2b32' : '#ffffff')
    .border({ width: 0.7, color: this.dark() ? '#414149' : '#e3e3e8' })
    .shadow({ radius: 13, color: '#25000000', offsetX: 0, offsetY: 3 })
    .margin({ left: 14, right: 14, bottom: 8 })
  }

  @Builder
  private pickBarButton(icon: Resource, label: string, tint: string, enabled: boolean, action: () => void) {
    IconButton({
      icon: icon,
      iconSize: 18,
      diameter: 40,
      dark: this.dark(),
      tint: enabled ? tint : this.secondary(),
      label: this.isChinese() ? this.pickLabelZh(label) : label,
      interactive: enabled,
      onTap: () => { if (enabled) { action(); } }
    })
  }

  private pickLabelZh(label: string): string {
    switch (label) {
      case 'Favorite': return '收藏';
      case 'Unfavorite': return '取消收藏';
      case 'Archive': return '归档';
      case 'Delete': return '删除';
      case 'Done': return '完成';
      default: return label;
    }
  }

  private visiblePickIds(): string[] {
    const ids: string[] = [];
    for (const line of this.lines()) {
      if (line.kind === 'thread' && line.thread !== undefined && !ids.includes(line.thread.id)) {
        ids.push(line.thread.id);
      }
    }
    return ids;
  }

  private visiblePickCount(): number {
    return this.visiblePickIds().length;
  }

  private allVisiblePicked(): boolean {
    const visible = this.visiblePickIds();
    return visible.length > 0 && visible.every((id: string) => this.pickedIds.includes(id));
  }

  private allSelectedFavorited(): boolean {
    const selected = this.selectedThreads();
    return selected.length > 0 && selected.every((thread: ThreadSummary) => thread.isFavorited);
  }

  private selectedHasArchivable(): boolean {
    return this.selectedThreads().some((thread: ThreadSummary) => !thread.isArchived());
  }

  private toggleAllVisible(): void {
    const visible = this.visiblePickIds();
    if (visible.length === 0) {
      return;
    }
    const current = new Set<string>(this.pickedIds);
    if (visible.every((id: string) => current.has(id))) {
      for (const id of visible) {
        current.delete(id);
      }
    } else {
      for (const id of visible) {
        current.add(id);
      }
    }
    this.pickedIds = Array.from(current);
  }

  private isPicked(id: string): boolean {
    return this.pickedIds.includes(id);
  }

  private togglePicked(id: string): void {
    if (id.length === 0) {
      return;
    }
    this.pickedIds = this.isPicked(id)
      ? this.pickedIds.filter((picked: string) => picked !== id)
      : this.pickedIds.concat([id]);
  }

  private openOrPick(line: ListLine): void {
    const id = this.idOf(line);
    if (this.picking) {
      this.togglePicked(id);
    } else {
      this.onOpen?.(id);
    }
  }

  private rowAccessibility(line: ListLine): string {
    if (this.picking) {
      return this.isPicked(this.idOf(line))
        ? (this.isChinese() ? '已选择' : 'Selected')
        : (this.isChinese() ? '未选择' : 'Not selected');
    }
    return this.idOf(line) === this.openThreadId ? (this.isChinese() ? '当前对话' : 'Selected') : '';
  }

  private selectedThreads(): ThreadSummary[] {
    const selected: ThreadSummary[] = [];
    for (const id of this.pickedIds) {
      const thread = this.findThread(id);
      if (thread !== undefined) {
        selected.push(thread);
      }
    }
    return selected;
  }

  private favoritePicked(): void {
    const selected = this.selectedThreads();
    if (selected.length === 0 || this.onFavoritePicked === undefined) {
      return;
    }
    const favorite = !selected.every((thread: ThreadSummary) => thread.isFavorited);
    const ids = selected.map((thread: ThreadSummary) => thread.id);
    this.endPicking();
    this.onFavoritePicked(ids, favorite);
  }

  private archivePicked(): void {
    const ids = this.selectedThreads().filter((thread: ThreadSummary) => !thread.isArchived())
      .map((thread: ThreadSummary) => thread.id);
    if (ids.length === 0 || this.onArchivePicked === undefined) {
      return;
    }
    this.endPicking();
    this.onArchivePicked(ids);
  }

  private deletePicked(): void {
    const ids = this.selectedThreads().map((thread: ThreadSummary) => thread.id);
    if (ids.length === 0 || this.onDeletePicked === undefined) {
      return;
    }
    this.endPicking();
    this.onDeletePicked(ids);
  }

  private endPicking(): void {
    this.picking = false;
    this.pickedIds = [];
  }

  private canDragProjectLine(line: ListLine): boolean {
    return !this.picking && this.layout === ThreadsLayout.Projects && !this.showArchivedOnly && !this.showBackgroundOnly &&
      !this.isSearching() && this.projectsSort === ChatListSort.Manual && line.kind === 'thread' &&
      line.thread !== undefined && line.groupKey.length > 0 && line.groupKey !== ThreadGrouping.UNCATEGORIZED;
  }

  private moveProjectLine(from: number, to: number): void {
    if (from === to || this.onProjectOrderChanged === undefined) {
      return;
    }
    const lines = this.lines();
    if (from < 0 || to < 0 || from >= lines.length || to >= lines.length) {
      return;
    }
    const source = lines[from];
    const target = lines[to];
    if (source === undefined || target === undefined || source.thread === undefined || target.thread === undefined ||
      !this.canDragProjectLine(source) || !this.canDragProjectLine(target) || source.groupKey !== target.groupKey) {
      return;
    }
    // A project can show only its recent rows until "Show all" is tapped.
    // Persist that visible order; ProjectThreadOrder.putVisible keeps any
    // older, currently hidden ids after the rows the user just arranged.
    const ids: string[] = [];
    for (const line of lines) {
      if (line.kind === 'thread' && line.groupKey === source.groupKey && line.thread !== undefined) {
        ids.push(line.thread.id);
      }
    }
    const fromIndex = ids.indexOf(source.thread.id);
    const toIndex = ids.indexOf(target.thread.id);
    if (fromIndex < 0 || toIndex < 0) {
      return;
    }
    const reordered = ids.slice();
    const moved = reordered.splice(fromIndex, 1)[0];
    if (moved === undefined) {
      return;
    }
    reordered.splice(toIndex, 0, moved);
    this.onProjectOrderChanged(source.groupKey, reordered);
  }

  private metaOf(line: ListLine): string {
    const t = line.thread;
    if (t === undefined) {
      return '';
    }
    const parts: string[] = [];
    if (this.isSearching()) {
      const project = ThreadGrouping.project(t, ThreadListView.refs(this.workspaces))?.displayName();
      if (project !== undefined && project.length > 0) {
        parts.push(this.isChinese() && project.toLowerCase() === 'default' ? '默认' : project);
      }
    } else if (line.groupKey.length > 0) {
      const project = this.layout === ThreadsLayout.Projects
        ? ThreadGrouping.project(t, ThreadListView.refs(this.workspaces))?.displayName() : undefined;
      if (project !== undefined && project.length > 0) {
        parts.push(this.isChinese() && project.toLowerCase() === 'default' ? '默认' : project);
      }
    }
    if (t.isGenerating) {
      parts.push(this.isChinese() ? '正在处理…' : 'Working…');
    } else if (line.groupKey.length > 0 || this.isSearching()) {
      const ms = line.time > 0 ? line.time : ChatDays.isoToMs(t.updatedAt);
      if (ms !== undefined) {
        parts.push(ChatDays.short(ms, Date.now(), undefined, this.language));
      }
    }
    return parts.join(' · ');
  }

  private lineWorking(line: ListLine): boolean {
    return line.thread !== undefined && (line.thread.isGenerating || this.workingIdSet.has(line.thread.id));
  }

  private isUnread(line: ListLine): boolean {
    return line.thread !== undefined && !this.lineWorking(line) && !this.waitingIdSet.has(line.thread.id) &&
      this.unreadIdSet.has(line.thread.id);
  }

  private canFoldLead(line: ListLine): boolean {
    return line.kids > 0 && !this.picking && !this.isSearching() && line.thread !== undefined;
  }
  private leadId(line: ListLine): string {
    return line.thread === undefined ? '' : line.thread.id;
  }

  private leadFolded(id: string): boolean {
    if (this.foldedLeads.indexOf(id) >= 0) {
      return true;
    }
    if (this.expandedLeads.indexOf(id) >= 0) {
      return false;
    }
    return this.foldLeadThreads;
  }

  private toggleLead(id: string): void {
    if (this.leadFolded(id)) {
      this.foldedLeads = this.foldedLeads.filter((item: string) => item !== id);
      if (this.expandedLeads.indexOf(id) < 0) {
        this.expandedLeads = this.expandedLeads.concat([id]);
      }
    } else {
      this.expandedLeads = this.expandedLeads.filter((item: string) => item !== id);
      if (this.foldedLeads.indexOf(id) < 0) {
        this.foldedLeads = this.foldedLeads.concat([id]);
      }
    }
  }

  private leadVisibleRows(items: NestedThread[]): NestedThread[] {
    if (this.isSearching()) {
      return items;
    }
    return ThreadGrouping.foldLeads(items, (id: string): boolean => this.leadFolded(id), this.openThreadId,
      this.waitingThreadIds);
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
      if (this.onReorderProjects !== undefined) {
        sheets.push({
          title: this.isChinese() ? '重新排列项目…' : 'Reorder Projects…',
          action: () => { this.onReorderProjects?.(); }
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
    if (this.showBackgroundOnly) {
      return rows.filter((t: ThreadSummary) => this.tuckedBackground(t));
    }
    if (search) {
      return rows;
    }
    const cards = ThreadHomeBots.cardIds(this.bots, this.rooms);
    return rows.filter((t: ThreadSummary) => !this.tuckedBackground(t) && (this.layout === ThreadsLayout.Gtd || !t.isArchived())
      && (!this.personalFace || t.id !== this.personalThreadId) && !cards.has(t.id));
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
        (this.showArchivedOnly ? 'No archived chats.' : (this.showBackgroundOnly ? 'No background sessions.' : 'No conversations yet.'));
      out.push(empty);
    } else if (this.showBackgroundOnly) {
      this.recentLines(rows, out);
    } else if (this.showArchivedOnly) {
      this.dayLines(rows, out);
    } else if (this.layout === ThreadsLayout.Gtd) {
      this.gtdLines(rows, out);
    } else if (this.layout === ThreadsLayout.Projects) {
      this.projectLines(rows, out);
    } else {
      this.dayLines(rows, out);
    }
    if (!this.showArchivedOnly && !this.showBackgroundOnly && !this.isSearching()) {
      const backgroundCount = this.threads.filter((t: ThreadSummary) => this.tuckedBackground(t)).length;
      if (backgroundCount > 0) {
        const sessions = new ListLine();
        sessions.kind = 'foot';
        sessions.key = '#sessions';
        sessions.title = this.isChinese() ? `后台会话 (${backgroundCount})` : `Background Sessions (${backgroundCount})`;
        out.push(sessions);
      }
      const archived = this.threads.filter((t: ThreadSummary) => t.isArchived()).length;
      if (archived > 0) {
        const link = new ListLine();
        link.kind = 'foot';
        link.key = '#archive';
        link.title = `Archived (${archived})`;
        out.push(link);
      }
      const trash = new ListLine();
      trash.kind = 'foot';
      trash.key = '#trash';
      trash.title = this.isChinese() ? '最近删除' : 'Recently Deleted';
      out.push(trash);
    }
    if (this.showBackgroundOnly && !this.isSearching()) {
      const note = new ListLine();
      note.kind = 'note';
      note.key = '#background-note';
      note.title = this.isChinese()
        ? '后台任务和 herdr 后续会话会显示在这里。收藏会话可将其保留在主列表。'
        : 'Chats Alma starts for background tasks and herdr follow-ups show up here. Favorite one to keep it on the main list.';
      out.push(note);
    }
    return out;
  }

  /** Recents as simple conversation rows, with their own secondary time line. */
  private recentLines(rows: GroupableThread[], out: ListLine[]): void {
    const nested = this.leadVisibleRows(ThreadGrouping.nested(rows.slice().sort((a: GroupableThread, b: GroupableThread) =>
      ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt))));
    for (const n of nested) {
      const line = new ListLine();
      line.kind = 'thread';
      line.key = n.thread.id;
      line.depth = n.depth;
      line.kids = n.kids;
      line.time = ChatDays.isoToMs(n.thread.updatedAt) ?? 0;
      line.thread = n.thread;
      out.push(line);
    }
  }

  /** Recents: chats grouped by calendar day, newest day first. */
  private dayLines(rows: GroupableThread[], out: ListLine[]): void {
    const byId = new Map<string, GroupableThread>();
    for (const row of rows) {
      byId.set(row.id, row);
    }
    const newestFirst = rows.slice().sort((a: GroupableThread, b: GroupableThread) =>
      ThreadGrouping.compareDesc(a.updatedAt, b.updatedAt));
    const nested = this.leadVisibleRows(ThreadGrouping.nested(newestFirst));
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
        line.kids = nested.find((n: NestedThread) => n.thread.id === r.id)?.kids ?? 0;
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
    const pinned = this.isSearching() ? [] : ThreadGrouping.pinned(
      this.threads.map((thread: ThreadSummary) => ThreadListView.groupable(thread)));
    if (pinned.length > 0) {
      const head = new ListLine();
      head.kind = 'pinned';
      head.key = '#pinned';
      head.title = 'Pinned';
      out.push(head);
      for (const thread of pinned) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = `pinned|${thread.id}`;
        line.groupKey = 'pinned';
        line.thread = thread;
        line.time = ChatDays.isoToMs(thread.updatedAt) ?? 0;
        out.push(line);
      }
    }
    const filters = ProjectChatFilter.decode(this.localProjectFiltersRaw);
    for (const g of groups) {
      const key = g.id;
      const folded = this.isCollapsed(key) && !g.threads.some((t: GroupableThread) => t.id === this.openThreadId);
      const filterMask = g.isProject() ? (filters.get(key) ?? 0) : 0;
      const visibleThreads = ProjectChatFilter.filtered(g.threads, filterMask, this.waitingIdSet, this.unreadIdSet,
        this.openThreadId, this.workingIdSet);
      const head = new ListLine();
      head.kind = 'group';
      head.key = `#g${key}`;
      head.groupKey = key;
      head.title = g.title();
      head.count = visibleThreads.length;
      head.isProject = g.isProject();
      head.filterMask = filterMask;
      head.collapsed = folded;
      out.push(head);
      if (folded) {
        continue;
      }
      this.appendGroup(visibleThreads, key, ThreadGrouping.RECENT_LIMIT, out);
      if (visibleThreads.length === 0 && filterMask !== 0) {
        const empty = new ListLine();
        empty.kind = 'filter-empty';
        empty.key = `#filter-empty-${key}`;
        empty.groupKey = key;
        out.push(empty);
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
    const sections = ThreadGrouping.gtdSections(rows, labels, this.gtdSort, this.activeLeadIdSet,
      this.subagentWorkingIdSet);
    for (const sec of sections) {
      const key = `gtd:${sec.id}`;
      const folded = this.isCollapsed(key) && !sec.threads.some((t: GroupableThread) => t.id === this.openThreadId);
      const head = new ListLine();
      head.kind = 'group';
      head.key = `#g${key}`;
      head.groupKey = key;
      head.title = sec.title;
      head.count = sec.threads.length;
      head.tint = sec.kind.color;
      head.collapsed = folded;
      out.push(head);
      if (folded) {
        continue;
      }
      this.appendGroup(sec.threads, key, ThreadGrouping.GTD_LIMIT, out);
    }
  }

  private appendGroup(rows: GroupableThread[], key: string, limit: number, out: ListLine[]): void {
    const nested = this.leadVisibleRows(ThreadGrouping.nested(rows));
    const revealed = this.isRevealed(key);
    const result = ThreadGrouping.folded(nested.map((n: NestedThread) => n.thread), revealed, this.openThreadId, limit,
      this.waitingThreadIds);
    const shown = new Set<string>(result.shown.map((thread: GroupableThread) => thread.id));
    for (const n of nested) {
      if (shown.has(n.thread.id)) {
        const line = new ListLine();
        line.kind = 'thread';
        line.key = `${key}|${n.thread.id}`;
        line.groupKey = key;
        line.thread = n.thread;
        line.depth = n.depth;
        line.kids = n.kids;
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
    g.titleByUser = t.titleByUser;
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

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private pageBackground(): string {
    return this.dark() ? Palette.backgroundDark : Palette.background;
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context as common.Context | undefined));
  }
}
