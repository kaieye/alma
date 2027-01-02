import { describe, it, expect } from '@ohos/hypium';
import { AgentTerminalActions, TerminalSide } from '../../main/ets/core/herdr/AgentTerminals';

export default function agentTerminalsTest() {
  describe('AgentTerminals', () => {
    it('names the target, side, focus and optional folder for pane.split', 0, () => {
      const down = AgentTerminalActions.splitParams('p1', TerminalSide.Down, '/Users/me/alma');
      expect(down['target_pane_id']).assertEqual('p1');
      expect(down['direction']).assertEqual('down');
      expect(down['focus']).assertFalse();
      expect(down['cwd']).assertEqual('/Users/me/alma');
      const right = AgentTerminalActions.splitParams('p1', TerminalSide.Right);
      expect(right['direction']).assertEqual('right');
      expect(right['cwd'] === undefined).assertTrue();
    });

    it('closes only one pane without recording an archived session', 0, () => {
      const body = AgentTerminalActions.closeBody('p2');
      expect(body['pane']).assertEqual('p2');
      expect(body['session_record']).assertFalse();
      expect(Object.keys(body).length).assertEqual(2);
    });

    it('recognizes an older computer for both terminal actions', 0, () => {
      expect(AgentTerminalActions.closeIsOutdated(404, '')).assertTrue();
      expect(AgentTerminalActions.closeIsOutdated(404, 'not found')).assertFalse();
      expect(AgentTerminalActions.closeIsOutdated(403, '')).assertFalse();
    });
  });
}
