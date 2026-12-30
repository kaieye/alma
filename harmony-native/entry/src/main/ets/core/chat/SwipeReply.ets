/**
 * Right-to-left swipe on a message bubble to reply, ported from
 * `ios-native/Alma/Chat/SwipeReply.swift` (`SwipeReplyMetrics` /
 * `SwipeReplyState`) and Android `chat/SwipeReply.kt`.
 *
 * Only right-to-left (`dx < 0`) locks: left-to-right is left to the system
 * back gesture and the list's vertical scroll. The geometry, thresholds and
 * eligibility rules are the two clients' values, not new ones.
 */
export enum SwipeLockDecision {
  Undecided = 'undecided',
  LockHorizontal = 'lockHorizontal',
  Reject = 'reject'
}

export class SwipeReplyMetrics {
  /** Right-edge bezel reserved for the system back gesture. */
  static readonly EDGE_EXCLUSION: number = 28;
  /** Minimum horizontal travel before locking a swipe. */
  static readonly ACTIVATION_SLOP: number = 12;
  /** Required |dx| / |dy| ratio so diagonal vertical scrolls never lock. */
  static readonly HORIZONTAL_SLOPE_RATIO: number = 1.35;
  /** Leftward pull at which reply arms and ticks. */
  static readonly TRIGGER_THRESHOLD: number = 52;
  /** Retreat threshold that disarms without haptic chatter. */
  static readonly DISARM_THRESHOLD: number = 44;
  /** Asymptotic bound for the visual pull. */
  static readonly MAX_TRANSLATION: number = 68;
  /** Reply badge diameter. */
  static readonly BADGE_SIZE: number = 32;
  /** Taller messages anchor the badge near the finger's start Y. */
  static readonly TALL_CONTENT_THRESHOLD: number = 120;
  static readonly BADGE_VERTICAL_PADDING: number = 6;

  /** True when the touch starts in the right-edge back-swipe zone. */
  static isInRightEdgeZone(startX: number, containerWidth: number, edgeInset: number = SwipeReplyMetrics.EDGE_EXCLUSION): boolean {
    return containerWidth > 0 && startX > containerWidth - edgeInset;
  }

  /** Lock only a right-to-left drag; vertical and left-to-right drags yield. */
  static evaluateLock(dx: number, dy: number, slop: number = SwipeReplyMetrics.ACTIVATION_SLOP): SwipeLockDecision {
    if (dx >= slop) {
      return SwipeLockDecision.Reject;
    }
    const adx = Math.abs(dx);
    const ady = Math.abs(dy);
    if (dx < -slop && adx > ady * SwipeReplyMetrics.HORIZONTAL_SLOPE_RATIO) {
      return SwipeLockDecision.LockHorizontal;
    }
    if (ady > slop && adx <= ady * SwipeReplyMetrics.HORIZONTAL_SLOPE_RATIO) {
      return SwipeLockDecision.Reject;
    }
    return SwipeLockDecision.Undecided;
  }

  /** C1 rubber band: 1:1 to the trigger, then damped toward the bound. */
  static visualOffset(rawTranslation: number): number {
    if (rawTranslation >= 0) {
      return 0;
    }
    const mag = -rawTranslation;
    if (mag <= SwipeReplyMetrics.TRIGGER_THRESHOLD) {
      return -mag;
    }
    const extra = mag - SwipeReplyMetrics.TRIGGER_THRESHOLD;
    const headroom = SwipeReplyMetrics.MAX_TRANSLATION - SwipeReplyMetrics.TRIGGER_THRESHOLD;
    if (headroom <= 0) {
      return -SwipeReplyMetrics.TRIGGER_THRESHOLD;
    }
    return -(SwipeReplyMetrics.TRIGGER_THRESHOLD + headroom * (extra / (extra + headroom)));
  }

  /** Pull progress in [0, 1]. */
  static progress(rawTranslation: number): number {
    if (rawTranslation >= 0 || SwipeReplyMetrics.TRIGGER_THRESHOLD <= 0) {
      return 0;
    }
    return Math.min(Math.max(-rawTranslation / SwipeReplyMetrics.TRIGGER_THRESHOLD, 0), 1);
  }

  /** Badge centre inset from the trailing edge. */
  static badgeCenterInset(visualOffset: number, progress: number): number {
    const mag = Math.max(0, -visualOffset);
    return mag <= SwipeReplyMetrics.TRIGGER_THRESHOLD
      ? -8 + progress * 26
      : 18 + (mag - SwipeReplyMetrics.TRIGGER_THRESHOLD) * 0.25;
  }

  /** Badge centre X in row coordinates. */
  static badgeCenterX(visualOffset: number, progress: number, contentWidth: number): number {
    return contentWidth - SwipeReplyMetrics.badgeCenterInset(visualOffset, progress);
  }

  /** Badge centre Y: row middle, or the finger's Y on tall messages. */
  static badgeCenterY(touchY: number | undefined, contentHeight: number): number {
    if (contentHeight <= 0) {
      return 0;
    }
    if (contentHeight <= SwipeReplyMetrics.TALL_CONTENT_THRESHOLD || touchY === undefined) {
      return contentHeight / 2;
    }
    const margin = SwipeReplyMetrics.BADGE_SIZE / 2 + SwipeReplyMetrics.BADGE_VERTICAL_PADDING;
    if (contentHeight <= margin * 2) {
      return contentHeight / 2;
    }
    return Math.min(Math.max(touchY, margin), contentHeight - margin);
  }

  /** Badge opacity from pull progress. */
  static badgeAlpha(progress: number): number {
    return Math.min(Math.max((progress - 0.08) / 0.55, 0), 1);
  }

  /** Badge scale: a slight pop once armed; steady with Reduce Motion. */
  static badgeScale(progress: number, armed: boolean, reduceMotion: boolean): number {
    if (reduceMotion) {
      return 1;
    }
    if (armed) {
      return 1.12;
    }
    return 0.55 + 0.45 * Math.min(Math.max(progress, 0), 1);
  }

  /**
   * Eligibility, as both clients gate it: a stored, settled, non-system
   * message with words to quote, and no edit owning the composer.
   */
  static canReply(hasThread: boolean, isOptimistic: boolean, isStreaming: boolean, isEditing: boolean,
    role: string, replyText: string | undefined): boolean {
    if (!hasThread || isOptimistic || isStreaming || isEditing || role === 'system') {
      return false;
    }
    if (replyText === undefined) {
      return false;
    }
    return replyText.trim().length > 0;
  }
}

/** Interaction state: active pull, arm hysteresis, and the release commit. */
export class SwipeReplyState {
  private activeFlag: boolean = false;
  private raw: number = 0;
  private armedFlag: boolean = false;

  active(): boolean {
    return this.activeFlag;
  }

  armed(): boolean {
    return this.armedFlag;
  }

  rawTranslation(): number {
    return this.raw;
  }

  visualOffset(): number {
    return SwipeReplyMetrics.visualOffset(this.raw);
  }

  progress(): number {
    return SwipeReplyMetrics.progress(this.raw);
  }

  begin(): void {
    this.activeFlag = true;
    this.raw = 0;
    this.armedFlag = false;
  }

  /** Returns true on the exact crossing that should tick once. */
  update(rawTranslation: number): boolean {
    if (!this.activeFlag) {
      return false;
    }
    const clamped = Math.min(0, rawTranslation);
    this.raw = clamped;
    const mag = -clamped;
    if (!this.armedFlag && mag >= SwipeReplyMetrics.TRIGGER_THRESHOLD) {
      this.armedFlag = true;
      return true;
    }
    if (this.armedFlag && mag < SwipeReplyMetrics.DISARM_THRESHOLD) {
      this.armedFlag = false;
    }
    return false;
  }

  /** Ends on lift; true when the reply should trigger. */
  end(): boolean {
    const shouldReply = this.activeFlag && this.armedFlag;
    this.activeFlag = false;
    this.raw = 0;
    this.armedFlag = false;
    return shouldReply;
  }

  cancel(): void {
    this.activeFlag = false;
    this.raw = 0;
    this.armedFlag = false;
  }
}
