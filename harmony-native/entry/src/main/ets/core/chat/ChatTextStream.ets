export class StreamTextPart {
  index: number = 0;
  reasoning: boolean = false;
  text: string = '';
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
  private parts: Map<number, StreamTextPart> = new Map();
  private pending: Map<number, TextDelta> = new Map();
  private retiredEpochs: Set<string> = new Set();
  private epoch: string = '';
  private sequence: number = 0;
  private ended: boolean = false;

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
      this.sequence = 0;
      this.ended = false;
    }
    if (epoch.length > 0) {
      this.epoch = epoch;
    }
    this.parts.clear();
    for (const part of parts) {
      this.parts.set(part.index, part);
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
