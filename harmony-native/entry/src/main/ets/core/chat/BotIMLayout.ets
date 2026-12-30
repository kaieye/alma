import { ChatMessageDto } from '../networking/AlmaApi';

/** The messenger placement of one visible bot DM / room message. */
export class BotIMRowLayout {
  readonly sendKey: string;
  readonly self: boolean;
  readonly room: boolean;
  readonly groupHead: boolean;
  groupTail: boolean = true;
  readonly gap: number;
  readonly stamp: string | undefined;
  readonly authorId: string;
  readonly authorName: string;
  readonly authorAvatar: string;
  readonly authorColor: string;
  readonly ran: string | undefined;
  readonly visibleText: string;

  constructor(sendKey: string, self: boolean, room: boolean, groupHead: boolean, gap: number,
    stamp: string | undefined, authorId: string, authorName: string, authorAvatar: string,
    authorColor: string, ran: string | undefined, visibleText: string) {
    this.sendKey = sendKey;
    this.self = self;
    this.room = room;
    this.groupHead = groupHead;
    this.gap = gap;
    this.stamp = stamp;
    this.authorId = authorId;
    this.authorName = authorName;
    this.authorAvatar = authorAvatar;
    this.authorColor = authorColor;
    this.ran = ran;
    this.visibleText = visibleText;
  }
}

/**
 * The two phone clients' bot messenger rules: 2 minute sender groups, a
 * centered time after a 5 minute pause or at a local day boundary, and no
 * bubbles for messages that carry only internal activity.
 */
export class BotIMLayout {
  static readonly IN_GROUP_GAP: number = 4;
  static readonly BETWEEN_GROUPS_GAP: number = 16;
  static readonly RUN_GAP_MS: number = 120000;
  static readonly STAMP_GAP_MS: number = 300000;

  static ran(bot: string, harness: string, model: string): string | undefined {
    if (harness.length === 0) return undefined;
    if (model.length === 0 || model === harness) return harness === bot ? undefined : harness;
    return harness === bot ? model : `${harness} · ${model}`;
  }

  static rows(messages: ChatMessageDto[], room: boolean): BotIMRowLayout[] {
    const out: BotIMRowLayout[] = [];
    let previous: ChatMessageDto | undefined = undefined;
    let previousSender = '';
    for (const message of messages) {
      const visibleText = BotIMLayout.visibleText(message);
      if (!BotIMLayout.draws(message, visibleText)) continue;
      const self = message.role === 'user';
      const authorId = self ? '' : message.botAuthorId;
      const authorName = self ? '' : message.botAuthorName;
      const ran = BotIMLayout.ran(authorName, message.botAuthorHarness, message.botAuthorModelName);
      const sender = self ? 'you' : `bot:${authorId.length > 0 ? authorId : authorName}` +
        (room ? `\n${ran ?? ''}` : '');
      let gap = BotIMLayout.BETWEEN_GROUPS_GAP;
      let stamp: string | undefined = undefined;
      if (previous === undefined) {
        stamp = BotIMLayout.stamp(message.createdAt);
      } else {
        const earlier = Date.parse(previous.createdAt);
        const current = Date.parse(message.createdAt);
        const delta = current - earlier;
        const sameDay = !Number.isNaN(earlier) && !Number.isNaN(current) &&
          BotIMLayout.dayKey(earlier) === BotIMLayout.dayKey(current);
        if (!Number.isNaN(delta) && (delta > BotIMLayout.STAMP_GAP_MS || !sameDay)) {
          stamp = BotIMLayout.stamp(message.createdAt);
        } else if (!Number.isNaN(delta) && Math.abs(delta) <= BotIMLayout.RUN_GAP_MS && sender === previousSender) {
          gap = BotIMLayout.IN_GROUP_GAP;
        }
      }
      const row = new BotIMRowLayout(message.sendKey(), self, room,
        gap !== BotIMLayout.IN_GROUP_GAP, gap, stamp, authorId, authorName,
        self ? '' : message.botAuthorAvatar, self ? '' : message.botAuthorColor, ran, visibleText);
      if (gap === BotIMLayout.IN_GROUP_GAP && out.length > 0) out[out.length - 1].groupTail = false;
      out.push(row);
      previous = message;
      previousSender = sender;
    }
    return out;
  }

  static visibleText(message: ChatMessageDto): string {
    const placeholder = /^[ \t]*\*?[ \t]*\[Tool:[ \t]*[\w.\- ]+\][ \t]*\*?[ \t]*$/gm;
    if (!message.text.includes('[Tool:')) return message.text.trim();
    return message.text.replace(placeholder, '').replace(/\n(?:[ \t]*\n){2,}/g, '\n\n').trim();
  }

  private static draws(message: ChatMessageDto, text: string): boolean {
    if (message.role !== 'user' && message.role !== 'assistant') return false;
    if (message.isCompactionSummary || message.isCompactionIndicator || message.isHiddenRepeat ||
      message.isSilentReply || message.isPersonalNudge || message.isRecoveryInjected) return false;
    const hasText = text.length > 0;
    const file = message.attachments.length > 0;
    const voice = message.voice !== undefined;
    const widget = message.tools.some((tool) => tool.widgetHTML.length > 0);
    return hasText || file || voice || widget;
  }

  private static dayKey(timestamp: number): string {
    const date = new Date(timestamp);
    return `${date.getFullYear()}-${date.getMonth()}-${date.getDate()}`;
  }

  private static stamp(raw: string): string | undefined {
    const timestamp = Date.parse(raw);
    if (Number.isNaN(timestamp)) return undefined;
    const date = new Date(timestamp);
    const hour = String(date.getHours()).padStart(2, '0');
    const minute = String(date.getMinutes()).padStart(2, '0');
    return `${hour}:${minute}`;
  }
}
