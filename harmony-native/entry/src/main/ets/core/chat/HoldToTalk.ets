/** Hold-to-talk timing and release behavior, ported from the mobile clients. */
export enum HoldToTalkAim {
  None = 'none',
  SlideCancel = 'slide-cancel',
  Cancel = 'cancel',
  Edit = 'edit',
  Polish = 'polish'
}

export enum HoldToTalkOutcome {
  Tap = 'tap',
  TooShort = 'too-short',
  Cancel = 'cancel',
  Edit = 'edit',
  Polish = 'polish',
  Send = 'send'
}

/** A measured component frame in the ArkUI window coordinate space. */
export interface HoldToTalkFrame {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** One action target: the aim it grants and the frame it occupies. */
interface HoldToTalkTarget {
  aim: HoldToTalkAim;
  frame: HoldToTalkFrame | undefined;
}

/** The mobile composer: begin after a hold, cancel by sliding up, and keep
 *  a button aim through brief thumb drift at lift-off. */
export class HoldToTalk {
  static readonly HOLD_AFTER_MS: number = 250;
  static readonly MINIMUM_HOLD_MS: number = 500;
  static readonly CANCEL_DISTANCE_DP: number = 60;
  static readonly AIM_COYOTE_MS: number = 120;

  static aim(
    x: number, y: number, dy: number,
    cancel: HoldToTalkFrame | undefined,
    edit: HoldToTalkFrame | undefined,
    polish: HoldToTalkFrame | undefined,
    arc: HoldToTalkFrame | undefined
  ): HoldToTalkAim {
    // Use the measured action frames, expanded to the iOS finger target
    // (44 points minimum, with 8 points of slop). If expanded targets meet,
    // the nearest visible button wins, as on both phone clients.
    let nearestAim: HoldToTalkAim = HoldToTalkAim.None;
    let nearestDistance = Number.POSITIVE_INFINITY;
    const targets: HoldToTalkTarget[] = [
      { aim: HoldToTalkAim.Cancel, frame: cancel },
      { aim: HoldToTalkAim.Edit, frame: edit },
      { aim: HoldToTalkAim.Polish, frame: polish }
    ];
    for (const target of targets) {
      const frame = target.frame;
      if (frame === undefined) continue;
      const slopX = Math.max(0, (44 - frame.width) / 2) + 8;
      const slopY = Math.max(0, (44 - frame.height) / 2) + 8;
      const inside = x >= frame.x - slopX && x <= frame.x + frame.width + slopX &&
        y >= frame.y - slopY && y <= frame.y + frame.height + slopY;
      if (!inside) continue;
      const distance = Math.hypot(x - (frame.x + frame.width / 2), y - (frame.y + frame.height / 2));
      if (distance < nearestDistance) {
        nearestAim = target.aim;
        nearestDistance = distance;
      }
    }
    if (nearestAim !== HoldToTalkAim.None) return nearestAim;
    if (dy <= -HoldToTalk.CANCEL_DISTANCE_DP && !(arc !== undefined && HoldToTalk.inEllipse(arc, x, y))) {
      return HoldToTalkAim.SlideCancel;
    }
    return HoldToTalkAim.None;
  }

  static inEllipse(frame: HoldToTalkFrame, x: number, y: number): boolean {
    if (frame.width <= 0 || frame.height <= 0) return false;
    const nx = (x - (frame.x + frame.width / 2)) / (frame.width / 2);
    const ny = (y - (frame.y + frame.height / 2)) / (frame.height / 2);
    return nx * nx + ny * ny <= 1;
  }

  static outcome(holding: boolean, heldForMs: number, aim: HoldToTalkAim): HoldToTalkOutcome {
    if (!holding) return HoldToTalkOutcome.Tap;
    if (aim === HoldToTalkAim.SlideCancel || aim === HoldToTalkAim.Cancel) return HoldToTalkOutcome.Cancel;
    if (heldForMs < HoldToTalk.MINIMUM_HOLD_MS) return HoldToTalkOutcome.TooShort;
    if (aim === HoldToTalkAim.Edit) return HoldToTalkOutcome.Edit;
    if (aim === HoldToTalkAim.Polish) return HoldToTalkOutcome.Polish;
    return HoldToTalkOutcome.Send;
  }
}

/** Coyote time protects an intentional button target from lift-off jitter. */
export class HoldToTalkAimCoyote {
  private latched: HoldToTalkAim = HoldToTalkAim.None;
  private latchedAt: number = 0;

  record(aim: HoldToTalkAim, now: number = Date.now()): void {
    if (aim === HoldToTalkAim.Cancel || aim === HoldToTalkAim.Edit || aim === HoldToTalkAim.Polish) {
      this.latched = aim;
      this.latchedAt = now;
    } else if (aim === HoldToTalkAim.SlideCancel) {
      this.reset();
    }
  }

  resolve(current: HoldToTalkAim, now: number = Date.now()): HoldToTalkAim {
    if (current !== HoldToTalkAim.None) return current;
    return this.latched !== HoldToTalkAim.None && now - this.latchedAt <= HoldToTalk.AIM_COYOTE_MS
      ? this.latched : HoldToTalkAim.None;
  }

  reset(): void {
    this.latched = HoldToTalkAim.None;
    this.latchedAt = 0;
  }
}
