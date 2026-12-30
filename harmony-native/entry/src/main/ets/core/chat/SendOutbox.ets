import { ReplyTo } from './MessageReply';
import { VoiceSend } from './VoiceNote';

/** The recoverable portion of a send, scoped by the caller to a host and thread. */
export class OutboxEntry {
  readonly id: string;
  readonly text: string;
  readonly at: number;
  readonly model: string;
  readonly effort: string;
  readonly reply: ReplyTo | undefined;
  readonly voice: VoiceSend | undefined;

  constructor(id: string, text: string, at: number, model: string, effort: string, reply: ReplyTo | undefined,
    voice?: VoiceSend) {
    this.id = id;
    this.text = text;
    this.at = at;
    this.model = model;
    this.effort = effort;
    this.reply = reply;
    this.voice = voice;
  }
}

export class SendOutbox {
  private static readonly MAX_AGE_MS: number = 7 * 24 * 60 * 60 * 1000;

  static encode(entries: OutboxEntry[]): string {
    return JSON.stringify(entries.filter((entry: OutboxEntry) => entry.text.trim().length > 0 || entry.voice !== undefined));
  }

  static decode(value: string, now: number = Date.now()): OutboxEntry[] {
    let rows: Object;
    try {
      rows = JSON.parse(value) as Object;
    } catch (_) {
      return [];
    }
    if (!Array.isArray(rows)) {
      return [];
    }
    const entries = new Map<string, OutboxEntry>();
    for (const value of rows as Object[]) {
      if (value === null || typeof value !== 'object') {
        continue;
      }
      const row = value as Record<string, Object>;
      const id = row['id'];
      const text = row['text'];
      const at = row['at'];
      const voice = VoiceSend.from(row['voice']);
      if (typeof id !== 'string' || !id.startsWith('optimistic-') || typeof text !== 'string'
        || (text.trim().length === 0 && voice === undefined) || typeof at !== 'number' || !Number.isFinite(at)
        || at <= now - SendOutbox.MAX_AGE_MS) {
        continue;
      }
      const model = row['model'];
      const effort = row['effort'];
      const reply = row['reply'];
      entries.set(id, new OutboxEntry(id, text, at, typeof model === 'string' ? model : '',
        typeof effort === 'string' ? effort : '', reply !== null && typeof reply === 'object'
          ? ReplyTo.from(reply as Record<string, Object>) : undefined, voice));
    }
    return Array.from(entries.values());
  }

  static scope(hostId: string, threadId: string): string {
    if (hostId.length === 0 || threadId.length === 0) {
      return '';
    }
    return `host-${encodeURIComponent(hostId)}/thread-${encodeURIComponent(threadId)}.json`;
  }

  /** Destination entries win when a draft send with the same id was already moved. */
  static merge(destination: OutboxEntry[], moved: OutboxEntry[]): OutboxEntry[] {
    const entries = new Map<string, OutboxEntry>();
    for (const entry of destination) entries.set(entry.id, entry);
    for (const entry of moved) {
      if (!entries.has(entry.id)) entries.set(entry.id, entry);
    }
    return Array.from(entries.values());
  }
}

export enum SendDecision {
  Keep,
  Recheck,
  WaitForEcho,
  Resend,
  ShowRetry
}

/** The iOS/Android SendSettle timing policy. The send keeps its identity on every attempt. */
export class SendAttempt {
  static readonly GRACE_MS: number = 5000;
  static readonly WATCH_MS: number = 15000;
  private static readonly MAX_CHECKS: number = 4;
  private static readonly MAX_RESENDS: number = 2;

  writtenAt: number = 0;
  session: number = 0;
  checks: number = 0;
  resends: number = 0;
  checkAfter: number = 0;

  wrote(session: number, now: number): void {
    this.session = session;
    this.writtenAt = now;
    this.checks = 0;
    this.checkAfter = now + SendAttempt.WATCH_MS;
  }

  settle(requestedAt: number, requestSession: number, session: number, now: number): SendDecision {
    if (this.session === 0 || session === 0 || requestSession !== session) {
      return SendDecision.Keep;
    }
    const sameSession = this.session === session;
    const provableAt = this.writtenAt + SendAttempt.GRACE_MS;
    if (requestedAt < provableAt) {
      if (sameSession) {
        return SendDecision.Keep;
      }
      this.checkAfter = Math.max(now + 500, provableAt);
      return SendDecision.Recheck;
    }
    if (!sameSession) {
      this.checkAfter = 0;
      if (this.resends >= SendAttempt.MAX_RESENDS) {
        return SendDecision.ShowRetry;
      }
      return SendDecision.Resend;
    }
    this.checks += 1;
    this.checkAfter = this.checks < SendAttempt.MAX_CHECKS ? now + SendAttempt.WATCH_MS : 0;
    return this.checkAfter > 0 ? SendDecision.Recheck : SendDecision.WaitForEcho;
  }
}
