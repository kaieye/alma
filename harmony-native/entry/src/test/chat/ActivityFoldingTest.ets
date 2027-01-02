import { describe, it, expect } from '@ohos/hypium';
import {
  ActivityFoldChoice, ActivityFoldSettings, ActivityItem, ActivitySegment, ActivityTimeline,
  TurnFold, TurnFoldSegment
} from '../../main/ets/core/chat/ActivityFolding';

export default function activityFoldingTest() {
  describe('ActivityFolding', () => {
    it('groups adjacent phases and keeps wire order across prose boundaries', 0, () => {
      const items = [
        new ActivityItem(3, 'text', 'answer'),
        new ActivityItem(0, 'reasoning', 'think', '', 'streaming'),
        new ActivityItem(1, 'tool', '', 'Read', 'output-available'),
        new ActivityItem(2, 'tool', '', 'Edit', 'output-available')
      ];
      const segment = new ActivitySegment(items.filter(item => item.kind !== 'text'));
      expect(segment.phases.map(phase => phase.kind).join(',')).assertEqual('thinking,exploring,making');
      const timeline = ActivityTimeline.build(items);
      expect(timeline.map(entry => entry.kind).join(',')).assertEqual('activity,text');
      expect(timeline[0].segment?.phases.length).assertEqual(3);
    });

    it('matches iOS defaults for auto, always and never', 0, () => {
      const auto = new ActivityFoldSettings('auto', false);
      const always = new ActivityFoldSettings('always', false);
      const never = new ActivityFoldSettings('never', false);
      expect(auto.opensRun(true, false)).assertTrue();
      expect(auto.opensRun(false, false)).assertFalse();
      expect(always.opensRun(false, false)).assertTrue();
      expect(always.opensRun(false, true)).assertTrue();
      expect(never.opensRun(true, false)).assertFalse();
      expect(never.opensRun(true, true)).assertFalse();
    });

    it('folds a live run when Fold thinking is enabled', 0, () => {
      const auto = new ActivityFoldSettings('auto', true);
      const always = new ActivityFoldSettings('always', true);
      expect(auto.opensRun(true, false)).assertFalse();
      expect(always.opensRun(false, true)).assertFalse();
      expect(always.opensRun(false, false)).assertTrue();
    });

    it('keeps approval segments open and excludes them from fold-all', 0, () => {
      const approval = new TurnFoldSegment('approval', new ActivitySegment([
        new ActivityItem(0, 'tool', '', 'Bash', 'approval-requested')
      ]), false);
      const settled = new TurnFoldSegment('settled', new ActivitySegment([
        new ActivityItem(1, 'tool', '', 'Read', 'output-available')
      ]), false);
      const settings = new ActivityFoldSettings('auto', false);
      expect(TurnFold.isOpen(approval, [], settings)).assertTrue();
      expect(TurnFold.anyOpen([approval, settled], [], settings)).assertFalse();
      const choices = TurnFold.toggled([approval, settled], [], settings);
      expect(choices.find(choice => choice.id === 'approval')?.open).assertTrue();
      expect(choices.find(choice => choice.id === 'settled')?.open).assertTrue();
    });

    it('preserves a readers explicit segment choice across settings', 0, () => {
      const segment = new TurnFoldSegment('one', new ActivitySegment([
        new ActivityItem(0, 'tool', '', 'Read', 'output-available')
      ]), false);
      const choices = [new ActivityFoldChoice('one', true)];
      expect(TurnFold.isOpen(segment, choices, new ActivityFoldSettings('never', true))).assertTrue();
      const next = TurnFold.toggled([segment], choices, new ActivityFoldSettings('never', true));
      expect(next[0].open).assertFalse();
    });

    it('marks a run as showing when it has any foldable unit', 0, () => {
      expect(TurnFold.shows([])).assertFalse();
      expect(TurnFold.shows([new TurnFoldSegment('empty', new ActivitySegment([]), false)])).assertFalse();
      expect(TurnFold.shows([new TurnFoldSegment('tool', new ActivitySegment([
        new ActivityItem(0, 'tool', '', 'Read', 'output-available')
      ]), false)])).assertTrue();
    });
  });
}
