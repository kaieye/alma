/**
 * This phone's own project order for the computer on screen, kept per
 * computer: workspace ids belong to one computer, and so does the reader's
 * sense of which projects matter there. Until the reader drags something,
 * the list follows the computer's sidebar order; "Restore Computer Order"
 * drops the phone's list again.
 *
 * Port of iOS `AppModel.swift` (`phoneProjectOrder`,
 * `threads.projectOrder.<pairingId>`) and Android `AppModel.kt`.
 */
export class ProjectOrder {
  /** The key both phones write: `threads.projectOrder.<pairingId>`. */
  static key(pairingId: string): string {
    return `threads.projectOrder.${pairingId}`;
  }

  /** Encode the ids as one preference string (`a,b,c`). */
  static encode(ids: string[]): string {
    return ids.filter((id: string) => id.length > 0).join(',');
  }

  /** Decode a stored order; empty means "follow the computer". */
  static decode(raw: string): string[] {
    const ids: string[] = [];
    for (const id of raw.split(',')) {
      if (id.length > 0 && ids.indexOf(id) < 0) {
        ids.push(id);
      }
    }
    return ids;
  }

  /**
   * Projects in the phone's order, then any the order does not name in the
   * computer's order, so a newly added project is never dropped. Both
   * clients keep unknown ids at the end rather than losing them.
   */
  static arrange<T>(projects: T[], id: (item: T) => string, order: string[]): T[] {
    if (order.length === 0) {
      return projects.slice();
    }
    const byId: Map<string, T> = new Map<string, T>();
    for (const item of projects) {
      byId.set(id(item), item);
    }
    const out: T[] = [];
    const used: Set<string> = new Set<string>();
    for (const wanted of order) {
      const item = byId.get(wanted);
      if (item !== undefined && !used.has(wanted)) {
        used.add(wanted);
        out.push(item);
      }
    }
    for (const item of projects) {
      if (!used.has(id(item))) {
        out.push(item);
      }
    }
    return out;
  }

  /** Moving one id from `from` to `to`, the way SwiftUI's `onMove` does. */
  static moved(ids: string[], from: number, to: number): string[] {
    const next = ids.slice();
    if (from < 0 || from >= next.length) {
      return next;
    }
    const item = next.splice(from, 1)[0];
    const at = to > from ? to - 1 : to;
    next.splice(Math.min(Math.max(at, 0), next.length), 0, item);
    return next;
  }
}
