/**
 * Visual rules only: spacing, radii, type sizes and the palette shared across
 * screens.
 *
 * These are the ArkTS stand-ins for the tokens the iOS
 * (`Design/Theme.swift`, `enum Theme.Palette`) and Android (`design/Theme.kt`,
 * `P: Palette`) clients already use. The hex values are copied from there so a
 * screen ported later paints the same colours. A value that only one screen
 * needs does not belong here.
 */
export class Tokens {
  static readonly spaceXs: number = 4;
  static readonly spaceSm: number = 8;
  static readonly spaceMd: number = 16;
  static readonly spaceLg: number = 24;

  static readonly radiusCard: number = 12;

  static readonly textCaption: number = 12;
  static readonly textBody: number = 15;
  static readonly textTitle: number = 20;
}

/**
 * Magpie's tokens as Alma draws them, light and dark in one place.
 *
 * Keep in step with `Theme.Palette` (iOS) and `P` (Android); a colour that only
 * one screen needs stays in that screen.
 */
export class Palette {
  // --bg / --fg
  static readonly background: string = '#ffffff';
  static readonly backgroundDark: string = '#1a1a1e';
  static readonly foreground: string = '#1c1c21';
  static readonly foregroundDark: string = '#ededf1';

  // --accent / --accent-fg: the prominent button
  static readonly primary: string = '#45474e';
  static readonly primaryDark: string = '#c6c8ce';
  static readonly primaryForeground: string = '#ffffff';
  static readonly primaryForegroundDark: string = '#17181b';

  // --muted: secondary copy
  static readonly mutedForeground: string = '#85858d';
  static readonly mutedForegroundDark: string = '#8b8b94';

  // --line
  static readonly border: string = '#e3e3e8';
  static readonly borderDark: string = '#333339';
}
