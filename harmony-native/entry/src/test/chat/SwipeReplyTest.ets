import { describe, it, expect } from '@ohos/hypium';
import { SwipeReplyMetrics, SwipeReplyState, SwipeLockDecision } from '../../main/ets/core/chat/SwipeReply';

/** Values mirrored from `ios-native/Alma/Chat/SwipeReply.swift` and Android
 *  `chat/SwipeReply.kt`, so a drift in either client is caught here. */
export default function swipeReplyTest() {
  describe('Swipe reply geometry', () => {
    it('locks only right-to-left drags and yields vertical and back swipes', 0, () => {
      expect(SwipeReplyMetrics.evaluateLock(-30, 5)).assertEqual(SwipeLockDecision.LockHorizontal);
      expect(SwipeReplyMetrics.evaluateLock(30, 5)).assertEqual(SwipeLockDecision.Reject);
      expect(SwipeReplyMetrics.evaluateLock(-10, 40)).assertEqual(SwipeLockDecision.Reject);
      expect(SwipeReplyMetrics.evaluateLock(-8, 2)).assertEqual(SwipeLockDecision.Undecided);
    });

    it('reserves the right edge for the system back gesture', 0, () => {
      expect(SwipeReplyMetrics.isInRightEdgeZone(380, 400)).assertTrue();
      expect(SwipeReplyMetrics.isInRightEdgeZone(360, 400)).assertFalse();
      expect(SwipeReplyMetrics.isInRightEdgeZone(10, 0)).assertFalse();
    });

    it('pulls 1:1 to the trigger, then damps toward 68', 0, () => {
      expect(SwipeReplyMetrics.visualOffset(20)).assertEqual(0);
      expect(SwipeReplyMetrics.visualOffset(-30)).assertEqual(-30);
      expect(SwipeReplyMetrics.visualOffset(-52)).assertEqual(-52);
      expect(SwipeReplyMetrics.visualOffset(-100) > -68).assertTrue();
      expect(SwipeReplyMetrics.visualOffset(-100) < -52).assertTrue();
    });

    it('reports progress from 0 to 1', 0, () => {
      expect(SwipeReplyMetrics.progress(10)).assertEqual(0);
      expect(SwipeReplyMetrics.progress(-26)).assertEqual(0.5);
      expect(SwipeReplyMetrics.progress(-200)).assertEqual(1);
    });

    it('places the badge inside the gap and near the finger on tall rows', 0, () => {
      expect(SwipeReplyMetrics.badgeCenterInset(-26, 0.5)).assertEqual(5);
      expect(SwipeReplyMetrics.badgeCenterX(-26, 0.5, 400)).assertEqual(395);
      expect(SwipeReplyMetrics.badgeCenterY(undefined, 200)).assertEqual(100);
      expect(SwipeReplyMetrics.badgeCenterY(20, 300)).assertEqual(22);
      expect(SwipeReplyMetrics.badgeCenterY(290, 300)).assertEqual(278);
      expect(SwipeReplyMetrics.badgeCenterY(10, 0)).assertEqual(0);
    });

    it('fades and pops the badge, steady with Reduce Motion', 0, () => {
      expect(SwipeReplyMetrics.badgeAlpha(0)).assertEqual(0);
      expect(SwipeReplyMetrics.badgeAlpha(1)).assertEqual(1);
      expect(SwipeReplyMetrics.badgeScale(0.5, false, false)).assertEqual(0.775);
      expect(SwipeReplyMetrics.badgeScale(0.5, true, false)).assertEqual(1.12);
      expect(SwipeReplyMetrics.badgeScale(0.5, true, true)).assertEqual(1);
    });
  });

  describe('Swipe reply eligibility', () => {
    it('refuses optimistic, streaming, editing, system and empty messages', 0, () => {
      expect(SwipeReplyMetrics.canReply(true, false, false, false, 'assistant', 'hello')).assertTrue();
      expect(SwipeReplyMetrics.canReply(false, false, false, false, 'assistant', 'hello')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, true, false, false, 'assistant', 'hello')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, false, true, false, 'assistant', 'hello')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, false, false, true, 'assistant', 'hello')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, false, false, false, 'system', 'hello')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, false, false, false, 'assistant', '   ')).assertFalse();
      expect(SwipeReplyMetrics.canReply(true, false, false, false, 'assistant', undefined)).assertFalse();
    });
  });

  describe('Swipe reply state', () => {
    it('ticks once at the trigger and disarms only after retreat', 0, () => {
      const state = new SwipeReplyState();
      state.begin();
      expect(state.update(-20)).assertFalse();
      expect(state.update(-52)).assertTrue();
      expect(state.update(-60)).assertFalse();
      expect(state.armed()).assertTrue();
      expect(state.update(-40)).assertFalse();
      expect(state.armed()).assertFalse();
    });

    it('commits only when armed and resets on release', 0, () => {
      const state = new SwipeReplyState();
      state.begin();
      state.update(-20);
      expect(state.end()).assertFalse();
      expect(state.active()).assertFalse();
      state.begin();
      state.update(-60);
      expect(state.end()).assertTrue();
      expect(state.rawTranslation()).assertEqual(0);
    });

    it('ignores updates before begin and cancels without replying', 0, () => {
      const state = new SwipeReplyState();
      expect(state.update(-80)).assertFalse();
      state.begin();
      state.update(-80);
      state.cancel();
      expect(state.end()).assertFalse();
    });
  });
}
