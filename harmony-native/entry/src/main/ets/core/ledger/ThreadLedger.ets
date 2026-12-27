import { ChatMessage, ChatThread } from './ChatModels';

/**
 * The thread state ledger: one reconciliation rulebook for a thread's message
 * list.
 *
 * Port of `shared/lib/threadStateLedger.ts` (482 lines, 46 test cases) and its
 * mobile shape from `android-native/.../chat/ThreadLedger.kt` and
 * `ios-native/Alma/Chat/ThreadLedger.swift`.
 *
 * The invariant everything else follows:
 *
 *   A snapshot may only remove a message it can prove is outdated — the id is
 *   tombstoned, or the snapshot came from a server fetch REQUESTED AFTER that
 *   message's last live write. Everything else is merge-only, and cache
 *   patches never touch the message list at all.
 *
 * Row identity is the *send* (`metadata.optimisticId ?? id`), never the id: the
 * id changes when the server's row takes the placeholder's place
 * (postmortem/364).
 */
export class ThreadLedger {
  static readonly BOUND: number = 1000;
  static readonly PENDING_REPLACEMENT_TTL_MS: number = 5 * 60 * 1000;
  static readonly VANISH_GUARD_WINDOW_MS: number = 10 * 60 * 1000;

  private readonly liveWrites: Map<string, number> = new Map<string, number>();
  private readonly tombstones: Map<string, number> = new Map<string, number>();
  private readonly pathDropped: Map<string, number> = new Map<string, number>();
  private readonly pendingReplacements: Map<string, number> = new Map<string, number>();
  private readonly handshakeStamps: Map<string, number> = new Map<string, number>();

  private fetchSeq: number = 0;
  private appliedSeq: number = 0;

  // ---- live writes, tombstones, path-dropped -------------------------------

  /** Record that a live WebSocket event wrote this message. */
  markLiveWrite(id: string, now: number = Date.now()): void {
    this.liveWrites.set(id, now);
    // A message that just got written is present again by definition.
    this.pathDropped.delete(id);
    ThreadLedger.bound(this.liveWrites);
  }

  liveWriteTime(id: string): number | undefined {
    return this.liveWrites.get(id);
  }

  /** Record an intentional removal (deletion, rollback). */
  addTombstone(id: string, now: number = Date.now()): void {
    this.tombstones.set(id, now);
    ThreadLedger.bound(this.tombstones);
  }

  isTombstoned(id: string): boolean {
    return this.tombstones.has(id);
  }

  markPathDropped(id: string, now: number = Date.now()): void {
    this.pathDropped.set(id, now);
    ThreadLedger.bound(this.pathDropped);
  }

  isPathDropped(id: string): boolean {
    return this.pathDropped.has(id);
  }

  // ---- regeneration (pending replacement) ----------------------------------

  markPendingReplacement(id: string, now: number = Date.now()): void {
    this.pendingReplacements.set(id, now);
    ThreadLedger.bound(this.pendingReplacements);
  }

  clearPendingReplacement(id: string): void {
    this.pendingReplacements.delete(id);
  }

  isPendingReplacement(id: string, now: number = Date.now()): boolean {
    const at = this.pendingReplacements.get(id);
    if (at === undefined) {
      return false;
    }
    if (now - at > ThreadLedger.PENDING_REPLACEMENT_TTL_MS) {
      this.pendingReplacements.delete(id);
      return false;
    }
    return true;
  }

  /** Test-only reset. */
  resetForTests(): void {
    this.liveWrites.clear();
    this.tombstones.clear();
    this.pathDropped.clear();
    this.pendingReplacements.clear();
    this.handshakeStamps.clear();
    this.fetchSeq = 0;
    this.appliedSeq = 0;
  }

  // ---- route-entry fence ---------------------------------------------------

  /**
   * A route-entry cache may seed an empty live state only when the snapshot was
   * requested after that navigation began.
   */
  static isFreshThreadEntrySnapshot(snapshotThreadId: string, expectedThreadId: string | undefined,
    fetchRequestedAt: number | undefined, entryFence: number): boolean {
    return snapshotThreadId === expectedThreadId && fetchRequestedAt !== undefined && fetchRequestedAt > entryFence;
  }

  /** A genuine, not-yet-applied server fetch for the currently-entered route. */
  static isGenuineEntryFetch(snapshotThreadId: string, expectedThreadId: string | undefined,
    fetchRequestedAt: number | undefined, entryFence: number, lastAppliedFetchStamp: number | undefined): boolean {
    return ThreadLedger.isFreshThreadEntrySnapshot(snapshotThreadId, expectedThreadId, fetchRequestedAt, entryFence)
      && fetchRequestedAt !== lastAppliedFetchStamp;
  }

  /**
   * How the renderer should fold an incoming thread object into live state.
   * Precedence matters:
   *   1. a genuine entry fetch -> reconcile
   *   2. no live state and not the owning handshake -> block
   *   3. otherwise -> cache-metadata
   */
  static decideSnapshotApplication(isGenuineFetch: boolean, hasLiveState: boolean, isNewChatHandshake: boolean): string {
    if (isGenuineFetch) {
      return 'reconcile';
    }
    if (!hasLiveState && !isNewChatHandshake) {
      return 'block';
    }
    return 'cache-metadata';
  }

  /**
   * A new-chat handshake is the one exemption from the route-entry fence: the
   * pre-warmed cache is allowed to seed live state, but only for the navigation
   * that claimed it, not for every later entry into the same thread.
   */
  isActiveNewChatHandshake(threadId: string | undefined, entryFence: number, cached: ChatThread | undefined): boolean {
    if (threadId === undefined || threadId.length === 0) {
      return false;
    }
    let hasPreview = false;
    if (cached !== undefined) {
      for (const m of cached.messages) {
        if (m.isOptimistic() && m.metadata.fromNewChatPreview) {
          hasPreview = true;
          break;
        }
      }
    }
    if (!hasPreview) {
      // Superseded by real data: drop the claim so the map cannot grow.
      this.handshakeStamps.delete(threadId);
      return false;
    }
    const claimedBy = this.handshakeStamps.get(threadId);
    if (claimedBy === undefined) {
      this.handshakeStamps.set(threadId, entryFence);
      return true;
    }
    return claimedBy === entryFence;
  }

  // ---- merging -------------------------------------------------------------

  /**
   * Merge a single live message into a thread.
   *
   * Precedence: same id -> optimisticId claim -> depth+role (role must match) ->
   * same slotId truncate-and-drop -> append.
   */
  merge(incoming: ChatMessage, list: ChatMessage[]): ChatMessage[] {
    if (incoming.threadId.length > 0) {
      // The caller passes the list for one thread; nothing else to check here.
    }
    let message = incoming;

    let i = list.findIndex((m: ChatMessage) => m.id === message.id);
    if (i >= 0) {
      const existingSlot = list[i].metadata.slotId;
      if (existingSlot !== undefined && existingSlot !== message.metadata.slotId) {
        message = message.withSlotFrom(list[i]);
      }
      list[i] = message;
      return list;
    }

    // Exact reconciliation: the server echoes the client's optimistic id in
    // metadata.optimisticId, so the persisted row claims its bubble.
    const claimedId = message.metadata.optimisticId;
    if (claimedId !== undefined && claimedId.length > 0) {
      i = list.findIndex((m: ChatMessage) => m.id === claimedId && m.isOptimistic());
      if (i >= 0) {
        message = message.withSlotFrom(list[i]);
        list[i] = message;
        return list;
      }
    }

    // Legacy positional match: role must agree, or a streaming assistant row
    // at the same depth would swallow the optimistic user bubble.
    const depth = message.metadata.depth;
    if (depth !== undefined) {
      i = list.findIndex((m: ChatMessage) =>
        m.isOptimistic() && m.metadata.depth === depth && m.role === message.role);
      if (i >= 0) {
        message = message.withSlotFrom(list[i]);
        list[i] = message;
        return list;
      }
    }

    // The incoming message replaces this slot (new version / edit-resend):
    // everything from the slot onward leaves the active path by server
    // authority, recorded so the vanish guard does not resurrect it.
    const slot = message.metadata.slotId;
    if (slot !== undefined && slot.length > 0) {
      i = list.findIndex((m: ChatMessage) => m.slotId() === slot && m.id !== message.id);
      if (i >= 0) {
        for (let k = i; k < list.length; k++) {
          if (list[k].id !== message.id) {
            this.markPathDropped(list[k].id);
          }
        }
        list.splice(i, list.length - i);
        list.push(message);
        return list;
      }
    }

    list.push(message);
    return list;
  }

  // ---- fetch sequencing ----------------------------------------------------

  /** Call before the request goes out; `requestedAt` is the recency fence. */
  beginFetch(now: number = Date.now()): FetchTicket {
    this.fetchSeq += 1;
    return new FetchTicket(this.fetchSeq, now);
  }

  /**
   * Fold a landed fetch into `prev`, the live list. A fetch that started before
   * one that already applied is stale and changes nothing.
   */
  applyFetch(ticket: FetchTicket, prev: ChatMessage[], snapshot: ChatMessage[],
    snapshotPath: string[], livePath: string[]): Applied | undefined {
    if (ticket.seq <= this.appliedSeq) {
      return undefined;
    }
    this.appliedSeq = ticket.seq;
    const reconciled = this.reconcile(prev, snapshot, ticket.requestedAt);
    if (snapshotPath.length === 0) {
      return new Applied(reconciled.messages, [], reconciled.dropped);
    }
    const ids = new Set<string>();
    for (const m of reconciled.messages) {
      ids.add(m.id);
    }
    const known = new Set<string>(snapshotPath);
    const liveOnly = new Set<string>();
    for (const id of livePath) {
      if (!known.has(id) && ids.has(id)) {
        liveOnly.add(id);
      }
    }
    const path = ThreadLedger.withLiveIds(snapshotPath, livePath, liveOnly);
    return new Applied(ThreadLedger.orderedKeepingExtras(reconciled.messages, path), path, reconciled.dropped);
  }

  /**
   * A refetch asks only for the end of the path; the rows held before that
   * window come along in front of it, so the window never reads as the computer
   * removing them.
   */
  withHeldPrefix(held: ChatMessage[], window: ChatMessage[], offset: number | undefined,
    serverPath: string[], requestedAt: number): Windowed {
    if (offset === undefined) {
      return new Windowed(window, 0);
    }
    if (offset <= 0 || held.length === 0) {
      return new Windowed(window, Math.max(0, offset));
    }
    const inWindow = new Set<string>();
    for (const m of window) {
      inWindow.add(m.id);
    }
    let k = -1;
    for (let i = 0; i < held.length; i++) {
      if (inWindow.has(held[i].id)) {
        k = i;
        break;
      }
    }
    if (k <= 0) {
      return new Windowed(window, offset);
    }
    // A path that does not line up with the window cannot vouch for anything.
    if (offset >= serverPath.length || serverPath[offset] !== window[0]?.id) {
      const prefix: ChatMessage[] = [];
      for (let i = 0; i < k; i++) {
        if (!this.isTombstoned(held[i].id)) {
          prefix.push(held[i]);
        }
      }
      return new Windowed(prefix.concat(window), Math.max(0, offset - prefix.length));
    }
    const prefix: ChatMessage[] = [];
    let i = offset - 1;
    for (let j = k - 1; j >= 0; j--) {
      const m = held[j];
      if (this.isTombstoned(m.id)) {
        continue;
      }
      if (i >= 0 && serverPath[i] === m.id) {
        prefix.push(m);
        i -= 1;
      } else if (!this.snapshotIsCurrent(m.id, requestedAt)) {
        prefix.push(m);
      } else {
        break;
      }
    }
    prefix.reverse();
    return new Windowed(prefix.concat(window), i + 1);
  }

  /** Whether a fetch requested at `requestedAt` may stand in for `id`'s content. */
  snapshotIsCurrent(id: string, requestedAt: number): boolean {
    const live = this.liveWrites.get(id);
    return live === undefined || live <= requestedAt;
  }

  /** Reconcile a server snapshot requested at `requestedAt` against the live list. */
  reconcile(prev: ChatMessage[] | undefined, snapshot: ChatMessage[], requestedAt: number): Reconciled {
    if (prev === undefined) {
      const kept: ChatMessage[] = [];
      for (const m of snapshot) {
        if (!this.isTombstoned(m.id)) {
          kept.push(m);
        }
      }
      return new Reconciled(kept, []);
    }

    const prevById = new Map<string, ChatMessage>();
    for (const m of prev) {
      prevById.set(m.id, m);
    }

    const base: ChatMessage[] = [];
    for (const snap of snapshot) {
      if (this.isTombstoned(snap.id)) {
        continue;
      }
      const live = prevById.get(snap.id);
      if (live === undefined) {
        base.push(snap);
        continue;
      }
      const liveTime = this.liveWrites.get(snap.id) ?? 0;
      let chosen = liveTime > requestedAt ? live : snap;
      const liveSlot = live.metadata.slotId;
      if (liveSlot !== undefined && chosen.metadata.slotId !== liveSlot) {
        chosen = chosen.withSlotFrom(live);
      }
      base.push(chosen);
    }

    const dropped: string[] = [];
    const baseIds = new Set<string>();
    const baseSlots = new Set<string>();
    const baseOptimistic = new Set<string>();
    for (const m of base) {
      baseIds.add(m.id);
      baseSlots.add(m.slotId());
      if (m.metadata.optimisticId !== undefined) {
        baseOptimistic.add(m.metadata.optimisticId);
      }
    }

    const merged: ChatMessage[] = base.slice();
    for (let k = 0; k < prev.length; k++) {
      const p = prev[k];
      if (baseIds.has(p.id) || this.isTombstoned(p.id)) {
        continue;
      }
      if (p.isOptimistic()) {
        if (baseOptimistic.has(p.id) || baseSlots.has(p.slotId())) {
          continue;
        }
        this.mergeHeld(p, k, prev, merged);
        continue;
      }
      const liveTime = this.liveWrites.get(p.id) ?? 0;
      if (liveTime > requestedAt) {
        this.mergeHeld(p, k, prev, merged);
      } else {
        dropped.push(p.id);
        this.markPathDropped(p.id);
      }
    }
    return new Reconciled(merged, dropped);
  }

  /**
   * `merge` for a message the list already held that a snapshot lacks: it goes
   * back before the first row that followed it in prev and is still in the
   * list, not at the end where a reply streaming to it would end up below it.
   */
  private mergeHeld(m: ChatMessage, k: number, prev: ChatMessage[], list: ChatMessage[]): void {
    const n = list.length;
    this.merge(m, list);
    if (list.length !== n + 1 || list[list.length - 1].id !== m.id) {
      return;
    }
    const last = list.length - 1;
    for (let j = k + 1; j < prev.length; j++) {
      const after = prev[j];
      for (let i = 0; i < last; i++) {
        const candidate = list[i];
        if (candidate.id === after.id || (after.isOptimistic() && candidate.metadata.optimisticId === after.id)) {
          const moved = list[last];
          list.splice(last, 1);
          list.splice(i, 0, moved);
          return;
        }
      }
    }
  }

  // ---- cache metadata ------------------------------------------------------

  /**
   * Apply a cache-originated thread object to live state: thread METADATA only.
   * Cache copies never receive streamed messages, so their message arrays are
   * chronically stale and must never replace the live list.
   */
  applyCacheMetadata(prev: ChatThread | undefined, cached: ChatThread): ChatThread {
    if (prev === undefined || prev.id !== cached.id) {
      const kept: ChatMessage[] = [];
      for (const m of cached.messages) {
        if (!this.isTombstoned(m.id)) {
          kept.push(m);
        }
      }
      return cached.withMessages(kept);
    }
    return cached.withMessages(prev.messages);
  }

  // ---- vanish guard --------------------------------------------------------

  /**
   * Last-resort vanish guard: messages that disappeared without any legitimate
   * cause. Any non-empty result is a bug in whatever produced `next`.
   */
  findIllegitimatelyLostMessages(prev: ChatThread, next: ChatThread, now: number = Date.now()): ChatMessage[] {
    if (prev.id !== next.id) {
      return [];
    }
    const nextIds = new Set<string>();
    const nextSlots = new Set<string>();
    for (const m of next.messages) {
      nextIds.add(m.id);
      nextSlots.add(m.slotId());
    }
    const lost: ChatMessage[] = [];
    for (const m of prev.messages) {
      if (nextIds.has(m.id)) {
        continue;
      }
      if (m.isOptimistic()) {
        continue;
      }
      if (nextSlots.has(m.slotId())) {
        continue;
      }
      if (this.isTombstoned(m.id)) {
        continue;
      }
      if (this.isPathDropped(m.id)) {
        continue;
      }
      if (this.isPendingReplacement(m.id, now)) {
        continue;
      }
      const liveTime = this.liveWrites.get(m.id);
      if (liveTime !== undefined && now - liveTime < ThreadLedger.VANISH_GUARD_WINDOW_MS) {
        lost.push(m);
      }
    }
    return lost;
  }

  /** Restore lost messages where they stood in prev (without prev: merged as new). */
  restoreLostMessages(next: ChatThread, lost: ChatMessage[], prev?: ChatThread): ChatThread {
    if (lost.length === 0) {
      return next;
    }
    const at = new Map<string, number>();
    if (prev !== undefined) {
      for (let i = 0; i < prev.messages.length; i++) {
        at.set(prev.messages[i].id, i);
      }
    }
    let merged = next;
    for (const message of lost) {
      const index = at.get(message.id);
      if (prev !== undefined && index !== undefined) {
        const list = merged.messages.slice();
        this.mergeHeld(message, index, prev.messages, list);
        merged = merged.withMessages(list);
      } else {
        const list = merged.messages.slice();
        this.merge(message, list);
        merged = merged.withMessages(list);
      }
    }
    return merged;
  }

  // ---- ordering helpers ----------------------------------------------------

  /** The server's active path decides the order; the rest follow as they came. */
  static orderedByPath(list: ChatMessage[], path: string[]): ChatMessage[] {
    if (path.length === 0 || list.length < 2) {
      return list;
    }
    const rank = new Map<string, number>();
    for (let i = 0; i < path.length; i++) {
      if (!rank.has(path[i])) {
        rank.set(path[i], i);
      }
    }
    const onPath: ChatMessage[] = [];
    const extras: ChatMessage[] = [];
    for (const m of list) {
      if (rank.has(m.id)) {
        onPath.push(m);
      } else {
        extras.push(m);
      }
    }
    onPath.sort((a: ChatMessage, b: ChatMessage) => (rank.get(a.id) ?? 0) - (rank.get(b.id) ?? 0));
    const ordered = onPath.concat(extras);
    let same = true;
    for (let i = 0; i < list.length; i++) {
      if (ordered[i].id !== list[i].id) {
        same = false;
        break;
      }
    }
    return same ? list : ordered;
  }

  /** `path` with the live ids the snapshot is too old to know. */
  static withLiveIds(path: string[], livePath: string[], live: Set<string>): string[] {
    if (live.size === 0) {
      return path;
    }
    const out = path.slice();
    for (let k = 0; k < livePath.length; k++) {
      const id = livePath[k];
      if (!live.has(id)) {
        continue;
      }
      let next: string | undefined = undefined;
      for (let j = k + 1; j < livePath.length; j++) {
        if (out.indexOf(livePath[j]) >= 0) {
          next = livePath[j];
          break;
        }
      }
      const at = next === undefined ? out.length : out.indexOf(next);
      out.splice(at, 0, id);
    }
    return out;
  }

  /** `orderedByPath`, keeping unlisted rows before the row that followed them. */
  static orderedKeepingExtras(list: ChatMessage[], path: string[]): ChatMessage[] {
    const ordered = ThreadLedger.orderedByPath(list, path);
    if (ordered === list) {
      return list;
    }
    const rank = new Set<string>(path);
    const out: ChatMessage[] = [];
    for (const m of ordered) {
      if (rank.has(m.id)) {
        out.push(m);
      }
    }
    for (let i = 0; i < list.length; i++) {
      const m = list[i];
      if (rank.has(m.id)) {
        continue;
      }
      let next: ChatMessage | undefined = undefined;
      for (let j = i + 1; j < list.length; j++) {
        if (rank.has(list[j].id)) {
          next = list[j];
          break;
        }
      }
      let at = -1;
      if (next !== undefined) {
        at = out.findIndex((o: ChatMessage) => o.id === next?.id);
      }
      out.splice(at < 0 ? out.length : at, 0, m);
    }
    return out;
  }

  /**
   * A live row just added at the end: moved up to where the active path puts
   * it if it is older than rows already shown, else left where it came.
   */
  static placedByPath(list: ChatMessage[], path: string[]): ChatMessage[] {
    if (path.length === 0 || list.length < 2) {
      return list;
    }
    const last = list[list.length - 1];
    const r = path.indexOf(last.id);
    if (r < 0) {
      return list;
    }
    const rank = new Map<string, number>();
    for (let i = 0; i < path.length; i++) {
      if (!rank.has(path[i])) {
        rank.set(path[i], i);
      }
    }
    let at = -1;
    for (let i = 0; i < list.length - 1; i++) {
      const rankI = rank.get(list[i].id);
      if (rankI !== undefined && rankI > r) {
        at = i;
        break;
      }
    }
    if (at < 0) {
      return list;
    }
    const out = list.slice();
    out.splice(out.length - 1, 1);
    out.splice(at, 0, last);
    return out;
  }

  private static bound(map: Map<string, number>): void {
    if (map.size <= ThreadLedger.BOUND) {
      return;
    }
    const excess = map.size - ThreadLedger.BOUND;
    let i = 0;
    for (const key of map.keys()) {
      map.delete(key);
      i += 1;
      if (i >= excess) {
        break;
      }
    }
  }
}

/** One server fetch: its place in line and when it was requested. */
export class FetchTicket {
  readonly seq: number;
  readonly requestedAt: number;

  constructor(seq: number, requestedAt: number) {
    this.seq = seq;
    this.requestedAt = requestedAt;
  }
}

export class Reconciled {
  readonly messages: ChatMessage[];
  readonly dropped: string[];

  constructor(messages: ChatMessage[], dropped: string[]) {
    this.messages = messages;
    this.dropped = dropped;
  }
}

export class Applied {
  readonly messages: ChatMessage[];
  readonly activePath: string[];
  readonly dropped: string[];

  constructor(messages: ChatMessage[], activePath: string[], dropped: string[]) {
    this.messages = messages;
    this.activePath = activePath;
    this.dropped = dropped;
  }
}

export class Windowed {
  readonly snapshot: ChatMessage[];
  readonly earlier: number;

  constructor(snapshot: ChatMessage[], earlier: number) {
    this.snapshot = snapshot;
    this.earlier = earlier;
  }
}
