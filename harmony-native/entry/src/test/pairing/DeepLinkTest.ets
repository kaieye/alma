import { describe, it, expect } from '@ohos/hypium';
import { DeepLink } from '../../main/ets/platform/DeepLink';
import { PairingLink } from '../../main/ets/features/pairing/PairingLink';

/**
 * Deep links: a link that opens the app (cold start) is held until the shell
 * asks for it; a link that arrives while the app is running is delivered to
 * the listening shell (`onNewWant` -> onLink). Without delivery, a pairing
 * link opened from a browser parsed fine and then showed no confirm dialog.
 */
export default function deepLinkTest() {
  describe('DeepLink', () => {
    it('holds a cold-start link until take()', 0, () => {
      DeepLink.accept('alma://connect?u=https%3A%2F%2Frelay.example%2Fc%2Fabc');
      const link = DeepLink.take();
      expect(link !== undefined).assertTrue();
      expect(link?.host()).assertEqual('relay.example');
      // Consumed once.
      expect(DeepLink.take() === undefined).assertTrue();
    });

    it('rejects a link that is not an Alma pairing link without holding it', 0, () => {
      DeepLink.accept('https://example.com/whatever');
      expect(DeepLink.peek() === undefined).assertTrue();
    });

    it('delivers a running-app link to a listener instead of holding it', 0, () => {
      const got: string[] = [];
      const off = DeepLink.onLink((l: PairingLink) => {
        got.push(l.host());
      });
      DeepLink.accept('alma://connect?u=https%3A%2F%2Frelay.example%2Fc%2Fabc');
      off();
      expect(got.length).assertEqual(1);
      expect(got[0]).assertEqual('relay.example');
      // Delivered, not left pending for the next aboutToAppear.
      expect(DeepLink.peek() === undefined).assertTrue();
    });

    it('stops delivering after the shell unsubscribes', 0, () => {
      let count = 0;
      const off = DeepLink.onLink((_l: PairingLink) => {
        count += 1;
      });
      off();
      DeepLink.accept('alma://connect?u=https%3A%2F%2Frelay.example');
      expect(count).assertEqual(0);
      // Back to holding for a cold-start shell.
      expect(DeepLink.take() !== undefined).assertTrue();
    });
  });
}
