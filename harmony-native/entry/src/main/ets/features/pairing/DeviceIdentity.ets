import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { Logger } from '../../platform/Logger';
import { Sha256 } from '../../core/relay/Sha256';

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
    const digest = Sha256.hexOf(`${target}|${code}`);
    return `${DeviceIdentity.ALIAS_PREFIX}${digest.substring(0, 24)}`;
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
