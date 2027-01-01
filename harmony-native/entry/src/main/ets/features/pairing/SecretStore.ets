import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { Logger } from '../../platform/Logger';

/**
 * The pairing's connect code, kept in the platform keystore.
 *
 * The code is the pairing's secret: it authenticates the E2E handshake (the
 * HKDF salt) and derives the relay routing token. It must never sit in
 * preferences with the non-secret pairing rows, which is why the other clients
 * keep it in the Keychain / Keystore.
 *
 * HarmonyOS's equivalent is `@ohos.security.asset` (Asset Store Kit): the
 * value is encrypted and tied to this device, with `DEVICE_FIRST_UNLOCKED`
 * accessibility so the app can read it after a reboot once the user has
 * unlocked the phone at least once.
 *
 * Alias: `connectCode.<pairingId>`, the same name both existing clients use.
 */
export class SecretStore {
  private static readonly ALIAS_PREFIX: string = 'connectCode.';
  private static readonly SCREEN_UNLOCK_PREFIX: string = 'screen-unlock.';

  /** Stores (or replaces) the code for one pairing. */
  static async put(pairingId: string, code: string): Promise<void> {
    if (code.length === 0) {
      return;
    }
    const alias = SecretStore.alias(pairingId);
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
      await asset.remove(query);
    } catch (e) {
      // Nothing stored yet; adding below is the normal path.
    }
    const secret: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    secret.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
    secret.set(asset.Tag.SECRET, SecretStore.bytes(code));
    secret.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(secret);
    } catch (e) {
      Logger.warn('could not store the connect code');
    }
  }

  /** Reads the code for one pairing, or undefined when it is not there. */
  static async get(pairingId: string): Promise<string | undefined> {
    const alias = SecretStore.alias(pairingId);
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const found = await asset.query(query);
      if (found.length === 0) {
        return undefined;
      }
      const entry = found[0];
      const secret = entry.get(asset.Tag.SECRET);
      if (secret === undefined) {
        return undefined;
      }
      return SecretStore.text(secret as Uint8Array);
    } catch (e) {
      // Not found (the usual case before pairing) or the keystore is locked.
      return undefined;
    }
  }

  static async remove(pairingId: string): Promise<void> {
    const alias = SecretStore.alias(pairingId);
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
      await asset.remove(query);
    } catch (e) {
      // Already gone.
    }
  }

  /** Stores a computer password only after the user asks to remember it. */
  static async putScreenUnlockPassword(pairingId: string, password: string): Promise<void> {
    if (pairingId.length === 0 || password.length === 0) return;
    const alias = `${SecretStore.SCREEN_UNLOCK_PREFIX}${pairingId}`;
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
      await asset.remove(query);
    } catch (e) {
      // No saved password yet.
    }
    const secret: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    secret.set(asset.Tag.ALIAS, SecretStore.bytes(alias));
    secret.set(asset.Tag.SECRET, SecretStore.bytes(password));
    secret.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(secret);
    } catch (e) {
      Logger.warn('could not store the screen unlock password');
    }
  }

  /** Reads the password for a paired computer, if one was remembered. */
  static async screenUnlockPassword(pairingId: string): Promise<string | undefined> {
    if (pairingId.length === 0) return undefined;
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, SecretStore.bytes(`${SecretStore.SCREEN_UNLOCK_PREFIX}${pairingId}`));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const found = await asset.query(query);
      if (found.length === 0) return undefined;
      const secret = found[0].get(asset.Tag.SECRET);
      return secret === undefined ? undefined : SecretStore.text(secret as Uint8Array);
    } catch (e) {
      return undefined;
    }
  }

  /** Removes a computer password when the user opts out or forgets the host. */
  static async removeScreenUnlockPassword(pairingId: string): Promise<void> {
    if (pairingId.length === 0) return;
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, SecretStore.bytes(`${SecretStore.SCREEN_UNLOCK_PREFIX}${pairingId}`));
    try {
      await asset.remove(query);
    } catch (e) {
      // Already gone.
    }
  }

  private static alias(pairingId: string): string {
    return `${SecretStore.ALIAS_PREFIX}${pairingId}`;
  }

  private static bytes(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text);
  }

  private static text(bytes: Uint8Array): string {
    return new util.TextDecoder().decodeToString(bytes);
  }
}
