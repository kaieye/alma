import { RelayCrypto } from './RelayCrypto';
import { Frame } from './Frame';
import { Utf8 } from '../markdown/Utf8';

/**
 * Plaintext layout of the inner frames inside the E2E AEAD envelope.
 *
 * Port of `shared/lib/relayE2E/frames.ts`. Two encodings share one envelope,
 * told apart by the first byte:
 *
 *   JSON    `{...}`                                every peer understands it
 *   binary  0x00 | u32 BE headerLen | header JSON | payload
 *
 * The binary form is only sent to a peer that offered `bin: 1` in its
 * handshake `hi`. Decoding accepts both forms either way. Callers always see
 * `b` as a Uint8Array and `s` as a string.
 *
 * Compression (`gz: 1`) is NOT implemented here yet: the tunnel offers it only
 * if the desktop does, and sending `gz: 1` without deflate would corrupt `wmsg`
 * text frames. The handshake simply does not offer it.
 */
export class InnerFrame {
  static readonly MARKER: number = 0x00;

  /**
   * Encodes one inner frame. `binary` is only true when both peers offered it.
   * `frame.b` (bytes) or `frame.s` (text on a `wmsg`) travels as the payload.
   */
  static encode(frame: Frame, binary: boolean): Uint8Array {
    if (binary) {
      const bytes = frame.b;
      let field: string | undefined = undefined;
      let payload: Uint8Array | undefined = undefined;
      if (bytes !== undefined) {
        field = 'b';
        payload = bytes;
      } else if (frame.t === 'wmsg' && frame.s !== undefined) {
        field = 's';
        payload = InnerFrame.utf8(frame.s);
      }
      if (field !== undefined && payload !== undefined) {
        // The header is the frame without its payload field, plus `$` naming it.
        const json = frame.toJson();
        const header: Record<string, Object> = {};
        for (const key of Object.keys(json)) {
          if (key !== field) {
            header[key] = json[key];
          }
        }
        header['$'] = field;
        const head = InnerFrame.utf8(JSON.stringify(header));
        const out = new Uint8Array(5 + head.length + payload.length);
        out[0] = InnerFrame.MARKER;
        // u32 BE header length at bytes 1..4.
        out[1] = (head.length >>> 24) & 0xff;
        out[2] = (head.length >>> 16) & 0xff;
        out[3] = (head.length >>> 8) & 0xff;
        out[4] = head.length & 0xff;
        out.set(head, 5);
        out.set(payload, 5 + head.length);
        return out;
      }
    }
    // JSON form: bytes travel base64url in `b`.
    const json = frame.toJson();
    const copy: Record<string, Object> = {};
    for (const key of Object.keys(json)) {
      const value = json[key];
      if (key === 'b' && value instanceof Uint8Array) {
        copy[key] = RelayCrypto.base64UrlEncode(value as Uint8Array);
      } else {
        copy[key] = value;
      }
    }
    return InnerFrame.utf8(JSON.stringify(copy));
  }

  /** Decodes one inner frame, accepting either encoding. */
  static decode(plaintext: Uint8Array): Frame | undefined {
    if (plaintext.length > 0 && plaintext[0] === InnerFrame.MARKER) {
      if (plaintext.length < 5) {
        return undefined;
      }
      const headLen = ((plaintext[1] << 24) | (plaintext[2] << 16) | (plaintext[3] << 8) | plaintext[4]) >>> 0;
      if (5 + headLen > plaintext.length) {
        return undefined;
      }
      const head = InnerFrame.decodeUtf8(plaintext.subarray(5, 5 + headLen));
      if (head === undefined) {
        return undefined;
      }
      let raw: Record<string, Object>;
      try {
        raw = JSON.parse(head) as Record<string, Object>;
      } catch (e) {
        return undefined;
      }
      const field = raw['$'];
      // `z` marks a compressed payload; this client does not offer `gz`, so a
      // compressed frame would be a protocol error, not something to guess at.
      if (raw['z'] === 1) {
        return undefined;
      }
      const payload = plaintext.subarray(5 + headLen);
      // Rebuild without `$` / `z`: ArkTS has no `delete`.
      const cleaned: Record<string, Object> = {};
      for (const key of Object.keys(raw)) {
        if (key !== '$' && key !== 'z') {
          cleaned[key] = raw[key];
        }
      }
      if (field === 's') {
        const text = InnerFrame.decodeUtf8(payload);
        if (text === undefined) {
          return undefined;
        }
        cleaned['s'] = text;
      } else {
        cleaned['b'] = payload;
      }
      return Frame.fromJson(cleaned);
    }
    const text = InnerFrame.decodeUtf8(plaintext);
    if (text === undefined) {
      return undefined;
    }
    let raw: Record<string, Object>;
    try {
      raw = JSON.parse(text) as Record<string, Object>;
    } catch (e) {
      return undefined;
    }
    if (typeof raw['b'] === 'string') {
      const bytes = RelayCrypto.base64UrlDecode(raw['b'] as string);
      if (bytes === undefined) {
        return undefined;
      }
      raw['b'] = bytes;
    }
    return Frame.fromJson(raw);
  }

  private static utf8(text: string): Uint8Array {
    return Utf8.encode(text);
  }

  private static decodeUtf8(bytes: Uint8Array): string | undefined {
    try {
      return Utf8.decode(bytes);
    } catch (e) {
      return undefined;
    }
  }
}
