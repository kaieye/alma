import { describe, it, expect } from '@ohos/hypium';
import { ListPlaces, ListPlace } from '../../main/ets/core/threads/ListPlaces';

/** Android `ListPlaces` (threads/ThreadsView.kt): a layout switch returns to
 *  where that layout was left, never above its titles. */
export default function listPlacesTest() {
  describe('List places', () => {
    it('returns to the layout left before, not the top', 0, () => {
      const places = new ListPlaces();
      const next = places.next('recents', 'projects', new ListPlace(7, 0), 2);
      expect(next.index).assertEqual(2);
      expect(next.offset).assertEqual(0);
    });

    it('keeps the first layout place and restores it on return', 0, () => {
      const places = new ListPlaces();
      places.next('recents', 'projects', new ListPlace(8, 12), 2);
      places.scrolled();
      const back = places.next('projects', 'recents', new ListPlace(4, 0), 2);
      expect(back.index).assertEqual(8);
      expect(back.offset).assertEqual(12);
    });

    it('keeps a list that sits above the titles where it is', 0, () => {
      const places = new ListPlaces();
      const first = places.next('recents', 'projects', new ListPlace(0, 0), 2);
      expect(first.index).assertEqual(0);
      const back = places.next('projects', 'recents', new ListPlace(0, 0), 2);
      expect(back.index).assertEqual(0);
    });

    it('starts at the titles when the target layout was never opened', 0, () => {
      const places = new ListPlaces();
      const next = places.next('recents', 'gtd', new ListPlace(9, 0), 2);
      expect(next.index).assertEqual(2);
      expect(next.offset).assertEqual(0);
    });
  });
}
