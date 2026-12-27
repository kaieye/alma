import { describe, it, expect } from '@ohos/hypium';
import { DeviceIdentity, DeviceHeaders } from '../../main/ets/features/pairing/DeviceIdentity';
import { Utf8 } from '../../main/ets/core/markdown/Utf8';

/**
 * The device identity sent as `x-alma-device`: the key name is part of the
 * contract the iOS and Android clients share, so it is written out against an
 * independently computed SHA-256 rather than against itself.
 */
export default function deviceIdentityTest() {
  describe('DeviceIdentity', () => {
    it('hashes the UTF-8 bytes with SHA-256 like the platform digest', 0, () => {
      // sha256("abc") = ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c
      //                 ba410ff6 1badcc8e
      expect(DeviceIdentity.sha256Hex(Utf8.encode('abc')))
        .assertEqual('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    });

    it('hashes the empty string to the documented digest', 0, () => {
      expect(DeviceIdentity.sha256Hex(new Uint8Array(0)))
        .assertEqual('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    });

    it('handles a two-block input (padding crosses the block boundary)', 0, () => {
      // 64 bytes of 'a' forces a second padded block.
      let text = '';
      for (let i = 0; i < 64; i++) {
        text += 'a';
      }
      // Independently: node -e "console.log(require('crypto').createHash('sha256').update('a'.repeat(64)).digest('hex'))"
      expect(DeviceIdentity.sha256Hex(Utf8.encode(text)))
        .assertEqual('ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb');
    });

    it('derives deviceId.<sha256("target|code")[:24]>', 0, () => {
      // node -e "console.log(require('crypto').createHash('sha256').update('https://relay.example|secret-code').digest('hex').slice(0,24))"
      const key = DeviceIdentity.keyName('https://relay.example', 'secret-code');
      expect(key).assertEqual('deviceId.7706a2ae667368e481a85cc3');
      expect(key.length).assertEqual(33);
    });

    it('separates two hosts and two codes', 0, () => {
      const a = DeviceIdentity.keyName('https://relay.example', 'code-a');
      const b = DeviceIdentity.keyName('https://relay.example', 'code-b');
      const c = DeviceIdentity.keyName('https://relay.other', 'code-a');
      expect(a === b).assertFalse();
      expect(a === c).assertFalse();
    });

    it('mints a lower-case UUID-shaped id', 0, () => {
      const id = DeviceIdentity.freshId();
      expect(id.length).assertEqual(36);
      expect(id.indexOf('-')).assertEqual(8);
      expect(id === id.toLowerCase()).assertTrue();
    });
  });

  describe('DeviceHeaders', () => {
    it('lists this phone as removed only on a 403 device_revoked', 0, () => {
      expect(DeviceHeaders.isRevoked(403, '{"error":"device_revoked"}')).assertTrue();
      expect(DeviceHeaders.isRevoked(403, '{"error":"nope"}')).assertFalse();
      expect(DeviceHeaders.isRevoked(200, '{"error":"device_revoked"}')).assertFalse();
      expect(DeviceHeaders.isRevoked(403, 'not json')).assertFalse();
    });

    it('adds x-alma-device to a request header map', 0, () => {
      const headers = new Map<string, string>();
      const device = new DeviceHeaders('abc-123');
      device.apply(headers);
      expect(headers.get('x-alma-device')).assertEqual('abc-123');
    });
  });
}
