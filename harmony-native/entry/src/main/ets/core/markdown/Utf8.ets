/**
 * UTF-8 encode/decode that works on the host test previewer too.
 *
 * `@kit.ArkTS`'s `util.TextEncoder` / `util.TextDecoder` are native modules the
 * host previewer does not ship: they construct fine and then return empty,
 * which silently breaks anything built on them (the relay crypto tests caught
 * this first). The tunnel's frame codec and base64 helpers are pure logic and
 * should be testable without a phone, so they use this instead.
 *
 * UTF-8 is small enough to write out: 1-4 bytes per code point, surrogate pairs
 * handled, and malformed input replaced with U+FFFD as the platform does.
 */
export class Utf8 {
  /** Encodes a string to UTF-8 bytes. */
  static encode(text: string): Uint8Array {
    const out: number[] = [];
    for (let i = 0; i < text.length; i++) {
      let code = text.charCodeAt(i);
      // A surrogate pair is one code point.
      if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
        const low = text.charCodeAt(i + 1);
        if (low >= 0xdc00 && low <= 0xdfff) {
          code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
          i += 1;
        }
      }
      if (code < 0x80) {
        out.push(code);
      } else if (code < 0x800) {
        out.push(0xc0 | (code >> 6));
        out.push(0x80 | (code & 0x3f));
      } else if (code < 0x10000) {
        out.push(0xe0 | (code >> 12));
        out.push(0x80 | ((code >> 6) & 0x3f));
        out.push(0x80 | (code & 0x3f));
      } else {
        out.push(0xf0 | (code >> 18));
        out.push(0x80 | ((code >> 12) & 0x3f));
        out.push(0x80 | ((code >> 6) & 0x3f));
        out.push(0x80 | (code & 0x3f));
      }
    }
    const bytes = new Uint8Array(out.length);
    for (let i = 0; i < out.length; i++) {
      bytes[i] = out[i];
    }
    return bytes;
  }

  /** Decodes UTF-8 bytes; malformed sequences become U+FFFD. */
  static decode(bytes: Uint8Array): string {
    let out = '';
    let i = 0;
    while (i < bytes.length) {
      const b0 = bytes[i];
      let code = 0;
      let size = 1;
      if (b0 < 0x80) {
        code = b0;
        size = 1;
      } else if ((b0 & 0xe0) === 0xc0) {
        code = b0 & 0x1f;
        size = 2;
      } else if ((b0 & 0xf0) === 0xe0) {
        code = b0 & 0x0f;
        size = 3;
      } else if ((b0 & 0xf8) === 0xf0) {
        code = b0 & 0x07;
        size = 4;
      } else {
        out += '\uFFFD';
        i += 1;
        continue;
      }
      if (i + size > bytes.length) {
        out += '\uFFFD';
        break;
      }
      let ok = true;
      for (let k = 1; k < size; k++) {
        const b = bytes[i + k];
        if ((b & 0xc0) !== 0x80) {
          ok = false;
          break;
        }
        code = (code << 6) | (b & 0x3f);
      }
      if (!ok) {
        out += '\uFFFD';
        i += 1;
        continue;
      }
      if (code >= 0x10000) {
        const offset = code - 0x10000;
        out += String.fromCharCode(0xd800 + (offset >> 10));
        out += String.fromCharCode(0xdc00 + (offset & 0x3ff));
      } else {
        out += String.fromCharCode(code);
      }
      i += size;
    }
    return out;
  }
}
