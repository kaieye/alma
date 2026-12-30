import { describe, it, expect } from '@ohos/hypium';
import { preferences } from '@kit.ArkData';
import { QuickPhrases } from '../../main/ets/core/chat/QuickPhrases';

class MemoryPreferences {
  readonly values: Map<string, Object> = new Map<string, Object>();

  getSync(key: string, fallback: Object): Object {
    const value = this.values.get(key);
    return value === undefined ? fallback : value;
  }

  put(key: string, value: Object): Promise<void> {
    this.values.set(key, value);
    return Promise.resolve();
  }

  delete(key: string): Promise<void> {
    this.values.delete(key);
    return Promise.resolve();
  }

  flush(): Promise<void> {
    return Promise.resolve();
  }
}

function store(): QuickPhrases {
  return new QuickPhrases(new MemoryPreferences() as Object as preferences.Preferences);
}

/**
 * Quick replies held on Send, ported from Android `chat/QuickPhrases.kt` and
 * iOS `Chat/QuickPhrases.swift`: the six starting phrases, the stored list
 * and the arc's row geometry.
 */
export default function quickPhrasesTest() {
  describe('Quick phrases', () => {
    it('starts from the six phrases both phones ship', 0, () => {
      const defaults = QuickPhrases.defaults((english: string) => english);
      expect(defaults.length).assertEqual(6);
      expect(defaults[0]).assertEqual('Continue');
      expect(defaults[5]).assertEqual('Thanks!');
    });

    it('keeps the caller default until the list is edited', 0, () => {
      expect(store().phrases(['a', 'b']).length).assertEqual(2);
    });

    it('round-trips a stored list, one phrase per line', 0, () => {
      expect(JSON.stringify(QuickPhrases.decode(QuickPhrases.encode([' Continue ', 'OK\nnow']), ['x'])))
        .assertEqual(JSON.stringify(['Continue', 'OK now']));
      expect(JSON.stringify(QuickPhrases.decode('', ['x']))).assertEqual(JSON.stringify(['x']));
    });

    it('picks a row from a thumb rise past the dead zone', 0, () => {
      expect(QuickPhrases.index(5, 6) === undefined).assertTrue();
      expect(QuickPhrases.index(30, 6)).assertEqual(0);
      expect(QuickPhrases.index(60, 6)).assertEqual(2);
      expect(QuickPhrases.index(9999, 6)).assertEqual(5);
      expect(QuickPhrases.index(40, 0) === undefined).assertTrue();
    });

    it('bows the arc left, most in the middle', 0, () => {
      expect(QuickPhrases.bowOffset(0, 1)).assertEqual(0);
      expect(QuickPhrases.bowOffset(0, 3) < 0).assertTrue();
      expect(QuickPhrases.bowOffset(1, 3) < 0).assertTrue();
      expect(Math.abs(QuickPhrases.bowOffset(0, 3) - QuickPhrases.bowOffset(2, 3)) < 0.001).assertTrue();
    });
  });
}
