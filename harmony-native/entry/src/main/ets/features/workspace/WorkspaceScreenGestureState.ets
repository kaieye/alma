import { preferences } from '@kit.ArkData';
import { WorkspaceScreenPoint } from './WorkspaceScreenScale';

export type WorkspaceScreenPointerMode = 'mouse' | 'touch';
export type WorkspaceScreenTwoFingerPhase = 'pending' | 'scrolling' | 'pinching';

/** String keys to resolve through Harmony's base and zh_CN string resources. */
export interface WorkspaceScreenGestureHintRow {
  actionKey: string;
  gestureKey: string;
}

/** First-use help state mirrors iOS `offerHint` and Android `ScreenPointerMode`. */
export class WorkspaceScreenGestureHint {
  static readonly durationMs: number = 9000;
  static readonly mouseSeenKey: string = 'screen.mouseHintSeen';
  static readonly touchSeenKey: string = 'screen.touchHintSeen';

  private timer: number = -1;
  private shown: WorkspaceScreenPointerMode | undefined = undefined;
  private readonly onChange: (mode: WorkspaceScreenPointerMode | undefined) => void;

  constructor(onChange: (mode: WorkspaceScreenPointerMode | undefined) => void) {
    this.onChange = onChange;
  }

  current(): WorkspaceScreenPointerMode | undefined {
    return this.shown;
  }

  offerFirstUse(mode: WorkspaceScreenPointerMode, prefs: preferences.Preferences | undefined): boolean {
    const key = mode === 'mouse' ? WorkspaceScreenGestureHint.mouseSeenKey : WorkspaceScreenGestureHint.touchSeenKey;
    try {
      if (prefs?.getSync(key, false) === true) return false;
    } catch (_) {
      return false;
    }
    this.show(mode, prefs);
    return true;
  }

  show(mode: WorkspaceScreenPointerMode, prefs: preferences.Preferences | undefined): void {
    const key = mode === 'mouse' ? WorkspaceScreenGestureHint.mouseSeenKey : WorkspaceScreenGestureHint.touchSeenKey;
    try {
      prefs?.putSync(key, true);
    } catch (_) {
    }
    this.shown = mode;
    this.onChange(mode);
    this.clearTimer();
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.shown = undefined;
      this.onChange(undefined);
    }, WorkspaceScreenGestureHint.durationMs);
  }

  dismiss(): void {
    this.clearTimer();
    this.shown = undefined;
    this.onChange(undefined);
  }

  close(): void {
    this.clearTimer();
    this.shown = undefined;
  }

  static rows(mode: WorkspaceScreenPointerMode): WorkspaceScreenGestureHintRow[] {
    if (mode === 'mouse') {
      return [
        { actionKey: 'screen_hint_move', gestureKey: 'screen_hint_slide_one_finger' },
        { actionKey: 'screen_hint_click', gestureKey: 'screen_hint_tap' },
        { actionKey: 'screen_hint_right_click', gestureKey: 'screen_hint_two_finger_tap' },
        { actionKey: 'screen_hint_drag', gestureKey: 'screen_hint_hold_then_slide' },
        { actionKey: 'screen_hint_scroll', gestureKey: 'screen_hint_two_finger_or_right_edge' },
        { actionKey: 'screen_hint_zoom', gestureKey: 'screen_hint_pinch' }
      ];
    }
    return [
      { actionKey: 'screen_hint_click', gestureKey: 'screen_hint_tap' },
      { actionKey: 'screen_hint_drag_select', gestureKey: 'screen_hint_tap_then_slide' },
      { actionKey: 'screen_hint_right_click', gestureKey: 'screen_hint_hold_then_lift' },
      { actionKey: 'screen_hint_scroll', gestureKey: 'screen_hint_one_finger_or_two_zoomed' },
      { actionKey: 'screen_hint_zoom', gestureKey: 'screen_hint_pinch_then_pan' }
    ];
  }

  private clearTimer(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
  }
}

/** 10 dp / 8% split used by the mobile clients to distinguish pinch from scroll. */
export class WorkspaceScreenTwoFingerGesture {
  private startDistance: number = 0;
  private startMidpoint: WorkspaceScreenPoint = { x: 0, y: 0 };
  private lastMidpoint: WorkspaceScreenPoint = { x: 0, y: 0 };
  private pendingDelta: WorkspaceScreenPoint = { x: 0, y: 0 };
  private phase: WorkspaceScreenTwoFingerPhase = 'pending';

  begin(distance: number, midpoint: WorkspaceScreenPoint): void {
    this.startDistance = Math.max(1, distance);
    this.startMidpoint = { x: midpoint.x, y: midpoint.y };
    this.lastMidpoint = { x: midpoint.x, y: midpoint.y };
    this.pendingDelta = { x: 0, y: 0 };
    this.phase = 'pending';
  }

  update(distance: number, midpoint: WorkspaceScreenPoint): WorkspaceScreenTwoFingerPhase {
    const wasPending = this.phase === 'pending';
    if (this.phase === 'pending') {
      const spread = Math.abs(distance - this.startDistance);
      const travel = WorkspaceScreenTwoFingerGesture.distance(midpoint, this.startMidpoint);
      if (spread > this.startDistance * 0.08 && spread > travel) {
        this.phase = 'pinching';
      } else if (travel > 10) {
        this.phase = 'scrolling';
      }
    }
    if (this.phase === 'scrolling') {
      if (wasPending) {
        // The threshold-crossing travel classifies the gesture; it is not a
        // scroll jump. Android starts its velocity tracker at this midpoint.
        this.pendingDelta = { x: 0, y: 0 };
      } else {
        this.pendingDelta = { x: midpoint.x - this.lastMidpoint.x, y: midpoint.y - this.lastMidpoint.y };
      }
      this.lastMidpoint = { x: midpoint.x, y: midpoint.y };
    }
    return this.phase;
  }

  takeDelta(): WorkspaceScreenPoint {
    const next = this.pendingDelta;
    this.pendingDelta = { x: 0, y: 0 };
    return next;
  }

  current(): WorkspaceScreenTwoFingerPhase {
    return this.phase;
  }

  end(): void {
    this.phase = 'pending';
    this.startDistance = 0;
    this.pendingDelta = { x: 0, y: 0 };
  }

  private static distance(a: WorkspaceScreenPoint, b: WorkspaceScreenPoint): number {
    return Math.hypot(a.x - b.x, a.y - b.y);
  }
}

/** Accumulates fractional remote-wheel units and applies natural-scroll preference. */
export class WorkspaceScreenScrollAccumulator {
  private x: number = 0;
  private y: number = 0;

  add(dx: number, dy: number, natural: boolean): WorkspaceScreenPoint {
    const sign = natural ? 1 : -1;
    this.x += dx * sign;
    this.y += dy * sign;
    const wholeX = Math.trunc(this.x);
    const wholeY = Math.trunc(this.y);
    this.x -= wholeX;
    this.y -= wholeY;
    return { x: wholeX, y: wholeY };
  }

  reset(): void {
    this.x = 0;
    this.y = 0;
  }
}

/** Android ScreenLiveModel's 300 → 30 px/s glide with 0.93 per 60 Hz frame. */
export class WorkspaceScreenScrollMomentum {
  static readonly startSpeed: number = 300;
  static readonly stopSpeed: number = 30;
  private vx: number = 0;
  private vy: number = 0;
  private lastAt: number = 0;
  private running: boolean = false;

  start(vx: number, vy: number, now: number): boolean {
    this.stop();
    if (Math.hypot(vx, vy) < WorkspaceScreenScrollMomentum.startSpeed) return false;
    this.vx = vx;
    this.vy = vy;
    this.lastAt = now;
    this.running = true;
    return true;
  }

  step(now: number): WorkspaceScreenPoint | undefined {
    if (!this.running) return undefined;
    const dt = Math.max(1 / 240, Math.min(0.1, (now - this.lastAt) / 1000));
    this.lastAt = now;
    const decay = Math.pow(0.93, dt * 60);
    this.vx *= decay;
    this.vy *= decay;
    if (Math.hypot(this.vx, this.vy) < WorkspaceScreenScrollMomentum.stopSpeed) {
      this.stop();
      return undefined;
    }
    return { x: this.vx * dt, y: this.vy * dt };
  }

  stop(): void {
    this.vx = 0;
    this.vy = 0;
    this.lastAt = 0;
    this.running = false;
  }

  isRunning(): boolean {
    return this.running;
  }
}
