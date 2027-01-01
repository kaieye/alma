import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { RelayCrypto } from './RelayCrypto';

/**
 * One direction of AEAD traffic, and the replay window that guards the other.
 *
 * Port of `shared/lib/relayE2E/crypto.ts` `AeadStream` + `ReplayWindow`.
 *
 * Frame layout on the wire: `nonce(12) || ciphertext || tag(16)`. The nonce is
 * `4 zero bytes || BE u64 counter`, so a frame is self-describing and a replay
 * is recognisable without the key. A frame whose counter was already accepted
 * (or is older than the window) is dropped, not failed — handing the relay a
 * kill switch by failing the session would be worse than dropping one frame.
 */
export class AeadStream {
  static readonly FRAME_MIN: number = 12 + 16;
  static readonly REPLAY_WINDOW: number = 1024;

  private readonly keyBytes: Uint8Array;
  private counter: number = 0;
  private readonly next = new Counter(0);
  private readonly seen: Uint32Array = new Uint32Array(AeadStream.REPLAY_WINDOW / 32);

  constructor(keyBytes: Uint8Array) {
    this.keyBytes = keyBytes;
  }

  /**
   * Seal one frame: nonce || ciphertext || tag. Callers must send in order.
   *
   * The framework's GCM `doFinal` returns ciphertext || tag (measured on a
   * device: 4 plaintext bytes came back as 20), which is exactly the wire
   * layout after the nonce. `open` splits the tag back out because this
   * framework's decrypt wants it on the `GcmParamsSpec.authTag`, not appended.
   */
  async seal(plaintext: Uint8Array): Promise<Uint8Array | undefined> {
    const nonce = AeadStream.nonceFromCounter(this.counter);
    this.counter += 1;

    const cipher = await AeadStream.cipherFor(this.keyBytes, nonce, cryptoFramework.CryptoMode.ENCRYPT_MODE);
    if (cipher === undefined) {
      return undefined;
    }
    try {
      const sealed = await cipher.doFinal({ data: plaintext });
      if (sealed.data.length < 16) {
        return undefined;
      }
      return RelayCrypto.concat(nonce, sealed.data);
    } catch (e) {
      return undefined;
    }
  }

  /**
   * Decrypt one frame, or undefined for a replay (already accepted, or older
   * than the window). A replay is dropped, not treated as a failure.
   */
  async open(frame: Uint8Array): Promise<Uint8Array | undefined> {
    if (frame.length < AeadStream.FRAME_MIN) {
      return undefined;
    }
    const counter = AeadStream.frameCounter(frame);
    if (!this.fresh(counter)) {
      return undefined;
    }
    const nonce = frame.subarray(0, 12);
    // The tag is the last 16 bytes; the framework wants it on the spec.
    const tag = frame.subarray(frame.length - 16);
    const ciphertext = frame.subarray(12, frame.length - 16);

    const cipher = await AeadStream.cipherFor(this.keyBytes, nonce, cryptoFramework.CryptoMode.DECRYPT_MODE, tag);
    if (cipher === undefined) {
      return undefined;
    }
    try {
      const opened = await cipher.doFinal({ data: ciphertext });
      // Re-check: a concurrent open of the same frame may have finished.
      if (!this.fresh(counter)) {
        return undefined;
      }
      this.accept(counter);
      return opened.data;
    } catch (e) {
      return undefined;
    }
  }

  /** The counter in a sealed frame's nonce (bytes 4-11, big-endian). */
  static frameCounter(frame: Uint8Array): number {
    let c = 0;
    for (let i = 4; i < 12; i++) {
      c = c * 256 + frame[i];
    }
    return c;
  }

  private static nonceFromCounter(counter: number): Uint8Array {
    const nonce = new Uint8Array(12);
    // Bytes 0-3 stay zero; the counter fills 4-11 big-endian.
    let c = counter;
    for (let i = 11; i >= 4; i--) {
      nonce[i] = c & 0xff;
      c = Math.floor(c / 256);
    }
    return nonce;
  }

  /**
   * A cipher ready to `doFinal`. On decrypt the tag goes into the GCM spec's
   * `authTag`; there is no `setAuthTag` on this framework's Cipher.
   */
  private static async cipherFor(keyBytes: Uint8Array, nonce: Uint8Array,
    mode: cryptoFramework.CryptoMode, authTag?: Uint8Array): Promise<cryptoFramework.Cipher | undefined> {
    try {
      const keyGen = cryptoFramework.createSymKeyGenerator('AES256');
      const key = await keyGen.convertKey({ data: keyBytes });
      const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      const spec: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: nonce },
        aad: { data: new Uint8Array(0) },
        authTag: { data: authTag ?? new Uint8Array(16) }
      };
      await cipher.init(mode, key, spec);
      return cipher;
    } catch (e) {
      return undefined;
    }
  }

  /** True when this counter was never accepted and is inside the window. */
  private fresh(c: number): boolean {
    if (c >= this.next.value) {
      return true;
    }
    if (this.next.value - c > AeadStream.REPLAY_WINDOW) {
      return false;
    }
    const i = c % AeadStream.REPLAY_WINDOW;
    return (this.seen[i >>> 5] & (1 << (i & 31))) === 0;
  }

  /** Record an accepted counter (it passed `fresh` and authenticated). */
  private accept(c: number): void {
    if (c >= this.next.value) {
      const skipped = c - this.next.value;
      if (skipped >= AeadStream.REPLAY_WINDOW) {
        this.seen.fill(0);
      } else {
        let i = this.next.value % AeadStream.REPLAY_WINDOW;
        for (let n = skipped; n > 0; n--) {
          this.seen[i >>> 5] &= ~(1 << (i & 31));
          i = (i + 1) % AeadStream.REPLAY_WINDOW;
        }
      }
      this.next.value = c + 1;
    }
    const i = c % AeadStream.REPLAY_WINDOW;
    this.seen[i >>> 5] |= 1 << (i & 31);
  }
}

/** A mutable counter, since closures cannot hold a primitive by reference. */
class Counter {
  value: number;

  constructor(value: number) {
    this.value = value;
  }
}
