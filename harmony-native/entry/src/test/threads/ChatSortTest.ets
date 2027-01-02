import { describe, it, expect } from '@ohos/hypium';
import { ChatDays } from '../../main/ets/core/threads/ChatDays';
import { ChatListSort, ChatListSorts, ThreadsLayout, ThreadsLayouts } from '../../main/ets/core/threads/ChatSort';

/** Day titles and short times, and the resolved ChatListSort picks. */
export default function chatSortTest() {
  describe('ChatSort', () => {
    it('resolves the Projects sort: the computer manual order wins', 0, () => {
      expect(ChatListSorts.projects(undefined, 'recent') === ChatListSort.Pinned).assertTrue();
      expect(ChatListSorts.projects('recent', 'recent') === ChatListSort.Recent).assertTrue();
      expect(ChatListSorts.projects('pinned', 'recent') === ChatListSort.Pinned).assertTrue();
      expect(ChatListSorts.projects('recent', 'manual') === ChatListSort.Manual).assertTrue();
    });

    it('resolves the GTD sort: Recent until Pinned is picked', 0, () => {
      expect(ChatListSorts.gtd(undefined) === ChatListSort.Recent).assertTrue();
      expect(ChatListSorts.gtd('pinned') === ChatListSort.Pinned).assertTrue();
      expect(ChatListSorts.gtd('manual') === ChatListSort.Recent).assertTrue();
      expect(ChatListSorts.gtd('recent') === ChatListSort.Recent).assertTrue();
    });

    it('offers each layout its own sorts', 0, () => {
      expect(ChatListSorts.options(ThreadsLayout.Projects, true).join(',')).assertEqual('0,1,2');
      expect(ChatListSorts.options(ThreadsLayout.Projects, false).join(',')).assertEqual('0,1');
      expect(ChatListSorts.options(ThreadsLayout.Gtd, true).join(',')).assertEqual('0,1');
      expect(ChatListSorts.options(ThreadsLayout.Recents, true).length).assertEqual(0);
    });

    it('maps layouts to their stored keys', 0, () => {
      expect(ThreadsLayouts.key(ThreadsLayout.Recents)).assertEqual('recents');
      expect(ThreadsLayouts.key(ThreadsLayout.Projects)).assertEqual('projects');
      expect(ThreadsLayouts.key(ThreadsLayout.Gtd)).assertEqual('gtd');
      expect(ThreadsLayouts.of('projects') === ThreadsLayout.Projects).assertTrue();
      expect(ThreadsLayouts.of('gtd') === ThreadsLayout.Gtd).assertTrue();
      expect(ThreadsLayouts.of('nope') === ThreadsLayout.Recents).assertTrue();
      expect(ThreadsLayouts.all().length).assertEqual(3);
    });

    it('removes GTD when its feature is hidden and falls back to Recents', 0, () => {
      expect(ThreadsLayouts.shown([]).join(',')).assertEqual('0,1,2');
      expect(ThreadsLayouts.shown(['gtd']).join(',')).assertEqual('0,1');
      expect(ThreadsLayouts.resolve(['gtd'], ThreadsLayout.Gtd) === ThreadsLayout.Recents).assertTrue();
      expect(ThreadsLayouts.resolve(['gtd'], ThreadsLayout.Projects) === ThreadsLayout.Projects).assertTrue();
      expect(ThreadsLayouts.resolve([], ThreadsLayout.Gtd) === ThreadsLayout.Gtd).assertTrue();
    });

    it('parses ISO timestamps', 0, () => {
      expect(ChatDays.isoToMs('2026-01-01T00:00:00Z')).assertEqual(1767225600000);
      expect(ChatDays.isoToMs('') === undefined).assertTrue();
      expect(ChatDays.isoToMs('not a date') === undefined).assertTrue();
    });
  });
}
