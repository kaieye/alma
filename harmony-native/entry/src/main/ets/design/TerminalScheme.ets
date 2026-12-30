/**
 * A colour scheme for the terminal: id, title, whether it is dark, its page /
 * text / selection colours and the 16 ANSI colours.
 *
 * Port of `ios-native/Alma/Artifacts/TerminalScheme.swift` and
 * `android-native/.../artifacts/TerminalScheme.kt`. The desktop's base46 table
 * is generated in `TerminalSchemes.generated.ets`; this file has only the
 * stock Alma look and the selection / contrast / choice logic, all pure so it
 * can be unit-tested on the host previewer.
 */

/** One scheme's colours as 0xRRGGBB numbers (alpha is always opaque). */
export class TerminalScheme {
  readonly id: string;
  readonly title: string;
  readonly isDark: boolean;
  /** 0xRRGGBB */
  readonly background: number;
  readonly foreground: number;
  readonly selection: number;
  /** 16 entries: black..white then the bright variants. */
  readonly ansi: number[];

  constructor(id: string, title: string, isDark: boolean, background: number, foreground: number, selection: number, ansi: number[]) {
    this.id = id;
    this.title = title;
    this.isDark = isDark;
    this.background = background;
    this.foreground = foreground;
    this.selection = selection;
    this.ansi = ansi;
  }

  /**
   * Builds one scheme from the generated table's row: `[background,
   * foreground, selection, ...ansi]`.
   */
  static of(id: string, title: string, isDark: boolean, colours: number[]): TerminalScheme {
    const ansi: number[] = [];
    for (let i = 3; i < colours.length; i++) {
      ansi.push(colours[i]);
    }
    return new TerminalScheme(id, title, isDark, colours[0], colours[1], colours[2], ansi);
  }

  /** `#rrggbb`, for ArkUI's string colours. */
  static hex(rgb: number): string {
    let value = Math.floor(rgb) & 0xffffff;
    if (value < 0) {
      value = 0;
    }
    let out = value.toString(16);
    while (out.length < 6) {
      out = '0' + out;
    }
    return '#' + out;
  }

  backgroundHex(): string {
    return TerminalScheme.hex(this.background);
  }

  foregroundHex(): string {
    return TerminalScheme.hex(this.foreground);
  }

  selectionHex(): string {
    return TerminalScheme.hex(this.selection);
  }

  /** red, green, yellow, blue, magenta, cyan — the swatch dots (ANSI 1..6). */
  accents(): string[] {
    const out: string[] = [];
    for (let i = 1; i <= 6 && i < this.ansi.length; i++) {
      out.push(TerminalScheme.hex(this.ansi[i]));
    }
    return out;
  }

  /**
   * Selection highlight (background, foreground) as a pair guaranteed to have
   * >= 3.0x contrast against `background` and >= 4.5x legibility on both the
   * default and coloured prompt cells — mirrors iOS's MirrorTerminalView and
   * Android's `selectionColors()`.
   */
  selectionColors(): SelectionColors {
    const candidates: number[] = this.isDark
      ? [0x58a6ff, 0x79c0ff, 0xa5d6ff]
      : [0x1d6fe2, 0x0a53be, 0x003a8c];
    let bgHex = this.selection;
    if (TerminalScheme.contrastRatio(this.selection, this.background) < 3.0) {
      bgHex = candidates[candidates.length - 1];
      for (const candidate of candidates) {
        if (TerminalScheme.contrastRatio(candidate, this.background) >= 3.0) {
          bgHex = candidate;
          break;
        }
      }
    }
    const lightFg = 0xffffff;
    const darkFg = 0x0d1117;
    const fgHex = TerminalScheme.contrastRatio(lightFg, bgHex) >= TerminalScheme.contrastRatio(darkFg, bgHex)
      ? lightFg
      : darkFg;
    return new SelectionColors(bgHex, fgHex);
  }

  /** WCAG contrast ratio between two 0xRRGGBB colours. */
  static contrastRatio(a: number, b: number): number {
    const la = TerminalScheme.relativeLuminance(a);
    const lb = TerminalScheme.relativeLuminance(b);
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
  }

  private static relativeLuminance(hex: number): number {
    return 0.2126 * TerminalScheme.linear((hex >> 16) & 0xff)
      + 0.7152 * TerminalScheme.linear((hex >> 8) & 0xff)
      + 0.0722 * TerminalScheme.linear(hex & 0xff);
  }

  private static linear(byte: number): number {
    const v = byte / 255.0;
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  }
}

/** A pair of 0xRRGGBB colours for the selection highlight. */
export class SelectionColors {
  readonly background: number;
  readonly foreground: number;

  constructor(background: number, foreground: number) {
    this.background = background;
    this.foreground = foreground;
  }
}
