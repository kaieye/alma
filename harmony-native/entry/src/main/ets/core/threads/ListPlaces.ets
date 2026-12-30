/**
 * Where each thread layout was left, so switching Recents / Projects / GTD
 * comes back to that layout's own place instead of jumping to the top
 * (Discord: Been). A list scrolled past its titles never comes back above
 * them.
 *
 * Port of Android `threads/ThreadsView.kt` (`ListPlaces`) and the same
 * behaviour in iOS `ThreadsView.swift`; `above` is how many items stand
 * before the titles in the list.
 */
export class ListPlace {
  index: number = 0;
  offset: number = 0;

  constructor(index: number, offset: number) {
    this.index = index;
    this.offset = offset;
  }
}

export class ListPlaces {
  private left: Map<string, ListPlace> = new Map<string, ListPlace>();
  /** The last switch put the list where it is and nobody has scrolled since. */
  private rested: boolean = false;

  scrolled(): void {
    this.rested = false;
  }

  /**
   * The place to go to on a switch: the target layout's own place when it is
   * below the titles, else the first item under the titles.
   */
  next(from: string, to: string, at: ListPlace, above: number): ListPlace {
    if (!this.rested) {
      this.left.set(from, new ListPlace(at.index, at.offset));
    }
    if (above > 0 && at.index < above && !this.rested) {
      return new ListPlace(at.index, at.offset);
    }
    this.rested = true;
    const saved = this.left.get(to);
    return saved !== undefined && saved.index >= above ? new ListPlace(saved.index, saved.offset) : new ListPlace(above, 0);
  }
}
