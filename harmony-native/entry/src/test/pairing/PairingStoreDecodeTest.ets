import { describe, it, expect } from '@ohos/hypium';
import { PairingStore } from '../../main/ets/features/pairing/PairingStore';

export default function pairingStoreDecodeTest() {
  describe('PairingStore.decode', () => {
    it('decodes an empty list', 0, () => {
      const rows = PairingStore.decodeForTests('[]');
      expect(rows.length).assertEqual(0);
    });
    it('decodes a saved row', 0, () => {
      const rows = PairingStore.decodeForTests('[{"id":"A","target":"https://relay.alma.now","e2e":true,"pairedAt":5}]');
      expect(rows.length).assertEqual(1);
      expect(rows[0].id).assertEqual('A');
    });
  });
}
