import { describe, it, expect } from '@ohos/hypium';
import {
  ThreadGrouping,
  GroupableThread,
  WorkspaceRef,
  ThreadGroup,
  NestedThread,
  GtdSection,
  ThreadLabelRef,
  ProjectChatFilter
} from '../../main/ets/core/threads/ThreadGrouping';
import { ChatListSort } from '../../main/ets/core/threads/ChatSort';
import { ProjectThreadOrder, ThreadSummary } from '../../main/ets/core/networking/AlmaApi';

/**
 * Project grouping, from the behaviour the desktop sidebar and Android list
 * share: threads bucket by their workspace's root, favorites lead inside a
 * project, "No project" comes last.
 */
function thread(id: string, workspaceId: string | undefined, favorited: boolean, updatedAt: string): GroupableThread {
  const t = new GroupableThread();
  t.id = id;
  t.workspaceId = workspaceId;
  t.isFavorited = favorited;
  t.updatedAt = updatedAt;
  t.createdAt = updatedAt;
  return t;
}

function workspace(id: string, name: string, path: string, parent?: string): WorkspaceRef {
  const w = new WorkspaceRef();
  w.id = id;
  w.name = name;
  w.path = path;
  w.parentWorkspaceId = parent;
  return w;
}

function groupIds(groups: ThreadGroup[]): string {
  const out: string[] = [];
  for (const g of groups) {
    out.push(g.id);
  }
  return out.join(',');
}

function gtdThread(id: string, updatedAt: string, workspaceId?: string, status?: string, labels?: string[],
  favorited: boolean = false): GroupableThread {
  const t = thread(id, workspaceId, favorited, updatedAt);
  if (status !== undefined) {
    t.gtdStatus = status;
  }
  if (labels !== undefined) {
    t.labelIds = labels;
  }
  return t;
}

function threadIds(rows: GroupableThread[]): string {
  const out: string[] = [];
  for (const t of rows) {
    out.push(t.id);
  }
  return out.join(',');
}

function sectionIds(sections: GtdSection[]): string {
  const out: string[] = [];
  for (const s of sections) {
    out.push(s.id);
  }
  return out.join(',');
}

function nestedIds(items: NestedThread[]): string {
  const out: string[] = [];
  for (const n of items) {
    out.push(`${n.thread.id}:${n.depth}:${n.kids}`);
  }
  return out.join(',');
}

export default function threadGroupingTest() {
  describe('ThreadGrouping', () => {
    it('reorders visible project rows and keeps currently hidden ids', 0, () => {
      const order = new ProjectThreadOrder();
      order.put('project', ['a', 'hidden', 'b', 'c']);
      order.putVisible('project', ['c', 'a', 'b']);
      expect(order.idsFor('project').join(',')).assertEqual('c,a,b,hidden');
    });

    it('round-trips per-project filter bits and drops unknown bits', 0, () => {
      const filters = ProjectChatFilter.decode('{"project-b":7,"project-a":0,"legacy":9,"bad":"4"}');
      expect(filters.size).assertEqual(2);
      expect(filters.get('project-b')).assertEqual(7);
      expect(filters.get('legacy')).assertEqual(ProjectChatFilter.UNRENAMED);
      expect(ProjectChatFilter.encode(filters)).assertEqual('{"legacy":1,"project-b":7}');
      expect(ProjectChatFilter.encode(ProjectChatFilter.decode('broken'))).assertEqual('');
    });

    it('requires every selected project filter and keeps the open chat visible', 0, () => {
      const renamed = thread('renamed', 'project', false, '2026-01-04');
      renamed.titleByUser = true;
      const notWaiting = thread('not-waiting', 'project', false, '2026-01-03');
      const notUnread = thread('not-unread', 'project', false, '2026-01-02');
      const working = thread('working', 'project', false, '2026-01-01');
      working.isGenerating = true;
      const open = [renamed, notWaiting, notUnread, working];
      const waiting = new Set<string>(['renamed', 'not-unread', 'working']);
      const unread = new Set<string>(['renamed', 'not-waiting', 'working']);
      const all = ProjectChatFilter.UNRENAMED | ProjectChatFilter.WAITING | ProjectChatFilter.UNREAD;

      expect(threadIds(ProjectChatFilter.filtered(open, all, waiting, unread, undefined))).assertEqual('');
      expect(threadIds(ProjectChatFilter.filtered(open, all, waiting, unread, 'renamed'))).assertEqual('renamed');
      expect(threadIds(ProjectChatFilter.filtered(open, ProjectChatFilter.UNRENAMED, waiting, unread, undefined)))
        .assertEqual('not-waiting,not-unread,working');
      expect(threadIds(ProjectChatFilter.filtered(open, ProjectChatFilter.UNREAD, waiting, unread, undefined)))
        .assertEqual('renamed,not-waiting');
    });

    it('parses rename and cross-device read metadata and preserves it in copies', 0, () => {
      const metadata: Record<string, Object> = {};
      metadata['titleByUser'] = true;
      metadata['readAt'] = 1800000000000;
      const raw: Record<string, Object> = {};
      raw['id'] = 'thread-1';
      raw['metadata'] = metadata;
      const summary = ThreadSummary.from(raw);
      expect(summary?.titleByUser).assertTrue();
      expect(summary?.readAt).assertEqual(1800000000000);
      const copy = summary?.copy();
      expect(copy?.titleByUser).assertTrue();
      expect(copy?.readAt).assertEqual(1800000000000);
    });

    it('buckets threads by workspace', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma'), workspace('w2', 'Site', '/code/site')];
      const threads = [thread('t1', 'w1', false, '2026-01-02'), thread('t2', 'w2', false, '2026-01-01')];
      const groups = ThreadGrouping.groups(threads, workspaces, []);
      expect(groups.length).assertEqual(2);
      expect(groupIds(groups)).assertEqual('w1,w2');
    });

    it('puts a worktree under its parent project', 0, () => {
      const workspaces = [
        workspace('root', 'Alma', '/code/alma'),
        workspace('wt', 'Alma-wt', '/code/alma-wt', 'root')
      ];
      const threads = [thread('t1', 'wt', false, '2026-01-01')];
      const groups = ThreadGrouping.groups(threads, workspaces, []);
      expect(groups.length).assertEqual(1);
      expect(groups[0].id).assertEqual('root');
    });

    it('favorites lead inside a project', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma')];
      const threads = [
        thread('a', 'w1', false, '2026-01-03'),
        thread('b', 'w1', true, '2026-01-01')
      ];
      const groups = ThreadGrouping.groups(threads, workspaces, []);
      expect(groups[0].threads[0].id).assertEqual('b');
      expect(groups[0].threads[1].id).assertEqual('a');
    });

    it('puts "No project" last', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma')];
      const threads = [
        thread('none', undefined, false, '2026-01-05'),
        thread('in', 'w1', false, '2026-01-01')
      ];
      const groups = ThreadGrouping.groups(threads, workspaces, []);
      expect(groups.length).assertEqual(2);
      expect(groups[1].id).assertEqual(ThreadGrouping.UNCATEGORIZED);
      expect(groups[1].title()).assertEqual('No project');
      expect(groups[1].isProject()).assertFalse();
    });

    it('orders projects by the given order, then by name', 0, () => {
      const workspaces = [
        workspace('w1', 'Beta', '/code/beta'),
        workspace('w2', 'Alpha', '/code/alpha'),
        workspace('w3', 'Zeta', '/code/zeta')
      ];
      const threads = [
        thread('t1', 'w1', false, '2026-01-01'),
        thread('t2', 'w2', false, '2026-01-01'),
        thread('t3', 'w3', false, '2026-01-01')
      ];
      const groups = ThreadGrouping.groups(threads, workspaces, ['w3']);
      // w3 first (in the order), then Alpha before Beta by name.
      expect(groupIds(groups)).assertEqual('w3,w2,w1');
    });

    it('drops empty projects', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma'), workspace('w2', 'Empty', '/code/empty')];
      const threads = [thread('t1', 'w1', false, '2026-01-01')];
      const groups = ThreadGrouping.groups(threads, workspaces, []);
      expect(groups.length).assertEqual(1);
      expect(groups[0].id).assertEqual('w1');
    });

    it('finds the project of a thread', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma')];
      const t = thread('t1', 'w1', false, '2026-01-01');
      const project = ThreadGrouping.project(t, workspaces);
      expect(project !== undefined).assertTrue();
      if (project !== undefined) {
        expect(project.id).assertEqual('w1');
        expect(project.displayName()).assertEqual('alma');
      }
    });

    it('returns no project for an unknown workspace id', 0, () => {
      const workspaces = [workspace('w1', 'Alma', '/code/alma')];
      const t = thread('t1', 'missing', false, '2026-01-01');
      expect(ThreadGrouping.project(t, workspaces) === undefined).assertTrue();
    });

    it('dragOrdered puts unknown chats first, then the dragged order', 0, () => {
      const threads = [
        thread('a', 'w1', false, '2026-01-01'),
        thread('b', 'w1', false, '2026-01-02'),
        thread('c', 'w1', false, '2026-01-03')
      ];
      const ordered = ThreadGrouping.dragOrdered(threads, ['c', 'a']);
      // b is unknown (newer): leads; then c, a in the dragged order.
      expect(ordered[0].id).assertEqual('b');
      expect(ordered[1].id).assertEqual('c');
      expect(ordered[2].id).assertEqual('a');
    });

    it('folds a long group to the recent five, and "Show all" reveals the rest', 0, () => {
      const threads: GroupableThread[] = [];
      for (let i = 0; i < 8; i++) {
        threads.push(thread(`t${i}`, 'w1', false, `2026-01-0${i + 1}`));
      }
      const folded = ThreadGrouping.folded(threads, false, undefined);
      expect(folded.shown.length).assertEqual(5);
      expect(folded.hidden).assertEqual(3);

      const revealed = ThreadGrouping.folded(threads, true, undefined);
      expect(revealed.shown.length).assertEqual(8);
      expect(revealed.hidden).assertEqual(3);
    });

    it('keeps the open chat visible when it sits past the fold', 0, () => {
      const threads: GroupableThread[] = [];
      for (let i = 0; i < 8; i++) {
        threads.push(thread(`t${i}`, 'w1', false, `2026-01-0${i + 1}`));
      }
      const folded = ThreadGrouping.folded(threads, false, 't7');
      expect(folded.shown.length).assertEqual(6);
      expect(folded.shown[5].id).assertEqual('t7');
      expect(folded.hidden).assertEqual(2);
    });

    it('does not fold a short group', 0, () => {
      const threads = [thread('a', 'w1', false, '2026-01-01'), thread('b', 'w1', false, '2026-01-02')];
      const folded = ThreadGrouping.folded(threads, false, undefined);
      expect(folded.shown.length).assertEqual(2);
      expect(folded.hidden === undefined).assertTrue();
    });

    it('rootId follows a parent chain', 0, () => {
      const map = new Map<string, WorkspaceRef>();
      map.set('a', workspace('a', 'A', '/a'));
      map.set('b', workspace('b', 'B', '/b', 'a'));
      map.set('c', workspace('c', 'C', '/c', 'b'));
      expect(ThreadGrouping.rootId('c', map)).assertEqual('a');
    });

    it('Pinned puts stars first in projects and No project; Recent goes by time alone', 0, () => {
      const workspaces = [workspace('p', 'Proj', '/p')];
      const threads = [
        gtdThread('a', '2026-01-05', 'p'),
        gtdThread('b', '2026-01-01', 'p', undefined, undefined, true),
        gtdThread('c', '2026-01-04', 'p'),
        gtdThread('x', '2026-01-02', undefined, undefined, undefined, true),
        gtdThread('y', '2026-01-06', undefined)
      ];
      const pinned = ThreadGrouping.groups(threads, workspaces, [], undefined, 'recent', ChatListSort.Pinned);
      expect(threadIds(pinned[0].threads)).assertEqual('b,a,c');
      expect(pinned[1].id).assertEqual(ThreadGrouping.UNCATEGORIZED);
      expect(threadIds(pinned[1].threads)).assertEqual('x,y');

      const recent = ThreadGrouping.groups(threads, workspaces, [], undefined, 'recent', ChatListSort.Recent);
      expect(threadIds(recent[0].threads)).assertEqual('a,c,b');
      expect(threadIds(recent[1].threads)).assertEqual('y,x');

      // No pick keeps the old order: stars first in a project, No project newest first.
      const none = ThreadGrouping.groups(threads, workspaces, []);
      expect(threadIds(none[0].threads)).assertEqual('b,a,c');
      expect(threadIds(none[1].threads)).assertEqual('y,x');
    });

    it('Manual sort follows the dragged order, default Recent ignores it', 0, () => {
      const workspaces = [workspace('p', 'Proj', '/p')];
      const threads = [
        gtdThread('a', '2026-01-05', 'p'),
        gtdThread('b', '2026-01-04', 'p'),
        gtdThread('c', '2026-01-03', 'p'),
        gtdThread('n', '2026-01-09', 'p')
      ];
      const order = new Map<string, string[]>();
      order.set('p', ['c', 'a', 'b']);
      const recent = ThreadGrouping.groups(threads, workspaces, [], order, 'recent');
      expect(threadIds(recent[0].threads)).assertEqual('n,a,b,c');

      const manual = ThreadGrouping.groups(threads, workspaces, [], order, 'manual');
      expect(threadIds(manual[0].threads)).assertEqual('n,c,a,b');
    });

    it('dragOrdered puts unknown chats first, starred first, then the dragged order', 0, () => {
      const threads = [
        thread('a', 'w1', false, '2026-01-01'),
        thread('b', 'w1', true, '2026-01-02'),
        thread('c', 'w1', false, '2026-01-03')
      ];
      // b is unknown and starred: leads; then c, a in the dragged order.
      const ordered = ThreadGrouping.dragOrdered(threads, ['c', 'a']);
      expect(threadIds(ordered)).assertEqual('b,c,a');
      const noStars = ThreadGrouping.dragOrdered(threads, ['c', 'a'], false);
      expect(threadIds(noStars)).assertEqual('b,c,a');
    });

    it('nests Lead children under their parent, cycle-safe', 0, () => {
      const lead = thread('lead', 'p', false, '2026-01-03');
      const kid1 = thread('k1', 'p', false, '2026-01-02');
      kid1.leadParentId = 'lead';
      const sub = thread('sub', 'p', false, '2026-01-01');
      sub.leadParentId = 'k1';
      const k2 = thread('k2', 'p', false, '2026-01-01');
      k2.leadParentId = 'lead';
      const other = thread('other', 'p', false, '2026-01-01');
      const items = ThreadGrouping.nested([lead, kid1, sub, k2, other]);
      expect(nestedIds(items)).assertEqual('lead:0:2,k1:1:1,sub:2:0,k2:1:0,other:0:0');
    });

    it('foldLeads hides folded children but keeps the open chat and its Leads', 0, () => {
      const lead = thread('lead', 'p', false, '2026-01-03');
      const kid1 = thread('k1', 'p', false, '2026-01-02');
      kid1.leadParentId = 'lead';
      const sub = thread('sub', 'p', false, '2026-01-01');
      sub.leadParentId = 'k1';
      const k2 = thread('k2', 'p', false, '2026-01-01');
      k2.leadParentId = 'lead';
      const other = thread('other', 'p', false, '2026-01-01');
      const items = ThreadGrouping.nested([lead, kid1, sub, k2, other]);
      const folded = ThreadGrouping.foldLeads(items, (id: string) => true, undefined);
      expect(nestedIds(folded)).assertEqual('lead:0:2,other:0:0');
      const unfolded = ThreadGrouping.foldLeads(items, (id: string) => false, undefined);
      expect(nestedIds(unfolded)).assertEqual(nestedIds(items));
      const openSub = ThreadGrouping.foldLeads(items, (id: string) => true, 'sub');
      expect(nestedIds(openSub)).assertEqual('lead:0:2,k1:1:1,sub:2:0,other:0:0');
      const openK2 = ThreadGrouping.foldLeads(items, (id: string) => true, 'k2');
      expect(nestedIds(openK2)).assertEqual('lead:0:2,k2:1:0,other:0:0');
    });

    it('gtdSections mirror the desktop sidebar: favorites, statuses, labels', 0, () => {
      const a = gtdThread('a', '2026-01-01T00:00:00Z');
      const b = gtdThread('b', '2026-01-05T00:00:00Z', undefined, 'done', ['l1']);
      const c = gtdThread('c', '2026-01-03T00:00:00Z', undefined, 'todo', undefined, true);
      const d = gtdThread('d', '2026-01-02T00:00:00Z', undefined, 'todo', ['l1', 'gone'], true);
      d.isFavoritePinned = true;
      d.favoritePinnedOrder = 1;
      const e = gtdThread('e', '2026-01-04T00:00:00Z', undefined, undefined, undefined, true);
      e.isFavoritePinned = true;
      e.favoritePinnedOrder = 2;
      const l2 = new ThreadLabelRef();
      l2.id = 'l2';
      l2.name = 'Two';
      l2.color = '#00ff00';
      l2.sortOrder = 2;
      const l1 = new ThreadLabelRef();
      l1.id = 'l1';
      l1.name = 'One';
      l1.color = '#ff0000';
      l1.sortOrder = 1;
      const sections = ThreadGrouping.gtdSections([a, b, c, d, e], [l2, l1]);
      expect(sectionIds(sections)).assertEqual('favorites,status-inbox,status-todo,status-done,label-l1,label-l2');
      expect(threadIds(sections[0].threads)).assertEqual('e,d,c');
      expect(threadIds(sections[1].threads)).assertEqual('e,a');
      expect(threadIds(sections[2].threads)).assertEqual('c,d');
      expect(threadIds(sections[4].threads)).assertEqual('b,d');
      expect(sections[5].threads.length).assertEqual(0);
    });

    it('gtdSections sort by Pinned (favorites first) within status and label', 0, () => {
      const gtd = [
        gtdThread('a', '2026-01-05T00:00:00Z', undefined, 'todo', ['l']),
        gtdThread('b', '2026-01-01T00:00:00Z', undefined, 'todo', ['l'], true),
        gtdThread('c', '2026-01-04T00:00:00Z', undefined, 'todo'),
        gtdThread('d', '2026-01-09T00:00:00Z', undefined, 'todo', ['l'])
      ];
      const label = new ThreadLabelRef();
      label.id = 'l';
      label.name = 'Work';
      const byId = (sections: GtdSection[], id: string): string => {
        for (const s of sections) {
          if (s.id === id) {
            return threadIds(s.threads);
          }
        }
        return '';
      };
      const recent = ThreadGrouping.gtdSections(gtd, [label], ChatListSort.Recent);
      const pinned = ThreadGrouping.gtdSections(gtd, [label], ChatListSort.Pinned);
      expect(byId(recent, 'status-todo')).assertEqual('d,a,c,b');
      expect(byId(pinned, 'status-todo')).assertEqual('b,d,a,c');
      expect(byId(recent, 'label-l')).assertEqual('d,a,b');
      expect(byId(pinned, 'label-l')).assertEqual('b,d,a');
    });

    it('a live inbox chat shows under In Progress, and its Lead child follows', 0, () => {
      const run = gtdThread('run', '2026-01-06T00:00:00Z');
      run.isGenerating = true;
      const k1 = gtdThread('k1', '2026-01-05T00:00:00Z');
      k1.leadParentId = 'lead';
      const kTodo = gtdThread('kTodo', '2026-01-04T00:00:00Z', undefined, 'todo');
      kTodo.leadParentId = 'lead';
      const lead = gtdThread('lead', '2026-01-03T00:00:00Z');
      const idle = gtdThread('idle', '2026-01-01T00:00:00Z');
      const active = new Set<string>();
      active.add('lead');
      const sections = ThreadGrouping.gtdSections([run, k1, kTodo, lead, idle], [], ChatListSort.Recent, active);
      expect(sectionIds(sections)).assertEqual('status-inbox,status-todo,status-in_progress');
      expect(threadIds(sections[0].threads)).assertEqual('idle');
      expect(threadIds(sections[1].threads)).assertEqual('kTodo');
      const nested = ThreadGrouping.nested(sections[2].threads);
      expect(nestedIds(nested)).assertEqual('run:0:0,lead:0:1,k1:1:0');
    });

    it('a working subagent stays In Progress; a persisted status is respected', 0, () => {
      const sub = gtdThread('sub', '2026-01-05T00:00:00Z');
      const subDone = gtdThread('subDone', '2026-01-04T00:00:00Z', undefined, 'done');
      const kid = gtdThread('kidOfSub', '2026-01-03T00:00:00Z');
      kid.leadParentId = 'sub';
      const idle = gtdThread('idle', '2026-01-01T00:00:00Z');
      const working = new Set<string>();
      working.add('sub');
      working.add('subDone');
      const sections = ThreadGrouping.gtdSections([sub, subDone, kid, idle], [], ChatListSort.Recent, undefined, working);
      expect(sectionIds(sections)).assertEqual('status-inbox,status-in_progress,status-done');
      expect(threadIds(sections[0].threads)).assertEqual('idle');
      expect(threadIds(sections[1].threads)).assertEqual('sub,kidOfSub');
      expect(threadIds(sections[2].threads)).assertEqual('subDone');
    });

    it('pinned lists sidebar pin slots 1..3 in slot order', 0, () => {
      const a = thread('a', 'p', false, '2026-01-01');
      const b = thread('b', 'p', false, '2026-01-01');
      b.sidebarPinSlot = 1;
      const c = thread('c', 'p', false, '2026-01-01');
      c.sidebarPinSlot = 2;
      expect(threadIds(ThreadGrouping.pinned([a, c, b]))).assertEqual('b,c');
    });
  });
}
