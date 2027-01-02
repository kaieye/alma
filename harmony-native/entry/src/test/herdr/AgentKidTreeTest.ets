import { describe, it, expect } from '@ohos/hypium';
import { AgentKidTree, AgentKidTreeLine } from '../../main/ets/core/herdr/AgentKidTree';

function tree(kids: string[], parents: Map<string, string>, done: string[] = [], kept: string[] = []): AgentKidTree {
  const doneSet = new Set<string>(done);
  const keptSet = new Set<string>(kept);
  return new AgentKidTree('c', kids, parents,
    (id: string) => doneSet.has(id), (id: string) => keptSet.has(id));
}

function drawn(lines: AgentKidTreeLine[]): string {
  return lines.map((line: AgentKidTreeLine) => line.finished ? `+${line.total}` : line.id).join(' ');
}

export default function agentKidTreeTest() {
  describe('AgentKidTree', () => {
    it('draws a chain at any depth and caps its indentation at three steps', 0, () => {
      const names = ['w', 'h', 'g', 'k', 'm'];
      const parents = new Map<string, string>();
      for (let i = 1; i < names.length; i++) parents.set(names[i], names[i - 1]);
      const lines = tree(names, parents).lines(new Set<string>(), new Set<string>());
      expect(drawn(lines)).assertEqual('w h g k m');
      expect(lines.map((line: AgentKidTreeLine) => line.step).join(',')).assertEqual('1,2,3,3,3');
    });

    it('keeps the visible ancestor path while folding levels', 0, () => {
      const parents = new Map<string, string>([['w', 'c'], ['h', 'w'], ['k', 'h']]);
      const treeValue = tree(['w', 'h', 'k'], parents, [], ['k']);
      expect(drawn(treeValue.lines(new Set<string>(), new Set<string>()))).assertEqual('w h k');
      expect(drawn(treeValue.lines(new Set<string>(['w']), new Set<string>()))).assertEqual('w h k');
      expect(treeValue.lines(new Set<string>(['w']), new Set<string>()).length).assertEqual(3);
      expect(treeValue.lines(new Set<string>(['w']), new Set<string>())[0].hidden).assertEqual(0);
    });

    it('folds finished agents under their nearest visible parent', 0, () => {
      const parents = new Map<string, string>([['w', 'c'], ['h', 'w'], ['d1', 'h'], ['d2', 'h']]);
      const treeValue = tree(['w', 'h', 'd1', 'd2'], parents, ['d1', 'd2']);
      expect(drawn(treeValue.lines(new Set<string>(), new Set<string>()))).assertEqual('w h +2');
      expect(drawn(treeValue.lines(new Set<string>(), new Set<string>(['h'])))).assertEqual('w h d1 d2 +2');
    });

    it('keeps every agent once when parents are missing, cyclic or point to self', 0, () => {
      const parents = new Map<string, string>([['a', 'a'], ['b', 'a'], ['d', 'missing'], ['e', 'd']]);
      const treeValue = tree(['a', 'b', 'd', 'e'], parents);
      expect(treeValue.rows.map(row => row.id).join(',')).assertEqual('a,b,d,e');
      for (let i = 0; i < treeValue.rows.length; i++) {
        expect(treeValue.rows[i].parent < i).assertTrue();
        expect(treeValue.rows[i].end > i).assertTrue();
      }
      expect(drawn(treeValue.lines(new Set<string>(), new Set<string>()))).assertEqual('a b d e');
    });
  });
}
