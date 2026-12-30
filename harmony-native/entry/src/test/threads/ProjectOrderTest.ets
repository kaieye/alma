import { describe, it, expect } from '@ohos/hypium';
import { ProjectOrder } from '../../main/ets/core/threads/ProjectOrder';

class Named {
  id: string;
  constructor(id: string) { this.id = id; }
}

/**
 * `threads.projectOrder.<pairingId>` and the ordering rules of iOS
 * `AppModel.swift` (`phoneProjectOrder`, `orderedProjects`) and Android
 * `AppModel.kt`, plus `ProjectOrderView`'s move.
 */
export default function projectOrderTest() {
  describe('Project order', () => {
    it('keeps one preference key per paired computer', 0, () => {
      expect(ProjectOrder.key('p1')).assertEqual('threads.projectOrder.p1');
    });

    it('round-trips ids and ignores empty or repeated ones', 0, () => {
      expect(JSON.stringify(ProjectOrder.decode(ProjectOrder.encode(['a', 'b', 'c'])))).assertEqual(JSON.stringify(['a', 'b', 'c']));
      expect(JSON.stringify(ProjectOrder.decode('a,,b,a'))).assertEqual(JSON.stringify(['a', 'b']));
      expect(ProjectOrder.decode('').length).assertEqual(0);
      expect(ProjectOrder.encode([])).assertEqual('');
    });

    it('follows the computer when there is no phone order', 0, () => {
      const projects = [new Named('b'), new Named('a')];
      expect(JSON.stringify(ProjectOrder.arrange(projects, (item: Named) => item.id, []).map((i: Named) => i.id)))
        .assertEqual(JSON.stringify(['b', 'a']));
    });

    it('puts named projects first and keeps a newly added one at the end', 0, () => {
      const projects = [new Named('b'), new Named('a'), new Named('new')];
      const order = ['a', 'b'];
      expect(JSON.stringify(ProjectOrder.arrange(projects, (item: Named) => item.id, order).map((i: Named) => i.id)))
        .assertEqual(JSON.stringify(['a', 'b', 'new']));
    });

    it('drops an id the computer no longer has without losing the rest', 0, () => {
      const projects = [new Named('a'), new Named('c')];
      expect(JSON.stringify(ProjectOrder.arrange(projects, (item: Named) => item.id, ['gone', 'c']).map((i: Named) => i.id)))
        .assertEqual(JSON.stringify(['c', 'a']));
    });

    it('moves one project the way SwiftUI onMove does', 0, () => {
      expect(JSON.stringify(ProjectOrder.moved(['a', 'b', 'c'], 0, 3))).assertEqual(JSON.stringify(['b', 'c', 'a']));
      expect(JSON.stringify(ProjectOrder.moved(['a', 'b', 'c'], 2, 0))).assertEqual(JSON.stringify(['c', 'a', 'b']));
      expect(JSON.stringify(ProjectOrder.moved(['a', 'b', 'c'], 1, 2))).assertEqual(JSON.stringify(['a', 'b', 'c']));
      expect(JSON.stringify(ProjectOrder.moved(['a', 'b', 'c'], 9, 0))).assertEqual(JSON.stringify(['a', 'b', 'c']));
    });
  });
}
