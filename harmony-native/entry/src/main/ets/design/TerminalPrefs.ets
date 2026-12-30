import { TerminalScheme } from './TerminalScheme';
import { base46Schemes } from './TerminalSchemes.generated';

export { TerminalScheme };

/**
 * The terminal's typeface: the three bundled Nerd Font families both clients
 * offer. Port of `ios-native/Alma/Artifacts/TerminalFont.swift` and
 * `android-native/.../artifacts/TerminalFont.kt` (raw value, title, sample
 * prompt line, `defaultsKey`).
 *
 * The regular Nerd Font faces are registered from `resources/rawfile` under
 * these stable family names so Settings and every terminal surface use the
 * same choice.
 */
export class TerminalFontInfo {
  readonly rawValue: string;
  readonly title: string;

  constructor(rawValue: string, title: string) {
    this.rawValue = rawValue;
    this.title = title;
  }
}

export class TerminalFont {
  static readonly DEFAULTS_KEY: string = 'terminal.font';

  /** A prompt line with the glyphs a Nerd Font is for. */
  static readonly SAMPLE: string = '❯  main  ~/alma ❯ ls';

  static readonly ALL: TerminalFontInfo[] = [
    new TerminalFontInfo('jetbrains', 'JetBrains Mono'),
    new TerminalFontInfo('hack', 'Hack'),
    new TerminalFontInfo('cascadia', 'Cascadia Code')
  ];

  /** The stored face, falling back to JetBrains Mono (both clients' default). */
  static parse(raw: string | undefined): TerminalFontInfo {
    for (const face of TerminalFont.ALL) {
      if (face.rawValue === raw) {
        return face;
      }
    }
    return TerminalFont.ALL[0];
  }

  static title(raw: string | undefined): string {
    return TerminalFont.parse(raw).title;
  }

  /** A font family name ArkUI's `fontFamily` can refer to. */
  static family(raw: string | undefined): string {
    return TerminalFont.parse(raw).rawValue;
  }

  /** Bundled regular face registered by `WorkspaceTerminalView`. */
  static rawFile(raw: string | undefined): string {
    const family = TerminalFont.parse(raw).rawValue;
    if (family === 'hack') {
      return 'HackNerdFontMono-Regular.ttf';
    }
    if (family === 'cascadia') {
      return 'CaskaydiaCoveNerdFontMono-Regular.ttf';
    }
    return 'JetBrainsMonoNerdFontMono-Regular.ttf';
  }
}

/**
 * The terminal's text size, as both clients' `TerminalTextSize`:
 * an agent screen and the Terminal tab share it. A pinch sets it, and so do
 * the screen's menu and Settings → Terminal.
 *
 * Port of `android-native/.../agents/TerminalTextSize.kt` and
 * `ios-native/Alma/Artifacts/TerminalTextSize.swift`.
 */
export class TerminalTextSize {
  static readonly DEFAULTS_KEY: string = 'agents.screen.fontSize';
  static readonly STANDARD: number = 13.0;
  /** What a pinch, a step or Settings may set. */
  static readonly MIN: number = 8.0;
  static readonly MAX: number = 24.0;
  /** Shrink to Fit goes no smaller: a Mac's pane 200 columns wide drew at ~4pt
   *  on a phone, too small to read. Past it the screen pans sideways. */
  static readonly FIT_FLOOR: number = 9.0;

  /** Clamps into [MIN, MAX]; a non-finite value reads as STANDARD. */
  static clamped(size: number): number {
    if (!Number.isFinite(size)) {
      return TerminalTextSize.STANDARD;
    }
    return Math.min(TerminalTextSize.MAX, Math.max(TerminalTextSize.MIN, size));
  }

  /** The size a pinch has reached from where it started. */
  static pinched(base: number, magnification: number): number {
    return TerminalTextSize.clamped(base * magnification);
  }

  /** One step of Smaller / Larger: the next whole point that way. */
  static stepped(size: number, direction: number): number {
    const current = TerminalTextSize.clamped(size);
    const whole = Math.round(current);
    let next: number;
    if (direction > 0) {
      next = whole > current ? whole : whole + 1;
    } else {
      next = whole < current ? whole : whole - 1;
    }
    return TerminalTextSize.clamped(next);
  }

  /** The size at which `columns` cells span `width`, a cell being `perPoint`
   *  wide at 1 pt; never under FIT_FLOOR. */
  static fit(columns: number, width: number, perPoint: number): FitResult {
    if (width <= 0 || perPoint <= 0 || columns <= 0) {
      return new FitResult(TerminalTextSize.STANDARD, false);
    }
    const exact = width / (columns * perPoint);
    if (exact > TerminalTextSize.MAX) {
      return new FitResult(TerminalTextSize.MAX, false);
    }
    if (exact < TerminalTextSize.FIT_FLOOR) {
      return new FitResult(TerminalTextSize.FIT_FLOOR, true);
    }
    return new FitResult(exact, false);
  }

  /** How the row shows a size: "13 pt". */
  static label(size: number): string {
    return `${Math.round(TerminalTextSize.clamped(size))} pt`;
  }
}

/** How a Herdr pane's terminal columns fit on the phone. The key is shared
 * with the iOS and Android AgentScreen preferences. */
export enum TerminalWidthMode {
  Reflow = 'reflow',
  Original = 'original',
  Fit = 'fit'
}

export class TerminalPinchStart {
  readonly mode: TerminalWidthMode;
  readonly size: number;

  constructor(mode: TerminalWidthMode, size: number) {
    this.mode = mode;
    this.size = size;
  }
}

export class TerminalWidth {
  static readonly DEFAULTS_KEY: string = 'agents.screen.layout';

  static parse(raw: string | undefined): TerminalWidthMode {
    if (raw === TerminalWidthMode.Original) return TerminalWidthMode.Original;
    if (raw === TerminalWidthMode.Fit) return TerminalWidthMode.Fit;
    return TerminalWidthMode.Reflow;
  }

  /** A fitted screen leaves Fit when the user steps its font size. */
  static stepMode(mode: TerminalWidthMode): TerminalWidthMode {
    return mode === TerminalWidthMode.Fit ? TerminalWidthMode.Reflow : mode;
  }

  /** A pinch on a fitted screen starts at its displayed size in Original. */
  static pinchStart(mode: TerminalWidthMode, size: number, fitted: number): TerminalPinchStart {
    return mode === TerminalWidthMode.Fit
      ? new TerminalPinchStart(TerminalWidthMode.Original, TerminalTextSize.clamped(fitted))
      : new TerminalPinchStart(mode, TerminalTextSize.clamped(size));
  }
}

/** The fitted size plus whether the FIT_FLOOR clamped it. */
export class FitResult {
  readonly size: number;
  readonly clamped: boolean;

  constructor(size: number, clamped: boolean) {
    this.size = size;
    this.clamped = clamped;
  }
}

/** A parsed `terminal.scheme` choice. */
export class SchemeChoice {
  /** "mac" | "alma" | "scheme:<id>" */
  readonly raw: string;

  constructor(raw: string) {
    this.raw = raw;
  }

  static mac(): SchemeChoice {
    return new SchemeChoice('mac');
  }

  static almaChoice(): SchemeChoice {
    return new SchemeChoice('alma');
  }

  static scheme(id: string): SchemeChoice {
    return new SchemeChoice(`scheme:${id}`);
  }

  static fromRaw(raw: string | undefined): SchemeChoice {
    if (raw === 'alma') {
      return new SchemeChoice('alma');
    }
    if (raw !== undefined && raw.startsWith('scheme:')) {
      return new SchemeChoice(raw);
    }
    return new SchemeChoice('mac');
  }

  /** The base46 id for `Scheme`, else undefined. */
  schemeId(): string | undefined {
    return this.raw.startsWith('scheme:') ? this.raw.substring(7) : undefined;
  }
}

/**
 * The terminal colour scheme table and selection logic: the stock Alma light
 * and dark schemes, the desktop's base46 themes (generated), which one paints
 * right now, and its Settings title.
 *
 * Port of `ios-native/Alma/Artifacts/TerminalScheme.swift` and
 * `android-native/.../artifacts/TerminalScheme.kt`.
 */
export class TerminalSchemeStore {
  static readonly DEFAULTS_KEY: string = 'terminal.scheme';
  static readonly MAC_DARK_KEY: string = 'terminal.macDarkTheme';
  static readonly MAC_LIGHT_KEY: string = 'terminal.macLightTheme';

  /** The desktop's stock look with no base46 theme active. */
  static almaLight(): TerminalScheme {
    return new TerminalScheme(
      'alma-light', 'Alma', false,
      0xffffff, 0x1a1a1a, 0xadd6ff,
      [
        0x000000, 0xe45649, 0x50a14f, 0xc18401, 0x4078f2, 0xa626a4, 0x0184bc, 0x1a1a1a,
        0xa0a1a7, 0xe45649, 0x50a14f, 0xc18401, 0x4078f2, 0xa626a4, 0x0184bc, 0x1a1a1a
      ]);
  }

  static almaDark(): TerminalScheme {
    return new TerminalScheme(
      'alma-dark', 'Alma', true,
      0x282c34, 0xdcdfe4, 0x3e4451,
      [
        0x282c34, 0xe06c75, 0x98c379, 0xe5c07b, 0x61afef, 0xc678dd, 0x56b6c2, 0xdcdfe4,
        0x5c6370, 0xe06c75, 0x98c379, 0xe5c07b, 0x61afef, 0xc678dd, 0x56b6c2, 0xffffff
      ]);
  }

  static alma(dark: boolean): TerminalScheme {
    return dark ? TerminalSchemeStore.almaDark() : TerminalSchemeStore.almaLight();
  }

  private static base46Cache: TerminalScheme[] | undefined = undefined;

  /** The generated base46 table, decoded once. */
  static base46(): TerminalScheme[] {
    if (TerminalSchemeStore.base46Cache === undefined) {
      TerminalSchemeStore.base46Cache = base46Schemes();
    }
    return TerminalSchemeStore.base46Cache;
  }

  static base46ById(id: string | undefined): TerminalScheme | undefined {
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    for (const scheme of TerminalSchemeStore.base46()) {
      if (scheme.id === id) {
        return scheme;
      }
    }
    return undefined;
  }

  /** The base46 table's IDs as a comma-joined list (tests). */
  static base46Ids(): string[] {
    const out: string[] = [];
    for (const scheme of TerminalSchemeStore.base46()) {
      out.push(scheme.id);
    }
    return out;
  }

  static darkSchemes(): TerminalScheme[] {
    const out: TerminalScheme[] = [];
    for (const scheme of TerminalSchemeStore.base46()) {
      if (scheme.isDark) {
        out.push(scheme);
      }
    }
    return out;
  }

  static lightSchemes(): TerminalScheme[] {
    const out: TerminalScheme[] = [];
    for (const scheme of TerminalSchemeStore.base46()) {
      if (!scheme.isDark) {
        out.push(scheme);
      }
    }
    return out;
  }

  /**
   * What the terminal should paint right now.
   *   Mac      — the computer's base46 theme for the current appearance,
   *              else Alma's stock look
   *   Alma     — Alma's stock look, following the phone's appearance
   *   Scheme   — that base46 theme, else Alma's stock look
   */
  static resolved(choice: SchemeChoice, dark: boolean, macDarkTheme: string | undefined, macLightTheme: string | undefined): TerminalScheme {
    if (choice.raw === 'alma') {
      return TerminalSchemeStore.alma(dark);
    }
    const id = choice.schemeId();
    if (id !== undefined) {
      return TerminalSchemeStore.base46ById(id) ?? TerminalSchemeStore.alma(dark);
    }
    const macName = dark ? macDarkTheme : macLightTheme;
    return TerminalSchemeStore.base46ById(macName) ?? TerminalSchemeStore.alma(dark);
  }

  /** Settings row value: the title of a choice. */
  static title(choice: SchemeChoice): string {
    if (choice.raw === 'mac') {
      return 'Same as Computer';
    }
    if (choice.raw === 'alma') {
      return 'Alma';
    }
    const id = choice.schemeId();
    const scheme = TerminalSchemeStore.base46ById(id);
    return scheme !== undefined ? scheme.title : 'Alma';
  }

  /** The subtitle under "Same as Computer": the computer's picked theme name
   *  for this appearance, or why there is none. */
  static macSubtitle(dark: boolean, macDarkTheme: string | undefined, macLightTheme: string | undefined): string {
    const name = dark ? macDarkTheme : macLightTheme;
    if (name === undefined || name.length === 0) {
      return "The computer uses Alma's stock look";
    }
    const scheme = TerminalSchemeStore.base46ById(name);
    return scheme !== undefined ? scheme.title : "The computer's theme is not here yet";
  }
}
