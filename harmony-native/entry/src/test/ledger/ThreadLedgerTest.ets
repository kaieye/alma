import { describe, it, expect } from '@ohos/hypium';
import { ThreadLedger, FetchTicket } from '../../main/ets/core/ledger/ThreadLedger';
import { ChatMessage, ChatMessageMetadata, ChatThread } from '../../main/ets/core/ledger/ChatModels';

/**
 * The thread ledger's contract, ported from `shared/lib/threadStateLedger.test.ts`
 * (46 cases there). These are the invariants every client is held to:
 *
 *   A snapshot may only remove a message it can prove is outdated — the id is
 *   tombstoned, or the snapshot came from a server fetch REQUESTED AFTER that
 *   message's last live write. Everything else is merge-only.
 *
 * The expected values are the TypeScript table's, so a green run here means the
 * ArkTS ledger agrees with the spec rather than with itself.
 */
function msg(id: string, role: string, overrides?: Partial<ChatMessageMetadata>): ChatMessage {
  const meta = new ChatMessageMetadata();
  if (overrides !== undefined) {
    meta.slotId = overrides.slotId;
    meta.optimisticId = overrides.optimisticId;
    meta.depth = overrides.depth;
    meta.fromNewChatPreview = overrides.fromNewChatPreview ?? false;
  }
  return new ChatMessage(id, 't1', role, meta);
}

function thread(messages: ChatMessage[]): ChatThread {
  return new ChatThread('t1', messages);
}

function ids(list: ChatMessage[]): string[] {
  const out: string[] = [];
  for (const m of list) {
    out.push(m.id);
  }
  return out;
}

function joinIds(list: ChatMessage[]): string {
  return ids(list).join(',');
}

export default function threadLedgerTest() {
  describe('ThreadLedger reconcile', () => {
    it('keeps messages live-written after the fetch was requested', 0, () => {
      const ledger = new ThreadLedger();
      const requestedAt = Date.now() - 1000;
      ledger.markLiveWrite('assistant1');
      const live = thread([msg('user1', 'user'), msg('assistant1', 'assistant')]);
      const staleFetch = thread([msg('user1', 'user')]);

      const result = ledger.reconcile(live.messages, staleFetch.messages, requestedAt);
      expect(joinIds(result.messages)).assertEqual('user1,assistant1');
    });

    it('drops messages the server authoritatively excluded', 0, () => {
      const ledger = new ThreadLedger();
      ledger.markLiveWrite('assistant1-v1');
      const requestedAt = Date.now() + 1000;
      const live = thread([msg('user1', 'user'), msg('assistant1-v1', 'assistant')]);
      const newBranch = thread([msg('user1', 'user'), msg('assistant1-v2', 'assistant')]);

      const result = ledger.reconcile(live.messages, newBranch.messages, requestedAt);
      expect(joinIds(result.messages)).assertEqual('user1,assistant1-v2');
      expect(result.dropped.join(',')).assertEqual('assistant1-v1');
      // The vanish guard must not resurrect a path-dropped message.
      const lost = ledger.findIllegitimatelyLostMessages(live, thread(result.messages));
      expect(lost.length).assertEqual(0);
    });

    it('never resurrects tombstoned messages from a snapshot', 0, () => {
      const ledger = new ThreadLedger();
      ledger.addTombstone('deleted1');
      const live = thread([msg('user1', 'user')]);
      const snap = thread([msg('user1', 'user'), msg('deleted1', 'assistant')]);

      const result = ledger.reconcile(live.messages, snap.messages, Date.now());
      expect(joinIds(result.messages)).assertEqual('user1');
    });

    it('keeps an optimistic placeholder whose counterpart has not broadcast yet', 0, () => {
      const ledger = new ThreadLedger();
      const optimistic = msg('optimistic-9', 'user', { depth: 2, slotId: 'optimistic-9' });
      const live = thread([msg('user1', 'user'), optimistic]);
      const snap = thread([msg('user1', 'user')]);

      const kept = ledger.reconcile(live.messages, snap.messages, Date.now());
      expect(joinIds(kept.messages)).assertEqual('user1,optimistic-9');
    });

    it('drops the optimistic placeholder once its slot is taken', 0, () => {
      const ledger = new ThreadLedger();
      const optimistic = msg('optimistic-9', 'user', { depth: 2, slotId: 'optimistic-9' });
      const live = thread([msg('user1', 'user'), optimistic]);
      const real = msg('user2', 'user', { depth: 2, slotId: 'optimistic-9' });
      const snap2 = thread([msg('user1', 'user'), real]);

      const superseded = ledger.reconcile(live.messages, snap2.messages, Date.now());
      expect(joinIds(superseded.messages)).assertEqual('user1,user2');
    });

    it('adopts the snapshot minus tombstones when there is no live state', 0, () => {
      const ledger = new ThreadLedger();
      ledger.addTombstone('gone');
      const snap = thread([msg('a', 'user'), msg('gone', 'assistant'), msg('b', 'assistant')]);
      const result = ledger.reconcile(undefined, snap.messages, Date.now());
      expect(joinIds(result.messages)).assertEqual('a,b');
    });
  });

  describe('ThreadLedger vanish guard', () => {
    it('flags a recently streamed message that disappears without a tombstone', 0, () => {
      const ledger = new ThreadLedger();
      ledger.markLiveWrite('assistant1');
      const prev = thread([msg('user1', 'user'), msg('assistant1', 'assistant')]);
      const next = thread([msg('user1', 'user')]);

      const lost = ledger.findIllegitimatelyLostMessages(prev, next);
      expect(lost.length).assertEqual(1);
      expect(lost[0].id).assertEqual('assistant1');

      const restored = ledger.restoreLostMessages(next, lost);
      expect(joinIds(restored.messages)).assertEqual('user1,assistant1');
    });

    it('does not flag legitimate removals', 0, () => {
      const ledger = new ThreadLedger();
      ledger.markLiveWrite('deleted1');
      ledger.addTombstone('deleted1');
      ledger.markLiveWrite('v1');
      const prev = thread([
        msg('deleted1', 'assistant'),
        msg('optimistic-3', 'user'),
        msg('v1', 'assistant', { slotId: 'slot-a' }),
        msg('history1', 'user')
      ]);
      const next = thread([msg('v2', 'assistant', { slotId: 'slot-a' })]);

      const lost = ledger.findIllegitimatelyLostMessages(prev, next);
      expect(lost.length).assertEqual(0);
    });

    it('does not resurrect a message that is being regenerated', 0, () => {
      const ledger = new ThreadLedger();
      ledger.markLiveWrite('assistant1');
      ledger.markPendingReplacement('assistant1');
      const prev = thread([msg('user1', 'user'), msg('assistant1', 'assistant')]);
      const next = thread([msg('user1', 'user')]);

      expect(ledger.findIllegitimatelyLostMessages(prev, next).length).assertEqual(0);
    });

    it('restores a held message where it stood, not at the end', 0, () => {
      const ledger = new ThreadLedger();
      ledger.markLiveWrite('user1');
      const prev = thread([msg('user1', 'user'), msg('assistant1', 'assistant'), msg('assistant2', 'assistant')]);
      const next = thread([msg('assistant1', 'assistant'), msg('assistant2', 'assistant')]);

      const lost = ledger.findIllegitimatelyLostMessages(prev, next);
      expect(lost.length).assertEqual(1);
      const restored = ledger.restoreLostMessages(next, lost, prev);
      expect(joinIds(restored.messages)).assertEqual('user1,assistant1,assistant2');
    });
  });

  describe('ThreadLedger merge', () => {
    it('replaces a message with the same id and keeps the live slot', 0, () => {
      const ledger = new ThreadLedger();
      const list: ChatMessage[] = [msg('m1', 'assistant', { slotId: 'slot-live' })];
      const incoming = msg('m1', 'assistant', { slotId: 'slot-other' });
      ledger.merge(incoming, list);
      expect(list.length).assertEqual(1);
      expect(list[0].metadata.slotId).assertEqual('slot-live');
    });

    it('claims the optimistic bubble by optimisticId', 0, () => {
      const ledger = new ThreadLedger();
      const list: ChatMessage[] = [msg('optimistic-1', 'user', { slotId: 'optimistic-1' })];
      const real = msg('user-1', 'user', { optimisticId: 'optimistic-1' });
      ledger.merge(real, list);
      expect(list.length).assertEqual(1);
      expect(list[0].id).assertEqual('user-1');
      expect(list[0].metadata.slotId).assertEqual('optimistic-1');
    });

    it('matches by depth only when the role agrees', 0, () => {
      const ledger = new ThreadLedger();
      const list: ChatMessage[] = [msg('optimistic-1', 'user', { depth: 2 })];
      // An assistant row at the same depth must NOT swallow the user bubble.
      ledger.merge(msg('assistant-1', 'assistant', { depth: 2 }), list);
      expect(list.length).assertEqual(2);
      expect(list[0].id).assertEqual('optimistic-1');
    });

    it('truncates forward when a message replaces an existing slot', 0, () => {
      const ledger = new ThreadLedger();
      const list: ChatMessage[] = [
        msg('user1', 'user'),
        msg('v1', 'assistant', { slotId: 'slot-a' }),
        msg('v1-tail', 'assistant')
      ];
      ledger.merge(msg('v2', 'assistant', { slotId: 'slot-a' }), list);
      expect(joinIds(list)).assertEqual('user1,v2');
      expect(ledger.isPathDropped('v1')).assertTrue();
      expect(ledger.isPathDropped('v1-tail')).assertTrue();
    });

    it('appends a new message', 0, () => {
      const ledger = new ThreadLedger();
      const list: ChatMessage[] = [msg('user1', 'user')];
      ledger.merge(msg('assistant1', 'assistant'), list);
      expect(joinIds(list)).assertEqual('user1,assistant1');
    });
  });

  describe('ThreadLedger ordering', () => {
    it('orders by the active path and leaves extras in place', 0, () => {
      const list = [msg('b', 'assistant'), msg('a', 'user'), msg('extra', 'user')];
      const ordered = ThreadLedger.orderedByPath(list, ['a', 'b']);
      expect(joinIds(ordered)).assertEqual('a,b,extra');
    });

    it('keeps unlisted rows before the row that followed them', 0, () => {
      const list = [msg('a', 'user'), msg('sending', 'user'), msg('b', 'assistant')];
      const ordered = ThreadLedger.orderedKeepingExtras(list, ['a', 'b']);
      expect(joinIds(ordered)).assertEqual('a,sending,b');
    });

    it('places a late live row at its path position without reordering others', 0, () => {
      const list = [msg('a', 'user'), msg('c', 'assistant'), msg('b', 'assistant')];
      const placed = ThreadLedger.placedByPath(list, ['a', 'b', 'c']);
      expect(joinIds(placed)).assertEqual('a,b,c');
    });
  });

  describe('ThreadLedger fetch sequencing', () => {
    it('drops a stale fetch (started before one that already applied)', 0, () => {
      const ledger = new ThreadLedger();
      const first = ledger.beginFetch(Date.now());
      const second = ledger.beginFetch(Date.now() + 100);
      const snapA = thread([msg('a', 'user')]);
      const snapB = thread([msg('b', 'user')]);

      const applied = ledger.applyFetch(second, [], snapB.messages, [], []);
      expect(applied !== undefined).assertTrue();
      // The older fetch must be ignored now.
      const stale = ledger.applyFetch(first, [], snapA.messages, [], []);
      expect(stale === undefined).assertTrue();
    });

    it('keeps the server path order when a path is given', 0, () => {
      const ledger = new ThreadLedger();
      const ticket = ledger.beginFetch(Date.now());
      const snap = [msg('b', 'assistant'), msg('a', 'user')];
      const applied = ledger.applyFetch(ticket, [], snap, ['a', 'b'], []);
      expect(applied !== undefined).assertTrue();
      if (applied !== undefined) {
        expect(applied.activePath.join(',')).assertEqual('a,b');
        expect(joinIds(applied.messages)).assertEqual('a,b');
      }
    });
  });

  describe('ThreadLedger snapshot application decision', () => {
    it('reconciles a genuine fetch first', 0, () => {
      expect(ThreadLedger.decideSnapshotApplication(true, true, false)).assertEqual('reconcile');
      expect(ThreadLedger.decideSnapshotApplication(true, false, false)).assertEqual('reconcile');
    });

    it('blocks a stale cache when there is no live state and no handshake', 0, () => {
      expect(ThreadLedger.decideSnapshotApplication(false, false, false)).assertEqual('block');
    });

    it('applies cache metadata otherwise', 0, () => {
      expect(ThreadLedger.decideSnapshotApplication(false, true, false)).assertEqual('cache-metadata');
      expect(ThreadLedger.decideSnapshotApplication(false, false, true)).assertEqual('cache-metadata');
    });
  });

  describe('ThreadLedger entry fence', () => {
    it('accepts only a snapshot requested after the navigation began', 0, () => {
      expect(ThreadLedger.isFreshThreadEntrySnapshot('t1', 't1', 200, 100)).assertTrue();
      expect(ThreadLedger.isFreshThreadEntrySnapshot('t1', 't1', 100, 100)).assertFalse();
      expect(ThreadLedger.isFreshThreadEntrySnapshot('t1', 'other', 200, 100)).assertFalse();
      expect(ThreadLedger.isFreshThreadEntrySnapshot('t1', 't1', undefined, 100)).assertFalse();
    });

    it('treats a re-delivered fetch as not genuine', 0, () => {
      expect(ThreadLedger.isGenuineEntryFetch('t1', 't1', 200, 100, 150)).assertTrue();
      expect(ThreadLedger.isGenuineEntryFetch('t1', 't1', 200, 100, 200)).assertFalse();
    });

    it('claims the new-chat handshake once per navigation', 0, () => {
      const ledger = new ThreadLedger();
      const cached = thread([msg('optimistic-1', 'user', { fromNewChatPreview: true })]);
      expect(ledger.isActiveNewChatHandshake('t1', 100, cached)).assertTrue();
      // Same fence stamp: still the same navigation.
      expect(ledger.isActiveNewChatHandshake('t1', 100, cached)).assertTrue();
      // A new navigation gets a new stamp and is refused.
      expect(ledger.isActiveNewChatHandshake('t1', 200, cached)).assertFalse();
    });

    it('releases the claim once real data replaces the preview', 0, () => {
      const ledger = new ThreadLedger();
      const cached = thread([msg('optimistic-1', 'user', { fromNewChatPreview: true })]);
      expect(ledger.isActiveNewChatHandshake('t1', 100, cached)).assertTrue();
      const real = thread([msg('m1', 'user')]);
      expect(ledger.isActiveNewChatHandshake('t1', 100, real)).assertFalse();
    });
  });
}
