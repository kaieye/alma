import { Sha256 } from './Sha256';
import { Utf8 } from '../markdown/Utf8';
import { RelayCrypto } from './RelayCrypto';

/**
 * The proof a Mac sends when the phone dials a code the Mac has since replaced,
 * and the check the phone runs before retiring the old pairing.
 *
 * Port of `android-native/.../relay/RelayCrypto.kt`'s `pairingReplacedProof` /
 * `isPairingReplaced` and `shared/lib/relayE2E/crypto.ts`'s
 * `pairingReplacedProof`:
 *
 *   proof = HMAC-SHA256(key = old code, data = "alma-pairing-replaced" || nonce)
 *
 * Only the holder of the old code (the Mac) can produce it, so a re-pair never
 * retires a pairing on the relay's word alone. The phone sends a fresh nonce
 * in its `hi`, the Mac answers `{t:"err", message:"pairing-replaced", proof}`.
 */
export class PairingReplaced {
  static readonly MESSAGE: string = 'pairing-replaced';
  /** The failure text both clients show when a code was replaced. */
  static readonly ERROR_TEXT: string = "This computer's pairing code was changed. Pair again.";
  private static readonly LABEL: string = 'alma-pairing-replaced';

  /** The proof the Mac signs for `code` over the phone's nonce. */
  static proof(code: string, nonce: Uint8Array): Uint8Array {
    const key = Utf8.encode(code);
    const data = new Uint8Array(Utf8.encode(PairingReplaced.LABEL).length + nonce.length);
    const label = Utf8.encode(PairingReplaced.LABEL);
    data.set(label);
    data.set(nonce, label.length);
    return Sha256.hmac(key, data);
  }

  /** Base64url proof, the shape it travels in on the wire. */
  static proofText(code: string, nonce: Uint8Array): string {
    return RelayCrypto.base64UrlEncode(PairingReplaced.proof(code, nonce));
  }

  /**
   * Whether a handshake `err` frame proves `code` was replaced on the Mac.
   *
   * `message` is the frame's `message`, `proof` its base64url `proof`, `nonce`
   * the nonce the phone sent in `hi`. A frame without a proof, or with a proof
   * for another code or nonce, is just an error: the pairing is kept.
   */
  static isPairingReplaced(message: string, proof: string | undefined, code: string, nonce: Uint8Array): boolean {
    if (message !== PairingReplaced.MESSAGE || proof === undefined || proof.length === 0) {
      return false;
    }
    const decoded = RelayCrypto.base64UrlDecode(proof);
    if (decoded === undefined) {
      return false;
    }
    return RelayCrypto.timingSafeEqual(decoded, PairingReplaced.proof(code, nonce));
  }
}
