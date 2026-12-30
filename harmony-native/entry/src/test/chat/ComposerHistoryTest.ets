import { describe, it, expect } from '@ohos/hypium';
import { preferences } from '@kit.ArkData';
import { ComposerHistory } from '../../main/ets/core/chat/ComposerHistory';

/** The one preference call `ComposerHistory` makes, over a Map. */
class MemoryPreferences {
  readonly values: Map<string, string> = new Map<string, string>();

  getSync(key: string, fallback: string): string {
    const value = this.values.get(key);
    return value === undefined ? fallback : value;
  }

  put(key: string, value: string): Promise<void> {
    this.values.set(key, value);
    return Promise.resolve();
  }

  flush(): Promise<void> {
    return Promise.resolve();
  }
}

function history(): ComposerHistory {
  return new ComposerHistory(new MemoryPreferences() as Object as preferences.Preferences);
}

/**
 * Up / down on an empty field recalls what this chat sent (Android
 * `chat/ComposerHistory.kt`, iOS `Chat/ComposerHistory.swift`): a new draft
 * is never replaced, each box keeps its own list, and a temporary new-chat
 * box hands its history to the real thread.
 */
export default function composerHistoryTest() {
  describe('Composer history', () => {
    it('steps older then newer and finally back to an empty field', 0, () => {
      const store = history();
      store.add('t1', 'first');
      store.add('t1', 'second');
      expect(store.step('t1', true, '')).assertEqual('second');
      expect(store.step('t1', true, 'second')).assertEqual('first');
      expect(store.step('t1', true, 'first') === undefined).assertTrue();
      expect(store.step('t1', false, 'first')).assertEqual('second');
      expect(store.step('t1', false, 'second')).assertEqual('');
    });

    it('never replaces words being written', 0, () => {
      const store = history();
      store.add('t1', 'sent');
      expect(store.step('t1', true, 'a draft') === undefined).assertTrue();
    });

    it('keeps each chat its own history', 0, () => {
      const store = history();
      store.add('t1', 'one');
      store.add('t2', 'two');
      expect(store.step('t1', true, '')).assertEqual('one');
      expect(store.step('t2', true, '')).assertEqual('two');
    });

    it('skips a repeat of the last message', 0, () => {
      const store = history();
      store.add('t1', 'same');
      store.add('t1', 'same');
      expect(store.items('t1').length).assertEqual(1);
    });

    it('hands a draft box history to the thread it became', 0, () => {
      const store = history();
      store.add('draft', 'hello');
      store.rename('draft', 'real');
      expect(store.items('real')[0]).assertEqual('hello');
      expect(store.step('real', true, '')).assertEqual('hello');
    });

    it('recognises only a quick vertical swipe', 0, () => {
      expect(ComposerHistory.swipeDirection(4, -40, 200)).assertTrue();
      expect(ComposerHistory.swipeDirection(4, 40, 200)).assertFalse();
      expect(ComposerHistory.swipeDirection(0, -10, 200) === undefined).assertTrue();
      expect(ComposerHistory.swipeDirection(40, -20, 200) === undefined).assertTrue();
      expect(ComposerHistory.swipeDirection(0, -60, 900) === undefined).assertTrue();
    });
  });
}
