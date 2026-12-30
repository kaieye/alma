import { describe, it, expect } from '@ohos/hypium';
import {
  AgentChatItem,
  AgentSort,
  AgentStatus,
  AgentStatuses,
  HerdrChatAnswer,
  HerdrChatPage,
  HerdrEnvelope,
  HerdrInfo,
  HerdrPane,
  HerdrSnapshot,
  HerdrTab,
  HerdrTabDates,
  HerdrWorkspace,
  Wire
} from '../../main/ets/core/herdr/HerdrModels';
import {
  AgentAttention,
  AgentStatusView,
  BoardContextFold,
  ChatPageMerge,
  FeedKind,
  HerdrFeed,
  HerdrSnapshotDelta
} from '../../main/ets/core/herdr/HerdrModel';
import { HerdrClient } from '../../main/ets/core/networking/HerdrClient';
import { LocalHerdrLater } from '../../main/ets/core/herdr/LocalHerdrLater';
import { ChatFollow, ChatLoad, PaneChatFeed, PaneScreenFeed } from '../../main/ets/core/herdr/PaneFeeds';
import { SNAPSHOT_DELTAS_FIXTURE } from './HerdrSnapshotDeltaFixture';

/** Parses a JSON literal into the `Record<string, Object>` tree the feed and
 *  the models read. */
function obj(text: string): Record<string, Object> {
  return Wire.parseObject(text) as Record<string, Object>;
}

function snapshotOf(text: string): HerdrSnapshot {
  return HerdrSnapshot.from(obj(text));
}

const START = `{
  "version": "0.9.1",
  "focused_pane_id": "w1:p0",
  "workspaces": [
    {"workspace_id": "w1", "label": "repo", "folder": "/repo", "tab_count": 2},
    {"workspace_id": "w2", "label": "docs", "tab_count": 1}
  ],
  "tabs": [
    {"tab_id": "w1:t0", "workspace_id": "w1", "number": 1, "label": "Tab 1"},
    {"tab_id": "w1:t1", "workspace_id": "w1", "number": 2, "label": "Fix the parser"},
    {"tab_id": "w2:t0", "workspace_id": "w2", "number": 1, "label": "2", "agent_status": "done"}
  ],
  "panes": [
    {"pane_id": "w1:p0", "workspace_id": "w1", "tab_id": "w1:t0", "agent": "claude", "agent_status": "idle", "cwd": "/repo", "terminal_title_stripped": "Fix the parser", "last_active": 100},
    {"pane_id": "w1:p1", "workspace_id": "w1", "tab_id": "w1:t1", "agent": "codex", "agent_status": "blocked", "blocked_kind": "ask", "cwd": "/repo", "last_active": 200},
    {"pane_id": "w2:p0", "workspace_id": "w2", "tab_id": "w2:t0", "agent": "pi", "agent_status": "done", "cwd": "/docs", "last_active": 300}
  ]
}`;

export default function herdrModelTest() {
  describe('HerdrModels', () => {
    it('reads /api/herdr/info', 0, () => {
      const info = HerdrInfo.from(obj(`{"online": true, "host": "WuChenjun的MacBook Air"}`));
      expect(info !== undefined).assertTrue();
      if (info !== undefined) {
        expect(info.online).assertTrue();
        expect(info.host).assertEqual('WuChenjun的MacBook Air');
      }
      const offline = HerdrInfo.from(obj(`{"online": false, "reason": "herdr is not running"}`));
      expect(offline !== undefined).assertTrue();
      if (offline !== undefined) {
        expect(offline.online).assertFalse();
        expect(offline.offlineReason).assertEqual('herdr is not running');
      }
      const absent = HerdrInfo.from(obj(`{"hello": "page"}`));
      expect(absent === undefined).assertTrue();
    });

    it('parses a whole snapshot', 0, () => {
      const snap = snapshotOf(START);
      expect(snap.version).assertEqual('0.9.1');
      expect(snap.workspaces.length).assertEqual(2);
      expect(snap.tabs.length).assertEqual(3);
      expect(snap.panes.length).assertEqual(3);
      const first = snap.workspaces[0];
      expect(first.id).assertEqual('w1');
      expect(first.label).assertEqual('repo');
      expect(first.folder).assertEqual('/repo');
      expect(first.tabCount).assertEqual(2);
      const p1 = snap.pane('w1:p1');
      expect(p1 !== undefined).assertTrue();
      if (p1 !== undefined) {
        expect(p1.agent).assertEqual('codex');
        expect(p1.agentStatus === AgentStatus.Blocked).assertTrue();
        expect(p1.blockedKind).assertEqual('ask');
        expect(p1.tabID).assertEqual('w1:t1');
        expect(p1.cwd).assertEqual('/repo');
      }
      // A tab's panes keep herdr's order.
      const tab = snap.tab('w1:t1');
      expect(tab !== undefined).assertTrue();
      if (tab !== undefined) {
        expect(snap.panesOf(tab).length).assertEqual(1);
        expect(snap.panesOf(tab)[0].id).assertEqual('w1:p1');
      }
      // The pane's title, and a tab's name from its label.
      expect(snap.name(p1 as HerdrPane)).assertEqual('Fix the parser');
      expect((snap.tab('w1:t1') as HerdrTab).isNamed()).assertTrue();
      expect((snap.tab('w1:t0') as HerdrTab).isNamed()).assertFalse();
      expect((snap.tab('w1:t0') as HerdrTab).displayName()).assertEqual('Tab 1');
      expect((snap.tab('w2:t0') as HerdrTab).displayName()).assertEqual('Tab 1');
    });

    it('parses host Later and Done tab timestamps', 0, () => {
      const dates = HerdrTabDates.from(obj(`{"tabs":{"t1":1700000000123," t2 ":1700000000456,"bad":"later","zero":0}}`));
      expect(dates !== undefined).assertTrue();
      if (dates !== undefined) {
        expect(dates.size).assertEqual(2);
        expect(dates.get('t1')).assertEqual(1700000000123);
        expect(dates.get('t2')).assertEqual(1700000000456);
        expect(dates.has('bad')).assertFalse();
        expect(dates.has('zero')).assertFalse();
      }
      expect(HerdrTabDates.from(obj(`{"other":{}}`)) === undefined).assertTrue();
    });

    it('keeps and merges local Later entries until a host write is possible', 0, () => {
      const local = LocalHerdrLater.parse(`{"t1":3000,"t2":2000,"expired":900,"bad":"x"}`, 1000);
      expect(local.size).assertEqual(2);
      const remote = new Map<string, number>([['t1', 4000], ['t2', 1500], ['t3', 5000]]);
      const active = LocalHerdrLater.active(local, remote, 1000);
      expect(active.get('t1')).assertEqual(4000);
      expect(active.get('t2')).assertEqual(2000);
      expect(active.get('t3')).assertEqual(5000);
      const pending = LocalHerdrLater.toSync(local, remote, 1000);
      expect(pending.size).assertEqual(1);
      expect(pending.get('t2')).assertEqual(2000);
      expect(LocalHerdrLater.encode(new Map<string, number>([['z', 9], ['a', 7]])))
        .assertEqual('{"a":7,"z":9}');
    });

    it('keeps a workspace alive only when closing its last agent tab', 0, () => {
      const snap = snapshotOf(`{
        "workspaces":[{"workspace_id":"w1","label":"repo","folder":"/repo"}],
        "tabs":[{"tab_id":"t1","workspace_id":"w1","number":1}],
        "panes":[{"pane_id":"p1","workspace_id":"w1","tab_id":"t1","agent":"claude","cwd":"/repo"}]
      }`);
      const tab = snap.tabs[0];
      expect(HerdrClient.tabRunsAgent(snap, tab.id)).assertTrue();
      const keep = HerdrClient.keepWorkspaceParams(snap, tab);
      expect(keep !== undefined).assertTrue();
      if (keep !== undefined) {
        expect(keep['workspace_id']).assertEqual('w1');
        expect(keep['focus']).assertEqual(false);
        expect(keep['cwd']).assertEqual('/repo');
      }

      const twoTabs = snapshotOf(`{
        "workspaces":[{"workspace_id":"w1","label":"repo","folder":"/repo"}],
        "tabs":[{"tab_id":"t1","workspace_id":"w1"},{"tab_id":"t2","workspace_id":"w1"}],
        "panes":[{"pane_id":"p1","workspace_id":"w1","tab_id":"t1","agent":"claude"}]
      }`);
      expect(HerdrClient.keepWorkspaceParams(twoTabs, twoTabs.tabs[0]) === undefined).assertTrue();
      expect(HerdrClient.tabRunsAgent(twoTabs, twoTabs.tabs[0].id)).assertTrue();
    });

    it('status ordering and labels', 0, () => {
      expect(AgentStatuses.rank(AgentStatus.Blocked)).assertEqual(0);
      expect(AgentStatuses.rank(AgentStatus.Done)).assertEqual(1);
      expect(AgentStatuses.rank(AgentStatus.Working)).assertEqual(2);
      expect(AgentStatuses.rank(AgentStatus.Idle)).assertEqual(3);
      expect(AgentStatuses.rank(AgentStatus.Unknown)).assertEqual(4);
      expect(AgentStatuses.needsYou(AgentStatus.Blocked)).assertTrue();
      expect(AgentStatuses.needsYou(AgentStatus.Done)).assertTrue();
      expect(AgentStatuses.needsYou(AgentStatus.Working)).assertFalse();
      expect(AgentStatuses.label(AgentStatus.Blocked)).assertEqual('Needs input');
      expect(AgentStatuses.label(AgentStatus.Working)).assertEqual('Working');
    });

    it('reads a pane that quit mid-turn', 0, () => {
      const snap = snapshotOf(`{
        "workspaces": [{"workspace_id": "w1", "label": "alma"}],
        "tabs": [{"tab_id": "t1", "workspace_id": "w1"}],
        "panes": [{"pane_id": "p", "workspace_id": "w1", "tab_id": "t1", "agent_status": "unknown",
                   "agent_exited": {"agent": "claude", "at": 1700000000000}}]
      }`);
      const p = snap.pane('p');
      expect(p !== undefined).assertTrue();
      if (p !== undefined) {
        expect(p.exited()).assertTrue();
        expect(p.exitedAgent).assertEqual('claude');
        expect(p.attentionKey()).assertEqual('p|exited|1700000000000');
      }
      expect(snap.needsYou().length).assertEqual(1);
    });

    it('reads a chat page and its error codes', 0, () => {
      const answer = HerdrChatAnswer.from(obj(`{
        "session_id": "s1",
        "page": {"start": 10, "end": 40, "items": [
          {"id": "i1", "kind": "user", "text": "fix it", "time": "2026-01-01T00:00:00Z"},
          {"id": "i2", "kind": "assistant", "text": "done"},
          {"id": "i3", "kind": "tool", "tool": {"id": "c1", "name": "Bash", "summary": "ls", "done": true}},
          {"id": "i4", "kind": "notice", "text": "Interrupted"},
          {"id": "i5", "kind": "mystery", "text": "ignored"}
        ]}
      }`));
      expect(answer.errorCode).assertEqual('');
      expect(answer.sessionID).assertEqual('s1');
      const page = answer.page as HerdrChatPage;
      expect(page !== undefined).assertTrue();
      expect(page.start).assertEqual(10);
      expect(page.end).assertEqual(40);
      expect(page.items.length).assertEqual(4);
      expect(page.items[0].kind).assertEqual('user');
      expect(page.items[2].tool !== undefined).assertTrue();
      if (page.items[2].tool !== undefined) {
        expect(page.items[2].tool?.name).assertEqual('Bash');
        expect(page.items[2].tool?.done).assertTrue();
      }
      expect(page.items[0].time > 0).assertTrue();

      const miss = HerdrChatAnswer.from(obj(`{"error": {"code": "no_agent_session", "message": "no chat transcript for this pane"}}`));
      expect(miss.errorCode).assertEqual('no_agent_session');
      expect(miss.page === undefined).assertTrue();
      expect(miss.errorMessage).assertEqual('no chat transcript for this pane');
    });

    it('folds workspaces of the same name (migration)', 0, () => {
      const snap = snapshotOf(`{
        "workspaces": [
          {"workspace_id": "w1", "label": "docs", "folder": "/Users/x/Desktop", "tab_count": 1},
          {"workspace_id": "hc:sp1", "label": "docs", "folder": "/Users/x/Desktop", "tab_count": 2}
        ],
        "tabs": [
          {"tab_id": "t1", "workspace_id": "w1"},
          {"tab_id": "t2", "workspace_id": "hc:sp1"}
        ],
        "panes": []
      }`);
      // Folding is the migration case: a herdr-core workspace stands among an
      // old herdr's. A plain single workspace keeps its id.
      expect(snap.tabsOf(snap.workspaces[0]).length).assertEqual(2);
    });

    it('shortens a home-directory cwd and reads generic titles', 0, () => {
      expect(paneWithCwd('/Users/me/project').shortCwd()).assertEqual('~/project');
      expect(paneWithCwd('/opt/x').shortCwd()).assertEqual('/opt/x');
      const snap = snapshotOf(`{
        "workspaces": [], "tabs": [],
        "panes": [{"pane_id": "p", "workspace_id": "w", "tab_id": "t", "cwd": "/x",
                   "terminal_title_stripped": "Claude Code"}]
      }`);
      const p = snap.pane('p') as HerdrPane;
      expect(p.topicTitle()).assertEqual('');
      expect(p.displayName()).assertEqual('Claude Code');
    });
  });

  describe('HerdrSnapshotDelta', () => {
    const prev = obj(`{
      "focused_pane_id": "a",
      "workspaces": [{"workspace_id": "w1", "label": "repo"}],
      "tabs": [{"tab_id": "t1", "workspace_id": "w1"}],
      "panes": [{"pane_id": "a", "tab_id": "t1"}, {"pane_id": "b", "tab_id": "t1"}]
    }`);

    it('applies unset, set and list changes', 0, () => {
      const delta = obj(`{
        "unset": ["focused_pane_id"],
        "set": {"version": "0.9.2"},
        "lists": {"panes": {
          "upsert": [{"pane_id": "c", "tab_id": "t1"}, {"pane_id": "b", "tab_id": "t1", "agent": "codex"}],
          "remove": ["a"],
          "order": ["c", "b"]
        }}
      }`);
      const next = HerdrSnapshotDelta.apply(delta, prev);
      expect(next !== undefined).assertTrue();
      if (next !== undefined) {
        expect(next['focused_pane_id'] === undefined).assertTrue();
        expect(Wire.str(next, 'version')).assertEqual('0.9.2');
        const panes = next['panes'] as Record<string, Object>[];
        expect(panes.length).assertEqual(2);
        expect(Wire.str(panes[0], 'pane_id')).assertEqual('c');
        expect(Wire.str(panes[1], 'pane_id')).assertEqual('b');
        expect(Wire.str(panes[1], 'agent')).assertEqual('codex');
        const ws = next['workspaces'] as Record<string, Object>[];
        expect(ws.length).assertEqual(1);
      }
    });

    it('keeps the held order without `order` when entries stay put', 0, () => {
      const delta = obj(`{"lists": {"panes": {"remove": ["a"], "upsert": [{"pane_id": "b", "tab_id": "t1", "agent": "codex"}]}}}`);
      const next = HerdrSnapshotDelta.apply(delta, prev);
      expect(next !== undefined).assertTrue();
      if (next !== undefined) {
        const panes = next['panes'] as Record<string, Object>[];
        expect(panes.length).assertEqual(1);
        expect(Wire.str(panes[0], 'pane_id')).assertEqual('b');
        expect(Wire.str(panes[0], 'agent')).assertEqual('codex');
      }
    });

    it('refuses what does not fit', 0, () => {
      // A new entry needs an order naming it.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"panes": {"upsert": [{"pane_id": "c"}]}}}`), prev) === undefined).assertTrue();
      // Order repeats.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"panes": {"order": ["a", "a"]}}}`), prev) === undefined).assertTrue();
      // Order names a stranger.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"panes": {"order": ["a", "z"]}}}`), prev) === undefined).assertTrue();
      // Unknown list.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"nope": {"remove": ["a"]}}}`), prev) === undefined).assertTrue();
      // Upsert without an id.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"panes": {"upsert": [{"tab_id": "t1"}]}}}`), prev) === undefined).assertTrue();
      // A list that is not held.
      expect(HerdrSnapshotDelta.apply(
        obj(`{"lists": {"tabs": {"upsert": [{"tab_id": "t2"}]}}}`), obj(`{"panes": []}`)) === undefined).assertTrue();
      // A non-string in unset.
      expect(HerdrSnapshotDelta.apply(obj(`{"unset": ["focused_pane_id", 3]}`), prev) === undefined).assertTrue();
    });

    it('the real 80-delta chain from the Mac ends at its snapshot', 0, () => {
      const fixture = obj(SNAPSHOT_DELTAS_FIXTURE);
      const deltas = fixture['deltas'] as Object[];
      expect(deltas.length >= 30).assertTrue();
      let held: Record<string, Object> | undefined = Wire.obj(fixture, 'start');
      expect(held !== undefined).assertTrue();
      for (let i = 0; i < deltas.length; i++) {
        const d = deltas[i];
        if (d === null || d === undefined) {
          continue;
        }
        const next = HerdrSnapshotDelta.apply(d as Record<string, Object>, held as Record<string, Object>);
        expect(next !== undefined).assertTrue();
        held = next;
      }
      const end = Wire.obj(fixture, 'end');
      expect(end !== undefined).assertTrue();
      // Deep equality over the JSON tree: every key and value matches `end`.
      expect(JSON.stringify(HerdrModelsSort.stable(held as Record<string, Object>)))
        .assertEqual(JSON.stringify(HerdrModelsSort.stable(end as Record<string, Object>)));
    });

    it('the feed applies a snapshot then a delta, and refuses a seq gap', 0, () => {
      const feed = new HerdrFeed();
      const first = feed.handle(HerdrEnvelope.fromText(`{"type": "snapshot", "seq": 1, "snapshot": {"version": "1", "workspaces": [], "tabs": [], "panes": [{"pane_id": "a"}]}}`) as HerdrEnvelope);
      expect(first.kind === FeedKind.Snapshot).assertTrue();
      expect(feed.heldSeq()).assertEqual(1);

      const delta = feed.handle(HerdrEnvelope.fromText(`{"type": "snapshot_delta", "seq": 2, "lists": {"panes": {"order": ["a"], "upsert": [{"pane_id": "a", "agent": "claude"}]}}}`) as HerdrEnvelope);
      expect(delta.kind === FeedKind.Delta).assertTrue();
      expect(feed.heldSeq()).assertEqual(2);
      expect(feed.held() !== undefined).assertTrue();

      // Seq gap: refused, and the held snapshot is dropped so the next dial
      // starts from a whole snapshot.
      const gap = feed.handle(HerdrEnvelope.fromText(`{"type": "snapshot_delta", "seq": 4, "lists": {"panes": {"order": ["a"]}}}`) as HerdrEnvelope);
      expect(gap.kind === FeedKind.Mismatch).assertTrue();
      expect(feed.held() === undefined).assertTrue();
      // A delta before any snapshot is refused too.
      const early = new HerdrFeed().handle(HerdrEnvelope.fromText(`{"type": "snapshot_delta", "seq": 1}`) as HerdrEnvelope);
      expect(early.kind === FeedKind.Mismatch).assertTrue();
    });

    it('the feed handles herdr online/offline and other messages', 0, () => {
      const feed = new HerdrFeed();
      const herdr = feed.handle(HerdrEnvelope.fromText(`{"type": "herdr", "online": false, "reason": "not running"}`) as HerdrEnvelope);
      expect(herdr.kind === FeedKind.Herdr).assertTrue();
      expect(herdr.envelope !== undefined).assertTrue();
      if (herdr.envelope !== undefined) {
        expect(Wire.bool(herdr.envelope.raw, 'online')).assertFalse();
        expect(Wire.str(herdr.envelope.raw, 'reason')).assertEqual('not running');
      }
      const pins = feed.handle(HerdrEnvelope.fromText(`{"type": "pins", "tabs": [], "workspaces": []}`) as HerdrEnvelope);
      expect(pins.kind === FeedKind.Other).assertTrue();
      expect(HerdrEnvelope.fromText('not json') === undefined).assertTrue();
    });
  });

  describe('Agents home ordering', () => {
    const snap = snapshotOf(`{
      "workspaces": [
        {"workspace_id": "w1", "label": "alma"},
        {"workspace_id": "w2", "label": "herdr"}
      ],
      "tabs": [
        {"tab_id": "t1", "workspace_id": "w1"},
        {"tab_id": "t2", "workspace_id": "w1"},
        {"tab_id": "t3", "workspace_id": "w1"},
        {"tab_id": "t4", "workspace_id": "w2"},
        {"tab_id": "t5", "workspace_id": "w2"}
      ],
      "panes": [
        {"pane_id": "p1", "workspace_id": "w1", "tab_id": "t1", "agent": "claude", "agent_status": "blocked"},
        {"pane_id": "p2", "workspace_id": "w1", "tab_id": "t2", "agent": "codex", "agent_status": "working"},
        {"pane_id": "p3", "workspace_id": "w1", "tab_id": "t3", "agent": "claude", "agent_status": "idle"},
        {"pane_id": "p4", "workspace_id": "w2", "tab_id": "t4", "agent_status": "working"},
        {"pane_id": "p5", "workspace_id": "w2", "tab_id": "t5", "agent": "pi", "agent_status": "working"}
      ]
    }`);

    it('splits Needs You, Working and Settled', 0, () => {
      const order = AgentAttention.homeOrder(snap, AgentSort.Status);
      expect(order.needsYou.map((r) => r.tab.id).join(',')).assertEqual('t1');
      expect(order.needsYou[0].pane.id).assertEqual('p1');
      // A busy shell (no agent) is not working: t4 settles.
      expect(order.working.map((t) => t.id).join(',')).assertEqual('t2,t5');
      expect(order.settled.map((t) => t.id).join(',')).assertEqual('t3,t4');
    });

    it('orders Needs You questions before agents that quit before finished ones', 0, () => {
      const s = snapshotOf(`{
        "workspaces": [{"workspace_id": "w1", "label": "alma"}],
        "tabs": [{"tab_id": "t1", "workspace_id": "w1"}, {"tab_id": "t2", "workspace_id": "w1"}, {"tab_id": "t3", "workspace_id": "w1"}],
        "panes": [
          {"pane_id": "b", "workspace_id": "w1", "tab_id": "t2", "agent": "codex", "agent_status": "done"},
          {"pane_id": "c", "workspace_id": "w1", "tab_id": "t3", "agent_status": "unknown", "agent_exited": {"agent": "claude", "at": 1}},
          {"pane_id": "a", "workspace_id": "w1", "tab_id": "t1", "agent": "claude", "agent_status": "blocked"}
        ]
      }`);
      const rows = AgentAttention.waitingOnYou(s);
      // A finished agent is news, not a request: it stays out of Needs You.
      // Questions (blocked) come before agents that quit (exited).
      expect(rows.map((p) => p.id).join(',')).assertEqual('a,c');
      const order = AgentAttention.homeOrder(s, AgentSort.Status);
      expect(order.needsYou.map((r) => r.pane.id).join(',')).assertEqual('a,c');
      expect(order.settled.map((t) => t.id).join(',')).assertEqual('t2');
    });

    it('a pinned chat leaves Working/Settled and stays under Needs You when it asks', 0, () => {
      const order = AgentAttention.homeOrder(snap, AgentSort.Status, ['t3', 't5']);
      expect(order.pinned.map((t) => t.id).join(',')).assertEqual('t3,t5');
      expect(order.working.map((t) => t.id).join(',')).assertEqual('t2');
      expect(order.settled.map((t) => t.id).join(',')).assertEqual('t4');
      // A pinned chat that waits on you is still under Needs You.
      const asking = AgentAttention.homeOrder(snap, AgentSort.Status, ['t1']);
      expect(asking.needsYou.map((r) => r.tab.id).join(',')).assertEqual('t1');
      expect(asking.pinned.map((t) => t.id).join(',')).assertEqual('t1');
    });

    it('moves Later and Done tabs out of the main sections in host timestamp order', 0, () => {
      const later = new Map<string, number>([['t2', 2000], ['t5', 1000]]);
      const done = new Map<string, number>([['t3', 1000], ['t4', 3000]]);
      const order = AgentAttention.homeOrder(snap, AgentSort.Status, [], later, done);
      expect(order.later.map((tab: HerdrTab) => tab.id).join(',')).assertEqual('t5,t2');
      expect(order.done.map((tab: HerdrTab) => tab.id).join(',')).assertEqual('t4,t3');
      expect(order.working.map((tab: HerdrTab) => tab.id).join(',')).assertEqual('');
      expect(order.settled.map((tab: HerdrTab) => tab.id).join(',')).assertEqual('');
      expect(order.needsYou.length).assertEqual(1);
      expect(order.needsYou[0].tab.id).assertEqual('t1');
    });

    it('groups every workspace with its chats for the By Workspace layout', 0, () => {
      const groups = AgentAttention.byWorkspace(snap, AgentSort.Status);
      expect(groups.length).assertEqual(2);
      expect(groups[0].workspace.label).assertEqual('alma');
      expect(groups[0].tabs.map((t) => t.id).join(',')).assertEqual('t1,t2,t3');
      expect(groups[1].workspace.label).assertEqual('herdr');
      // Status sort puts the working agent's tab (t5) ahead of the shell (t4).
      expect(groups[1].tabs.map((t) => t.id).join(',')).assertEqual('t4,t5');
    });

    it('words a chat status like the other clients (needs you / working / gone)', 0, () => {
      expect(AgentStatusView.label(snap.pane('p1') as HerdrPane)).assertEqual('needs you');
      expect(AgentStatusView.label(snap.pane('p2') as HerdrPane)).assertEqual('working');
      expect(AgentStatusView.label(snap.pane('p3') as HerdrPane)).assertEqual('idle');
      expect(AgentStatusView.label(snap.pane('p4') as HerdrPane)).assertEqual('shell');
      const gone = snapshotOf(`{"workspaces": [], "tabs": [], "panes": [
        {"pane_id": "g", "workspace_id": "w", "tab_id": "t", "agent_status": "unknown", "agent_exited": {"agent": "claude", "at": 1}}
      ]}`).pane('g') as HerdrPane;
      expect(AgentStatusView.label(gone)).assertEqual('gone');
    });

    it('"As on Computer" keeps herdr\'s order', 0, () => {
      const order = AgentAttention.homeOrder(snap, AgentSort.Herdr);
      expect(order.needsYou.map((r) => r.tab.id).join(',')).assertEqual('t1');
      expect(order.working.map((t) => t.id).join(',')).assertEqual('t2,t5');
      expect(order.settled.map((t) => t.id).join(',')).assertEqual('t3,t4');
    });

    it('one row per tab under Needs You; the row opens the pane that asked first', 0, () => {
      const s = snapshotOf(`{
        "workspaces": [{"workspace_id": "w1", "label": "alma"}],
        "tabs": [{"tab_id": "t1", "workspace_id": "w1"}, {"tab_id": "t2", "workspace_id": "w1"}],
        "panes": [
          {"pane_id": "a", "workspace_id": "w1", "tab_id": "t1", "agent": "claude", "agent_status": "done"},
          {"pane_id": "c", "workspace_id": "w1", "tab_id": "t1", "agent": "claude", "agent_status": "blocked"},
          {"pane_id": "b", "workspace_id": "w1", "tab_id": "t2", "agent": "codex", "agent_status": "blocked"}
        ]
      }`);
      const urgent = s.needsYou();
      const rows = AgentAttention.needsYou(s, urgent);
      expect(rows.map((r) => r.tab.id).join(',')).assertEqual('t1,t2');
      // The row for t1 opens c (the pane that asked first), not the finished a.
      expect(rows[0].pane.id).assertEqual('c');
      const order = AgentAttention.homeOrder(s, AgentSort.Status);
      expect(order.needsYou.map((r) => r.tab.id).join(',')).assertEqual('t1,t2');
      expect(order.working.length).assertEqual(0);
      // Both tabs are already under Needs You, so nothing settles — the
      // finished pane in t1 hides under t1's asking row.
      expect(order.settled.length).assertEqual(0);
    });
  });

  describe('ChatPageMerge', () => {
    const item = (id: string, text: string): AgentChatItem => chatItem(id, text);

    it('replace keeps first occurrence and dedupes by id', 0, () => {
      const merged = ChatPageMerge.replace([item('a', '1'), item('b', '2'), item('a', '1b'), item('c', '3')]);
      expect(merged.map((i) => i.id).join(',')).assertEqual('a,b,c');
      expect(merged[0].text).assertEqual('1b');
    });

    it('prepend puts an older page first and drops ids already shown', 0, () => {
      const current = [item('c', '3'), item('d', '4')];
      const older = [item('a', '1'), item('b', '2'), item('c', 'old')];
      const merged = ChatPageMerge.prepend(older, current);
      expect(merged.map((i) => i.id).join(',')).assertEqual('a,b,c,d');
      expect(merged[2].text).assertEqual('3');
    });

    it('upsert replaces a known id in place and appends a new one', 0, () => {
      const current = [item('a', '1'), item('b', '2')];
      const fresh = [item('b', '2b'), item('c', '3')];
      const merged = ChatPageMerge.upsert(current, fresh);
      expect(merged.map((i) => i.id).join(',')).assertEqual('a,b,c');
      expect(merged[1].text).assertEqual('2b');
      expect(current[1].text).assertEqual('2');
    });
  });

  describe('PaneChatFeed', () => {
    const latest = HerdrChatAnswer.from(obj('{"session_id":"old","page":{"start":10,"end":50,"items":[{"id":"a","kind":"assistant","text":"partial"}]}}'));

    it('updates a row at the same offset and ignores an older frame', 0, () => {
      const feed = new PaneChatFeed();
      expect(feed.take(latest, undefined, 0)).assertEqual(ChatLoad.Ready);
      feed.follow(obj('{"type":"items","end":50,"items":[{"id":"a","kind":"assistant","text":"complete"}]}'));
      feed.follow(obj('{"type":"items","end":49,"items":[{"id":"a","kind":"assistant","text":"old"}]}'));
      expect(feed.items.length).assertEqual(1);
      expect(feed.items[0].text).assertEqual('complete');
      expect(feed.end).assertEqual(50);
    });

    it('catches up when a tick is ahead and replaces on rewinds', 0, () => {
      const feed = new PaneChatFeed();
      feed.take(latest, undefined, 0);
      expect(feed.follow(obj('{"type":"tick","end":95}'))).assertEqual(ChatFollow.CatchUp);
      expect(feed.follow(obj('{"type":"tick","end":5}'))).assertEqual(ChatFollow.Replace);
      expect(feed.follow(obj('{"type":"session_changed"}'))).assertEqual(ChatFollow.Replace);
      const missed = HerdrChatAnswer.from(obj('{"session_id":"old","page":{"start":50,"end":95,"items":[{"id":"b","kind":"assistant"}]}}'));
      expect(feed.take(missed, feed.since(), 1)).assertEqual(ChatLoad.Ready);
      expect(feed.items.map((item: AgentChatItem) => item.id).join(',')).assertEqual('a,b');
      feed.follow(obj('{"type":"items","end":99,"items":[]}'));
      expect(feed.since()).assertEqual(99);
    });

    it('requires a fresh tail for a gap or another session', 0, () => {
      const feed = new PaneChatFeed();
      feed.take(latest, undefined, 0);
      const gap = HerdrChatAnswer.from(obj('{"session_id":"old","page":{"start":80,"end":90,"items":[{"id":"g","kind":"assistant"}]}}'));
      expect(feed.take(gap, feed.since(), 1)).assertEqual(ChatLoad.Replace);
      expect(feed.since() === undefined).assertTrue();
      expect(feed.items[0].id).assertEqual('a');
      expect(feed.take(gap, undefined, 2)).assertEqual(ChatLoad.Ready);
      expect(feed.items[0].id).assertEqual('g');
      const other = HerdrChatAnswer.from(obj('{"session_id":"new","page":{"start":90,"end":100,"items":[{"id":"b","kind":"assistant"}]}}'));
      expect(feed.take(other, feed.since(), 3)).assertEqual(ChatLoad.Replace);
      expect(feed.take(other, undefined, 4)).assertEqual(ChatLoad.Ready);
      expect(feed.items.map((item: AgentChatItem) => item.id).join(',')).assertEqual('b');
    });

    it('keeps history through a transient miss and discards a late older page after replacement', 0, () => {
      const feed = new PaneChatFeed();
      feed.take(latest, undefined, 0);
      const before = feed.generation;
      const missing = HerdrChatAnswer.from(obj('{"error":{"code":"transcript_not_found"}}'));
      expect(feed.take(missing, feed.since(), 10)).assertEqual(ChatLoad.Retry);
      expect(feed.items.length).assertEqual(1);
      expect(feed.take(missing, feed.since(), 10010)).assertEqual(ChatLoad.Unavailable);
      expect(feed.items.length).assertEqual(0);
      feed.take(latest, undefined, 10011);
      const older = HerdrChatAnswer.from(obj('{"session_id":"old","page":{"start":0,"end":10,"items":[{"id":"z","kind":"user"}]}}'));
      expect(feed.prepend(older, before)).assertFalse();
      expect(feed.prepend(older, feed.generation)).assertTrue();
      expect(feed.items.map((item: AgentChatItem) => item.id).join(',')).assertEqual('z,a');
    });
  });

  describe('PaneScreenFeed', () => {
    it('takes a whole frame across a sequence gap and suppresses older frames', 0, () => {
      const feed = new PaneScreenFeed();
      expect(feed.take(obj('{"type":"screen","seq":1,"cols":90,"read":{"text":"one"}}'))?.text).assertEqual('one');
      const resumed = feed.take(obj('{"type":"screen","seq":4,"read":{"text":"four"}}'));
      expect(resumed?.text).assertEqual('four');
      expect(resumed?.cols).assertEqual(90);
      expect(feed.take(obj('{"type":"screen","seq":4,"read":{"text":"duplicate"}}')) === undefined).assertTrue();
      expect(feed.take(obj('{"type":"screen","seq":2,"read":{"text":"late"}}')) === undefined).assertTrue();
      expect(feed.take(obj('{"type":"screen","read":{"text":""}}'))?.text).assertEqual('');
    });

    it('accepts sequence one on a new connection and ignores incomplete frames', 0, () => {
      const feed = new PaneScreenFeed();
      expect(feed.take(obj('{"type":"screen","seq":99,"read":{}}')) === undefined).assertTrue();
      expect(feed.take(obj('{"type":"screen","seq":1,"read":{"text":"new"}}'))?.text).assertEqual('new');
    });
  });

  describe('BoardContext folding', () => {
    it('shows only the words before the marker', 0, () => {
      const text = 'Fix the parser\n\n---\n[Board context] Card c1 "Fix" on the board "Alma" (b1) is in To do';
      const split = BoardContextFold.split(text);
      expect(split.text).assertEqual('Fix the parser');
      expect(split.context.length > 0).assertTrue();
      expect(BoardContextFold.shown(text)).assertEqual('Fix the parser');
    });

    it('leaves text without the marker alone', 0, () => {
      expect(BoardContextFold.shown('just words')).assertEqual('just words');
      const split = BoardContextFold.split('nothing here');
      expect(split.context).assertEqual('');
    });
  });
}

function chatItem(id: string, text: string): AgentChatItem {
  const item = new AgentChatItem();
  item.id = id;
  item.kind = 'user';
  item.text = text;
  return item;
}

/** A JSON tree with every object's keys in sorted order, for deep equality by
 *  `JSON.stringify`. */
class HerdrModelsSort {
  static stable(value: Object | undefined): Object | undefined {
    if (value === undefined || value === null) {
      return value;
    }
    if (Array.isArray(value)) {
      return (value as Object[]).map((entry: Object) => HerdrModelsSort.stable(entry));
    }
    if (typeof value === 'object') {
      const src = value as Record<string, Object>;
      const out: Record<string, Object> = {};
      const keys = Object.keys(src).sort();
      for (const key of keys) {
        out[key] = HerdrModelsSort.stable(src[key]) as Object;
      }
      return out;
    }
    return value;
  }
}

function paneWithCwd(cwd: string): HerdrPane {
  const snap = snapshotOf(`{
    "workspaces": [], "tabs": [],
    "panes": [{"pane_id": "p", "workspace_id": "w", "tab_id": "t", "cwd": "${cwd}"}]
  }`);
  return snap.pane('p') as HerdrPane;
}
