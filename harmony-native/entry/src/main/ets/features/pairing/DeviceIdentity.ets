import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { Logger } from '../../platform/Logger';
import { Utf8 } from '../../core/markdown/Utf8';
import { RelayCrypto } from '../../core/relay/RelayCrypto';

/**
 * The phone's own id for one paired Mac, sent as `x-alma-device` on every REST
 * request and every WebSocket.
 *
 * Port of `ios-native/Alma/Pairing/PairingLink.swift`'s `DeviceIdentity`. The
 * id is per Mac (a no two Macs can match this phone up) and lives in the
 * platform keystore, so a reinstall keeps it and the Mac lists this phone once.
 * When a Mac removes this phone it answers `403 {"error":"device_revoked"}` and
 * the phone forgets the pairing *and* the id, so scanning that Mac's code again
 * pairs as a new phone instead of staying refused.
 *
 * Android's `DeviceIdentity` defines the same key and header but never sends
 * it (`android-native/.../networking/Backend.kt` adds no header), so a revoked
 * phone there retries forever. `PARITY.md` §"Divergence that changes behaviour"
 * picks iOS's behaviour for HarmonyOS.
 *
 * The keystore plumbing can only be exercised on a device (like `SecretStore`'s
 * connect code): the host previewer ships no `asset` module. The key-name
 * derivation is pure and is unit tested.
 */
export class DeviceIdentity {
  static readonly HEADER: string = 'x-alma-device';
  /** The keystore alias prefix; key = `deviceId.<sha256("target|code")[:24]>`. */
  private static readonly ALIAS_PREFIX: string = 'deviceId.';

  /**
   * The keystore alias for one link: `deviceId.` + first 24 hex chars of
   * SHA-256 over `"<target>|<code>"`, byte-identical to the iOS and Android
   * `DeviceIdentity.key`.
   */
  static keyName(target: string, code: string): string {
    const digest = DeviceIdentity.sha256Hex(Utf8.encode(`${target}|${code}`));
    return `${DeviceIdentity.ALIAS_PREFIX}${digest.substring(0, 24)}`;
  }

  /**
   * Pure JS SHA-256 (hex), matching the platform digest.
   *
   * Written out rather than calling `cryptoFramework`: the host previewer has
   * no crypto module, and the key name is part of the contract the other
   * clients share, so it has to be testable without a phone. The iOS/Android
   * implementations hash the same UTF-8 bytes with the platform SHA-256.
   */
  static sha256Hex(bytes: Uint8Array): string {
    const k: number[] = [
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ];
    const h: number[] = [
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ];
    const l: number = bytes.length;
    // Pad: 0x80, zeros, 64-bit big-endian length in bits.
    const padded: number[] = [];
    for (let i = 0; i < l; i++) {
      padded.push(bytes[i]);
    }
    padded.push(0x80);
    while (padded.length % 64 !== 56) {
      padded.push(0);
    }
    const bits: number = l * 8;
    // JS numbers lose precision past 2^53, but the high 32 bits of a byte length
    // only matter above 2^31 bytes; compute the 64-bit length from two halves.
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
        const s0 = (DeviceIdentity.rotr(w[i - 15], 7) ^ DeviceIdentity.rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3)) >>> 0;
        const s1 = (DeviceIdentity.rotr(w[i - 2], 17) ^ DeviceIdentity.rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10)) >>> 0;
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
        const S1 = (DeviceIdentity.rotr(e, 6) ^ DeviceIdentity.rotr(e, 11) ^ DeviceIdentity.rotr(e, 25)) >>> 0;
        const ch = ((e & f) ^ (~e & g)) >>> 0;
        const t1 = (hh + S1 + ch + k[i] + w[i]) >>> 0;
        const S0 = (DeviceIdentity.rotr(a, 2) ^ DeviceIdentity.rotr(a, 13) ^ DeviceIdentity.rotr(a, 22)) >>> 0;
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
    let out = '';
    for (let i = 0; i < 8; i++) {
      out += DeviceIdentity.hex8(h[i]);
    }
    return out;
  }

  private static rotr(x: number, n: number): number {
    return ((x >>> n) | (x << (32 - n))) >>> 0;
  }

  private static hex8(v: number): string {
    const s = (v >>> 0).toString(16);
    return s.length >= 8 ? s : '00000000'.substring(s.length) + s;
  }

  /** A fresh lower-case UUID, as iOS's `UUID.uuidString.lowercased()`. */
  static freshId(): string {
    const hex = '0123456789abcdef';
    let out = '';
    for (let i = 0; i < 36; i++) {
      if (i === 8 || i === 13 || i === 18 || i === 23) {
        out += '-';
      } else if (i === 14) {
        out += '4';
      } else if (i === 19) {
        out += hex.charAt((Math.floor(Math.random() * 4) + 8) % 16);
      } else {
        out += hex.charAt(Math.floor(Math.random() * 16));
      }
    }
    return out;
  }

  /**
   * The stable id for one link: read the keystore, else mint a fresh one and
   * store it. A keystore failure still returns a usable id for this session
   * (it only cannot survive a reinstall).
   */
  static async id(target: string, code: string): Promise<string> {
    const alias = DeviceIdentity.keyName(target, code);
    const existing = await DeviceIdentity.read(alias);
    if (existing !== undefined && existing.length > 0) {
      return existing;
    }
    const fresh = DeviceIdentity.freshId();
    await DeviceIdentity.write(alias, fresh);
    return fresh;
  }

  /** Drop this Mac's id: scanning its code again pairs as a new phone. */
  static async forget(target: string, code: string): Promise<void> {
    const alias = DeviceIdentity.keyName(target, code);
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, DeviceIdentity.bytes(alias));
      await asset.remove(query);
    } catch (e) {
      // Already gone.
    }
  }

  private static async read(alias: string): Promise<string | undefined> {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, DeviceIdentity.bytes(alias));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const found = await asset.query(query);
      if (found.length === 0) {
        return undefined;
      }
      const secret = found[0].get(asset.Tag.SECRET);
      if (secret === undefined) {
        return undefined;
      }
      return new util.TextDecoder().decodeToString(secret as Uint8Array);
    } catch (e) {
      return undefined;
    }
  }

  private static async write(alias: string, value: string): Promise<void> {
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, DeviceIdentity.bytes(alias));
      await asset.remove(query);
    } catch (e) {
      // Nothing stored yet.
    }
    const entry: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    entry.set(asset.Tag.ALIAS, DeviceIdentity.bytes(alias));
    entry.set(asset.Tag.SECRET, DeviceIdentity.bytes(value));
    entry.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(entry);
    } catch (e) {
      Logger.warn('could not store the device identity');
    }
  }

  private static bytes(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text);
  }
}

/**
 * What `AlmaApi` and `ThreadSocket` ask for on each request: the `x-alma-device`
 * header value and the callback to run when the host says this phone was
 * removed (`403 {"error":"device_revoked"}`).
 *
 * Optional throughout, so a caller that never paired (the host tests) needs no
 * identity.
 */
export class DeviceHeaders {
  readonly deviceId: string;
  readonly onRevoked: (() => void) | undefined;

  constructor(deviceId: string, onRevoked?: () => void) {
    this.deviceId = deviceId;
    this.onRevoked = onRevoked;
  }

  /** Adds `x-alma-device` to a request's headers. */
  apply(headers: Map<string, string>): void {
    headers.set(DeviceIdentity.HEADER, this.deviceId);
  }

  /**
   * True when a response says this phone was removed by the Mac: HTTP 403 with
   * `{"error":"device_revoked"}` (the same test iOS's `BackendIdentity.inspect`
   * makes). Pure so it is testable without a host.
   */
  static isRevoked(status: number, body: string): boolean {
    if (status !== 403) {
      return false;
    }
    try {
      const parsed = JSON.parse(body) as Record<string, Object>;
      return parsed['error'] === 'device_revoked';
    } catch (e) {
      return false;
    }
  }
}
