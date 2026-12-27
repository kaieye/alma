import { describe, it, expect } from '@ohos/hypium';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

/**
 * UTF-8 encode/decode: the tunnel's frame codec and base64 helpers depend on
 * it, and it must agree with the platform's TextEncoder on the same inputs.
 */
export default function utf8Test() {
  describe('Utf8', () => {
    it('encodes ASCII', 0, () => {
      const bytes = Utf8.encode('abc');
      expect(bytes.length).assertEqual(3);
      expect(bytes[0]).assertEqual(0x61);
      expect(bytes[2]).assertEqual(0x63);
    });

    it('encodes two-byte characters', 0, () => {
      // 'é' is U+00E9 -> 0xC3 0xA9
      const bytes = Utf8.encode('é');
      expect(bytes.length).assertEqual(2);
      expect(bytes[0]).assertEqual(0xc3);
      expect(bytes[1]).assertEqual(0xa9);
    });

    it('encodes three-byte characters (CJK)', 0, () => {
      // '你' is U+4F60 -> 0xE4 0xBD 0xA0
      const bytes = Utf8.encode('你');
      expect(bytes.length).assertEqual(3);
      expect(bytes[0]).assertEqual(0xe4);
      expect(bytes[1]).assertEqual(0xbd);
      expect(bytes[2]).assertEqual(0xa0);
    });

    it('encodes four-byte characters (surrogate pair)', 0, () => {
      // '😀' is U+1F600 -> 0xF0 0x9F 0x98 0x80
      const bytes = Utf8.encode('😀');
      expect(bytes.length).assertEqual(4);
      expect(bytes[0]).assertEqual(0xf0);
      expect(bytes[3]).assertEqual(0x80);
    });

    it('decodes back to the same string', 0, () => {
      const text = 'héllo 世界 😀';
      expect(Utf8.decode(Utf8.encode(text))).assertEqual(text);
    });

    it('decodes ASCII', 0, () => {
      expect(Utf8.decode(new Uint8Array([0x61, 0x62, 0x63]))).assertEqual('abc');
    });

    it('round-trips an empty string', 0, () => {
      expect(Utf8.encode('').length).assertEqual(0);
      expect(Utf8.decode(new Uint8Array(0))).assertEqual('');
    });

    it('decodes a malformed byte as the replacement character', 0, () => {
      // A lone continuation byte is not valid UTF-8.
      const decoded = Utf8.decode(new Uint8Array([0x80]));
      expect(decoded).assertEqual('\uFFFD');
    });
  });
}
