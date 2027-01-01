import { describe, it, expect } from '@ohos/hypium';
import { PairingLink } from '../../main/ets/features/pairing/PairingLink';

/**
 * The pairing link, held to the rules the iOS and Android clients already
 * encode, plus the one in `harmony-native/PARITY.md` §1.1 that is easiest to
 * regress:
 *
 *   - `e2e=1` without a code is a plaintext pairing, not an error.
 *   - a failure is one message, so parsing reports undefined and says no more.
 *
 * Both clients' parse logic lives inline in `PairingLink.swift:18-32` and
 * `PairingLink.kt:23-42` rather than behind a test of its own; these cases are
 * written from that source.
 */
export default function pairingLinkTest() {
  describe('PairingLink.parse', () => {
    it('reads a plaintext connect link', 0, () => {
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Frelay.example%2Fc%2Fabc');
      expect(link !== undefined).assertTrue();
      expect(link?.e2e).assertFalse();
      expect(link?.target).assertEqual('https://relay.example/c/abc');
      expect(link?.host()).assertEqual('relay.example');
    });

    it('reads an end-to-end link with its code', 0, () => {
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Frelay.example&k=secret-code&e2e=1');
      expect(link?.e2e).assertTrue();
      expect(link?.code).assertEqual('secret-code');
      expect(link?.target).assertEqual('https://relay.example');
    });

    it('downgrades e2e=1 without a code to plaintext', 0, () => {
      // Both existing clients do this instead of rejecting the link.
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Frelay.example&e2e=1');
      expect(link !== undefined).assertTrue();
      expect(link?.e2e).assertFalse();
    });

    it('keeps a relay origin path prefix', 0, () => {
      // A self-hosted relay behind a reverse proxy answers under its own path.
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Fhost%2Falma-relay&k=abc&e2e=1');
      expect(link?.target).assertEqual('https://host/alma-relay');
    });

    it('accepts the route written as a path', 0, () => {
      const link = PairingLink.parse('alma:connect?u=http%3A%2F%2F192.168.1.5%3A23001');
      expect(link?.host()).assertEqual('192.168.1.5:23001');
      expect(link?.target).assertEqual('http://192.168.1.5:23001');
    });

    it('trims surrounding whitespace', 0, () => {
      const link = PairingLink.parse('  alma://connect?u=https%3A%2F%2Frelay.example  \n');
      expect(link !== undefined).assertTrue();
    });

    it('rejects a link without u', 0, () => {
      expect(PairingLink.parse('alma://connect?k=abc&e2e=1') === undefined).assertTrue();
    });

    it('rejects a target that is not http or https', 0, () => {
      expect(PairingLink.parse('alma://connect?u=ftp%3A%2F%2Frelay.example') === undefined).assertTrue();
    });

    it('rejects another scheme', 0, () => {
      expect(PairingLink.parse('https://connect?u=https%3A%2F%2Frelay.example') === undefined).assertTrue();
    });

    it('rejects another route', 0, () => {
      expect(PairingLink.parse('alma://share?u=https%3A%2F%2Frelay.example') === undefined).assertTrue();
    });

    it('rejects malformed percent-encoding instead of throwing', 0, () => {
      // The Android client lets this escape as IllegalArgumentException; here
      // it is the same one failure as everything else.
      expect(PairingLink.parse('alma://connect?u=https%3A%2F%2Frelay%ZZ') === undefined).assertTrue();
    });

    it('rejects garbage', 0, () => {
      expect(PairingLink.parse('not a link') === undefined).assertTrue();
      expect(PairingLink.parse('') === undefined).assertTrue();
    });

    it('prefers the first of a repeated parameter', 0, () => {
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Fa.example&u=https%3A%2F%2Fb.example');
      expect(link?.target).assertEqual('https://a.example');
    });

    it('does not turn plus into space in a value', 0, () => {
      // The desktop generator does not encode '+' as a space, so a code that
      // carries one must survive.
      const link = PairingLink.parse('alma://connect?u=https%3A%2F%2Frelay.example&k=a+b&e2e=1');
      expect(link?.code).assertEqual('a+b');
    });
  });
}
