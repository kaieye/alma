import { curves } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { settings } from '@kit.BasicServicesKit';
import { Palette, Theme, Tokens } from './Tokens';
import { SettingsStore } from '../features/settings/SettingsStore';

/**
 * The floating glass surfaces and the shared press feedback (Livo-Harmony's
 * `PageHeader` / `BottomTabs` pattern, adapted to Alma's graphite look).
 *
 * Livo draws a floating control as four layers: a translucent fill, a
 * `backdropBlur`, a hairline rim (lighter than the fill, so the edge catches
 * the light), and a soft shadow; on press it scales down with a spring. Alma's
 * design keeps that only for controls that already float (a round action, a
 * tab pill, a floating chip) — a control in a list stays a flat row, as the
 * plan's §3 says: glass is for what was floating, never the whole page.
 *
 * A press is also announced with a light haptic (`platform/Haptics.ets`).
 */

/** The three glass surfaces, light and dark: the fill keeps the contents
 *  legible over whatever scrolls under it, the rim is a step off the fill. */
export class GlassSurface {
  /** A round 40-36pt action (`PageHeader`'s trailing circle). */
  static fill(dark: boolean): string {
    return dark ? 'rgba(20, 22, 28, 0.72)' : 'rgba(255, 255, 255, 0.66)';
  }

  static rim(dark: boolean): string {
    return dark ? 'rgba(255, 255, 255, 0.22)' : 'rgba(255, 255, 255, 0.98)';
  }

  /** The blur radius by appearance: darker glass can take less, as Livo sets
   *  it (18 light / 10 dark). */
  static blur(dark: boolean): number {
    return dark ? 10 : 18;
  }

  static shadowColor(dark: boolean): string {
    return dark ? 'rgba(255, 255, 255, 0.12)' : 'rgba(15, 23, 42, 0.18)';
  }

  static shadowRadius(dark: boolean): number {
    return dark ? 12 : 14;
  }

  /** The floating dock / capsule bar (a tab pill, a search bar): a step more
   *  opaque than the circle so type on it stays crisp. */
  static barFill(dark: boolean): string {
    return dark ? 'rgba(20, 22, 28, 0.82)' : 'rgba(255, 255, 255, 0.86)';
  }

  static barRim(dark: boolean): string {
    return dark ? 'rgba(255, 255, 255, 0.10)' : 'rgba(255, 255, 255, 0.94)';
  }

  static barBlur(dark: boolean): number {
    return dark ? 12 : 20;
  }
}

/** What a floating control paints: fill, rim, blur, shadow; all taken from
 *  the appearance so a caller never writes a raw rgba. */
export interface GlassStyle {
  fill: string;
  rim: string;
  blur: number;
  shadowColor: string;
  shadowRadius: number;
}

/** Resolves the glass style for a circle (a round action button). */
export function circleGlass(dark: boolean): GlassStyle {
  return {
    fill: GlassSurface.fill(dark),
    rim: GlassSurface.rim(dark),
    blur: GlassSurface.blur(dark),
    shadowColor: GlassSurface.shadowColor(dark),
    shadowRadius: GlassSurface.shadowRadius(dark)
  };
}

/** Resolves the glass style for a bar (a dock, the floating search field). */
export function barGlass(dark: boolean): GlassStyle {
  return {
    fill: GlassSurface.barFill(dark),
    rim: GlassSurface.barRim(dark),
    blur: GlassSurface.barBlur(dark),
    shadowColor: GlassSurface.shadowColor(dark),
    shadowRadius: GlassSurface.shadowRadius(dark)
  };
}

/** The press animation: a short scale-in with a spring back, as Livo's
 *  `PageHeader` does (`90ms easeOut` down, `280ms springMotion` back). */
export const GLASS_PRESS_SCALE: number = 0.88;

/**
 * Applies Livo's pressed look to an element: `scale(0.88)` and a dim to 0.76
 * while held. The caller owns the boolean (`@State private pressed`).
 *
 * Not a component of its own: ArkUI attribute chains cannot be applied to a
 * caller's element from a helper, so a control that wants the press calls
 * `pressScale(pressed)` / `pressOpacity(pressed)` and toggles the flag in its
 * own `onTouch`.
 */
export function pressScale(pressed: boolean): number {
  return pressed ? GLASS_PRESS_SCALE : 1;
}

export function pressOpacity(pressed: boolean): number {
  return pressed ? 0.76 : 1;
}

/** The spring the press returns on (a fast ease-out down, a spring back). */
export function pressCurve(pressed: boolean): Curve | ICurve {
  return pressed ? Curve.EaseOut : curves.springMotion(0.32, 0.88);
}

export function pressDuration(pressed: boolean): number {
  return pressed ? 90 : 280;
}

/** Treat an unreadable system effects preference as a request for a still surface. */
export function floatingEffects(context: common.Context | undefined, enabled: boolean = true): boolean {
  if (!enabled || context === undefined || !canIUse('SystemCapability.ArkUI.ArkUI.Full')
    || !canIUse('SystemCapability.Applications.Settings.Core')) {
    return false;
  }
  try {
    const scale = settings.getValueSync(context, 'animator_duration_scale', '1');
    return Number(scale) > 0;
  } catch (e) {
    return false;
  }
}

/** The button owns the entire hit area, including the glass rim. */
@Component
export struct FloatingActionSurface {
  @Prop dark: boolean = false;
  @Prop effects: boolean = false;
  @Prop actionEnabled: boolean = true;
  @Prop label: string = '';
  @Prop actionId: string = '';
  @BuilderParam content: () => void = this.emptyContent;
  onTap: () => void = () => {};

  @Builder
  private emptyContent() {
  }

  build() {
    Button({ type: ButtonType.Capsule, stateEffect: true }) {
      this.content()
    }
    .constraintSize({ minWidth: 44, minHeight: 44 })
    .padding({ left: 12, right: 12 })
    .backgroundColor(this.effects ? GlassSurface.barFill(this.dark) : Theme.of(this.dark).bg)
    .backdropBlur(this.effects ? GlassSurface.blur(this.dark) : 0)
    .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
    .shadow({
      radius: this.effects ? GlassSurface.shadowRadius(this.dark) : 0,
      color: GlassSurface.shadowColor(this.dark),
      offsetX: 0,
      offsetY: 2
    })
    .hitTestBehavior(HitTestMode.Block)
    .id(this.actionId)
    .accessibilityText(this.label)
    .enabled(this.actionEnabled)
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * A round glass action: 36-40pt, a `backdropBlur` circle with a rim, that
 * scales and dims on press with a spring — the trailing action in Livo's
 * `PageHeader`, in Alma's palette.
 *
 * `icon` is a `sys.symbol.*` name; the caller passes a string so the glyph
 * stays a token (the name is validated at compile time as a resource).
 */
@Component
export struct GlassIconButton {
  /** The `sys.symbol.*` resource (e.g. `$r('sys.symbol.chevron_backward')`). */
  icon: Resource = $r('sys.symbol.chevron_backward');
  /** The glyph size in vp (22 in a 40pt button, as Livo`ACTION_ICON_SIZE`). */
  iconSize: number = 22;
  /** The glyph colour; the accent when unset. */
  tint: string = '';
  /** The circle's diameter (36 for a bar, 40 for a trailing action). */
  diameter: number = 40;
  dark: boolean = false;
  /** Accessible name for the control. */
  label: string = '';
  onTap: (() => void) | undefined = undefined;

  @State private pressed: boolean = false;
  @State private effectsEnabled: boolean = false;
  private settingsUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.refreshEffects();
    this.settingsUnsubscribe = SettingsStore.onChange(() => this.refreshEffects());
  }

  aboutToDisappear(): void {
    this.settingsUnsubscribe?.();
    this.settingsUnsubscribe = undefined;
  }

  private refreshEffects(): void {
    const context = this.getUIContext().getHostContext();
    this.effectsEnabled = floatingEffects(context, SettingsStore.visualEffectsEnabled()) &&
      !SettingsStore.reduceMotionEnabled();
  }

  build() {
    Row() {
      SymbolGlyph(this.icon)
        .fontSize(this.iconSize)
        .fontColor([this.tint.length > 0 ? this.tint : Theme.of(this.dark).fg])
    }
    .width(this.diameter)
    .height(this.diameter)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.effectsEnabled ? circleGlass(this.dark).fill : Theme.of(this.dark).bg)
    .backdropBlur(this.effectsEnabled ? circleGlass(this.dark).blur : 0)
    .borderRadius(this.diameter / 2)
    .clip(true)
    .border({ width: 0.8, color: circleGlass(this.dark).rim })
    .shadow({
      radius: this.effectsEnabled ? circleGlass(this.dark).shadowRadius : 0,
      color: circleGlass(this.dark).shadowColor,
      offsetX: 0,
      offsetY: 2
    })
    .scale({
      x: this.effectsEnabled ? pressScale(this.pressed) : 1,
      y: this.effectsEnabled ? pressScale(this.pressed) : 1
    })
    .opacity(pressOpacity(this.pressed))
    .animation({
      duration: this.effectsEnabled ? pressDuration(this.pressed) : 0,
      curve: pressCurve(this.pressed)
    })
    .accessibilityText(this.label)
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
        return;
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      this.onTap?.();
    })
  }
}

/**
 * A floating glass pill bar (a tab rail, a dock, a floating search field): the
 * bar shape from `barGlass` — translucent fill, rim, blur, shadow — and the
 * caller's content inside. Height and width come from the caller via the
 * `Content` builder slot.
 *
 * A `@BuilderParam` slot keeps the children in the caller's scope, the same
 * way Livo's `FloatingRootPageLayout` passes its header through.
 */
@Component
export struct GlassBar {
  dark: boolean = false;
  /** The corner radius: `CapsuleShape` by default (a pill). */
  radius: number = 999;
  /** The caller's contents. */
  @BuilderParam content: () => void = this.emptyContent;
  /** Lift the bar off the page: off for a flat bar inside a page. */
  elevated: boolean = true;

  @Builder
  private emptyContent() {
  }

  build() {
    Row() {
      this.content()
    }
    .backgroundColor(barGlass(this.dark).fill)
    .backdropBlur(barGlass(this.dark).blur)
    .borderRadius(this.radius)
    .border({ width: 0.8, color: barGlass(this.dark).rim })
    .shadow({
      radius: this.elevated ? barGlass(this.dark).shadowRadius : 0,
      color: this.elevated ? barGlass(this.dark).shadowColor : Color.Transparent,
      offsetX: 0,
      offsetY: 2
    })
  }
}

/** The hairline used under a section header / above a list: `Palette.border`
 *  in the appearance's light/dark value, so a screen stops writing `#e3e3e8`. */
export function hairline(dark: boolean): string {
  return dark ? Palette.borderDark : Palette.border;
}

/** The muted fill chips and tool rows sit on (`--pill`), by appearance. */
export function pillFill(dark: boolean): string {
  return dark ? Palette.pillDark : Palette.pill;
}

/** The spacing the phone's edges pad a page by (iOS `Theme.Spacing.gutter`). */
export const PAGE_GUTTER: number = Tokens.spaceMd;
