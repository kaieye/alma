import { describe, it, expect } from '@ohos/hypium';
import { Base64 } from '../../main/ets/core/images/Base64';
import { AlmaApi } from '../../main/ets/core/networking/AlmaApi';

/**
 * Image sources: standard base64 data URLs decode; host-local URLs become
 * paths fetched over the paired transport; Mac file paths become
 * `/api/files-abs-binary`; remote URLs stay remote.
 */
export default function base64Test() {
  describe('Base64', () => {
    it('decodes standard base64 (with + and /)', 0, () => {
      // "??>" encodes to "Pz8+" in standard base64.
      const bytes = Base64.decode('Pz8+');
      expect(bytes !== undefined).assertTrue();
      expect(bytes?.length).assertEqual(3);
      expect(bytes?.[0]).assertEqual(0x3f);
      expect(bytes?.[2]).assertEqual(0x3e);
    });

    it('rejects a bad length', 0, () => {
      expect(Base64.decode('A') === undefined).assertTrue();
      expect(Base64.decode('AAAA')?.length).assertEqual(3);
    });

    it('reads a base64 data URL and ignores non-base64 data URLs', 0, () => {
      const bytes = Base64.fromDataUrl('data:image/png;base64,Pz8+');
      expect(bytes !== undefined).assertTrue();
      expect(bytes?.[2]).assertEqual(0x3e);
      expect(Base64.fromDataUrl('data:image/png,Pz8+') === undefined).assertTrue();
      expect(Base64.fromDataUrl('Pz8+') === undefined).assertTrue();
    });
  });

  describe('AlmaApi.localImagePath', () => {
    it('keeps backend paths and localhost URLs, drops remote hosts', 0, () => {
      expect(AlmaApi.localImagePath('/api/gallery/cache/x.png')).assertEqual('/api/gallery/cache/x.png');
      expect(AlmaApi.localImagePath('http://localhost:23001/api/gallery/cache/x.png'))
        .assertEqual('/api/gallery/cache/x.png');
      expect(AlmaApi.localImagePath('http://127.0.0.1:23001/api/herdr/image/abc?x=1'))
        .assertEqual('/api/herdr/image/abc?x=1');
      expect(AlmaApi.localImagePath('https://cdn.example/x.png') === undefined).assertTrue();
    });
  });

  describe('AlmaApi.macFilePath', () => {
    it('reads file URLs and plain absolute paths, keeps backend paths off', 0, () => {
      expect(AlmaApi.macFilePath('file:///Users/a/x.png')).assertEqual('/Users/a/x.png');
      expect(AlmaApi.macFilePath('/Users/a/%E5%9B%BE.png')).assertEqual('/Users/a/图.png');
      expect(AlmaApi.macFilePath('/api/gallery/cache/x.png') === undefined).assertTrue();
      expect(AlmaApi.macFilePath('https://cdn.example/x.png') === undefined).assertTrue();
    });
  });
}
