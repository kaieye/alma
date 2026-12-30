/**
 * Standard base64 decode (what `data:` image URLs carry), as a pure function.
 *
 * `RelayCrypto.base64UrlDecode` is base64url (it strips `+`/`/`), so it is not
 * the right decoder for a data URL's standard base64 payload. Pure JS so it
 * runs on the host previewer too.
 */
export class Base64 {
  private static readonly ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  /** Decodes standard base64 (accepts '-'/'_' as url-safe, padding optional). */
  static decode(text: string): Uint8Array | undefined {
    const cleaned = text.replace(/[^A-Za-z0-9+/=_-]/g, '').replace(/-/g, '+').replace(/_/g, '/');
    if (cleaned.length % 4 === 1) {
      return undefined;
    }
    const out: number[] = [];
    let buffer = 0;
    let bits = 0;
    for (let i = 0; i < cleaned.length; i++) {
      const ch = cleaned.charAt(i);
      if (ch === '=') {
        break;
      }
      const index = Base64.ALPHABET.indexOf(ch);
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

  /** Encodes bytes as standard base64 for the native Image component's animated-image path. */
  static encode(bytes: Uint8Array): string {
    const encoded: string[] = [];
    for (let index = 0; index < bytes.length; index += 3) {
      const first = bytes[index];
      const hasSecond = index + 1 < bytes.length;
      const hasThird = index + 2 < bytes.length;
      const second = hasSecond ? bytes[index + 1] : 0;
      const third = hasThird ? bytes[index + 2] : 0;
      encoded.push(Base64.ALPHABET.charAt(first >> 2));
      encoded.push(Base64.ALPHABET.charAt(((first & 3) << 4) | (second >> 4)));
      encoded.push(hasSecond ? Base64.ALPHABET.charAt(((second & 15) << 2) | (third >> 6)) : '=');
      encoded.push(hasThird ? Base64.ALPHABET.charAt(third & 63) : '=');
    }
    return encoded.join('');
  }

  /** The payload of a `data:<media>;base64,<payload>` URL, or undefined. */
  static fromDataUrl(url: string): Uint8Array | undefined {
    if (!url.startsWith('data:')) {
      return undefined;
    }
    const comma = url.indexOf(',');
    if (comma < 0) {
      return undefined;
    }
    const meta = url.substring(5, comma);
    if (meta.indexOf('base64') < 0) {
      return undefined;
    }
    return Base64.decode(url.substring(comma + 1));
  }
}
