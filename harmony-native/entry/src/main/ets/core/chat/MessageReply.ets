/**
 * Replies and quotes: the client half of `shared/lib/messageReply.ts`.
 *
 * Both existing mobile clients carry a *reply* on the send (`metadata.replyTo`)
 * and, when the reader quoted a passage, a *cite* beside it
 * (`metadata.cite`). The Mac turns both into the context note the model reads
 * in front of that user turn, so the phone only has to build and carry them.
 *
 * Behaviour reference, in this order:
 *   1. `shared/lib/messageReply.ts` — `buildReplyTo`, `normalizeReplyTo`,
 *      `replyExcerpt` and `MAC_ID_LENGTH`'s limit, the contract every client
 *      must satisfy;
 *   2. `ios-native/Alma/Chat/Models.swift:356` — `ReplyTo` and `Cite`;
 *   3. `android-native/…/chat/ThreadModel.kt:175` — `EditTarget`/`ReplyTo`.
 *
 * iOS and HarmonyOS can quote a selected passage; Android replies to the
 * whole message. A selected passage rides with the reply as `metadata.cite`.
 */

/** Characters of the original kept in an excerpt (the Mac trims the same). */
export const EXCERPT_MAX: number = 280;
/** Characters a cite's own note keeps (`CITE_NOTE_MAX`). */
export const CITE_NOTE_MAX: number = 4000;
/** Longest message or thread id accepted in a reply (`MAX_ID_LENGTH`). */
const MAX_ID_LENGTH: number = 128;

/** A pointer at the message this send answers (`metadata.replyTo`). */
export class ReplyTo {
  messageId: string = '';
  threadId: string = '';
  /** 'user' | 'assistant' — whose message, for the model's context note. */
  role: string = '';
  excerpt: string = '';
  /** The passage quoted from it, when the reader picked one. */
  cite: Cite | undefined = undefined;

  /**
   * The `replyTo` for answering `message`, or undefined when it cannot be
   * pointed at yet: an optimistic bubble's id is replaced by the server row's,
   * so a reply to it would point at nothing once the real row lands.
   */
  static build(messageId: string, threadId: string, role: string, text: string): ReplyTo | undefined {
    const id = messageId.trim();
    if (id.length === 0 || id.startsWith('optimistic-')) {
      return undefined;
    }
    if (role !== 'user' && role !== 'assistant') {
      return undefined;
    }
    const reply = new ReplyTo();
    reply.messageId = id;
    reply.threadId = threadId.trim();
    reply.role = role;
    reply.excerpt = replyExcerpt(text);
    return reply;
  }

  /** A well-formed `replyTo` from untrusted metadata, or undefined. */
  static from(raw: Record<string, Object> | undefined): ReplyTo | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = stringAt(raw, 'messageId');
    if (id.length === 0 || id.length > MAX_ID_LENGTH || id.startsWith('optimistic-')) {
      return undefined;
    }
    const threadId = stringAt(raw, 'threadId');
    if (threadId.length > MAX_ID_LENGTH) {
      return undefined;
    }
    const reply = new ReplyTo();
    reply.messageId = id;
    reply.threadId = threadId;
    reply.role = stringAt(raw, 'role') === 'user' ? 'user' : 'assistant';
    reply.excerpt = replyExcerpt(stringAt(raw, 'excerpt'));
    const cite = raw['cite'];
    if (cite !== undefined && typeof cite === 'object') {
      reply.cite = Cite.from(cite as Record<string, Object>);
    }
    return reply;
  }

  /** The wire shape both phone clients send (`ThreadSocket` `reply.json`). */
  json(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['messageId'] = this.messageId;
    out['threadId'] = this.threadId;
    out['role'] = this.role;
    out['excerpt'] = this.excerpt;
    return out;
  }

  /** Whether the reader can point a reply at this row at all. */
  canReply(): boolean {
    return this.messageId.length > 0 && !this.messageId.startsWith('optimistic-');
  }
}

/** The passage a reply quotes, with a little of its context (`metadata.cite`). */
export class Cite {
  messageId: string = '';
  threadId: string = '';
  /** The passage itself, as the reader selected it. */
  text: string = '';
  /** The user's reply to this passage alone, when the composer carries one. */
  note: string = '';

  /** A cite of `passage` inside `messageId`'s message. */
  static build(messageId: string, threadId: string, passage: string): Cite | undefined {
    const id = messageId.trim();
    const text = replyExcerpt(passage);
    if (id.length === 0 || id.startsWith('optimistic-') || text.length === 0) {
      return undefined;
    }
    const cite = new Cite();
    cite.messageId = id;
    cite.threadId = threadId.trim();
    cite.text = text;
    return cite;
  }

  static from(raw: Record<string, Object> | undefined): Cite | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const id = stringAt(raw, 'messageId');
    const text = stringAt(raw, 'text');
    if (id.length === 0 || id.length > MAX_ID_LENGTH || text.length === 0) {
      return undefined;
    }
    const cite = new Cite();
    cite.messageId = id;
    cite.threadId = stringAt(raw, 'threadId');
    cite.text = replyExcerpt(text);
    cite.note = stringAt(raw, 'note').substring(0, CITE_NOTE_MAX);
    return cite;
  }

  json(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['messageId'] = this.messageId;
    out['threadId'] = this.threadId;
    out['text'] = this.text;
    if (this.note.length > 0) {
      out['note'] = this.note;
    }
    return out;
  }
}

/**
 * What the composer is currently doing, as both phone models track it:
 *   - `editing` holds the message an edit replaces and the reply it carried;
 *   - `replying` holds the reply (or quote) the next send carries.
 * An edit owns the field: a reply cannot start while one is open, and an
 * edit keeps the reply the original message carried.
 */
export class ComposerMarks {
  /** The message text an edit replaces, and the reply it carried. */
  editingId: string | undefined = undefined;
  editingText: string = '';
  editingReply: ReplyTo | undefined = undefined;
  /** The reply (or quote) the next send carries. */
  replying: ReplyTo | undefined = undefined;

  /** Begins an edit of one message; a reply in the field is dropped, as iOS does. */
  beginEdit(messageId: string, text: string, reply: ReplyTo | undefined): void {
    this.replying = undefined;
    this.editingId = messageId;
    this.editingText = text;
    this.editingReply = reply;
  }

  cancelEdit(): void {
    this.editingId = undefined;
    this.editingText = '';
    this.editingReply = undefined;
  }

  isEditing(): boolean {
    return this.editingId !== undefined && this.editingId.length > 0;
  }

  /** Replies to `message`, unless an edit owns the field. */
  beginReply(messageId: string, threadId: string, role: string, text: string): boolean {
    if (this.isEditing()) {
      return false;
    }
    const reply = ReplyTo.build(messageId, threadId, role, text);
    if (reply === undefined) {
      return false;
    }
    this.replying = reply;
    return true;
  }

  /** Replies to a selected passage of `message`. */
  beginQuote(messageId: string, threadId: string, role: string, text: string, passage: string): boolean {
    if (this.isEditing()) {
      return false;
    }
    const reply = ReplyTo.build(messageId, threadId, role, text);
    if (reply === undefined) {
      return false;
    }
    reply.cite = Cite.build(messageId, threadId, passage);
    this.replying = reply;
    return true;
  }

  cancelReply(): void {
    this.replying = undefined;
  }

  /** The reply the send carries, cleared as the composer takes it. */
  takeReply(): ReplyTo | undefined {
    const reply = this.replying;
    this.replying = undefined;
    return reply;
  }
}

/** One line, at most `EXCERPT_MAX` characters, as `replyExcerpt` builds it. */
export function replyExcerpt(text: string): string {
  const oneLine = text.split(/\s+/).filter((word: string) => word.length > 0).join(' ');
  if (oneLine.length <= EXCERPT_MAX) {
    return oneLine;
  }
  return `${oneLine.substring(0, EXCERPT_MAX - 1).trimEnd()}…`;
}

/**
 * Slice text using ArkUI's selection offsets. Text selection reports UTF-16
 * offsets, the same indexing used by ArkTS strings; clamp stale or malformed
 * ranges because a message can stream or be replaced while its sheet is open.
 */
export function selectedPassage(text: string, start: number, end: number): string {
  if (!Number.isFinite(start) || !Number.isFinite(end)) {
    return '';
  }
  const lower = Math.max(0, Math.min(text.length, Math.min(start, end)));
  const upper = Math.max(lower, Math.min(text.length, Math.max(start, end)));
  return text.substring(lower, upper).trim();
}

function stringAt(raw: Record<string, Object>, key: string): string {
  const value = raw[key];
  return typeof value === 'string' ? (value as string).trim() : '';
}
