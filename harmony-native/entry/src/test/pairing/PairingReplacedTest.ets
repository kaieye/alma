import { describe, it, expect } from '@ohos/hypium';
import { PairingReplaced } from '../../main/ets/core/relay/PairingReplaced';
import { Pairing } from '../../main/ets/features/pairing/Pairing';
import { PairingLink } from '../../main/ets/features/pairing/PairingLink';
import { Sha256 } from '../../main/ets/core/relay/Sha256';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

/**
 * Re-pairing supersedes a stale row (Android behaviour, `PARITY.md` §1):
 * the phone only retires an old pairing once the Mac proves the old code was
 * replaced, with HMAC-SHA256(old code, "alma-pairing-replaced" || nonce).
 */
function pairing(id: string, target: string, code: string, name: string | undefined): Pairing {
  const p = new Pairing(id, new PairingLink(target, true, code), 1);
  p.name = name;
  return p;
}

export default function pairingReplacedTest() {
  describe('Sha256.hmac', () => {
    it('matches RFC 4231 test case 2 (key "Jefe", data "what do ya want for nothing?")', 0, () => {
      const mac = Sha256.hmac(Utf8.encode('Jefe'), Utf8.encode('what do ya want for nothing?'));
      // RFC 4231 TC2: 5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843
      expect(Sha256.hex(mac)).assertEqual('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
    });

    it('matches RFC 4231 test case 1 (key of 0x0b, data "Hi There")', 0, () => {
      const key = new Uint8Array(20);
      for (let i = 0; i < key.length; i++) {
        key[i] = 0x0b;
      }
      const mac = Sha256.hmac(key, Utf8.encode('Hi There'));
      expect(Sha256.hex(mac)).assertEqual('b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7');
    });
  });

  describe('PairingReplaced', () => {
    it('produces the same proof as the Android/iOS/desktop implementation', 0, () => {
      // node: createHmac('sha256', 'test-code-123')
      //   .update(Buffer.concat([Buffer.from('alma-pairing-replaced'), Buffer.from([0..15])]))
      //   .digest() -> base64url "4pLnIiyEgQnfpHz3WcUQW2O4lTXjbZFyyhKxU7YB5MA"
      const nonce = new Uint8Array(16);
      for (let i = 0; i < 16; i++) {
        nonce[i] = i;
      }
      expect(PairingReplaced.proofText('test-code-123', nonce)).assertEqual('4pLnIiyEgQnfpHz3WcUQW2O4lTXjbZFyyhKxU7YB5MA');
    });

    it('accepts a matching signed pairing-replaced error and rejects everything else', 0, () => {
      const nonce = new Uint8Array(16);
      for (let i = 0; i < 16; i++) {
        nonce[i] = (i * 7) & 0xff;
      }
      const good = PairingReplaced.proofText('old-code', nonce);
      expect(PairingReplaced.isPairingReplaced('pairing-replaced', good, 'old-code', nonce)).assertTrue();
      // A proof for another code or nonce, or none, is just an error.
      expect(PairingReplaced.isPairingReplaced('pairing-replaced', good, 'new-code', nonce)).assertFalse();
      expect(PairingReplaced.isPairingReplaced('pairing-replaced', good, 'old-code', new Uint8Array(16))).assertFalse();
      expect(PairingReplaced.isPairingReplaced('pairing-replaced', undefined, 'old-code', nonce)).assertFalse();
      expect(PairingReplaced.isPairingReplaced('auth-failed', good, 'old-code', nonce)).assertFalse();
    });
  });

  describe('Pairing.supersedes', () => {
    it('a re-pair of the same computer supersedes the old pairing', 0, () => {
      const old = pairing('OLD', 'https://relay.alma.now', 'old-code', "yetone's Mac");
      const fresh = pairing('NEW', 'https://relay.alma.now', 'new-code', "yetone's Mac");
      expect(fresh.supersedes(old)).assertTrue();
    });

    it('never supersedes another computer, an unnamed pairing, another relay, or the same code', 0, () => {
      const fresh = pairing('NEW', 'https://relay.alma.now', 'new-code', "yetone's Mac");
      expect(fresh.supersedes(pairing('B', 'https://relay.alma.now', 'b-code', 'Studio'))).assertFalse();
      expect(fresh.supersedes(pairing('C', 'https://relay.alma.now', 'c-code', undefined))).assertFalse();
      expect(pairing('N', 'https://relay.alma.now', 'n-code', undefined)
        .supersedes(pairing('C', 'https://relay.alma.now', 'c-code', undefined))).assertFalse();
      expect(fresh.supersedes(pairing('D', 'https://relay.example.com', 'd-code', "yetone's Mac"))).assertFalse();
      expect(fresh.supersedes(pairing('E', 'https://relay.alma.now', 'new-code', "yetone's Mac"))).assertFalse();
      expect(fresh.supersedes(fresh)).assertFalse();
    });
  });
}
