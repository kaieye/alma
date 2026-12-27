import { describe, it, expect } from '@ohos/hypium';
import { ThreadGrouping, GroupableThread, WorkspaceRef, ThreadGroup } from '../../main/ets/core/threads/ThreadGrouping';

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

export default function threadGroupingTest() {
  describe('ThreadGrouping', () => {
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
  });
}
