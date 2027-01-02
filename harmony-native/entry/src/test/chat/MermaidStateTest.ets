import { describe, it, expect } from '@ohos/hypium';
import { MermaidState } from '../../main/ets/core/chat/MermaidState';

export default function mermaidStateTest() {
  describe('MermaidState', () => {
    it('keys light and dark diagrams independently and deterministically', 0, () => {
      expect(MermaidState.key('graph TD; A-->B', false)).assertEqual(MermaidState.key('graph TD; A-->B', false));
      expect(MermaidState.key('graph TD; A-->B', false) === MermaidState.key('graph TD; A-->B', true)).assertFalse();
      expect(MermaidState.key('graph TD; A-->B', false) === MermaidState.key('graph TD; A-->C', false)).assertFalse();
    });

    it('keeps the current height for invalid or sub-pixel reports', 0, () => {
      expect(MermaidState.acceptHeight(120, 0)).assertEqual(120);
      expect(MermaidState.acceptHeight(120, -1)).assertEqual(120);
      expect(MermaidState.acceptHeight(120, 120.2)).assertEqual(120);
      expect(MermaidState.acceptHeight(120, 120.4)).assertEqual(120);
      expect(MermaidState.acceptHeight(120, 121)).assertEqual(121);
    });

    it('uses the phone clients one-and-a-half second copied confirmation', 0, () => {
      const until = MermaidState.copiedUntil(1000);
      expect(until).assertEqual(2500);
      expect(MermaidState.isCopied(1000, until)).assertTrue();
      expect(MermaidState.isCopied(2499, until)).assertTrue();
      expect(MermaidState.isCopied(2500, until)).assertFalse();
      expect(MermaidState.isCopied(2500, 0)).assertFalse();
    });
  });
}
