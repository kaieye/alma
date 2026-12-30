import { common } from '@kit.AbilityKit';
import { SettingsStore } from './SettingsStore';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';

/**
 * Shared helpers for the Settings screens: the theme-aware colours (honouring
 * the saved Appearance choice), the text-size multiplier from Settings →
 * Appearance → Text Size, and the small styled pieces every page repeats.
 *
 * Mirrors the `IosRow` / `IosSection` / `IosToggle` pattern Android and iOS
 * share so the pages stay visually identical without a full design system.
 */
export class SettingsStyle {
  /** iOS inset-grouped rows keep a 52pt minimum, including one-line rows. */
  static readonly ROW_MIN_HEIGHT: number = 52;
  static readonly PAGE_PAD_X: number = 16;
  static readonly CARD_RADIUS: number = 26;

  /** The resolved dark flag: saved theme (System / Light / Dark) applied to the
   *  device's colour mode. */
  static dark(systemDark: boolean): boolean {
    if (SettingsStore.themeMode() === 'dark') {
      return true;
    }
    if (SettingsStore.themeMode() === 'light') {
      return false;
    }
    return systemDark;
  }

  static bg(dark: boolean): string {
    return dark ? Palette.backgroundDark : '#f4f4f6';
  }

  static cell(dark: boolean): string {
    return dark ? Palette.cardDark : Palette.card;
  }

  static fg(dark: boolean): string {
    return dark ? Palette.foregroundDark : Palette.foreground;
  }

  static secondary(dark: boolean): string {
    return dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  static border(dark: boolean): string {
    return dark ? Palette.borderDark : Palette.border;
  }

  static input(dark: boolean): string {
    return dark ? Palette.borderDark : Palette.pill;
  }

  static danger(dark: boolean): string {
    return dark ? Palette.destructiveDark : Palette.destructive;
  }

  /** The accent: Magpie's graphite (iOS `Theme.Palette.primary` / Android
   *  `P.primary`). Settings used a system blue (`#2f6fed` / `#7cb2ff`), which
   *  does not exist in the other clients' palette and made Settings the one
   *  screen with a different accent. */
  static accent(dark: boolean): string {
    return dark ? Palette.primaryDark : Palette.primary;
  }

  static primaryFg(dark: boolean): string {
    return dark ? Palette.primaryForegroundDark : Palette.primaryForeground;
  }

  static primaryBg(dark: boolean): string {
    return dark ? Palette.primaryDark : Palette.primary;
  }

  /** A font size at the chosen Text Size scale, rounded to 1 decimal. */
  static text(size: number): number {
    return Math.round(size * SettingsStore.textSizeScale() * 10) / 10;
  }
}

/** Reads the device colour mode from the ability context, if present. */
export function systemDark(context: common.Context | undefined): boolean {
  if (context === undefined) {
    return false;
  }
  try {
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  } catch (e) {
    return false;
  }
}

/** A small Settings section header. */
@Component
export struct SettingsSectionHeader {
  title: string = '';
  @Prop dark: boolean = false;

  build() {
    Text(this.title)
      .fontSize(SettingsStyle.text(Tokens.textHeadline))
      .fontColor(SettingsStyle.fg(this.dark))
      .fontWeight(FontWeight.Medium)
      .width('100%')
      .padding({ left: SettingsStyle.PAGE_PAD_X * 2, right: SettingsStyle.PAGE_PAD_X * 2, top: 8, bottom: 10 })
  }
}

/** A small Settings section footer: explanatory copy in secondary colour. */
@Component
export struct SettingsSectionFooter {
  text: string = '';
  @Prop dark: boolean = false;

  build() {
    Text(this.text)
      .fontSize(SettingsStyle.text(Tokens.textCaption + 1))
      .fontColor(SettingsStyle.fg(this.dark))
      .width('100%')
      .padding({ left: SettingsStyle.PAGE_PAD_X * 2, right: SettingsStyle.PAGE_PAD_X * 2, top: 4, bottom: Tokens.spaceSm })
  }
}

/**
 * One Settings row: label on the left, a value or control on the right,
 * optional chevron and click.
 */
@Component
export struct SettingsRow {
  title: string = '';
  subtitle: string = '';
  value: string = '';
  showChevron: boolean = false;
  destructive: boolean = false;
  @Prop dark: boolean = false;
  onTap: (() => void) | undefined = undefined;

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(this.destructive ? SettingsStyle.danger(this.dark) : SettingsStyle.fg(this.dark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.value.length > 0) {
        Text(this.value)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.secondary(this.dark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })
          .textAlign(TextAlign.End)
      }
      if (this.showChevron) {
        Text('›')
          .fontSize(SettingsStyle.text(18))
          .fontColor(SettingsStyle.secondary(this.dark))
      }
    }
    .width('100%')
    .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 6, bottom: 6 })
    .onClick(() => {
      this.onTap?.();
    })
  }
}

/**
 * A two- or three-way segmented picker: a row of small buttons, the selected
 * one filled with the accent colour, matching Android's `SegmentedPicker` and
 * iOS's `.pickerStyle(.segmented)`.
 */
@Component
export struct SettingsSegmented {
  options: string[] = [];
  titles: string[] = [];
  selected: string = '';
  @Prop dark: boolean = false;
  onSelect: ((value: string) => void) | undefined = undefined;

  build() {
    Row({ space: 2 }) {
      ForEach(this.options, (option: string, index: number) => {
        Button() {
          Text(index < this.titles.length ? this.titles[index] : option)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontWeight(option === this.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(option === this.selected ? SettingsStyle.primaryFg(this.dark) : SettingsStyle.fg(this.dark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center)
            .width('100%')
        }
          .backgroundColor(option === this.selected ? SettingsStyle.primaryBg(this.dark) : Color.Transparent)
          .height(34)
          .padding({ left: 6, right: 6 })
          .borderRadius(9)
          .layoutWeight(1)
          .onClick(() => {
            this.onSelect?.(option);
          })
      }, (option: string) => option)
    }
    .width('100%')
    .padding({ left: 3, right: 3, top: 3, bottom: 3 })
    .borderRadius(12)
    .backgroundColor(SettingsStyle.input(this.dark))
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}

/**
 * A switch row: the title (and optional subtitle) on the left, an On/Off
 * toggle-like button on the right, the pattern the existing Settings view
 * already uses.
 */
@Component
export struct SettingsToggleRow {
  title: string = '';
  subtitle: string = '';
  checked: boolean = false;
  active: boolean = true;
  @Prop dark: boolean = false;
  onToggle: ((next: boolean) => void) | undefined = undefined;

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(this.active ? SettingsStyle.fg(this.dark) : SettingsStyle.secondary(this.dark))
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(SettingsStyle.text(Tokens.textCaption))
            .fontColor(SettingsStyle.secondary(this.dark))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.checked })
        .selectedColor(SettingsStyle.primaryBg(this.dark))
        .enabled(this.active)
        .onChange((isOn: boolean) => {
          this.onToggle?.(isOn);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: SettingsStyle.ROW_MIN_HEIGHT })
    .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X, top: 8, bottom: 8 })
  }
}

/** A thin full-width separator line inside a settings card. */
@Component
export struct SettingsSeparator {
  @Prop dark: boolean = false;

  build() {
    Row()
      .width('100%')
      .height(0.5)
      .backgroundColor(SettingsStyle.border(this.dark))
      .padding({ left: SettingsStyle.PAGE_PAD_X, right: 0 })
  }
}

/** The pushed-page header: a back chevron, an inline title, and optional
 *  trailing button text. Mirrors `SettingsPageScaffold`'s NavBar. */
@Component
export struct SettingsPageHeader {
  title: string = '';
  @Prop dark: boolean = false;
  trailing: string = '';
  onBack: (() => void) | undefined = undefined;
  onTrailing: (() => void) | undefined = undefined;

  build() {
    Row({ space: 8 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_backward'),
        iconSize: 20,
        diameter: 44,
        dark: this.dark,
        immersive: true,
        label: 'Back',
        onTap: () => {
          this.onBack?.();
        }
      })
      Text(this.title)
        .fontSize(SettingsStyle.text(Tokens.textHeadline))
        .fontWeight(FontWeight.Medium)
        .fontColor(SettingsStyle.fg(this.dark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.trailing.length > 0) {
        Button(this.trailing)
          .fontSize(SettingsStyle.text(Tokens.textBody))
          .fontColor(SettingsStyle.accent(this.dark))
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.onTrailing?.();
          })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: Tokens.spaceXs, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
  }
}
