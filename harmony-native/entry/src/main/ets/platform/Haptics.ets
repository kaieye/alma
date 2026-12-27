import { vibrator } from '@kit.SensorServiceKit';

/**
 * Haptics: the phone's light touch feedback for an action.
 *
 * Port of iOS `Haptics.impact(.light)` / `Haptics.selection()` and Android's
 * `support/Haptics.kt` (which maps the three UIKit generators onto
 * `View.performHapticFeedback`). The HarmonyOS system API is `vibrator`: a
 * short timed vibration with `usage: 'touch'`, the same "this is a UI touch"
 * class the other clients use rather than a notification buzz.
 *
 * A device without a motor (`801 Capability not supported`) or without the
 * VIBRATE permission just stays silent — a missing haptic must never break
 * the action. All calls swallow the rejection.
 */
export class Haptics {
  /** A light tick: a tap on a button, a pick in a menu (iOS `.light`). */
  static readonly LIGHT_MS: number = 10;
  /** A firmer impact: sending a message, deleting (iOS `.medium`). */
  static readonly MEDIUM_MS: number = 20;
  /** A soft selection: moving between tabs or picks (iOS `.selection`). */
  static readonly SELECTION_MS: number = 6;

  /**
   * A short timed vibration. `ms` is the duration in milliseconds; `usage` is
   * the system's `Usage` class ('touch' for UI feedback).
   */
  static tick(ms: number): void {
    if (ms <= 0) {
      return;
    }
    try {
      vibrator.startVibration(
        { type: 'time', duration: ms },
        { id: 0, usage: 'touch' }
      ).catch(() => {
        // No motor / permission / capability on this device: stay silent.
      });
    } catch (e) {
      // Same: never let a missing haptic break the action.
    }
  }

  /** A light tap. */
  static light(): void {
    Haptics.tick(Haptics.LIGHT_MS);
  }

  /** A firmer impact (send, delete). */
  static medium(): void {
    Haptics.tick(Haptics.MEDIUM_MS);
  }

  /** A soft selection tick (tab change, picker move). */
  static selection(): void {
    Haptics.tick(Haptics.SELECTION_MS);
  }
}
