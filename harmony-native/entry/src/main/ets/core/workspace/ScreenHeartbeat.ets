/** JPEG freezes are measured from the oldest pending frame or the last pulse. */
export class ScreenHeartbeat {
  private pulseAt: number = -1;
  private pendingAt: number = -1;
  private sent: number = 0;
  private drawn: number = 0;

  reset(): void {
    this.pulseAt = -1;
    this.pendingAt = -1;
    this.sent = 0;
    this.drawn = 0;
  }

  pulse(sequence: number, now: number): void {
    this.pulseAt = now;
    this.sent = Math.max(this.sent, sequence);
    if (sequence > this.drawn && this.pendingAt < 0) {
      this.pendingAt = now;
    }
  }

  drew(sequence: number, now: number): void {
    this.drawn = Math.max(sequence, this.drawn);
    this.pendingAt = this.drawn < this.sent ? now : -1;
  }

  /** Zero while an unmoving desktop is still answering its heartbeat. */
  frozenFor(now: number): number {
    const quiet = this.pulseAt < 0 ? 0 : now - this.pulseAt;
    const pending = this.pendingAt < 0 ? 0 : now - this.pendingAt;
    return Math.max(quiet >= 3500 ? quiet : 0, pending >= 2000 ? pending : 0);
  }
}
