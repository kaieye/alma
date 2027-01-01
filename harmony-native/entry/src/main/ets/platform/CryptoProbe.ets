import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { Logger } from './Logger';
import { RelayCrypto } from '../core/relay/RelayCrypto';

/**
 * One-shot check that the crypto primitives the relay tunnel needs actually
 * work on this device.
 *
 * The host unit-test previewer ships no `libcryptoframework.dylib`, so the
 * crypto tests can only answer on a phone. Adding this check to the app itself
 * makes the answer visible in `hdc hilog` on the device we actually care about,
 * before any tunnel code is written against it.
 *
 * It reports, in one log line per probe, whether P-256 ECDH can derive a raw
 * shared secret (the session keys depend on it), whether the public key can be
 * exported (the handshake sends it), and whether AES-GCM seals a frame.
 * Nothing is sent anywhere and no key material is logged.
 */
export class CryptoProbe {
  static async run(): Promise<void> {
    await CryptoProbe.probeKeyAgreement();
    await CryptoProbe.probePublicKeyExport();
    await CryptoProbe.probeAesGcm();
    await CryptoProbe.probeUncompressedPoint();
  }

  /**
   * The wire format of `epk` is the 65-byte uncompressed point
   * (`0x04 || X || Y`, what WebCrypto `exportKey('raw')` returns), not the DER
   * `getEncoded()` produces. The tunnel cannot hand-shake unless the 65 bytes
   * can be produced, so this is measured rather than assumed.
   */
  private static async probeUncompressedPoint(): Promise<void> {
    try {
      const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
      const pair = await gen.generateKeyPair();
      const der = await pair.pubKey.getEncoded();
      // DER from getEncoded() is X.509 SubjectPublicKeyInfo; for P-256 the
      // uncompressed point (0x04 || X || Y) is its last 65 bytes. If that
      // holds, the wire format needs no ECCKeyUtil round-trip at all.
      const point = der.data.subarray(der.data.length - 65);
      Logger.info(`[crypto] DER tail is a 65-byte point: ${point.length === 65 && point[0] === 0x04}`);
      // Print the raw point (base64url) so a desktop-side check can import it
      // with WebCrypto and confirm the handshake format matches. Public key
      // material is not secret; the connect code never appears here.
      const b64 = CryptoProbe.b64url(point);
      Logger.info(`[crypto] epk(b64url)=${b64}`);
    } catch (e) {
      Logger.warn(`[crypto] uncompressed point export unavailable: ${JSON.stringify(e)}`);
    }
  }

  private static async probeKeyAgreement(): Promise<void> {
    try {
      const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
      const a = await gen.generateKeyPair();
      const b = await gen.generateKeyPair();
      const agreement = cryptoFramework.createKeyAgreement('ECC256');
      const secret = await agreement.generateSecret(a.priKey, b.pubKey);
      Logger.info(`[crypto] ECDH P-256 shared secret bytes: ${secret.data.length}`);
    } catch (e) {
      Logger.warn(`[crypto] ECDH P-256 unavailable: ${JSON.stringify(e)}`);
    }
  }

  private static async probePublicKeyExport(): Promise<void> {
    try {
      const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
      const pair = await gen.generateKeyPair();
      // The handshake sends the 65-byte uncompressed point; getEncoded() wraps
      // it in a 91-byte X.509 DER (see probeUncompressedPoint).
      const der = await pair.pubKey.getEncoded();
      Logger.info(`[crypto] ECDH public key DER bytes: ${der.data.length}`);
    } catch (e) {
      Logger.warn(`[crypto] public key export unavailable: ${JSON.stringify(e)}`);
    }
  }

  /** base64url, unpadded — the encoding the handshake's `epk` field uses. */
  private static b64url(bytes: Uint8Array): string {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    let out = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0 = bytes[i];
      const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += chars.charAt(b0 >> 2);
      out += chars.charAt(((b0 & 3) << 4) | (b1 >> 4));
      if (i + 1 < bytes.length) {
        out += chars.charAt(((b1 & 15) << 2) | (b2 >> 6));
      }
      if (i + 2 < bytes.length) {
        out += chars.charAt(b2 & 63);
      }
    }
    return out;
  }

  private static async probeAesGcm(): Promise<void> {
    try {
      const keyGen = cryptoFramework.createSymKeyGenerator('AES256');
      const key = await keyGen.generateSymKey();
      const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      // GCM is not IV-only here: the framework wants an explicit GcmParamsSpec
      // with the IV, any AAD, and room for the tag it returns.
      const spec: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: new Uint8Array(12) },
        aad: { data: new Uint8Array(0) },
        authTag: { data: new Uint8Array(16) }
      };
      await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, spec);
      const sealed = await cipher.doFinal({ data: new Uint8Array([1, 2, 3, 4]) });
      // The tag comes back on the spec (authTag.data), not appended to the
      // ciphertext; report both so the tunnel's framing knows the layout.
      Logger.info(`[crypto] AES-256-GCM doFinal bytes: ${sealed.data.length} (plain 4), spec.authTag len: ${spec.authTag.data.length}`);
      // Determine the exact layout: does doFinal return ciphertext||tag, and can
      // a decrypt round-trip with the same bytes?
      const opener = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      const spec2: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: new Uint8Array(12) },
        aad: { data: new Uint8Array(0) },
        authTag: { data: new Uint8Array(16) }
      };
      await opener.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, spec2);
      try {
        // Try the shape AeadStream.open uses: ciphertext (without the tag)
        // plus the tag on the spec.
        const ct = sealed.data.subarray(0, sealed.data.length - 16);
        const tag = sealed.data.subarray(sealed.data.length - 16);
        const spec3: cryptoFramework.GcmParamsSpec = {
          algName: 'GcmParamsSpec',
          iv: { data: new Uint8Array(12) },
          aad: { data: new Uint8Array(0) },
          authTag: { data: tag }
        };
        const opener3 = cryptoFramework.createCipher('AES256|GCM|NoPadding');
        await opener3.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, spec3);
        const opened = await opener3.doFinal({ data: ct });
        Logger.info(`[crypto] AES-GCM split decrypt bytes: ${opened.data.length}, first=${opened.data[0]}`);
      } catch (e) {
        Logger.info(`[crypto] AES-GCM split decrypt failed: ${JSON.stringify(e)}`);
      }
    } catch (e) {
      Logger.warn(`[crypto] AES-256-GCM unavailable: ${JSON.stringify(e)}`);
    }
  }
}
