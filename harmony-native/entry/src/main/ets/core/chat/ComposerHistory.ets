import { preferences } from '@kit.ArkData';

/**
 * Per-chat message history for the composer. A caller handles the touch
 * gesture and replaces its field only when `step` returns a string.
 *
 * The stored JSON shape and preference keys match iOS and Android. Keeping
 * the box id in the payload lets several chat histories share one key while
 * each chat keeps its own cursor.
 */
export class ComposerHistory {
  static readonly CHAT_KEY: string = 'composer.history.byChat';
  static readonly PANE_KEY: string = 'agent.composer.history.byPane';
  static readonly MAX_ITEMS: number = 100;
  static readonly MAX_BOXES: number = 60;
  static readonly SWIPE_MS: number = 500;
  static readonly SWIPE_MIN_DISTANCE: number = 24;

  private boxes: ComposerHistoryBox[] = [];
  private navigation: Map<string, ComposerHistoryCursor> = new Map<string, ComposerHistoryCursor>();
  private writeQueue: Promise<void> = Promise.resolve();

  private readonly store: preferences.Preferences;
  private readonly key: string;

  constructor(store: preferences.Preferences, key: string = ComposerHistory.CHAT_KEY) {
    this.store = store;
    this.key = key;
    this.restore();
  }

  /** Entries for one field, oldest first. */
  items(box: string): string[] {
    const index = this.lastIndex(box);
    return index < 0 ? [] : this.boxes[index].items.slice();
  }

  /** Records a sent message and returns when its local preference write ends. */
  add(box: string, text: string): Promise<void> {
    this.navigation.delete(box);
    const clean = text.trim();
    const items = this.items(box);
    if (clean.length === 0 || items[items.length - 1] === clean) {
      return Promise.resolve();
    }
    items.push(clean);
    this.put(box, items);
    return this.persist();
  }

  /** Moves history when a temporary new-chat box becomes a real thread. */
  rename(from: string, to: string): Promise<void> {
    if (from === to) {
      return Promise.resolve();
    }
    const index = this.lastIndex(from);
    if (index < 0) {
      return Promise.resolve();
    }
    const moved = this.boxes.splice(index, 1)[0].items;
    this.navigation.delete(from);
    this.navigation.delete(to);
    const merged = this.items(to);
    for (const text of moved) {
      if (merged.length === 0 || merged[merged.length - 1] !== text) {
        merged.push(text);
      }
    }
    this.put(to, merged);
    return this.persist();
  }

  /**
   * Moves one quick vertical swipe through history. Up means older. The
   * field is changed only while empty or while it still contains the exact
   * item this history object supplied, so a user's new draft is never lost.
   */
  step(box: string, older: boolean, fieldText: string): string | undefined {
    const items = this.items(box);
    const current = this.navigation.get(box);
    const browsing = current !== undefined && current.shown === fieldText && current.position < items.length;
    if (!browsing) {
      this.navigation.delete(box);
    }

    if (older) {
      if ((!browsing && fieldText.length > 0) || items.length === 0) {
        return undefined;
      }
      const position = browsing ? (current as ComposerHistoryCursor).position - 1 : items.length - 1;
      if (position < 0) {
        return undefined;
      }
      return this.show(box, items, position);
    }

    if (!browsing || current === undefined) {
      return undefined;
    }
    if (current.position + 1 >= items.length) {
      this.navigation.delete(box);
      return '';
    }
    return this.show(box, items, current.position + 1);
  }

  /** Up (true), down (false), or not a history swipe. Distances use one unit. */
  static swipeDirection(dx: number, dy: number, durationMs: number,
    minDistance: number = ComposerHistory.SWIPE_MIN_DISTANCE): boolean | undefined {
    if (durationMs < 0 || durationMs > ComposerHistory.SWIPE_MS ||
      Math.abs(dy) < minDistance || Math.abs(dy) < Math.abs(dx) * 1.5) {
      return undefined;
    }
    return dy < 0;
  }

  private show(box: string, items: string[], position: number): string {
    const text = items[position];
    this.navigation.set(box, new ComposerHistoryCursor(position, text));
    return text;
  }

  private put(box: string, items: string[]): void {
    const index = this.lastIndex(box);
    if (index >= 0) {
      this.boxes.splice(index, 1);
    }
    this.boxes.push(new ComposerHistoryBox(box, items.slice(-ComposerHistory.MAX_ITEMS)));
    if (this.boxes.length > ComposerHistory.MAX_BOXES) {
      this.boxes.splice(0, this.boxes.length - ComposerHistory.MAX_BOXES);
    }
  }

  private lastIndex(box: string): number {
    for (let index = this.boxes.length - 1; index >= 0; index--) {
      if (this.boxes[index].box === box) {
        return index;
      }
    }
    return -1;
  }

  private restore(): void {
    try {
      const raw = String(this.store.getSync(this.key, '[]'));
      const decoded = JSON.parse(raw) as Object;
      if (!Array.isArray(decoded)) {
        return;
      }
      const rows: Object[] = decoded as Object[];
      const restored: ComposerHistoryBox[] = [];
      for (let at = 0; at < rows.length; at += 1) {
        const value: Object = rows[at];
        if (value === null || typeof value !== 'object') {
          continue;
        }
        const row = value as Record<string, Object>;
        const box: Object = row['box'];
        const rawItems: Object = row['items'];
        if (typeof box !== 'string' || !Array.isArray(rawItems)) {
          continue;
        }
        const items: string[] = [];
        const listed: Object[] = rawItems as Object[];
        for (let index = 0; index < listed.length; index += 1) {
          const item: Object = listed[index];
          if (typeof item === 'string' && item.trim().length > 0) {
            items.push(item as string);
          }
        }
        restored.push(new ComposerHistoryBox(box, items.slice(-ComposerHistory.MAX_ITEMS)));
      }
      this.boxes = restored.slice(-ComposerHistory.MAX_BOXES);
    } catch (e) {
      // Corrupt history must not prevent the chat composer from opening.
      this.boxes = [];
    }
  }

  private persist(): Promise<void> {
    const snapshot = JSON.stringify(this.boxes.map((entry: ComposerHistoryBox) =>
      new ComposerHistoryJsonRow(entry.box, entry.items)));
    const pending = this.writeQueue.catch(() => {}).then(async (): Promise<void> => {
      await this.store.put(this.key, snapshot);
      await this.store.flush();
    });
    this.writeQueue = pending;
    return pending;
  }
}

class ComposerHistoryBox {
  readonly box: string;
  readonly items: string[];

  constructor(box: string, items: string[]) {
    this.box = box;
    this.items = items;
  }
}

class ComposerHistoryCursor {
  readonly position: number;
  readonly shown: string;

  constructor(position: number, shown: string) {
    this.position = position;
    this.shown = shown;
  }
}

/** One stored box, as the preference JSON holds it. */
class ComposerHistoryJsonRow {
  readonly box: string;
  readonly items: string[];

  constructor(box: string, items: string[]) {
    this.box = box;
    this.items = items;
  }
}
