/**
 * Remembered appearance choices: the theme (System / Light / Dark) and Alma's
 * own text size step.
 *
 * Port of `ios-native/Alma/App/AlmaApp.swift` (`Appearance`) +
 * `Design/TextSize.swift`, and `android-native/.../app/AlmaActivity.kt`
 * (`Appearance`) + `design/TextSize.kt`. Both clients keep these on the phone
 * (not on the computer) under the same keys: `appearance` = `system|light|dark`,
 * `textSize` = `small|standard|large|xlarge`.
 *
 * Persistence lives in the views (`SettingsStateStore` in
 * `features/settings/SettingsPrefsStore.ets`), and this module holds only the
 * pure decoding/clamping logic so it can be unit-tested without preferences.
 */

/** The theme choice (same raw values as both clients). */
export enum AppearanceMode {
  System = 'system',
  Light = 'light',
  Dark = 'dark'
}

/** Alma's text size step, the same four choices both clients offer. */
export enum TextSizeStep {
  Small = 'small',
  Standard = 'standard',
  Large = 'large',
  ExtraLarge = 'xlarge'
}

/** One text-size choice: its stored key, the scale it multiplies text by, and
 *  the Settings label. */
export class TextSizeChoice {
  readonly key: string;
  readonly scale: number;
  readonly title: string;

  constructor(key: string, scale: number, title: string) {
    this.key = key;
    this.scale = scale;
    this.title = title;
  }
}

/**
 * Appearance / Text Size logic: the pure half of what both clients do.
 *
 * Android's `TextSize` table: Small 15/17, Standard 1, Large 19/17,
 * Extra Large 21/17 — ratios of iOS's default body step (17 pt) so the steps
 * sit the same distance apart relative to the phone's own size.
 */
export class Appearance {
  static readonly THEME_KEY: string = 'appearance';
  static readonly TEXT_SIZE_KEY: string = 'textSize';

  static readonly ALL_MODES: string[] = ['system', 'light', 'dark'];

  static readonly TEXT_SIZES: TextSizeChoice[] = [
    new TextSizeChoice('small', 15 / 17, 'Small'),
    new TextSizeChoice('standard', 1, 'Standard'),
    new TextSizeChoice('large', 19 / 17, 'Large'),
    new TextSizeChoice('xlarge', 21 / 17, 'Extra Large')
  ];

  /** The stored theme raw value, falling back to System for anything unknown. */
  static parseMode(raw: string | undefined): string {
    return raw === 'light' || raw === 'dark' ? raw : 'system';
  }

  static defaultMode(): string {
    return 'system';
  }

  /** Whether a theme raw value is one the picker offers. */
  static isKnownMode(raw: string): boolean {
    return raw === 'light' || raw === 'dark' || raw === 'system';
  }

  /** The label for a theme raw value, as the segmented picker shows it. */
  static modeTitle(raw: string): string {
    const mode = Appearance.parseMode(raw);
    if (mode === 'light') {
      return 'Light';
    }
    if (mode === 'dark') {
      return 'Dark';
    }
    return 'System';
  }

  /** The next theme in the cycle System → Light → Dark → System (the desktop
   *  command palette's toggle order is different, so this is only the
   *  picker's own order). */
  static nextMode(raw: string): string {
    const mode = Appearance.parseMode(raw);
    if (mode === 'system') {
      return 'light';
    }
    if (mode === 'light') {
      return 'dark';
    }
    return 'system';
  }

  /** The stored text-size key, falling back to Standard for anything unknown. */
  static parseTextSize(raw: string | undefined): string {
    for (const choice of Appearance.TEXT_SIZES) {
      if (choice.key === raw) {
        return choice.key;
      }
    }
    return 'standard';
  }

  static textSizeChoice(key: string | undefined): TextSizeChoice {
    const parsed = Appearance.parseTextSize(key);
    for (const choice of Appearance.TEXT_SIZES) {
      if (choice.key === parsed) {
        return choice;
      }
    }
    return Appearance.TEXT_SIZES[1];
  }

  static textSizeScale(key: string | undefined): number {
    return Appearance.textSizeChoice(key).scale;
  }

  static textSizeTitle(key: string | undefined): string {
    return Appearance.textSizeChoice(key).title;
  }

  static nextTextSize(key: string | undefined): string {
    const parsed = Appearance.parseTextSize(key);
    for (let i = 0; i < Appearance.TEXT_SIZES.length; i++) {
      if (Appearance.TEXT_SIZES[i].key === parsed) {
        return Appearance.TEXT_SIZES[(i + 1) % Appearance.TEXT_SIZES.length].key;
      }
    }
    return 'standard';
  }

  /**
   * Resolves whether the app paints its dark palette.
   *
   * `mode` is the saved choice (`system` follows the device); `systemDark` is
   * what `resourceManager.getConfigurationSync().colorMode === COLOR_MODE_DARK`
   * answered. Light and Dark override the device, exactly as both clients'
   * `overrideUserInterfaceStyle` / `AppCompatDelegate.setDefaultNightMode`.
   */
  static isDark(mode: string, systemDark: boolean): boolean {
    const parsed = Appearance.parseMode(mode);
    if (parsed === 'dark') {
      return true;
    }
    if (parsed === 'light') {
      return false;
    }
    return systemDark;
  }

  /** Scales a font size by the Text Size choice, rounding to a whole point
   *  (ArkUI `fontSize` takes numbers; fractional sizes are fine but whole
   *  points keep rows on the same baseline). */
  static scaled(size: number, textSizeKey: string | undefined): number {
    const scaled = size * Appearance.textSizeScale(textSizeKey);
    return Math.round(scaled * 100) / 100;
  }
}
