import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';
import { ThreadSummary } from '../networking/AlmaApi';

/**
 * A reply that finishes while its chat is away stays unread on this phone,
 * scoped to the paired computer. Port of Android `threads/NewReplies.kt`.
 */
export class NewReplies {
  private static readonly STORE: string = 'alma.threads';
  private static readonly KEY: string = 'threads.unseen';
  private store: preferences.Preferences | undefined = undefined;
  private pairingId: string = '';
  private generatingCurrent: boolean = false;
  unseen: Map<string, number> = new Map<string, number>();

  private get key(): string {
    return this.pairingId.length === 0 ? NewReplies.KEY : `${NewReplies.KEY}.${this.pairingId}`;
  }

  /** Reads rows only after the host list is known, pruning removed chats. */
  load(context: common.Context, pairingId: string, threads: ThreadSummary[], suppressed: (id: string) => boolean): void {
    this.pairingId = pairingId;
    try {
      if (this.store === undefined) {
        this.store = preferences.getPreferencesSync(context, { name: NewReplies.STORE });
      }
      const stored = NewReplies.decode(String(this.store.getSync(this.key, '')));
      const known = new Set<string>();
      for (const thread of threads) {
        known.add(thread.id);
      }
      this.unseen = new Map<string, number>();
      stored.forEach((at: number, id: string) => {
        if ((known.size === 0 || known.has(id)) && !suppressed(id)) {
          this.unseen.set(id, at);
        }
      });
      if (this.unseen.size !== stored.size) {
        this.save();
      }
      this.applyReadAt(threads);
    } catch (e) {
      Logger.warn('unread replies unavailable');
    }
  }

  /** A finished reply is unread unless that chat is the visible page. */
  noteEnded(id: string, visibleId: string | undefined, suppressed: (id: string) => boolean,
    onEndedInView: (id: string) => void): void {
    if (visibleId === id) {
      onEndedInView(id);
      return;
    }
    if (suppressed(id)) {
      return;
    }
    this.unseen.set(id, Date.now() / 1000);
    this.save();
  }

  /** Remove entries hidden by the host's Lead child unread preference. */
  pruneSuppressed(suppressed: (id: string) => boolean): void {
    if (this.unseen.size === 0) {
      return;
    }
    const next = new Map<string, number>();
    this.unseen.forEach((at: number, id: string) => {
      if (!suppressed(id)) {
        next.set(id, at);
      }
    });
    if (next.size !== this.unseen.size) {
      this.unseen = next;
      this.save();
    }
  }

  /** Opening or explicitly reading a row clears its local unread mark. */
  markSeen(id: string): boolean {
    if (!this.unseen.has(id)) {
      return false;
    }
    this.unseen.delete(id);
    this.save();
    return true;
  }

  /** Another device read this chat (`thread_read`). */
  readElsewhere(id: string): boolean {
    return this.markSeen(id);
  }

  /** Drop replies whose server read timestamp is newer than their finish. */
  applyReadAt(threads: ThreadSummary[]): void {
    let changed = false;
    for (const thread of threads) {
      const at = this.unseen.get(thread.id);
      if (at !== undefined && thread.readAt !== undefined && thread.readAt / 1000 >= at) {
        this.unseen.delete(thread.id);
        changed = true;
      }
    }
    if (changed) {
      this.save();
    }
  }

  /** A new host has no generating baseline until its first snapshot. */
  reset(): void {
    this.unseen = new Map<string, number>();
    this.generatingCurrent = false;
  }

  /** Connect-time generating snapshot; first snapshot is the baseline only. */
  snapshot(before: Set<string>, next: Set<string>, visibleId: string | undefined,
    suppressed: (id: string) => boolean, onEndedInView: (id: string) => void): void {
    if (this.generatingCurrent) {
      before.forEach((id: string) => {
        if (!next.has(id)) {
          this.noteEnded(id, visibleId, suppressed, onEndedInView);
        }
      });
    }
    this.generatingCurrent = true;
  }

  /** An individual generating-off event only ends a reply if it was running. */
  generatingOff(id: string, wasRunning: boolean, visibleId: string | undefined,
    suppressed: (id: string) => boolean, onEndedInView: (id: string) => void): void {
    if (wasRunning) {
      this.noteEnded(id, visibleId, suppressed, onEndedInView);
    }
  }

  /** During a socket gap, the next snapshot becomes the new baseline. */
  disconnected(): void {
    this.generatingCurrent = false;
  }

  private save(): void {
    try {
      const store = this.store;
      if (store === undefined) {
        return;
      }
      store.putSync(this.key, NewReplies.encode(this.unseen));
      store.flush().catch(() => {
        Logger.warn('could not save unread replies');
      });
    } catch (e) {
      Logger.warn('could not save unread replies');
    }
  }

  static decode(raw: string): Map<string, number> {
    const out = new Map<string, number>();
    for (const line of raw.split('\n')) {
      const fields = line.split('\t');
      const at = Number(fields[1]);
      if (fields.length === 2 && fields[0].length > 0 && Number.isFinite(at)) {
        out.set(fields[0], at);
      }
    }
    return out;
  }

  static encode(rows: Map<string, number>): string {
    const ids = Array.from(rows.keys()).sort();
    const lines: string[] = [];
    for (const id of ids) {
      lines.push(`${id}\t${Math.floor(rows.get(id) ?? 0)}`);
    }
    return lines.join('\n');
  }

  /** Newest first, excluding running replies and the hidden Lead children. */
  static section(threads: ThreadSummary[], unseen: Map<string, number>, suppressed: (id: string) => boolean): string[] {
    return threads.filter((thread: ThreadSummary) => unseen.has(thread.id) && !thread.isGenerating && !suppressed(thread.id))
      .sort((a: ThreadSummary, b: ThreadSummary) => (unseen.get(b.id) ?? 0) - (unseen.get(a.id) ?? 0))
      .map((thread: ThreadSummary) => thread.id);
  }
}
