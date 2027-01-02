/**
 * How each list orders its chats (iOS `ChatListSort.swift`, Android
 * `ChatSort.kt`). Pinned: favorites first, then the newest. Recent: the
 * newest first, favorites or not. Manual order (Projects only): the order
 * dragged on the computer, which is the computer's setting and synced with
 * it. Pinned and Recent are kept on this phone.
 */

/** The three layouts of the thread list (iOS `ThreadsLayout`). */
export enum ThreadsLayout {
  Recents,
  Projects,
  Gtd
}

export class ThreadsLayouts {
  static label(layout: ThreadsLayout): string {
    switch (layout) {
      case ThreadsLayout.Projects:
        return 'Projects';
      case ThreadsLayout.Gtd:
        return 'GTD';
      default:
        return 'Recents';
    }
  }

  /** The key the choice is kept under (`threads.layout`). */
  static key(layout: ThreadsLayout): string {
    switch (layout) {
      case ThreadsLayout.Projects:
        return 'projects';
      case ThreadsLayout.Gtd:
        return 'gtd';
      default:
        return 'recents';
    }
  }

  static all(): ThreadsLayout[] {
    return [ThreadsLayout.Recents, ThreadsLayout.Projects, ThreadsLayout.Gtd];
  }

  /** Features to Show can remove GTD; Recents and Projects always stay. */
  static shown(hidden: string[]): ThreadsLayout[] {
    return ThreadsLayouts.all().filter((layout: ThreadsLayout) => layout !== ThreadsLayout.Gtd || hidden.indexOf('gtd') < 0);
  }

  static resolve(hidden: string[], requested: ThreadsLayout): ThreadsLayout {
    return ThreadsLayouts.shown(hidden).indexOf(requested) >= 0 ? requested : ThreadsLayout.Recents;
  }

  static of(key: string | undefined): ThreadsLayout {
    if (key === 'projects') {
      return ThreadsLayout.Projects;
    }
    if (key === 'gtd') {
      return ThreadsLayout.Gtd;
    }
    return ThreadsLayout.Recents;
  }
}

/** How the chats inside a Projects card or a GTD section sort. */
export enum ChatListSort {
  Pinned,
  Recent,
  Manual
}

export class ChatListSorts {
  /** Keys kept on this phone, as both clients store them. */
  static readonly PROJECTS_KEY: string = 'threads.sort.projects';
  static readonly GTD_KEY: string = 'threads.sort.gtd';

  /** The wire value of a pick (`pinned` | `recent` | `manual`). */
  static raw(sort: ChatListSort): string {
    switch (sort) {
      case ChatListSort.Pinned:
        return 'pinned';
      case ChatListSort.Recent:
        return 'recent';
      default:
        return 'manual';
    }
  }

  static label(sort: ChatListSort): string {
    switch (sort) {
      case ChatListSort.Pinned:
        return 'Pinned';
      case ChatListSort.Recent:
        return 'Recent';
      default:
        return 'Manual order';
    }
  }

  /** What each layout offers. Manual order only exists for Projects, and
   *  only with a computer to sync the order with. */
  static options(layout: ThreadsLayout, paired: boolean = true): ChatListSort[] {
    if (layout === ThreadsLayout.Projects) {
      return paired ? [ChatListSort.Pinned, ChatListSort.Recent, ChatListSort.Manual] : [ChatListSort.Pinned, ChatListSort.Recent];
    }
    if (layout === ThreadsLayout.Gtd) {
      return [ChatListSort.Pinned, ChatListSort.Recent];
    }
    return [];
  }

  /**
   * The Projects sort: the computer's manual order when it is set, else the
   * phone's pick (Pinned until one is made, as before).
   */
  static projects(raw: string | undefined, mac: string): ChatListSort {
    if (mac === 'manual') {
      return ChatListSort.Manual;
    }
    return raw === 'recent' ? ChatListSort.Recent : ChatListSort.Pinned;
  }

  /** The GTD sort: Recent until one is picked, as before. */
  static gtd(raw: string | undefined): ChatListSort {
    return raw === 'pinned' ? ChatListSort.Pinned : ChatListSort.Recent;
  }
}
