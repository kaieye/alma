/** One server-held message that will be sent to a chat at a chosen time. */
export class ScheduledSend {
  static readonly MAX_AHEAD_MS: number = 30 * 24 * 60 * 60 * 1000;

  readonly text: string;
  readonly at: number;

  constructor(text: string, at: number) {
    this.text = text;
    this.at = at;
  }

  static from(raw: Record<string, Object> | undefined): ScheduledSend | undefined {
    if (raw === undefined) {
      return undefined;
    }
    const text = raw['text'];
    const at = raw['at'];
    if (typeof text !== 'string' || text.trim().length === 0 || typeof at !== 'number' ||
      !Number.isFinite(at) || at <= 0) {
      return undefined;
    }
    return new ScheduledSend(text, at);
  }

  static fromMetadata(metadata: Record<string, Object> | undefined): ScheduledSend | undefined {
    if (metadata === undefined) {
      return undefined;
    }
    const raw = metadata['scheduledSend'];
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return undefined;
    }
    return ScheduledSend.from(raw as Record<string, Object>);
  }

  /** The selected chat's scheduled-send route. */
  static path(threadId: string): string {
    return `/api/threads/${encodeURIComponent(threadId)}/scheduled-send`;
  }

  /** Wire body shared with `electron/scheduledSend.ts`. */
  static requestBody(text: string, at: number): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['text'] = text;
    body['at'] = at;
    return body;
  }

  /** A local date and time, with the date omitted for today. */
  static whenText(at: number, now: number = Date.now()): string {
    const date = new Date(at);
    const today = new Date(now);
    const time = date.toLocaleTimeString();
    if (date.getFullYear() === today.getFullYear() && date.getMonth() === today.getMonth() &&
      date.getDate() === today.getDate()) {
      return time;
    }
    return `${date.toLocaleDateString()} · ${time}`;
  }

  /** Keep date-picker choices inside the host's 30-day validation window. */
  static pickerTime(at: number, now: number = Date.now()): number {
    return Math.min(Math.max(at, now + 60_000), now + ScheduledSend.MAX_AHEAD_MS);
  }
}
