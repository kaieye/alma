import { Utf8 } from '../markdown/Utf8';

/**
 * Pure-JS SHA-256 and HMAC-SHA256.
 *
 * The host unit-test previewer ships no `cryptoFramework`, so anything built on
 * it can only be verified on a phone. The values here are part of contracts
 * shared with the desktop and the other clients (the `deviceId.` key alias and
 * the `pairing-replaced` proof), so they are unit-tested against digests
 * computed independently.
 */
export class Sha256 {
  private static K: number[] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
  ];

  /** SHA-256 digest of raw bytes. */
  static digest(bytes: Uint8Array): Uint8Array {
    const h: number[] = [
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ];
    const l: number = bytes.length;
    const padded: number[] = [];
    for (let i = 0; i < l; i++) {
      padded.push(bytes[i]);
    }
    padded.push(0x80);
    while (padded.length % 64 !== 56) {
      padded.push(0);
    }
    const bits: number = l * 8;
    const hi: number = Math.floor(bits / 0x100000000);
    const lo: number = bits >>> 0;
    padded.push((hi >>> 24) & 0xff, (hi >>> 16) & 0xff, (hi >>> 8) & 0xff, hi & 0xff);
    padded.push((lo >>> 24) & 0xff, (lo >>> 16) & 0xff, (lo >>> 8) & 0xff, lo & 0xff);

    for (let chunk = 0; chunk < padded.length; chunk += 64) {
      const w: number[] = [];
      for (let i = 0; i < 16; i++) {
        const j = chunk + i * 4;
        w.push(((padded[j] << 24) | (padded[j + 1] << 16) | (padded[j + 2] << 8) | padded[j + 3]) >>> 0);
      }
      for (let i = 16; i < 64; i++) {
        const s0 = (Sha256.rotr(w[i - 15], 7) ^ Sha256.rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3)) >>> 0;
        const s1 = (Sha256.rotr(w[i - 2], 17) ^ Sha256.rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10)) >>> 0;
        w.push((w[i - 16] + s0 + w[i - 7] + s1) >>> 0);
      }
      let a = h[0];
      let b = h[1];
      let c = h[2];
      let d = h[3];
      let e = h[4];
      let f = h[5];
      let g = h[6];
      let hh = h[7];
      for (let i = 0; i < 64; i++) {
        const S1 = (Sha256.rotr(e, 6) ^ Sha256.rotr(e, 11) ^ Sha256.rotr(e, 25)) >>> 0;
        const ch = ((e & f) ^ (~e & g)) >>> 0;
        const t1 = (hh + S1 + ch + Sha256.K[i] + w[i]) >>> 0;
        const S0 = (Sha256.rotr(a, 2) ^ Sha256.rotr(a, 13) ^ Sha256.rotr(a, 22)) >>> 0;
        const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
        const t2 = (S0 + maj) >>> 0;
        hh = g;
        g = f;
        f = e;
        e = (d + t1) >>> 0;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) >>> 0;
      }
      h[0] = (h[0] + a) >>> 0;
      h[1] = (h[1] + b) >>> 0;
      h[2] = (h[2] + c) >>> 0;
      h[3] = (h[3] + d) >>> 0;
      h[4] = (h[4] + e) >>> 0;
      h[5] = (h[5] + f) >>> 0;
      h[6] = (h[6] + g) >>> 0;
      h[7] = (h[7] + hh) >>> 0;
    }
    const out = new Uint8Array(32);
    for (let i = 0; i < 8; i++) {
      out[i * 4] = (h[i] >>> 24) & 0xff;
      out[i * 4 + 1] = (h[i] >>> 16) & 0xff;
      out[i * 4 + 2] = (h[i] >>> 8) & 0xff;
      out[i * 4 + 3] = h[i] & 0xff;
    }
    return out;
  }

  /** Lower-case hex digest. */
  static hex(bytes: Uint8Array): string {
    let out = '';
    for (let i = 0; i < bytes.length; i++) {
      const s = bytes[i].toString(16);
      out += s.length === 1 ? `0${s}` : s;
    }
    return out;
  }

  /** SHA-256 of a UTF-8 string, as hex. */
  static hexOf(text: string): string {
    return Sha256.hex(Sha256.digest(Utf8.encode(text)));
  }

  /**
   * HMAC-SHA256(key, data) = H((key ^ opad) || H((key ^ ipad) || data)).
   * A key longer than the block is hashed first, as RFC 2104 requires.
   */
  static hmac(key: Uint8Array, data: Uint8Array): Uint8Array {
    let k = key;
    if (k.length > 64) {
      k = Sha256.digest(k);
    }
    const block = new Uint8Array(64);
    block.set(k);
    const inner = new Uint8Array(64 + data.length);
    const outer = new Uint8Array(64 + 32);
    for (let i = 0; i < 64; i++) {
      inner[i] = block[i] ^ 0x36;
      outer[i] = block[i] ^ 0x5c;
    }
    inner.set(data, 64);
    const innerDigest = Sha256.digest(inner);
    outer.set(innerDigest, 64);
    return Sha256.digest(outer);
  }

  private static rotr(x: number, n: number): number {
    return ((x >>> n) | (x << (32 - n))) >>> 0;
  }
}
