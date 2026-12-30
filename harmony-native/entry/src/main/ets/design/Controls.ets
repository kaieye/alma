import { Theme, Tokens } from './Tokens';
import { circleGlass, floatingEffects, pressCurve, pressDuration, pressOpacity, pressScale } from './Glass';
import { Haptics } from '../platform/Haptics';
import { SettingsStore } from '../features/settings/SettingsStore';

/**
 * The shared controls every Alma screen draws from, so a page no longer
 * re-declares `private dark()`, `private fg()`, a 36pt `Button('‹')` or its
 * own press logic.
 *
 * Mirrors the role of iOS `Design/` (`TitleCapsule`, `Chip`, the buttons) and
 * Android `design/Ios.kt` / `Controls.kt`: the visual rules live here, the
 * page supplies the data and the callback.
 *
 * Text sizing follows the saved Text Size step (SettingsStore.textSizeScale),
 * as every screen already did with its own `fs()`.
 */

/** A font size at the saved Text Size scale, to one decimal place. */
export function scaledFont(size: number): number {
  return Math.round(size * SettingsStore.textSizeScale() * 10) / 10;
}

/** The two square chat outlines used by the phone's empty state and home mark. */
@Component
export struct DoubleBubbleGlyph {
  diameter: number = 24;
  color: string = '#77777f';

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.messages_square'))
        .width(this.diameter)
        .height(this.diameter)
        .objectFit(ImageFit.Contain)
        .fillColor(this.color)
    }
    .width(this.diameter + 8)
    .height(this.diameter + 8)
  }
}

/** The appearance for a view that mirrors `themeMode` (the shell pushes it down
 *  so a change in Settings repaints). `systemDark` is the device's own mode. */
export function themeFor(themeMode: string, systemDark: boolean): Theme {
  if (themeMode === 'dark') {
    return Theme.of(true);
  }
  if (themeMode === 'light') {
    return Theme.of(false);
  }
  return Theme.of(systemDark);
}

/**
 * A round toolbar button: 36pt, a transparent or floating glass fill, the
 * shared press feedback (scale + dim + spring) and a light haptic.
 *
 * This is the `‹` back chevron and the trailing round actions (search, add,
 * more) that every page was drawing as `Button('‹')` / `Button('+ New')`.
 * `icon` is a `sys.symbol.*` resource; `text` is a short label button.
 */
@Component
export struct IconButton {
  /** A `sys.symbol.*` resource (preferred). */
  @Prop icon: Resource | undefined = undefined;
  /** Overlay two message outlines for the personal-chat entry. */
  @Prop doubleMessage: boolean = false;
  /** A short text label when there is no symbol (e.g. a count). */
  @Prop text: string = '';
  /** Glyph size in vp; 22 for a back chevron, 18 for a trailing action. */
  @Prop iconSize: number = 18;
  /** 36 for a bar action, 44 for a tappable row end. */
  @Prop diameter: number = 36;
  /** The glyph colour; the theme's foreground when unset. */
  @Prop tint: string = '';
  /** An optional rim for surfaces whose light outline is visible on white. */
  @Prop rimColor: string = '';
  @Prop dark: boolean = false;
  /** A floating glass circle instead of a flat transparent one. */
  @Prop filled: boolean = false;
  /** The immersive floating-glass treatment used by page-header actions. */
  @Prop immersive: boolean = false;
  /** Accessible name. */
  @Prop label: string = '';
  /** Whether this action emits the shared light haptic on tap. */
  @Prop haptic: boolean = true;
  @Prop interactive: boolean = true;
  onTap: (() => void) | undefined = undefined;

  @State private pressed: boolean = false;

  private color(): string {
    return this.tint.length > 0 ? this.tint : Theme.of(this.dark).fg;
  }

  private reduceMotion(): boolean {
    return SettingsStore.reduceMotionEnabled();
  }

  private glassRequested(): boolean {
    return this.filled || this.immersive;
  }

  private glassEnabled(): boolean {
    return this.glassRequested() && floatingEffects(
      this.getUIContext().getHostContext(), SettingsStore.visualEffectsEnabled()) && !this.reduceMotion();
  }

  build() {
    Row() {
      if (this.doubleMessage) {
        DoubleBubbleGlyph({ diameter: this.iconSize, color: this.color() })
      } else if (this.icon !== undefined) {
        SymbolGlyph(this.icon)
          .fontSize(this.iconSize)
          .fontColor([this.color()])
      } else if (this.text.length > 0) {
        Text(this.text)
          .fontSize(scaledFont(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.color())
          .maxLines(1)
      }
    }
    .width(this.diameter)
    .height(this.diameter)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(this.diameter / 2)
    .backgroundColor(this.glassEnabled() ? circleGlass(this.dark).fill :
      (this.glassRequested() ? Theme.of(this.dark).bg : Color.Transparent))
    .backdropBlur(this.glassEnabled() ? circleGlass(this.dark).blur : 0)
    .clip(this.glassEnabled())
    .border(this.rimColor.length > 0
      ? { width: 0.8, color: this.rimColor }
      : (this.filled || this.immersive ? { width: 0.8, color: circleGlass(this.dark).rim } : { width: 0 }))
    .shadow({
      radius: this.glassEnabled() ? circleGlass(this.dark).shadowRadius : 0,
      color: circleGlass(this.dark).shadowColor,
      offsetX: 0,
      offsetY: 2
    })
    .scale({
      x: this.reduceMotion() ? 1 : pressScale(this.pressed),
      y: this.reduceMotion() ? 1 : pressScale(this.pressed)
    })
    .opacity(this.interactive ? pressOpacity(this.pressed) : 0.38)
    .enabled(this.interactive)
    .animation({
      duration: this.reduceMotion() ? 120 : pressDuration(this.pressed),
      curve: this.reduceMotion() ? Curve.EaseOut : pressCurve(this.pressed)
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
      if (this.haptic) Haptics.light();
      this.onTap?.();
    })
  }
}

/**
 * The page header: a leading back action (or a caller-supplied slot), a
 * title that can sit centred in the bar or left-aligned after the back, and
 * trailing actions.
 *
 * The shell/rows keep their own header arrangement; this is the shared
 * geometry — 44pt min height, the gutter padding, the optional hairline under
 * it — so a pushed page's bar reads the same as every other.
 */
@Component
export struct PageHeader {
  title: string = '';
  @Prop dark: boolean = false;
  /** Show a back chevron on the left. */
  showBack: boolean = true;
  /** A short text action on the right (e.g. Done). */
  trailing: string = '';
  /** Whether the right action is a filled accent pill (iOS's prominent Done is
   *  plain accent text; the filled pill is for a primary action). */
  trailingFilled: boolean = false;
  /** Centre the title in the bar instead of after the back. */
  centred: boolean = false;
  /** Draw the hairline under the bar. */
  hairline: boolean = false;
  onBack: (() => void) | undefined = undefined;
  onTrailing: (() => void) | undefined = undefined;
  @BuilderParam leading: () => void = this.emptyLeading;
  @BuilderParam trailingSlot: () => void = this.emptyTrailing;

  @Builder
  private emptyLeading() {
  }

  @Builder
  private emptyTrailing() {
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Row({ space: 8 }) {
        if (this.showBack) {
          IconButton({
            icon: $r('sys.symbol.chevron_backward'),
            iconSize: 20,
            diameter: 36,
            dark: this.dark,
            immersive: true,
            label: 'Back',
            onTap: () => {
              this.onBack?.();
            }
          })
        }
        this.leading()
        if (!this.centred) {
          Text(this.title)
            .fontSize(scaledFont(Tokens.textBody))
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.of(this.dark).fg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        } else {
          Blank()
        }
        if (this.trailing.length > 0) {
          Button(this.trailing)
            .fontSize(scaledFont(Tokens.textBody))
            .fontWeight(this.trailingFilled ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.trailingFilled ? Theme.of(this.dark).accentFg : Theme.of(this.dark).accent)
            .backgroundColor(this.trailingFilled ? Theme.of(this.dark).accent : Color.Transparent)
            .height(this.trailingFilled ? 34 : 36)
            .padding(this.trailingFilled ? { left: 14, right: 14 } : { left: 6, right: 6 })
            .borderRadius(this.trailingFilled ? 17 : 18)
            .onClick(() => {
              Haptics.light();
              this.onTrailing?.();
            })
        }
        this.trailingSlot()
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.centred) {
        Text(this.title)
          .fontSize(scaledFont(Tokens.textBody))
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.of(this.dark).fg)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .padding({
            left: this.showBack ? 48 : Tokens.spaceMd,
            right: this.trailing.length > 0 ? 48 : Tokens.spaceMd
          })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .border(this.hairline ? { width: { bottom: 0.5 }, color: Theme.of(this.dark).separator } : { width: 0 })
  }
}

/**
 * A chat bubble: the reader's own turn is a pale pill (`--pill`, solid on the
 * white page), Alma's is flat prose as both clients draw her. The radius is
 * `Tokens.radiusPill` (20).
 */
@Component
export struct MessageBubble {
  role: string = 'assistant';
  @Prop dark: boolean = false;

  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  private emptyContent() {
  }

  build() {
    Column() {
      this.content()
    }
    .alignItems(HorizontalAlign.Start)
    .padding(this.role === 'user' ? { left: 14, right: 14, top: 8, bottom: 8 } : { left: 0, right: 0, top: 0, bottom: 0 })
    .backgroundColor(this.role === 'user' ? Theme.of(this.dark).pill : Color.Transparent)
    .borderRadius(this.role === 'user' ? Tokens.radiusPill : 0)
  }
}

/**
 * A section heading in a list (a day, a project, a GTD bucket): small,
 * secondary, the same type as both clients' list section titles.
 */
@Component
export struct SectionTitle {
  title: string = '';
  @Prop dark: boolean = false;
  /** The trailing count label, when the section has one. */
  count: string = '';

  build() {
    Row({ space: 8 }) {
      Text(this.title)
        .fontSize(scaledFont(Tokens.textCaption))
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.of(this.dark).secondary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.count.length > 0) {
        Text(this.count)
          .fontSize(scaledFont(Tokens.textCaption))
          .fontColor(Theme.of(this.dark).secondary)
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 4 })
  }
}

/**
 * The page-level background: fills the screen with the theme's canvas.
 */
@Component
export struct PageSurface {
  @Prop dark: boolean = false;

  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  private emptyContent() {
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.dark).bg)
  }
}

/**
 * A row in a grouped card (Settings sections, pickers, the Providers detail):
 * title, optional subtitle, trailing value and chevron, tap callback.
 *
 * The geometry matches `SettingsTheme.SettingsRow`; a page that uses this
 * instead gets the pressed state and the haptic for free.
 */
@Component
export struct ListRow {
  title: string = '';
  subtitle: string = '';
  value: string = '';
  @Prop dark: boolean = false;
  showChevron: boolean = false;
  destructive: boolean = false;
  active: boolean = true;
  onTap: (() => void) | undefined = undefined;

  @State private pressed: boolean = false;

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(scaledFont(Tokens.textBody))
          .fontColor(!this.active ? Theme.of(this.dark).secondary : (this.destructive ? Theme.of(this.dark).destructive : Theme.of(this.dark).fg))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(scaledFont(Tokens.textCaption))
            .fontColor(Theme.of(this.dark).secondary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.value.length > 0) {
        Text(this.value)
          .fontSize(scaledFont(Tokens.textBody))
          .fontColor(Theme.of(this.dark).secondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.showChevron) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(15)
          .fontColor([Theme.of(this.dark).secondary])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
    .backgroundColor(this.pressed && this.active ? Theme.of(this.dark).selection : Color.Transparent)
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
      if (!this.active) {
        return;
      }
      Haptics.light();
      this.onTap?.();
    })
  }
}

/**
 * A full-width prominent action (the pairing screen's "Scan QR code"): a
 * filled graphite pill, 50pt tall, with the shared press feedback.
 */
@Component
export struct PrimaryButton {
  title: string = '';
  @Prop dark: boolean = false;
  buttonHeight: number = 50;
  active: boolean = true;
  onTap: (() => void) | undefined = undefined;

  @State private pressed: boolean = false;

  private reduceMotion(): boolean {
    return SettingsStore.reduceMotionEnabled();
  }

  build() {
    Row() {
      Text(this.title)
        .fontSize(scaledFont(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.of(this.dark).accentFg)
        .maxLines(1)
    }
    .width('100%')
    .height(this.buttonHeight)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(Theme.of(this.dark).accent)
    .borderRadius(14)
    .opacity(this.active ? (this.pressed ? 0.86 : 1) : 0.45)
    .scale({
      x: this.reduceMotion() ? 1 : (this.pressed ? 0.98 : 1),
      y: this.reduceMotion() ? 1 : (this.pressed ? 0.98 : 1)
    })
    .animation({
      duration: this.reduceMotion() ? 120 : pressDuration(this.pressed),
      curve: this.reduceMotion() ? Curve.EaseOut : pressCurve(this.pressed)
    })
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
      if (!this.active) {
        return;
      }
      Haptics.medium();
      this.onTap?.();
    })
  }
}
