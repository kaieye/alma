import { describe, it, expect } from '@ohos/hypium';
import { InnerFrame } from '../../main/ets/core/relay/InnerFrame';
import { Frame } from '../../main/ets/core/relay/Frame';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

/**
 * The inner-frame codec: JSON and binary encodings must round-trip, and the
 * binary form is only used when both peers offered `bin: 1`.
 *
 * These are pure logic now (the codec uses the pure-JS Utf8), so they run on
 * the host previewer.
 */
function bytesEqual(a: Uint8Array | undefined, b: number[]): boolean {
  if (a === undefined || a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < b.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

export default function innerFrameTest() {
  describe('InnerFrame', () => {
    it('round-trips a JSON frame', 0, () => {
      const frame = new Frame();
      frame.t = 'hres';
      frame.id = 'h1';
      frame.status = 200;
      const encoded = InnerFrame.encode(frame, false);
      const decoded = InnerFrame.decode(encoded);
      expect(decoded !== undefined).assertTrue();
      if (decoded !== undefined) {
        expect(decoded.t).assertEqual('hres');
        expect(decoded.id).assertEqual('h1');
        expect(decoded.status).assertEqual(200);
      }
    });

    it('carries bytes as base64url in the JSON form', 0, () => {
      const frame = new Frame();
      frame.t = 'hchunk';
      frame.id = 'h1';
      frame.b = new Uint8Array([0xfb, 0xff]);
      const encoded = InnerFrame.encode(frame, false);
      // The JSON text holds the base64url string, not raw bytes.
      const text = Utf8.decode(encoded);
      expect(text.indexOf('-_8') >= 0).assertTrue();
      const decoded = InnerFrame.decode(encoded);
      expect(decoded !== undefined && bytesEqual(decoded.b, [0xfb, 0xff])).assertTrue();
    });

    it('round-trips a binary frame with a bytes payload', 0, () => {
      const frame = new Frame();
      frame.t = 'hchunk';
      frame.id = 'h1';
      frame.b = new Uint8Array([1, 2, 3, 4]);
      const encoded = InnerFrame.encode(frame, true);
      // The marker byte, then the 4-byte header length.
      expect(encoded[0]).assertEqual(0x00);
      const decoded = InnerFrame.decode(encoded);
      expect(decoded !== undefined).assertTrue();
      if (decoded !== undefined) {
        expect(decoded.t).assertEqual('hchunk');
        expect(bytesEqual(decoded.b, [1, 2, 3, 4])).assertTrue();
      }
    });

    it('round-trips a binary wmsg text payload', 0, () => {
      const frame = new Frame();
      frame.t = 'wmsg';
      frame.id = 'w1';
      frame.s = 'hello world';
      const encoded = InnerFrame.encode(frame, true);
      expect(encoded[0]).assertEqual(0x00);
      const decoded = InnerFrame.decode(encoded);
      expect(decoded !== undefined && decoded.s === 'hello world').assertTrue();
    });

    it('decodes a binary frame with a multi-byte UTF-8 text payload', 0, () => {
      const frame = new Frame();
      frame.t = 'wmsg';
      frame.id = 'w1';
      frame.s = '你好 😀';
      const encoded = InnerFrame.encode(frame, true);
      const decoded = InnerFrame.decode(encoded);
      expect(decoded !== undefined && decoded.s === '你好 😀').assertTrue();
    });

    it('rejects a truncated binary header', 0, () => {
      expect(InnerFrame.decode(new Uint8Array([0x00, 0x00])) === undefined).assertTrue();
    });

    it('rejects malformed JSON', 0, () => {
      expect(InnerFrame.decode(Utf8.encode('{not json')) === undefined).assertTrue();
    });

    it('carries headers through the binary form', 0, () => {
      const frame = new Frame();
      frame.t = 'hres';
      frame.id = 'h1';
      frame.status = 200;
      frame.headers.set('content-type', 'application/json');
      const decoded = InnerFrame.decode(InnerFrame.encode(frame, true));
      expect(decoded !== undefined).assertTrue();
      if (decoded !== undefined) {
        expect(decoded.headers.get('content-type')).assertEqual('application/json');
      }
    });
  });
}
