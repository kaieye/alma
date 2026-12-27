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
  /** The bubble / composer radius both clients use (`Theme.Radius.bubble` 20,
   *  `Theme.Radius.composer` 22 — one pill for the phone). */
  static readonly radiusPill: number = 20;
  /** The radius of a Settings / sheet card (`Theme.SettingsGrid` / Android's
   *  `cardRadius`). */
  static readonly radiusSheet: number = 16;

  static readonly textCaption: number = 12;
  static readonly textBody: number = 15;
  static readonly textTitle: number = 20;
  static readonly textHeadline: number = 17;
}

/**
 * Magpie's tokens as Alma draws them, light and dark in one place.
 *
 * Keep in step with `Theme.Palette` (iOS) and `P` (Android); a colour that only
 * one screen needs stays in that screen. The semantic groups (`Surface`,
 * `Text`, `Status`, `Swipe`) mirror iOS `Theme.Surface` / `Theme.Text` /
 * `Theme.Status` / `Theme.Swipe`, so a screen asks for a meaning, not a hex.
 */
export class Palette {
  // --bg / --fg
  static readonly background: string = '#ffffff';
  static readonly backgroundDark: string = '#1a1a1e';
  static readonly foreground: string = '#1c1c21';
  static readonly foregroundDark: string = '#ededf1';
  /** --fg-2: secondary copy with more contrast than --muted (iOS `foreground2`). */
  static readonly foreground2: string = '#4b4b53';
  static readonly foreground2Dark: string = '#b9b9c1';

  // --card / --pop-bg
  static readonly card: string = '#ffffff';
  static readonly cardDark: string = '#232327';
  static readonly popover: string = '#ffffff';
  static readonly popoverDark: string = '#26262b';

  // --accent / --accent-fg: the prominent button
  static readonly primary: string = '#45474e';
  static readonly primaryDark: string = '#c6c8ce';
  static readonly primaryForeground: string = '#ffffff';
  static readonly primaryForegroundDark: string = '#17181b';

  // --pill: the muted fill and the reader's own turn
  static readonly pill: string = '#f1f1f4';
  static readonly pillDark: string = '#2d2d33';
  static readonly pillHover: string = '#e9e9ee';
  static readonly pillHoverDark: string = '#36363d';

  // --muted: secondary copy
  static readonly mutedForeground: string = '#85858d';
  static readonly mutedForegroundDark: string = '#8b8b94';

  // --ctl-fg: the glyph of a control
  static readonly control: string = '#63636b';
  static readonly controlDark: string = '#a1a1aa';

  // --line / --line-2
  static readonly border: string = '#e3e3e8';
  static readonly borderDark: string = '#333339';
  static readonly line2: string = '#ececf0';
  static readonly line2Dark: string = '#2c2c32';

  // --sel
  static readonly selection: string = '#ececef';
  static readonly selectionDark: string = '#2f3035';

  // --red: destructive copy
  static readonly destructive: string = '#d64545';
  static readonly destructiveDark: string = '#f28b82';

  // --card inside a page: a quiet fill for chips, tool rows and code blocks
  static readonly codeBlock: string = '#f9f9fb';
  static readonly codeBlockDark: string = '#1f1f23';
}

/** What a mark says about work: waiting on the reader, done, failed.
 *  iOS `Theme.Status`, the desktop's quiet tones (`hdsOrange500` etc.). */
export class StatusColors {
  static readonly waiting: string = '#ae7d53';
  static readonly waitingDark: string = '#cba887';
  static readonly done: string = '#5b8a74';
  static readonly doneDark: string = '#7ba791';
  static readonly failed: string = '#a9605a';
  static readonly failedDark: string = '#c98a84';
  static readonly merged: string = '#786ba3';
  static readonly mergedDark: string = '#9e94c2';
}

/** Swipe actions: Magpie has no rainbow, so what isn't a warning is graphite.
 *  iOS `Theme.Swipe`, each dark enough for the action's white label. */
export class SwipeColors {
  static readonly neutral: string = '#63636b';
  static readonly neutralDark: string = '#4a4a52';
  static readonly quiet: string = '#85858d';
  static readonly quietDark: string = '#3f3f46';
  static readonly pin: string = '#c9923a';
  static readonly pinDark: string = '#9c7535';
  static readonly done: string = '#4f9a6b';
  static readonly doneDark: string = '#3f7d57';
  static readonly destructive: string = '#d64545';
  static readonly destructiveDark: string = '#b44a45';
}

/**
 * The resolved colours for one appearance, as the rendered views ask for a
 * meaning (`theme.fg`, `theme.secondary`, `theme.pill`, …) instead of a hex.
 *
 * Every screen currently repeats `private dark()` and four or five one-line
 * colour helpers; this is the single table they all read, kept in step with
 * iOS `Theme.Palette` / Android `P`. `Theme.of(dark)` builds the palette; a
 * component only stores `dark: boolean` and calls `Theme.of(this.dark)`.
 */
export class Theme {
  readonly dark: boolean;

  private constructor(dark: boolean) {
    this.dark = dark;
  }

  static of(dark: boolean): Theme {
    return new Theme(dark);
  }

  /** Picks the light or dark value of a token pair. */
  static pick(dark: boolean, light: string, darkValue: string): string {
    return dark ? darkValue : light;
  }

  get bg(): string {
    return Theme.pick(this.dark, Palette.background, Palette.backgroundDark);
  }

  get fg(): string {
    return Theme.pick(this.dark, Palette.foreground, Palette.foregroundDark);
  }

  get fg2(): string {
    return Theme.pick(this.dark, Palette.foreground2, Palette.foreground2Dark);
  }

  get secondary(): string {
    return Theme.pick(this.dark, Palette.mutedForeground, Palette.mutedForegroundDark);
  }

  get tertiary(): string {
    return Theme.pick(this.dark, Palette.mutedForeground, Palette.mutedForegroundDark);
  }

  get control(): string {
    return Theme.pick(this.dark, Palette.control, Palette.controlDark);
  }

  get card(): string {
    return Theme.pick(this.dark, Palette.card, Palette.cardDark);
  }

  get popover(): string {
    return Theme.pick(this.dark, Palette.popover, Palette.popoverDark);
  }

  /** The accent: the graphite primary button and the selected pill. */
  get accent(): string {
    return Theme.pick(this.dark, Palette.primary, Palette.primaryDark);
  }

  get accentFg(): string {
    return Theme.pick(this.dark, Palette.primaryForeground, Palette.primaryForegroundDark);
  }

  /** The muted fill (`--pill`): chips, tool rows, the reader's own turn. */
  get pill(): string {
    return Theme.pick(this.dark, Palette.pill, Palette.pillDark);
  }

  get pillHover(): string {
    return Theme.pick(this.dark, Palette.pillHover, Palette.pillHoverDark);
  }

  get separator(): string {
    return Theme.pick(this.dark, Palette.line2, Palette.line2Dark);
  }

  get border(): string {
    return Theme.pick(this.dark, Palette.border, Palette.borderDark);
  }

  get selection(): string {
    return Theme.pick(this.dark, Palette.selection, Palette.selectionDark);
  }

  get destructive(): string {
    return Theme.pick(this.dark, Palette.destructive, Palette.destructiveDark);
  }

  get codeBlock(): string {
    return Theme.pick(this.dark, Palette.codeBlock, Palette.codeBlockDark);
  }
}
