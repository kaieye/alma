import { ChatPageMerge } from './HerdrModel';
import { AgentChatItem, HerdrChatAnswer, HerdrChatPage, Wire } from './HerdrModels';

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

  constructor(text: string, cols: number | undefined) {
    this.text = text;
    this.cols = cols;
  }
}

/** Screen messages are complete frames. A missed sequence can be skipped. */
export class PaneScreenFeed {
  private seq: number = 0;
  private cols: number | undefined = undefined;

  take(event: Record<string, Object>): PaneScreenFrame | undefined {
    if (Wire.str(event, 'type') !== 'screen') {
      return undefined;
    }
    const read = Wire.obj(event, 'read');
    const text = read === undefined ? undefined : Wire.str(read, 'text');
    const seq = Wire.num(event, 'seq') ?? this.seq + 1;
    if (text === undefined || seq <= this.seq) {
      return undefined;
    }
    this.seq = seq;
    const cols = Wire.num(event, 'cols');
    if (cols !== undefined && cols > 0) {
      this.cols = cols;
    }
    return new PaneScreenFrame(text, this.cols);
  }
}
