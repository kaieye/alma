import {
  AgentChatItem,
  AgentSort,
  AgentStatus,
  AgentStatuses,
  HerdrEnvelope,
  HerdrPane,
  HerdrSnapshot,
  HerdrTab,
  HerdrWorkspace,
  Wire
} from './HerdrModels';

/**
 * Topology deltas on `/ws/herdr?delta=1` (`electron/herdr/snapshotDelta.ts`,
 * the port of `ios-native/Alma/Agents/HerdrSnapshotDelta.swift` and
 * `android-native/.../agents/HerdrSnapshotDelta.kt`): after one whole
 * snapshot the Mac sends only the list entries and top-level fields that
 * changed, numbered by `seq`. A delta that doesn't fit what is held makes the
 * socket redial for a whole snapshot.
 *
 * Everything here is pure (`Record<string, Object>` JSON trees), so it is
 * unit-tested on the host previewer.
 */
export class HerdrSnapshotDelta {
  /** The lists sent entry by entry, and the field naming each entry. */
  private static readonly LIST_IDS: Map<string, string> = new Map<string, string>([
    ['workspaces', 'workspace_id'],
    ['tabs', 'tab_id'],
    ['panes', 'pane_id'],
    ['layouts', 'tab_id'],
    ['agents', 'pane_id']
  ]);

  /**
   * `prev` with the delta message `delta` applied, as a new JSON object;
   * undefined when the delta doesn't fit (the caller asks for a whole
   * snapshot). Port of `HerdrSnapshotDelta.apply`.
   */
  static apply(delta: Record<string, Object>, prev: Record<string, Object>): Record<string, Object> | undefined {
    let dropped: Map<string, boolean> | undefined = undefined;
    if (delta['unset'] !== undefined) {
      const keys = Wire.strings(delta, 'unset');
      if (keys === undefined) {
        return undefined;
      }
      dropped = new Map<string, boolean>();
      for (const key of keys) {
        dropped.set(key, true);
      }
    }
    const next: Record<string, Object> = {};
    for (const key of Object.keys(prev)) {
      if (dropped !== undefined && dropped.has(key)) {
        continue;
      }
      next[key] = prev[key];
    }

    const set = delta['set'];
    if (set !== undefined) {
      if (typeof set !== 'object' || set === null || Array.isArray(set)) {
        return undefined;
      }
      const obj = set as Record<string, Object>;
      for (const key of Object.keys(obj)) {
        next[key] = obj[key];
      }
    }

    const lists = delta['lists'];
    if (lists !== undefined) {
      if (typeof lists !== 'object' || lists === null || Array.isArray(lists)) {
        return undefined;
      }
      const listDeltas = lists as Record<string, Object>;
      for (const key of Object.keys(listDeltas)) {
        const idKey = HerdrSnapshotDelta.LIST_IDS.get(key);
        if (idKey === undefined) {
          return undefined;
        }
        const before = prev[key];
        if (!Array.isArray(before)) {
          return undefined;
        }
        const items = before as Object[];
        const ids = HerdrSnapshotDelta.idsOf(items, idKey);
        if (ids === undefined) {
          return undefined;
        }
        const byId = new Map<string, Object>();
        for (let i = 0; i < ids.length; i++) {
          byId.set(ids[i], items[i]);
        }
        const ld = listDeltas[key];
        if (typeof ld !== 'object' || ld === null || Array.isArray(ld)) {
          return undefined;
        }
        const listDelta = ld as Record<string, Object>;

        if (listDelta['remove'] !== undefined) {
          const remove = Wire.strings(listDelta, 'remove');
          if (remove === undefined) {
            return undefined;
          }
          for (const id of remove) {
            byId.delete(id);
          }
        }

        if (listDelta['upsert'] !== undefined) {
          const upsert = listDelta['upsert'];
          if (!Array.isArray(upsert)) {
            return undefined;
          }
          for (const entry of upsert as Object[]) {
            if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) {
              return undefined;
            }
            const item = entry as Record<string, Object>;
            const id = Wire.str(item, idKey);
            if (id === undefined) {
              return undefined;
            }
            byId.set(id, item as Object);
          }
        }

        let order: string[] | undefined = undefined;
        if (listDelta['order'] !== undefined) {
          order = Wire.strings(listDelta, 'order');
          if (order === undefined) {
            return undefined;
          }
        } else {
          order = [];
          for (const id of ids) {
            if (byId.has(id)) {
              order.push(id);
            }
          }
        }

        // Every entry placed exactly once: a new one needs an order naming it.
        if (order.length !== byId.size) {
          return undefined;
        }
        const seen = new Map<string, boolean>();
        const list: Object[] = [];
        for (const id of order) {
          if (seen.has(id)) {
            return undefined;
          }
          seen.set(id, true);
          const entry = byId.get(id);
          if (entry === undefined) {
            return undefined;
          }
          list.push(entry);
        }
        next[key] = list;
      }
    }

    return next;
  }

  /** Ids of a list in order; undefined when an entry has none or one repeats. */
  private static idsOf(items: Object[], key: string): string[] | undefined {
    const seen = new Map<string, boolean>();
    const out: string[] = [];
    for (const entry of items) {
      if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) {
        return undefined;
      }
      const id = Wire.str(entry as Record<string, Object>, key);
      if (id === undefined || seen.has(id)) {
        return undefined;
      }
      seen.set(id, true);
      out.push(id);
    }
    return out;
  }
}

/** The home page's sections: Needs You, Working, then the settled chats, each
 *  in the workspaces' order. Port of Android's `AgentAttention`
 *  (`AgentsHomeView.kt`) cut to what the HarmonyOS list shows. */
export class AgentAttention {
  /** A tab's agent panes other than its lead pane, in herdr's order. */
  static furtherPanes(tab: HerdrTab, snapshot: HerdrSnapshot): HerdrPane[] {
    const lead = snapshot.leadPane(tab);
    const leadID = lead !== undefined ? lead.id : '';
    const out: HerdrPane[] = [];
    for (const p of snapshot.panesOf(tab)) {
      if (p.agent.length > 0 && p.id !== leadID) {
        out.push(p);
      }
    }
    return out;
  }

  /**
   * Splits a snapshot's workspaces' tabs into "working" (an agent at work
   * anywhere in the tab) and "settled" (everything else), in the workspaces'
   * order. Chats waiting on the user are left out (they are under Needs You),
   * and so are `pinned`. `pin` keeps the open chat in the section it was
   * opened from, as Android does.
   */
  static split(
    snapshot: HerdrSnapshot,
    workspaces: HerdrWorkspace[],
    urgent: HerdrPane[],
    pinID: string,
    pinWorking: boolean,
    pinned: string[]
  ): AttentionSplit {
    const listed = new Map<string, boolean>();
    for (const p of urgent) {
      listed.set(p.tabID, true);
    }
    for (const id of pinned) {
      listed.set(id, true);
    }
    const working: HerdrTab[] = [];
    const settled: HerdrTab[] = [];
    for (const ws of workspaces) {
      for (const tab of snapshot.tabsOf(ws)) {
        if (listed.has(tab.id)) {
          continue;
        }
        const busy = tab.id === pinID ? pinWorking : AgentAttention.isWorking(tab, snapshot);
        if (busy) {
          working.push(tab);
        } else {
          settled.push(tab);
        }
      }
    }
    return new AttentionSplit(working, settled);
  }

  /**
   * Whether an agent is at work in the tab, read from the panes as the desktop
   * does: a plain shell's busy prompt is not one, and an older herdr leaves
   * the tab's own status out. Port of `AgentAttention.isWorking`.
   */
  static isWorking(tab: HerdrTab, snapshot: HerdrSnapshot): boolean {
    for (const p of snapshot.panes) {
      if (p.agent.length > 0 && !p.sleeping && p.tabID === tab.id && p.agentStatus === AgentStatus.Working) {
        return true;
      }
    }
    return false;
  }

  /** One row per tab waiting on you, in the order its panes asked; the row
   *  opens the pane that asked first. Port of `AgentAttention.needsYou`. */
  static needsYou(snapshot: HerdrSnapshot, urgent: HerdrPane[]): NeedsYouRow[] {
    const seen = new Map<string, boolean>();
    const out: NeedsYouRow[] = [];
    for (const pane of urgent) {
      if (seen.has(pane.tabID)) {
        continue;
      }
      const tab = snapshot.tab(pane.tabID);
      if (tab !== undefined) {
        seen.set(pane.tabID, true);
        out.push(new NeedsYouRow(tab, pane));
      }
    }
    return out;
  }

  /**
   * The home page's ordering ("Needs You First", the `AgentSort.Status`
   * layout Android and iOS offer): Needs You first (questions, then agents
   * that quit, then finished ones), then the tabs at work, then the settled
   * ones, then the empty shells / unknown, in the workspaces' order.
   *
   * Evert thing in the snapshot that is a tab (or a bare pane with no tab)
   * appears exactly once across the three lists.
   */
  static homeOrder(snapshot: HerdrSnapshot, sort: AgentSort, pinned: string[] = []): HomeOrder {
    const urgent: HerdrPane[] = AgentAttention.waitingOnYou(snapshot);
    const needsYou = AgentAttention.needsYou(snapshot, urgent);
    const underNeeds = new Map<string, boolean>();
    for (const row of needsYou) {
      underNeeds.set(row.tab.id, true);
    }
    const isPinned = new Map<string, boolean>();
    const pinnedTabs: HerdrTab[] = [];
    for (const id of pinned) {
      const tab = snapshot.tab(id);
      if (tab !== undefined) {
        isPinned.set(id, true);
        pinnedTabs.push(tab);
      }
    }

    // Workspace order, as `HerdrSnapshot.workspaces(sort)` orders them.
    const workspaces = AgentAttention.sortedWorkspaces(snapshot, sort);
    const working: HerdrTab[] = [];
    const settled: HerdrTab[] = [];
    for (const ws of workspaces) {
      const tabs = AgentAttention.sortedTabs(snapshot, ws, sort);
      for (const tab of tabs) {
        if (underNeeds.has(tab.id) || isPinned.has(tab.id)) {
          continue;
        }
        if (AgentAttention.isWorking(tab, snapshot)) {
          working.push(tab);
        } else {
          settled.push(tab);
        }
      }
    }
    return new HomeOrder(needsYou, pinnedTabs, working, settled);
  }

  /** Needs You out of a snapshot: every question and the agents that quit,
   *  less a finished agent. A finished agent is news, not a request: it waits
   *  in Settled with its dot. Port of `AgentsModel.waitingOnYou`. */
  static waitingOnYou(snapshot: HerdrSnapshot): HerdrPane[] {
    const out: HerdrPane[] = [];
    for (const pane of snapshot.needsYou()) {
      if (pane.agent.length > 0 && pane.agentStatus === AgentStatus.Done) {
        continue;
      }
      out.push(pane);
    }
    return out;
  }

  /** Every workspace with its tabs in the chosen sort order, for the home's
   *  "By Workspace" layout. Port of `AgentsHomeView`'s by-workspace list. */
  static byWorkspace(snapshot: HerdrSnapshot, sort: AgentSort): WorkspaceGroup[] {
    const out: WorkspaceGroup[] = [];
    for (const ws of AgentAttention.sortedWorkspaces(snapshot, sort)) {
      out.push(new WorkspaceGroup(ws, AgentAttention.sortedTabs(snapshot, ws, sort)));
    }
    return out;
  }

  /** Finishes agents not opened since, newest first (not shown by the first
   *  cut, which has no "opened" bookkeeping; kept for the copy on the row). */
  static doneUnread(snapshot: HerdrSnapshot): HerdrPane[] {
    const out: HerdrPane[] = [];
    for (const p of snapshot.panes) {
      if (p.agent.length > 0 && p.agentStatus === AgentStatus.Done) {
        out.push(p);
      }
    }
    out.sort((a: HerdrPane, b: HerdrPane) => b.lastActive - a.lastActive);
    return out;
  }

  private static sortedWorkspaces(snapshot: HerdrSnapshot, sort: AgentSort): HerdrWorkspace[] {
    const list = snapshot.workspaces.slice();
    if (sort === AgentSort.Status) {
      list.sort((a: HerdrWorkspace, b: HerdrWorkspace) =>
        AgentStatuses.rank(snapshot.statusOf(a)) - AgentStatuses.rank(snapshot.statusOf(b)));
    } else if (sort === AgentSort.Name) {
      list.sort((a: HerdrWorkspace, b: HerdrWorkspace) => a.label.localeCompare(b.label));
    }
    return list;
  }

  private static sortedTabs(snapshot: HerdrSnapshot, ws: HerdrWorkspace, sort: AgentSort): HerdrTab[] {
    const tabs = snapshot.tabsOf(ws);
    if (sort === AgentSort.Status) {
      tabs.sort((a: HerdrTab, b: HerdrTab) => AgentStatuses.rank(a.agentStatus) - AgentStatuses.rank(b.agentStatus));
    } else if (sort === AgentSort.Name) {
      tabs.sort((a: HerdrTab, b: HerdrTab) => a.displayName().localeCompare(b.displayName()));
    }
    return tabs;
  }
}

/** One workspace and the chats (tabs) under it, for the home's "By Workspace"
 *  layout (Android's `byWorkspace`). */
export class WorkspaceGroup {
  workspace: HerdrWorkspace;
  tabs: HerdrTab[];

  constructor(workspace: HerdrWorkspace, tabs: HerdrTab[]) {
    this.workspace = workspace;
    this.tabs = tabs;
  }
}

/** What a chat row says about its state, in the words the clients use:
 *  "needs you" (blocked), "working", "done", "idle" (idle or unknown), and
 *  "gone" for a pane whose agent quit mid-turn. Port of the status wording in
 *  `AgentsHomeView.kt` (needs you / working / idle / gone). */
export class AgentStatusView {
  static label(pane: HerdrPane): string {
    if (pane.exited()) {
      return 'gone';
    }
    if (pane.agent.length === 0) {
      return 'shell';
    }
    switch (pane.agentStatus) {
      case AgentStatus.Blocked:
        return 'needs you';
      case AgentStatus.Working:
        return 'working';
      case AgentStatus.Done:
        return 'done';
      case AgentStatus.Idle:
        return 'idle';
      default:
        return 'idle';
    }
  }
}

/** The result of `AgentAttention.split`. */
export class AttentionSplit {
  working: HerdrTab[];
  settled: HerdrTab[];

  constructor(working: HerdrTab[], settled: HerdrTab[]) {
    this.working = working;
    this.settled = settled;
  }
}

/** One row under Needs You: the tab, and the pane that asked first. */
export class NeedsYouRow {
  tab: HerdrTab;
  pane: HerdrPane;

  constructor(tab: HerdrTab, pane: HerdrPane) {
    this.tab = tab;
    this.pane = pane;
  }
}

/** The sections the Agents home shows, in order: Needs You, Pinned, Working,
 *  Settled. A pinned chat stays on top whatever its agent is doing, and is
 *  under Needs You as well while it waits on you. */
export class HomeOrder {
  needsYou: NeedsYouRow[];
  pinned: HerdrTab[];
  working: HerdrTab[];
  settled: HerdrTab[];

  constructor(needsYou: NeedsYouRow[], pinned: HerdrTab[], working: HerdrTab[], settled: HerdrTab[]) {
    this.needsYou = needsYou;
    this.pinned = pinned;
    this.working = working;
    this.settled = settled;
  }
}

/** What one `/ws/herdr?delta=1` message did to the feed. */
export enum FeedKind {
  /** A whole snapshot (first message, or after a reconnect). */
  Snapshot = 'snapshot',
  /** A delta that was applied to the held snapshot. */
  Delta = 'delta',
  /** `{type:'herdr', online, reason}` — herdr went up or down. */
  Herdr = 'herdr',
  /** Other messages (pins, groups, later, migrate, ...): not read here. */
  Other = 'other',
  /** A delta that didn't fit the held snapshot (wrong seq, unknown list, a
   *  new entry without an order): the socket must redial for a whole one. */
  Mismatch = 'mismatch'
}

/** The outcome of `HerdrFeed.handle` for one message. */
export class FeedResult {
  kind: FeedKind = FeedKind.Other;
  /** The snapshot JSON for `Snapshot` / `Delta` (undefined for a mismatch). */
  raw: Record<string, Object> | undefined = undefined;
  envelope: HerdrEnvelope | undefined = undefined;

  static other(envelope: HerdrEnvelope): FeedResult {
    const result = new FeedResult();
    result.kind = FeedKind.Other;
    result.envelope = envelope;
    return result;
  }
}

/**
 * The pure half of `/ws/herdr?delta=1`: the held snapshot and its `seq`, and
 * the snapshot → snapshot_delta → herdr message decoder. Kept free of the
 * network modules so it is unit-tested on the host previewer;
 * `core/networking/HerdrClient.ets` owns the socket and calls this.
 */
export class HerdrFeed {
  private raw: Record<string, Object> | undefined = undefined;
  private seq: number = 0;

  /** Applies one parsed socket message. A `snapshot` replaces the held JSON;
   *  a `snapshot_delta` must carry `seq == held + 1` and fit the held
   *  topology, else `FeedKind.Mismatch` and the held JSON is dropped so the
   *  next dial starts from a whole snapshot (Android behaviour). */
  handle(envelope: HerdrEnvelope): FeedResult {
    const result = new FeedResult();
    result.envelope = envelope;
    if (envelope.type === 'snapshot') {
      const raw = Wire.obj(envelope.raw, 'snapshot') ?? {};
      this.raw = raw;
      this.seq = envelope.seq;
      result.kind = FeedKind.Snapshot;
      result.raw = raw;
      return result;
    }
    if (envelope.type === 'snapshot_delta') {
      const prev = this.raw;
      const fits = envelope.hasSeq && prev !== undefined && envelope.seq === this.seq + 1;
      const next = fits ? HerdrSnapshotDelta.apply(envelope.raw, prev as Record<string, Object>) : undefined;
      if (next === undefined) {
        this.raw = undefined;
        result.kind = FeedKind.Mismatch;
        return result;
      }
      this.raw = next;
      this.seq = envelope.seq;
      result.kind = FeedKind.Delta;
      result.raw = next;
      return result;
    }
    if (envelope.type === 'herdr') {
      result.kind = FeedKind.Herdr;
      return result;
    }
    return FeedResult.other(envelope);
  }

  /** The held snapshot JSON (undefined before the first snapshot). */
  held(): Record<string, Object> | undefined {
    return this.raw;
  }

  /** The held snapshot's seq. */
  heldSeq(): number {
    return this.seq;
  }
}

/** Chat page merging: an older page is prepended, a live page is upserted,
 *  de-duplicated by id — the same rules `AgentChatModel.replace` /
 *  `upsert` and `loadUntil` apply in `AgentsModel.kt`. */
export class ChatPageMerge {
  /** A fresh page (or a live delta): items in order, first occurrence of each
   *  id kept, later duplicate updated in place. */
  static replace(all: AgentChatItem[]): AgentChatItem[] {
    const out: AgentChatItem[] = [];
    const index = new Map<string, number>();
    for (const item of all) {
      const at = index.get(item.id);
      if (at !== undefined) {
        out[at] = item;
      } else {
        index.set(item.id, out.length);
        out.push(item);
      }
    }
    return out;
  }

  /** Prepends the older items to the shown ones, keeping the order of `older`
   *  and dropping any id `current` already holds. */
  static prepend(older: AgentChatItem[], current: AgentChatItem[]): AgentChatItem[] {
    const seen = new Map<string, boolean>();
    for (const item of current) {
      seen.set(item.id, true);
    }
    const head: AgentChatItem[] = [];
    for (const item of older) {
      if (!seen.has(item.id)) {
        seen.set(item.id, true);
        head.push(item);
      }
    }
    return head.concat(current);
  }

  /** Upserts `fresh` into `current` by id: a known id is replaced in place, a
   *  new one appended. */
  static upsert(current: AgentChatItem[], fresh: AgentChatItem[]): AgentChatItem[] {
    const out: AgentChatItem[] = current.slice();
    const index = new Map<string, number>();
    for (let i = 0; i < out.length; i++) {
      if (!index.has(out[i].id)) {
        index.set(out[i].id, i);
      }
    }
    for (const item of fresh) {
      const at = index.get(item.id);
      if (at !== undefined) {
        out[at] = item;
      } else {
        index.set(item.id, out.length);
        out.push(item);
      }
    }
    return out;
  }
}

/** The `[Board context]` folding for chat bubbles: the person's words are
 *  before the marker, Alma's note after it. Port of Android `BoardContext`. */
export class BoardContextFold {
  static readonly MARKER: string = '\n\n---\n[Board context]';

  static split(text: string): BoardSplitResult {
    const at = text.indexOf(BoardContextFold.MARKER);
    if (at < 0) {
      return new BoardSplitResult(text, '');
    }
    return new BoardSplitResult(text.substring(0, at), text.substring(at + BoardContextFold.MARKER.length).trim());
  }

  /** What a bubble shows. */
  static shown(text: string): string {
    return BoardContextFold.split(text).text;
  }
}

export class BoardSplitResult {
  text: string;
  context: string;

  constructor(text: string, context: string) {
    this.text = text;
    this.context = context;
  }
}
