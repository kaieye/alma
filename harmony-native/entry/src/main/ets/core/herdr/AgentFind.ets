import { AgentChatItem, AgentChatKind } from './HerdrModels';
import { BoardContextFold } from './HerdrModel';

/** A nonoverlapping UTF-16 range in text. */
export class AgentFindRange {
  start: number = 0;
  length: number = 0;

  constructor(start: number, length: number) {
    this.start = start;
    this.length = length;
  }
}

/** One match in a pane transcript, oldest first. */
export class AgentFindHit {
  itemID: string = '';
  line: string = '';
  occurrence: number = 0;
  start: number = 0;
  length: number = 0;
  depth: number = 0;

  constructor(itemID: string, line: string, occurrence: number, start: number, length: number, depth: number) {
    this.itemID = itemID;
    this.line = line;
    this.occurrence = occurrence;
    this.start = start;
    this.length = length;
    this.depth = depth;
  }

  same(other: AgentFindHit): boolean {
    return this.itemID === other.itemID && this.line === other.line && this.occurrence === other.occurrence;
  }
}

/** A text run used to draw every hit and the selected hit. */
export class AgentFindSegment {
  text: string = '';
  marked: boolean = false;
  current: boolean = false;

  constructor(text: string, marked: boolean, current: boolean) {
    this.text = text;
    this.marked = marked;
    this.current = current;
  }
}

class AgentFindMapped {
  key: string = '';
  start: number[] = [];
  end: number[] = [];
}

/** In-chat find, matching iOS AgentFind / Android AgentFind. */
export class AgentFind {
  private static readonly QUOTES: Map<string, string> = new Map<string, string>([
    ['‘', "'"], ['’', "'"], ['‚', "'"], ['‛', "'"], ['′', "'"],
    ['“', '"'], ['”', '"'], ['„', '"'], ['‟', '"'], ['″', '"']
  ]);
  private static readonly MARK: RegExp = /\p{M}/u;
  private static readonly MARKS: RegExp = /\p{M}+/gu;

  /** A word's accents and curly quote style don't change what it matches. */
  static fold(text: string): string {
    let out = '';
    for (const scalar of text) out += AgentFind.QUOTES.get(scalar) ?? scalar;
    return out.normalize('NFD').replace(AgentFind.MARKS, '').toLowerCase();
  }

  /** Maps each folded UTF-16 unit back to the original range. */
  private static mapped(text: string): AgentFindMapped {
    const mapped = new AgentFindMapped();
    let sourceAt = 0;
    let folded = '';
    while (sourceAt < text.length) {
      const start = sourceAt;
      const cp = text.codePointAt(sourceAt) ?? 0;
      let chunk = String.fromCodePoint(cp);
      sourceAt += chunk.length;
      while (sourceAt < text.length) {
        const next = String.fromCodePoint(text.codePointAt(sourceAt) ?? 0);
        if (!AgentFind.MARK.test(next)) break;
        chunk += next;
        sourceAt += next.length;
      }
      let quote = '';
      for (const scalar of chunk) quote += AgentFind.QUOTES.get(scalar) ?? scalar;
      const keyPart = quote.normalize('NFD').replace(AgentFind.MARKS, '').toLowerCase();
      folded += keyPart;
      for (let i = 0; i < keyPart.length; i++) {
        mapped.start.push(start);
        mapped.end.push(sourceAt);
      }
    }
    mapped.key = folded;
    return mapped;
  }

  /** Every nonoverlapping match in text, with ranges in the original text. */
  static ranges(query: string, text: string): AgentFindRange[] {
    const needle = AgentFind.fold(query.trim());
    if (needle.length === 0 || text.length === 0) return [];
    const hay = AgentFind.mapped(text);
    const out: AgentFindRange[] = [];
    let from = 0;
    while (from < hay.key.length) {
      const at = hay.key.indexOf(needle, from);
      if (at < 0) break;
      const last = at + needle.length - 1;
      const start = hay.start[at];
      const end = hay.end[last];
      if (start !== undefined && end !== undefined && end > start) out.push(new AgentFindRange(start, end - start));
      from = last + 1;
    }
    return out;
  }

  /** Text exposed by the user/assistant bubble; transient tools aren't find hits. */
  static shown(item: AgentChatItem): string | undefined {
    if (item.kind === AgentChatKind.User) return BoardContextFold.shown(item.text);
    if (item.kind === AgentChatKind.Assistant) return item.text;
    return undefined;
  }

  static hits(query: string, items: AgentChatItem[]): AgentFindHit[] {
    const asked = query.trim();
    if (asked.length === 0) return [];
    const out: AgentFindHit[] = [];
    for (const item of items) {
      const text = AgentFind.shown(item);
      if (text === undefined || text.length === 0) continue;
      let offset = 0;
      for (const line of text.split('\n')) {
        const ranges = AgentFind.ranges(asked, line);
        for (let i = 0; i < ranges.length; i++) {
          const range = ranges[i];
          out.push(new AgentFindHit(item.id, line, i, offset + range.start, range.length,
            (offset + range.start) / Math.max(1, text.length)));
        }
        offset += line.length + 1;
      }
    }
    return out;
  }

  static segments(text: string, query: string, currentStart: number, currentLength: number): AgentFindSegment[] {
    const ranges = AgentFind.ranges(query, text);
    if (ranges.length === 0) return [new AgentFindSegment(text, false, false)];
    const out: AgentFindSegment[] = [];
    let at = 0;
    for (const range of ranges) {
      if (range.start > at) out.push(new AgentFindSegment(text.substring(at, range.start), false, false));
      out.push(new AgentFindSegment(text.substring(range.start, range.start + range.length), true,
        range.start === currentStart && range.length === currentLength));
      at = range.start + range.length;
    }
    if (at < text.length) out.push(new AgentFindSegment(text.substring(at), false, false));
    return out;
  }
}
