export class StreamTextPart {
  index: number = 0;
  reasoning: boolean = false;
  text: string = '';
}

/** Per-text-part reveal state; reasoning and tool parts remain untouched. */
class TextRevealPace {
  speed: number = 45;
  current: number = 45;
  remainder: number = 0;
}

/** A range written on one frame, fading over Android ComingUp's 240 ms. */
class TextRevealFade {
  from: number = 0;
  until: number = 0;
  at: number = 0;
}

class TextDelta {
  sequence: number = 0;
  epoch: string = '';
  type: string = '';
  index: number = -1;
  text: string = '';
  part: StreamTextPart | undefined = undefined;

  static from(raw: Record<string, Object>): TextDelta | undefined {
    const type = raw['type'];
    if (typeof type !== 'string' || type === 'tool_output_streaming'
      || (type === 'part_update' && raw['partIndex'] === -1 && typeof raw['toolCallId'] === 'string')) {
      return undefined;
    }
    const delta = new TextDelta();
    delta.type = type;
    const sequence = raw['seq'];
    delta.sequence = typeof sequence === 'number' && Number.isInteger(sequence) && sequence > 0 ? sequence : 0;
    const index = raw['partIndex'];
    delta.index = typeof index === 'number' && Number.isInteger(index) && index >= 0 ? index : -1;
    const epoch = raw['streamEpoch'];
    delta.epoch = typeof epoch === 'string' ? epoch : '';
    const text = raw['text'];
    delta.text = typeof text === 'string' ? text : '';
    const part = raw['part'];
    if (type === 'part_add' && part !== null && typeof part === 'object') {
      const record = part as Record<string, Object>;
      const kind = record['type'];
      const text = record['text'];
      if (delta.index >= 0 && (kind === 'text' || kind === 'reasoning' || kind === 'reasoning_text')) {
        delta.part = new StreamTextPart();
        delta.part.index = delta.index;
        delta.part.reasoning = kind !== 'text';
        delta.part.text = typeof text === 'string' ? text : '';
      }
    }
    return delta;
  }
}

/** Orders all in-band deltas and renders the text and reasoning parts they update. */
export class ChatTextStream {
  private static readonly MAX_PENDING: number = 512;
  private static readonly REVEAL_MIN_CPS: number = 45;
  private static readonly REVEAL_CATCH_UP_S: number = 0.6;
  private static readonly REVEAL_CATCH_UP_MAX_S: number = 2.4;
  private static readonly REVEAL_EASE_S: number = 0.12;
  private parts: Map<number, StreamTextPart> = new Map();
  private pending: Map<number, TextDelta> = new Map();
  private revealed: Map<number, number> = new Map();
  private revealPaces: Map<number, TextRevealPace> = new Map();
  private fades: Map<number, TextRevealFade[]> = new Map();
  private retiredEpochs: Set<string> = new Set();
  private epoch: string = '';
  private sequence: number = 0;
  private ended: boolean = false;
  private firstRevealFelt: boolean = false;
  private firstRevealHapticPending: boolean = false;

  hasGap(): boolean {
    return this.pending.size > 0;
  }

  watermark(): number {
    return this.sequence;
  }

  streamEpoch(): string {
    return this.epoch;
  }

  /** A snapshot can bridge a gap when its watermark covers the missing frames. */
  seed(parts: StreamTextPart[], epoch: string, sequence: number | undefined): boolean {
    if (epoch.length > 0 && this.retiredEpochs.has(epoch)) {
      return false;
    }
    const differentEpoch = epoch.length > 0 && this.epoch.length > 0 && epoch !== this.epoch;
    if (!differentEpoch && sequence !== undefined && sequence < this.sequence) {
      return false;
    }
    if (differentEpoch) {
      this.retiredEpochs.add(this.epoch);
      this.pending.clear();
      this.revealed.clear();
      this.revealPaces.clear();
      this.fades.clear();
      this.sequence = 0;
      this.ended = false;
    }
    if (epoch.length > 0) {
      this.epoch = epoch;
    }
    this.parts.clear();
    const textIndices: Set<number> = new Set<number>();
    for (const part of parts) {
      this.parts.set(part.index, part);
      if (!part.reasoning) {
        textIndices.add(part.index);
        if (!this.revealed.has(part.index)) {
          this.revealed.set(part.index, 0);
          this.revealPaces.set(part.index, new TextRevealPace());
        } else {
          this.revealed.set(part.index, Math.min(this.revealed.get(part.index) ?? 0, part.text.length));
          this.trimFades(part.index, part.text.length);
        }
      } else {
        this.revealed.delete(part.index);
        this.revealPaces.delete(part.index);
        this.fades.delete(part.index);
      }
    }
    for (const index of this.revealed.keys()) {
      if (!textIndices.has(index)) {
        this.revealed.delete(index);
        this.revealPaces.delete(index);
        this.fades.delete(index);
      }
    }
    if (sequence !== undefined) {
      this.sequence = sequence;
      for (const index of this.pending.keys()) {
        if (index <= sequence) {
          this.pending.delete(index);
        }
      }
      this.drain();
    }
    return true;
  }

  finish(parts: StreamTextPart[]): void {
    this.seed(parts, this.epoch, undefined);
    this.pending.clear();
    this.ended = true;
  }

  apply(raw: Object[]): boolean {
    if (this.ended) {
      return false;
    }
    let changed = false;
    for (const row of raw) {
      if (row === null || typeof row !== 'object') {
        continue;
      }
      const delta = TextDelta.from(row as Record<string, Object>);
      if (delta === undefined || (this.epoch.length > 0 && delta.epoch.length > 0 && delta.epoch !== this.epoch)) {
        continue;
      }
      if (delta.epoch.length > 0) {
        this.epoch = delta.epoch;
      }
      if (delta.sequence === 0) {
        if (this.sequence === 0 && !this.hasGap()) {
          changed = this.applyOne(delta) || changed;
        }
        continue;
      }
      if (delta.sequence <= this.sequence) {
        continue;
      }
      if (delta.sequence !== this.sequence + 1) {
        if (this.pending.size < ChatTextStream.MAX_PENDING) {
          this.pending.set(delta.sequence, delta);
        }
        continue;
      }
      changed = this.applyOne(delta) || changed;
      this.sequence = delta.sequence;
      changed = this.drain() || changed;
    }
    return changed;
  }

  textParts(): StreamTextPart[] {
    return Array.from(this.parts.values()).sort((first: StreamTextPart, second: StreamTextPart) => first.index - second.index);
  }

  hasRevealBacklog(): boolean {
    for (const part of this.parts.values()) {
      if (!part.reasoning && (this.revealed.get(part.index) ?? 0) < part.text.length) return true;
    }
    return false;
  }

  /**
   * Advances each visible prose part toward the received text. A short
   * backlog clears quickly; a long one is capped to the same catch-up window
   * as Android's TextPace, with a gentle ramp so network batches do not land
   * as whole paragraphs.
   */
  advanceReveal(deltaMs: number, now: number = Date.now()): boolean {
    const seconds = Math.max(0, Math.min(deltaMs, 1000)) / 1000;
    let changed = this.settleFades(now);
    if (seconds <= 0) return changed;
    for (const part of this.parts.values()) {
      if (part.reasoning || part.text.length === 0) continue;
      const shown = this.revealed.get(part.index) ?? 0;
      if (shown >= part.text.length) continue;
      let pace = this.revealPaces.get(part.index);
      if (pace === undefined) {
        pace = new TextRevealPace();
        this.revealPaces.set(part.index, pace);
      }
      const behind = part.text.length - shown;
      const catchUp = Math.min(ChatTextStream.REVEAL_CATCH_UP_MAX_S,
        ChatTextStream.REVEAL_CATCH_UP_S + behind / 900);
      pace.speed = Math.max(pace.speed, behind / catchUp);
      pace.current += (pace.speed - pace.current) * (1 - Math.exp(-seconds / ChatTextStream.REVEAL_EASE_S));
      const due = pace.current * seconds + pace.remainder;
      const count = Math.max(1, Math.floor(due));
      pace.remainder = Math.max(0, due - count);
      const next = Math.min(part.text.length, shown + count);
      this.revealed.set(part.index, next);
      const visibleFrom = ChatTextStream.safeCut(part.text, shown);
      const visibleUntil = ChatTextStream.safeCut(part.text, next);
      if (visibleUntil > visibleFrom) {
        this.noteFade(part.index, visibleFrom, visibleUntil, now);
        if (!this.firstRevealFelt) {
          this.firstRevealFelt = true;
          this.firstRevealHapticPending = true;
        }
      }
      if (next >= part.text.length) {
        pace.speed = ChatTextStream.REVEAL_MIN_CPS;
        pace.current = ChatTextStream.REVEAL_MIN_CPS;
        pace.remainder = 0;
      }
      changed = true;
    }
    return changed;
  }

  /** Per visible UTF-16 position; 1 is settled and 0 is just arriving. */
  fadeOpacity(index: number, position: number, now: number = Date.now()): number {
    let partIndex = index;
    if (partIndex < 0) {
      const first = this.textParts().find((part: StreamTextPart) => !part.reasoning);
      if (first === undefined) return 1;
      partIndex = first.index;
    }
    const ranges = this.fades.get(partIndex);
    if (ranges === undefined) return 1;
    for (const range of ranges) {
      if (position < range.from || position >= range.until) continue;
      const t = Math.max(0, Math.min(1, (now - range.at + 33) / ChatTextStream.FADE_MS));
      return 1 - (1 - t) * (1 - t);
    }
    return 1;
  }

  /** True while a just-written character still needs its 240 ms fade frame. */
  hasFadeBacklog(now: number = Date.now()): boolean {
    for (const ranges of this.fades.values()) {
      for (const range of ranges) {
        if (now - range.at < ChatTextStream.FADE_MS) return true;
      }
    }
    return false;
  }

  /** The first streamed reply words get Android TextPace's single landing tap. */
  takeFirstRevealHaptic(): boolean {
    const pending = this.firstRevealHapticPending;
    this.firstRevealHapticPending = false;
    return pending;
  }

  /** The text part as far as its prose has been written onto the page. */
  textForDisplay(index: number, text: string): string {
    let partIndex = index;
    if (partIndex < 0) {
      const first = this.textParts().find((part: StreamTextPart) => !part.reasoning);
      if (first === undefined) return text;
      partIndex = first.index;
    }
    const part = this.parts.get(partIndex);
    const shown = this.revealed.get(partIndex);
    if (part === undefined || part.reasoning || shown === undefined || shown >= text.length) return text;
    let safe = Math.max(0, Math.min(text.length, shown));
    if (safe > 0 && safe < text.length) {
      const before = text.charCodeAt(safe - 1);
      const after = text.charCodeAt(safe);
      if (before >= 0xD800 && before <= 0xDBFF && after >= 0xDC00 && after <= 0xDFFF) safe -= 1;
    }
    return text.substring(0, safe);
  }

  /** Effects-off/Reduce Motion shows the current received text immediately. */
  revealAll(): void {
    for (const part of this.parts.values()) {
      if (!part.reasoning) {
        this.revealed.set(part.index, part.text.length);
        this.revealPaces.delete(part.index);
        this.fades.delete(part.index);
      }
    }
    this.firstRevealFelt = true;
    this.firstRevealHapticPending = false;
  }

  private noteFade(index: number, from: number, until: number, now: number): void {
    let ranges = this.fades.get(index);
    if (ranges === undefined) {
      ranges = [];
      this.fades.set(index, ranges);
    }
    const last = ranges.length > 0 ? ranges[ranges.length - 1] : undefined;
    if (last !== undefined && last.at === now && last.until >= from) {
      last.until = until;
    } else {
      const range = new TextRevealFade();
      range.from = from;
      range.until = until;
      range.at = now;
      ranges.push(range);
    }
    while (ranges.length > 10) ranges.shift();
  }

  private trimFades(index: number, length: number): void {
    const ranges = this.fades.get(index);
    if (ranges === undefined) return;
    const kept: TextRevealFade[] = [];
    for (const range of ranges) {
      if (range.from >= length) continue;
      if (range.until > length) range.until = length;
      kept.push(range);
    }
    if (kept.length === 0) this.fades.delete(index);
    else this.fades.set(index, kept);
  }

  private settleFades(now: number): boolean {
    let changed = false;
    for (const entry of Array.from(this.fades.entries())) {
      const index = entry[0];
      const ranges = entry[1];
      const kept = ranges.filter((range: TextRevealFade) => now - range.at < ChatTextStream.FADE_MS);
      if (kept.length !== ranges.length) changed = true;
      if (kept.length === 0) this.fades.delete(index);
      else if (kept.length !== ranges.length) this.fades.set(index, kept);
    }
    return changed;
  }

  private static readonly FADE_MS: number = 240;

  private static safeCut(text: string, at: number): number {
    let safe = Math.max(0, Math.min(text.length, at));
    if (safe > 0 && safe < text.length) {
      const before = text.charCodeAt(safe - 1);
      const after = text.charCodeAt(safe);
      if (before >= 0xD800 && before <= 0xDBFF && after >= 0xDC00 && after <= 0xDFFF) safe -= 1;
    }
    return safe;
  }

  private drain(): boolean {
    let changed = false;
    let next = this.pending.get(this.sequence + 1);
    while (next !== undefined) {
      this.pending.delete(next.sequence);
      changed = this.applyOne(next) || changed;
      this.sequence = next.sequence;
      next = this.pending.get(this.sequence + 1);
    }
    return changed;
  }

  private applyOne(delta: TextDelta): boolean {
    if (delta.part !== undefined) {
      this.parts.set(delta.part.index, delta.part);
      if (delta.part.reasoning) {
        this.revealed.delete(delta.part.index);
        this.revealPaces.delete(delta.part.index);
        this.fades.delete(delta.part.index);
      } else if (!this.revealed.has(delta.part.index)) {
        this.revealed.set(delta.part.index, 0);
        this.revealPaces.set(delta.part.index, new TextRevealPace());
      } else {
        this.revealed.set(delta.part.index, Math.min(this.revealed.get(delta.part.index) ?? 0, delta.part.text.length));
        this.trimFades(delta.part.index, delta.part.text.length);
      }
      return true;
    }
    if (delta.type !== 'text_append' || delta.text.length === 0) {
      return false;
    }
    const part = delta.index < 0
      ? this.textParts().find((part: StreamTextPart) => !part.reasoning)
      : this.parts.get(delta.index);
    if (part === undefined) {
      return false;
    }
    const next = new StreamTextPart();
    next.index = part.index;
    next.reasoning = part.reasoning;
    next.text = part.text + delta.text;
    this.parts.set(next.index, next);
    return true;
  }
}
