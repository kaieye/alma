/** Tracks the picture the viewer actually displays against the computer's
 *  pulse and frame counters. Times are milliseconds, matching both phone
 *  clients' ScreenFreezeWatch implementations. */
export class ScreenFreezeWatch {
  static readonly FREEZE_AFTER: number = 2000;
  static readonly PULSE_GONE: number = 3500;
  static readonly REBUILD_AFTER: number = 6000;
  static readonly VIDEO_COUNT_LAG: number = 3500;

  pictureAt: number = -1;
  pulseAt: number = -1;
  pictures: number = 0;
  drawnSeq: number = 0;
  state: ScreenFreezeState | undefined = undefined;
  freezes: number = 0;
  worstFreeze: number = 0;

  private pendingSeq: number = 0;
  private pendingAt: number = -1;
  private counts: ScreenVideoCount[] = [];
  private checkedAt: number = -1;

  reset(now: number): void {
    this.pulseAt = -1;
    this.pendingSeq = 0;
    this.pendingAt = -1;
    this.counts = [];
    this.drawnSeq = 0;
    this.end(now);
    this.pictureAt = now;
    this.checkedAt = now;
  }

  drew(sequence: number | undefined, now: number): void {
    this.pictures += 1;
    this.pictureAt = now;
    this.counts = [];
    if (sequence !== undefined) {
      this.drawnSeq = Math.max(this.drawnSeq, sequence);
      if (this.drawnSeq >= this.pendingSeq) this.pendingAt = -1;
    } else {
      this.pendingAt = -1;
    }
    this.end(now);
  }

  /** Adds a batch of frames confirmed as presented by ArkWeb's video element. */
  drewVideoFrames(count: number, now: number): void {
    const bounded = Math.max(0, Math.min(240, Math.floor(count)));
    for (let index = 0; index < bounded; index += 1) this.drew(undefined, now);
  }

  pulse(mode: string, sequence: number, frames: number | undefined, now: number): void {
    this.pulseAt = now;
    if (this.state?.cause === 'no pulse') this.end(now);
    if (mode === 'jpeg') {
      this.counts = [];
      if (sequence > this.drawnSeq && this.pendingAt < 0) {
        this.pendingSeq = sequence;
        this.pendingAt = now;
      }
      return;
    }
    this.pendingAt = -1;
    if (frames === undefined) {
      this.counts = [];
      return;
    }
    if (this.counts.length > 0 && frames < this.counts[this.counts.length - 1].frames) this.counts = [];
    const count = new ScreenVideoCount();
    count.at = now;
    count.frames = frames;
    this.counts.push(count);
    if (this.counts.length > 8) this.counts.shift();
  }

  check(now: number): ScreenFreezeState | undefined {
    if (this.checkedAt >= 0 && now - this.checkedAt > 2000) {
      this.pictureAt = now;
      if (this.pulseAt >= 0) this.pulseAt = now;
      this.pendingAt = -1;
      this.counts = [];
      this.end(now);
    }
    this.checkedAt = now;
    const picture = this.pictureAt >= 0 ? this.pictureAt : now;
    let cause = '';
    if (this.pulseAt >= 0 && now - this.pulseAt >= ScreenFreezeWatch.PULSE_GONE) {
      cause = 'no pulse';
    } else if (this.pendingAt >= 0 && now - this.pendingAt >= ScreenFreezeWatch.FREEZE_AFTER
      && now - picture >= ScreenFreezeWatch.FREEZE_AFTER) {
      cause = 'not drawn';
    } else if (this.videoLost(picture)) {
      cause = 'video lost';
    }
    if (cause.length === 0) {
      this.end(now);
      return undefined;
    }
    if (this.state === undefined) {
      this.freezes += 1;
      const state = new ScreenFreezeState();
      state.cause = cause;
      state.since = cause === 'no pulse' ? Math.max(picture, this.pulseAt) : picture;
      this.state = state;
    } else {
      this.state.cause = cause;
    }
    return this.state;
  }

  frozenFor(now: number): number {
    return this.state === undefined ? 0 : now - this.state.since;
  }

  private videoLost(picture: number): boolean {
    const after = this.counts.filter((entry: ScreenVideoCount) => entry.at - picture >= ScreenFreezeWatch.VIDEO_COUNT_LAG);
    if (after.length < 2) return false;
    return after[after.length - 1].frames - after[0].frames >= 2;
  }

  private end(now: number): void {
    if (this.state === undefined) return;
    this.worstFreeze = Math.max(this.worstFreeze, now - this.state.since);
    this.state = undefined;
  }
}

export class ScreenFreezeState {
  cause: string = '';
  since: number = 0;
}

class ScreenVideoCount {
  at: number = 0;
  frames: number = 0;
}

/** Detects a silent RTC data-channel failure and a half-open screen socket. */
export class ScreenInputWatch {
  static readonly RTC_ACK_TIMEOUT: number = 1800;
  static readonly SOCKET_ACK_TIMEOUT: number = 3500;

  supported: boolean = false;
  rtcInputBypassed: boolean = false;
  lastAckedSeq: number = 0;
  pending: ScreenInputPending | undefined = undefined;

  private checkedAt: number = -1;

  resetForSocket(): void {
    this.supported = false;
    this.rtcInputBypassed = false;
    this.lastAckedSeq = 0;
    this.pending = undefined;
    this.checkedAt = -1;
  }

  resetForRTC(): void {
    this.rtcInputBypassed = false;
    if (this.pending?.viaRTC === true) this.pending = undefined;
  }

  noteServerSupported(): void {
    this.supported = true;
  }

  noteSent(sequence: number, viaRTC: boolean, now: number): void {
    if (sequence <= this.lastAckedSeq) return;
    if (this.pending !== undefined && this.pending.viaRTC === viaRTC) return;
    const pending = new ScreenInputPending();
    pending.seq = sequence;
    pending.viaRTC = viaRTC;
    pending.sentAt = now;
    this.pending = pending;
  }

  noteAck(sequence: number): void {
    this.supported = true;
    this.lastAckedSeq = Math.max(this.lastAckedSeq, sequence);
    if (this.pending !== undefined && this.lastAckedSeq >= this.pending.seq) this.pending = undefined;
  }

  check(now: number): string {
    if (this.checkedAt >= 0 && now - this.checkedAt > 2000 && this.pending !== undefined) {
      this.pending.sentAt = now;
    }
    this.checkedAt = now;
    const pending = this.pending;
    if (!this.supported || pending === undefined) return '';
    if (pending.viaRTC) {
      if (now - pending.sentAt < ScreenInputWatch.RTC_ACK_TIMEOUT) return '';
      this.rtcInputBypassed = true;
      this.pending = undefined;
      return 'rtc';
    }
    if (now - pending.sentAt < ScreenInputWatch.SOCKET_ACK_TIMEOUT) return '';
    this.pending = undefined;
    return 'socket';
  }
}

class ScreenInputPending {
  seq: number = 0;
  viaRTC: boolean = false;
  sentAt: number = 0;
}
