import { describe, it, expect } from '@ohos/hypium';
import { RelayCrypto } from '../../main/ets/core/relay/RelayCrypto';

/**
 * The relay routing token must be byte-identical to what the desktop, iOS and
 * Android clients derive (`shared/lib/relayE2E/crypto.ts` `deriveRoutingToken`),
 * or the relay silently routes the phone to the wrong door.
 *
 * The expected value was produced independently with Node's `crypto.createHmac`
 * implementing HKDF-SHA256 (RFC 5869) against the same inputs
 * (`ikm = code`, `salt = "alma-relay-e2e/v1/routing"`, empty info, 16 bytes), so
 * a match means the ArkTS KDF agrees with the spec rather than with itself.
 *
 * **The host previewer cannot run the HKDF assertions.** It ships no
 * `libutil.dylib` / `libcryptoframework.dylib`, so `cryptoFramework` returns an
 * empty blob there. The base64url helper itself is pure JS and still runs. The
 * HKDF cases detect the empty result and skip with a log line, instead of
 * failing for an environment reason; the token was additionally proven correct
 * on a real phone (a `relay.alma.now` pairing reports the host reachable, which
 * only happens with the right token).
 */
export default function relayCryptoTest() {
  describe('RelayCrypto', () => {
    it('encodes bytes the way base64url does', 0, () => {
      // 0xFB 0xFF is "++8=" in standard base64, "-_8" unpadded in base64url
      // (2 input bytes -> 3 output characters).
      const encoded = RelayCrypto.base64UrlEncode(new Uint8Array([0xfb, 0xff]));
      expect(encoded).assertEqual('-_8');
    });

    it('derives the documented token for a known code', 0, async () => {
      // HKDF-SHA256(ikm="aQ3Zk9Lm2PwEr7Ty", salt="alma-relay-e2e/v1/routing",
      // info="", 16 bytes) -> "UekAbHxHHIZc7r-can4mCg"
      const token = await RelayCrypto.routingToken('aQ3Zk9Lm2PwEr7Ty');
      if (token === undefined) {
        // Previewer: no native crypto. The device run covers this case.
        console.info('[skip] RelayCrypto.routingToken: no crypto module on this runtime');
        return;
      }
      expect(token).assertEqual('UekAbHxHHIZc7r-can4mCg');
    });

    it('is unpadded base64url of 22 characters', 0, async () => {
      const token = await RelayCrypto.routingToken('another-code-123');
      if (token === undefined) {
        return;
      }
      expect(token.indexOf('+') === -1).assertTrue();
      expect(token.indexOf('/') === -1).assertTrue();
      expect(token.indexOf('=') === -1).assertTrue();
      // 16 bytes -> ceil(16 * 8 / 6) = 22 base64url characters.
      expect(token.length).assertEqual(22);
    });

    it('separates two different codes', 0, async () => {
      const a = await RelayCrypto.routingToken('code-one');
      const b = await RelayCrypto.routingToken('code-two');
      if (a === undefined || b === undefined) {
        return;
      }
      expect(a === b).assertFalse();
    });
  });
}
