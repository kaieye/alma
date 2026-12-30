import { ChatPageMerge } from './HerdrModel';
import { AgentChatItem, HerdrChatAnswer, HerdrChatPage, Wire } from './HerdrModels';
import { TerminalCursor } from './TerminalScreen';

export enum ChatLoad {
  Ready,
  Replace,
  Retry,
  Unavailable
}

export enum ChatFollow {
  Continue,
  CatchUp,
  Replace
}

/** One transcript's rows and byte offsets. Kept across socket reconnects. */
export class PaneChatFeed {
  static readonly RESUME_LIMIT: number = 200;
  private static readonly MISS_GRACE_MS: number = 10000;

  items: AgentChatItem[] = [];
  start: number = 0;
  end: number = 0;
  sessionID: string = '';
  generation: number = 0;
  private replaceNext: boolean = false;
  private missedAt: number = -1;

  restart(): void {
    this.replaceNext = true;
    this.generation += 1;
  }

  since(): number | undefined {
    return !this.replaceNext && this.items.length > 0 && this.end > 0 ? this.end : undefined;
  }

  take(answer: HerdrChatAnswer, since: number | undefined, now: number): ChatLoad {
    const code = answer.errorCode;
    if (code.length > 0) {
      if (this.items.length > 0 && (code === 'read_failed' || code === 'pane_not_found' || this.withinGrace(now))) {
        return ChatLoad.Retry;
      }
      if (code !== 'read_failed') {
        this.restart();
        this.items = [];
        this.start = 0;
        this.end = 0;
        this.sessionID = '';
      }
      return ChatLoad.Unavailable;
    }
    const page = answer.page;
    if (page === undefined) {
      return ChatLoad.Retry;
    }
    const changed = answer.sessionID.length > 0 && this.sessionID.length > 0 && answer.sessionID !== this.sessionID;
    const shrank = page.end < this.end;
    const gap = this.items.length > 0 && page.start > this.end;
    if (since !== undefined && (changed || shrank || gap || page.items.length > PaneChatFeed.RESUME_LIMIT)) {
      this.restart();
      return ChatLoad.Replace;
    }
    const replace = this.replaceNext || changed || shrank || gap || this.items.length === 0;
    if (replace && !changed && page.items.length === 0 && this.items.length > 0 && this.withinGrace(now)) {
      return ChatLoad.Retry;
    }
    if (replace) {
      this.items = ChatPageMerge.replace(page.items);
      this.start = page.start;
      this.generation += 1;
      this.replaceNext = false;
    } else if (page.items.length > 0) {
      this.items = ChatPageMerge.upsert(this.items, page.items);
    }
    if (answer.sessionID.length > 0) {
      this.sessionID = answer.sessionID;
    }
    this.end = page.end;
    this.missedAt = -1;
    return ChatLoad.Ready;
  }

  private withinGrace(now: number): boolean {
    if (this.missedAt < 0) {
      this.missedAt = now;
    }
    return now - this.missedAt < PaneChatFeed.MISS_GRACE_MS;
  }

  follow(event: Record<string, Object>): ChatFollow {
    const type = Wire.str(event, 'type');
    const end = Wire.num(event, 'end');
    if (type === 'session_changed') {
      return ChatFollow.Replace;
    }
    if (type === 'tick') {
      this.missedAt = -1;
      if (end !== undefined && end !== this.end) {
        return end < this.end ? ChatFollow.Replace : ChatFollow.CatchUp;
      }
    }
    if (type === 'items') {
      this.missedAt = -1;
      // Same-offset messages can replace a tool or streaming row in place.
      // An older offset must never move the cursor back or overwrite rows.
      if (end !== undefined && end < this.end) {
        return ChatFollow.Continue;
      }
      const fresh: AgentChatItem[] = [];
      for (const raw of Wire.list(event, 'items')) {
        const item = AgentChatItem.from(raw);
        if (item !== undefined) {
          fresh.push(item);
        }
      }
      if (fresh.length > 0) {
        this.items = ChatPageMerge.upsert(this.items, fresh);
      }
      this.end = end ?? this.end;
    }
    return ChatFollow.Continue;
  }

  prepend(answer: HerdrChatAnswer, generation: number): boolean {
    const page: HerdrChatPage | undefined = answer.page;
    const changed = answer.sessionID.length > 0 && this.sessionID.length > 0 && answer.sessionID !== this.sessionID;
    if (this.replaceNext || generation !== this.generation || changed || page === undefined || page.end > this.start) {
      return false;
    }
    this.items = ChatPageMerge.prepend(page.items, this.items);
    this.start = page.start < this.start ? page.start : 0;
    return true;
  }
}

export class PaneScreenFrame {
  readonly text: string;
  readonly cols: number | undefined;
  readonly rows: number | undefined;
  readonly cursor: TerminalCursor | undefined;
  readonly alt: boolean;
  readonly sgrMouse: boolean;

  constructor(text: string, cols: number | undefined, rows: number | undefined,
    cursor: TerminalCursor | undefined = undefined, alt: boolean = false, sgrMouse: boolean = false) {
    this.text = text;
    this.cols = cols;
    this.rows = rows;
    this.cursor = cursor;
    this.alt = alt;
    this.sgrMouse = sgrMouse;
  }
}

/** Applies the row runs used by `/ws/herdr/screen?patch=1`. A string is a
 *  newly sent row; `[start, count]` copies rows from the prior screen. */
class PaneScreenPatch {
  static text(before: string, patch: Object[]): string | undefined {
    const old = before.split('\n');
    const out: string[] = [];
    for (const item of patch) {
      if (typeof item === 'string') {
        out.push(item as string);
        continue;
      }
      if (!Array.isArray(item)) return undefined;
      const run = item as Object[];
      if (run.length !== 2 || typeof run[0] !== 'number' || typeof run[1] !== 'number') return undefined;
      const start = Math.trunc(run[0] as number);
      const count = Math.trunc(run[1] as number);
      if (start < 0 || count < 0 || start > old.length - count) return undefined;
      for (let row = start; row < start + count; row++) out.push(old[row]);
    }
    return out.join('\n');
  }
}

/** Screen messages can be complete frames or row patches. A missed full
 *  frame sequence can be skipped; a patch must name the frame it copies. */
export class PaneScreenFeed {
  private seq: number = 0;
  private text: string = '';
  private cols: number | undefined = undefined;
  private rows: number | undefined = undefined;
  private alt: boolean = false;
  private sgrMouse: boolean = false;
  requiresReconnect: boolean = false;

  take(event: Record<string, Object>): PaneScreenFrame | undefined {
    if (Wire.str(event, 'type') !== 'screen') {
      return undefined;
    }
    const read = Wire.obj(event, 'read');
    const seq = Wire.num(event, 'seq') ?? this.seq + 1;
    if (seq <= this.seq) {
      return undefined;
    }
    const patchRaw = event['patch'];
    let text: string | undefined;
    if (Array.isArray(patchRaw)) {
      if (Wire.num(event, 'base') !== this.seq) {
        this.requiresReconnect = true;
        return undefined;
      }
      text = PaneScreenPatch.text(this.text, patchRaw as Object[]);
      if (text === undefined) {
        this.requiresReconnect = true;
        return undefined;
      }
    } else {
      if (read === undefined) {
        return undefined;
      }
      text = Wire.str(read, 'text');
    }
    if (text === undefined) {
      return undefined;
    }
    this.seq = seq;
    this.text = text;
    const cols = Wire.num(event, 'cols');
    if (cols !== undefined && cols > 0) {
      this.cols = cols;
    }
    const rows = Wire.num(event, 'rows');
    if (rows !== undefined && rows > 0) {
      this.rows = rows;
    }
    const cursorRaw = Wire.obj(event, 'cursor') ?? (read !== undefined ? Wire.obj(read, 'cursor') : undefined);
    this.alt = read !== undefined && Wire.bool(read, 'alt') === true;
    const mouse = read !== undefined ? Wire.obj(read, 'mouse') : undefined;
    this.sgrMouse = mouse !== undefined && Wire.str(mouse, 'tracking') !== undefined && Wire.bool(mouse, 'sgr') === true;
    return new PaneScreenFrame(text, this.cols, this.rows, TerminalCursor.from(cursorRaw), this.alt, this.sgrMouse);
  }
}
