import { AgentChatItem, AgentChatKind } from './HerdrModels';

/** One finished Herdr turn and the words the agent answered. */
export class AgentReplyTurn {
  readonly id: string;
  readonly reply: string;
  readonly ask: string;

  constructor(id: string, reply: string, ask: string) {
    this.id = id;
    this.reply = reply;
    this.ask = ask;
  }
}

/** Suggested next prompts, ported from both phone clients' AgentReplies. */
export class AgentReplies {
  static readonly LIMIT: number = 3;

  /** Suggestion first, then model replies, with case-insensitive deduplication. */
  static chips(suggestion: string | undefined, replies: string[]): string[] {
    const candidates: string[] = [];
    if (suggestion !== undefined) candidates.push(AgentReplies.stripCode(suggestion));
    for (const reply of replies) candidates.push(reply);
    const out: string[] = [];
    for (const raw of candidates) {
      const value = raw.trim();
      if (value.length === 0 || out.length >= AgentReplies.LIMIT) continue;
      const key = value.toLowerCase();
      if (!out.some((item: string) => item.toLowerCase() === key)) out.push(value);
    }
    return out;
  }

  /** Suggestion plus offers found in the last assistant message. */
  static chipsFromText(suggestion: string | undefined, lastReply: string | undefined): string[] {
    return AgentReplies.chips(suggestion, AgentReplies.offers(lastReply ?? ''));
  }

  /** The last assistant turn only when no user message followed it. */
  static lastTurn(items: AgentChatItem[]): AgentReplyTurn | undefined {
    let assistant = -1;
    for (let i = items.length - 1; i >= 0; i--) {
      const item = items[i];
      if (item.kind === AgentChatKind.Assistant && item.text.trim().length > 0) {
        assistant = i;
        break;
      }
    }
    if (assistant < 0) return undefined;
    for (let i = items.length - 1; i > assistant; i--) {
      if (items[i].kind === AgentChatKind.User) return undefined;
    }
    let ask = '';
    for (let i = assistant - 1; i >= 0; i--) {
      const item = items[i];
      if (item.kind === AgentChatKind.User && !item.queued) {
        ask = item.text;
        break;
      }
    }
    const reply = items[assistant];
    return new AgentReplyTurn(reply.id, reply.text, ask);
  }

  /** POST /api/herdr/replies: undefined means use local offer parsing. */
  static answer(value: Object | undefined): string[] | undefined {
    if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
      return undefined;
    }
    const raw = value as Record<string, Object>;
    if (raw['error'] !== undefined) return undefined;
    if (raw['made'] === true) {
      const replies = raw['replies'];
      const out: string[] = [];
      if (Array.isArray(replies)) {
        for (const entry of replies as Object[]) {
          if (typeof entry !== 'string') continue;
          const text = (entry as string).trim();
          if (text.length > 0) out.push(text);
        }
      }
      return out;
    }
    return raw['reason'] === 'off' ? [] : undefined;
  }

  /** Extracts concise follow-up prompts from explicit Chinese or English offers. */
  static offers(text: string): string[] {
    const out: string[] = [];
    for (const sentence of AgentReplies.sentences(AgentReplies.stripCode(text))) {
      const offer = AgentReplies.offer(sentence);
      if (offer === undefined || out.indexOf(offer) >= 0) continue;
      out.push(offer);
      if (out.length >= AgentReplies.LIMIT) break;
    }
    return out;
  }

  private static readonly zhTriggers: string[] = [
    '需要的话我可以', '如果需要我可以', '我也可以', '我还可以', '我可以再', '要不要我', '需要我', '我可以', '要我', '要不要'
  ];
  private static readonly zhAskOnly: string[] = ['要不要我', '需要我', '要我', '要不要'];
  private static readonly zhAfter: string[] = ['的话', '愿意', '如果', '要是', '另外', '然后', '接下来', '下一步', '此外', '或者', '所以', '现在', '之后', '你'];
  private static readonly zhLeads: string[] = ['再帮你', '帮你', '顺手', '顺便', '再', '直接', '接着', '继续'];
  private static readonly zhNonOffers: string[] = ['确认', '肯定', '保证', '看到', '看出', '想到', '推测', '判断', '说明', '告诉你', '理解', '说'];
  private static readonly enTriggers: string[] = [
    'would you like me to ', 'do you want me to ', 'let me know if you\'d like me to ', 'let me know if you want me to ',
    'if you\'d like, i can ', 'if you want, i can ', 'if you like, i can ', 'want me to ', 'should i ', 'shall i ',
    'i can also ', 'i could also ', 'i can ', 'i could '
  ];
  private static readonly enClauseOnly: string[] = ['i can also ', 'i could also ', 'i can ', 'i could '];
  private static readonly enNonOffers: string[] = ['confirm', 'see ', 'tell ', 'say ', 'understand', 'not ', 'only ', 'think', 'imagine', 'guess', 'also see'];

  private static stripCode(text: string): string {
    let value = text.replace(/```[\s\S]*?```/g, '\n');
    value = AgentReplies.replaceGroups(value, /`([^`\n]*)`/g, [1]);
    value = AgentReplies.replaceGroups(value, /\[([^\]\n]*)\]\([^\n)]*\)/g, [1]);
    value = AgentReplies.replaceGroups(value, /\*\*(.+?)\*\*|__(.+?)__|~~(.+?)~~/g, [1, 2, 3]);
    value = AgentReplies.replaceGroups(value, /(^|[^\w*])\*([^\s*][^*\n]*?)\*/g, [1, 2]);
    return value;
  }

  /** Replaces Markdown wrappers with the first populated capture group. */
  private static replaceGroups(text: string, pattern: RegExp, groups: number[]): string {
    let result = '';
    let cursor = 0;
    pattern.lastIndex = 0;
    while (true) {
      const match = pattern.exec(text);
      if (match === null) break;
      result += text.substring(cursor, match.index);
      let replacement = '';
      for (const group of groups) {
        if (match[group] !== undefined) {
          replacement += match[group];
          break;
        }
      }
      result += replacement;
      cursor = match.index + match[0].length;
      if (match[0].length === 0) pattern.lastIndex++;
    }
    return result + text.substring(cursor);
  }

  private static sentences(text: string): string[] {
    const out: string[] = [];
    let current = '';
    for (let i = 0; i < text.length; i++) {
      const ch = text.charAt(i);
      if (ch === '\n' || ch === '。' || ch === '！' || ch === '？' || ch === '?' || ch === '!') {
        if (ch === '？' || ch === '?') current += '?';
        out.push(current);
        current = '';
      } else if (ch === '.' && (current.length === 0 || !/[0-9]/.test(current.charAt(current.length - 1)))) {
        // A decimal or version such as 0.4.1444 stays in one sentence.
        out.push(current);
        current = '';
      } else {
        current += ch;
      }
    }
    out.push(current);
    const cleaned: string[] = [];
    for (const raw of out) {
      const sentence = raw.trim().replace(/^[-*•>\s]+|^\d+[.)、]\s*/, '');
      if (sentence.length > 0) cleaned.push(sentence);
    }
    return cleaned;
  }

  private static zhClauseStart(before: string): boolean {
    if (before.length === 0) return true;
    const last = before.charAt(before.length - 1);
    if ('，,：:；;、（( '.indexOf(last) >= 0) return true;
    return AgentReplies.zhAfter.some((suffix: string) => before.endsWith(suffix));
  }

  /** `found` distinguishes no Chinese trigger from a trigger that is not an offer. */
  private static zhOffer(sentence: string): { found: boolean; value: string } {
    const asks = sentence.endsWith('?');
    for (let i = 0; i < sentence.length; i++) {
      const tail = sentence.substring(i);
      for (const trigger of AgentReplies.zhTriggers) {
        if (!tail.startsWith(trigger) || !AgentReplies.zhClauseStart(sentence.substring(0, i))) continue;
        let rest = tail.substring(trigger.length);
        if (rest.startsWith('们') || (AgentReplies.zhAskOnly.indexOf(trigger) >= 0 && !asks)) continue;
        for (const lead of AgentReplies.zhLeads) {
          if (rest.startsWith(lead) && rest.length > lead.length + 3) {
            rest = rest.substring(lead.length);
            break;
          }
        }
        if (AgentReplies.zhNonOffers.some((prefix: string) => rest.startsWith(prefix))) return { found: true, value: '' };
        rest = rest.replace(/(吗|呢|吧|嘛)?\??$/, '').replace(/[，,]\s*(你看|你觉得|要不要|如何|怎么样|可以吗|好吗).*$/, '');
        return { found: true, value: AgentReplies.tidy(rest, true) ?? '' };
      }
    }
    return { found: false, value: '' };
  }

  private static offer(sentence: string): string | undefined {
    const chinese = AgentReplies.zhOffer(sentence);
    if (chinese.found) return chinese.value.length > 0 ? chinese.value : undefined;
    let lower = '';
    for (let i = 0; i < sentence.length; i++) {
      const ch = sentence.charAt(i);
      if (ch === '’') {
        lower += "'";
      } else {
        const folded = ch.toLowerCase();
        lower += folded.length === 1 ? folded : ch;
      }
    }
    for (const trigger of AgentReplies.enTriggers) {
      let from = 0;
      while (from < lower.length) {
        const start = lower.indexOf(trigger, from);
        if (start < 0) break;
        from = start + 1;
        if (start > 0) {
          if (AgentReplies.enClauseOnly.indexOf(trigger) >= 0) {
            const before = lower.substring(0, start).replace(/\s+$/, '');
            if (before.length > 0 && ',;:(—–'.indexOf(before.charAt(before.length - 1)) < 0) continue;
          } else if (' ,('.indexOf(lower.charAt(start - 1)) < 0) {
            continue;
          }
        }
        let rest = sentence.substring(start + trigger.length);
        const restLower = rest.toLowerCase();
        if (AgentReplies.enNonOffers.some((prefix: string) => restLower.startsWith(prefix))) return undefined;
        rest = rest.replace(/\s*\??$/, '').replace(/\s+(if you (like|want|'d like)|too|as well|next|for you|instead)\s*$/i, '')
          .replace(/\s*[,—–-]\s*(just )?let me know.*$/i, '');
        return AgentReplies.tidy(rest, false);
      }
    }
    return undefined;
  }

  private static tidy(raw: string, chinese: boolean): string | undefined {
    let value = raw.replace(/^[\s，,：:；;]+|[\s，,：:；;]+$/g, '');
    if (value.length < (chinese ? 2 : 4) || value.length > 120) return undefined;
    if (!chinese && value.length > 0) value = value.charAt(0).toUpperCase() + value.substring(1);
    return value;
  }
}
