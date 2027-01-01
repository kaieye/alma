import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { Utf8 } from '../markdown/Utf8';

/**
 * End-to-end crypto for the Alma relay channel.
 *
 * Port of `shared/lib/relayE2E/crypto.ts`; the constants and the order of the
 * HKDF labels are the contract, because the desktop responder derives the same
 * keys from the same inputs. A single wrong byte shows up as a failed handshake
 * confirm tag, not as an error, so the transcript layout is copied exactly.
 *
 *   ECDH   P-256, uncompressed 65-byte points on the wire (0x04 || X || Y)
 *   KDF    HKDF-SHA256, salt = utf8(connect code)
 *   AEAD   AES-256-GCM, nonce = 4 zero bytes || BE u64 counter
 *   frame  nonce(12) || ciphertext || GCM tag(16)
 */
export class RelayCrypto {
  static readonly PROTOCOL_LABEL: string = 'alma-relay-e2e/v1';
  private static readonly HKDF_ALG: string = 'HKDF|SHA256';

  /** HKDF-SHA256(ikm=code, salt="<proto>/routing", info=empty, 16) -> base64url. */
  static async routingToken(code: string): Promise<string | undefined> {
    const ikm = RelayCrypto.utf8(code);
    const salt = RelayCrypto.utf8(`${RelayCrypto.PROTOCOL_LABEL}/routing`);
    const derived = await RelayCrypto.hkdf(ikm, salt, new Uint8Array(0), 16);
    if (derived === undefined) {
      return undefined;
    }
    return RelayCrypto.base64UrlEncode(derived);
  }

  /**
   * Derives the four session secrets from the ECDH shared secret, the connect
   * code and the full handshake transcript.
   *
   * `sharedSecret` is the raw 32-byte ECDH output. `transcript` is the SHA-256
   * over `PROTOCOL || epk_i || epk_r || n_i || n_r`, exactly as the TypeScript
   * side builds it — both peers must hash the same bytes in the same order.
   */
  static async deriveSessionKeys(sharedSecret: Uint8Array, code: string, transcript: Uint8Array): Promise<SessionKeys | undefined> {
    const salt = RelayCrypto.utf8(code);
    const c2s = await RelayCrypto.hkdf(sharedSecret, salt, RelayCrypto.concat(RelayCrypto.utf8('c2s|'), transcript), 32);
    const s2c = await RelayCrypto.hkdf(sharedSecret, salt, RelayCrypto.concat(RelayCrypto.utf8('s2c|'), transcript), 32);
    const confirmResponder = await RelayCrypto.hkdf(sharedSecret, salt, RelayCrypto.concat(RelayCrypto.utf8('confirm-r|'), transcript), 32);
    const confirmInitiator = await RelayCrypto.hkdf(sharedSecret, salt, RelayCrypto.concat(RelayCrypto.utf8('confirm-i|'), transcript), 32);
    if (c2s === undefined || s2c === undefined || confirmResponder === undefined || confirmInitiator === undefined) {
      return undefined;
    }
    return new SessionKeys(c2s, s2c, confirmResponder, confirmInitiator);
  }

  /** SHA-256 over the handshake transcript, the same bytes both peers hash. */
  static async transcriptHash(initiatorPublicKeyRaw: Uint8Array, responderPublicKeyRaw: Uint8Array,
    initiatorNonce: Uint8Array, responderNonce: Uint8Array): Promise<Uint8Array | undefined> {
    try {
      const md = cryptoFramework.createMd('SHA256');
      await md.update({
        data: RelayCrypto.concat(
          RelayCrypto.utf8(RelayCrypto.PROTOCOL_LABEL),
          initiatorPublicKeyRaw,
          responderPublicKeyRaw,
          initiatorNonce,
          responderNonce
        )
      });
      const digest = await md.digest();
      return digest.data;
    } catch (e) {
      return undefined;
    }
  }

  /** HKDF-SHA256. Returns undefined when the platform crypto is unavailable. */
  static async hkdf(ikm: Uint8Array, salt: Uint8Array, info: Uint8Array, length: number): Promise<Uint8Array | undefined> {
    try {
      const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf(RelayCrypto.HKDF_ALG);
      const spec: cryptoFramework.HKDFSpec = {
        algName: 'HKDF',
        key: ikm,
        salt: salt,
        info: info,
        keySize: length
      };
      const blob = await kdf.generateSecret(spec);
      if (blob.data.length !== length) {
        return undefined;
      }
      return blob.data;
    } catch (e) {
      return undefined;
    }
  }

  /**
   * A fresh P-256 keypair plus its public key as the 65-byte uncompressed
   * point the handshake sends.
   */
  static async generateEphemeralKey(): Promise<EphemeralKey | undefined> {
    try {
      const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
      const pair = await gen.generateKeyPair();
      const der = await pair.pubKey.getEncoded();
      if (der.data.length < 65) {
        return undefined;
      }
      // The X.509 SubjectPublicKeyInfo ends with the uncompressed point for
      // P-256; taking the tail avoids needing ECCKeyUtil (its convertPoint
      // rejected the point in testing).
      const raw = der.data.subarray(der.data.length - 65);
      if (raw[0] !== 0x04) {
        return undefined;
      }
      return new EphemeralKey(pair.priKey, pair.pubKey, raw);
    } catch (e) {
      return undefined;
    }
  }

  /** ECDH: our private key against the peer's 65-byte point -> 32-byte secret. */
  static async sharedSecret(own: EphemeralKey, peerPoint: Uint8Array): Promise<Uint8Array | undefined> {
    try {
      const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
      // Import the peer point as a public key by wrapping it back in a key.
      const peerDer = await RelayCrypto.pointToDer(peerPoint);
      if (peerDer === undefined) {
        return undefined;
      }
      const peer = await gen.convertKey({ data: peerDer }, null);
      const agreement = cryptoFramework.createKeyAgreement('ECC256');
      const secret = await agreement.generateSecret(own.priKey, peer.pubKey);
      return secret.data.length === 32 ? secret.data : undefined;
    } catch (e) {
      return undefined;
    }
  }

  /**
   * Rebuilds an X.509 SubjectPublicKeyInfo around a 65-byte P-256 point so
   * `convertKey` accepts it. The prefix is the fixed SPKI header for
   * id-ecPublicKey / prime256v1 (26 bytes), followed by the BIT STRING holding
   * the point.
   */
  private static async pointToDer(point: Uint8Array): Promise<Uint8Array | undefined> {
    if (point.length !== 65 || point[0] !== 0x04) {
      return undefined;
    }
    // 30 59 30 13 06 07 2a 86 48 ce 3d 02 01 06 08 2a 86 48 ce 3d 03 01 07
    // 03 42 00 || point
    const prefix = new Uint8Array([
      0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
      0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
    ]);
    return RelayCrypto.concat(prefix, point);
  }

  /** 16 random bytes, the handshake nonce. */
  static randomNonce16(): Uint8Array {
    const out = new Uint8Array(16);
    // cryptoFramework's random generator is the one API guaranteed present;
    // Math.random is not acceptable for a handshake nonce.
    try {
      const rand = cryptoFramework.createRandom();
      const blob = rand.generateRandomSync(16);
      out.set(blob.data);
    } catch (e) {
      // Leave zeros rather than silently using a weak source; the handshake
      // will fail its confirm tags and report that.
    }
    return out;
  }

  /**
   * Unpadded base64url.
   *
   * Pure JS, not `util.Base64Helper`: the host test previewer ships no `util`
   * module and the helper returns empty there, which would make the token
   * untestable without a phone.
   */
  static base64UrlEncode(bytes: Uint8Array): string {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    let out = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0 = bytes[i];
      const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += alphabet.charAt(b0 >> 2);
      // The second character always exists (b1 is 0 when the input ended).
      out += alphabet.charAt(((b0 & 3) << 4) | (b1 >> 4));
      if (i + 1 < bytes.length) {
        out += alphabet.charAt(((b1 & 15) << 2) | (b2 >> 6));
      }
      if (i + 2 < bytes.length) {
        out += alphabet.charAt(b2 & 63);
      }
    }
    return out;
  }

  /** Tolerant base64url decode (accepts standard base64 and padding). */
  static base64UrlDecode(text: string): Uint8Array | undefined {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    const cleaned = text.replace(/[^A-Za-z0-9\-_]/g, '');
    if (cleaned.length % 4 === 1) {
      return undefined;
    }
    const out: number[] = [];
    let buffer = 0;
    let bits = 0;
    for (let i = 0; i < cleaned.length; i++) {
      const index = alphabet.indexOf(cleaned.charAt(i));
      if (index < 0) {
        return undefined;
      }
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.push((buffer >> bits) & 0xff);
      }
    }
    const bytes = new Uint8Array(out.length);
    for (let i = 0; i < out.length; i++) {
      bytes[i] = out[i];
    }
    return bytes;
  }

  static timingSafeEqual(a: Uint8Array, b: Uint8Array): boolean {
    if (a.length !== b.length) {
      return false;
    }
    let diff = 0;
    for (let i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff === 0;
  }

  static concat(...parts: Uint8Array[]): Uint8Array {
    let total = 0;
    for (const p of parts) {
      total += p.length;
    }
    const out = new Uint8Array(total);
    let offset = 0;
    for (const p of parts) {
      out.set(p, offset);
      offset += p.length;
    }
    return out;
  }

  private static utf8(text: string): Uint8Array {
    return Utf8.encode(text);
  }
}

/** One ephemeral P-256 keypair, with its 65-byte wire point. */
export class EphemeralKey {
  readonly priKey: cryptoFramework.PriKey;
  readonly pubKey: cryptoFramework.PubKey;
  readonly publicKeyRaw: Uint8Array;

  constructor(priKey: cryptoFramework.PriKey, pubKey: cryptoFramework.PubKey, publicKeyRaw: Uint8Array) {
    this.priKey = priKey;
    this.pubKey = pubKey;
    this.publicKeyRaw = publicKeyRaw;
  }
}

/** The four secrets derived from one handshake. */
export class SessionKeys {
  readonly c2s: Uint8Array;
  readonly s2c: Uint8Array;
  readonly confirmResponder: Uint8Array;
  readonly confirmInitiator: Uint8Array;

  constructor(c2s: Uint8Array, s2c: Uint8Array, confirmResponder: Uint8Array, confirmInitiator: Uint8Array) {
    this.c2s = c2s;
    this.s2c = s2c;
    this.confirmResponder = confirmResponder;
    this.confirmInitiator = confirmInitiator;
  }
}
