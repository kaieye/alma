import { TerminalScheme } from '../../design/TerminalScheme';

/** ANSIText in both AgentScreen ports stores indexed colours until painting. */
export class TerminalStyle {
  static readonly DEFAULT_INK: number = -1;
  private static readonly RGB: number = 0x1000000;
  private static readonly CUBE: number[] = [0, 95, 135, 175, 215, 255];

  fg: number = TerminalStyle.DEFAULT_INK;
  bg: number = TerminalStyle.DEFAULT_INK;
  bold: boolean = false;
  dim: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  inverse: boolean = false;

  key(): string {
    return `${this.fg},${this.bg},${TerminalStyle.bit(this.bold)}${TerminalStyle.bit(this.dim)}${TerminalStyle.bit(this.italic)}${TerminalStyle.bit(this.underline)}${TerminalStyle.bit(this.inverse)}`;
  }

  private static bit(value: boolean): string {
    return value ? '1' : '0';
  }

  private copy(): TerminalStyle {
    const style = new TerminalStyle();
    style.fg = this.fg;
    style.bg = this.bg;
    style.bold = this.bold;
    style.dim = this.dim;
    style.italic = this.italic;
    style.underline = this.underline;
    style.inverse = this.inverse;
    return style;
  }

  /** Return a new style so glyphs already laid out retain their attributes. */
  withSGR(params: string): TerminalStyle {
    const codes: number[] = [];
    for (const part of params.split(';')) {
      const values = part.split(':').map((value: string): number => Number(value) || 0);
      const code = values[0];
      if ((code === 38 || code === 48) && values.length > 1) {
        if (values[1] === 5 && values.length >= 3) {
          codes.push(code, 5, values[2]);
        } else if (values[1] === 2 && values.length >= 5) {
          const start = values.length >= 6 ? 3 : 2; // optional colour-space ID
          codes.push(code, 2, values[start], values[start + 1], values[start + 2]);
        }
      } else {
        codes.push(code === 4 && values.length > 1 && values[1] === 0 ? 24 : code);
      }
    }
    let style = this.copy();
    for (let i = 0; i < codes.length; i++) {
      const code = codes[i];
      switch (code) {
        case 0: style = new TerminalStyle(); break;
        case 1: style.bold = true; break;
        case 2: style.dim = true; break;
        case 3: style.italic = true; break;
        case 4: style.underline = true; break;
        case 7: style.inverse = true; break;
        case 22: style.bold = false; style.dim = false; break;
        case 23: style.italic = false; break;
        case 24: style.underline = false; break;
        case 27: style.inverse = false; break;
        case 39: style.fg = TerminalStyle.DEFAULT_INK; break;
        case 49: style.bg = TerminalStyle.DEFAULT_INK; break;
        case 38:
        case 48: {
          let ink = TerminalStyle.DEFAULT_INK;
          if (codes[i + 1] === 5 && i + 2 < codes.length) {
            ink = codes[i + 2] >= 0 && codes[i + 2] <= 255 ? codes[i + 2] : 256;
            i += 2;
          } else if (codes[i + 1] === 2 && i + 4 < codes.length) {
            ink = TerminalStyle.RGB | TerminalStyle.rgb(codes[i + 2], codes[i + 3], codes[i + 4]);
            i += 4;
          }
          if (code === 38) {
            style.fg = ink;
          } else {
            style.bg = ink;
          }
          break;
        }
        default:
          if (code >= 30 && code <= 37) {
            style.fg = code - 30;
          } else if (code >= 90 && code <= 97) {
            style.fg = code - 90 + 8;
          } else if (code >= 40 && code <= 47) {
            style.bg = code - 40;
          } else if (code >= 100 && code <= 107) {
            style.bg = code - 100 + 8;
          }
      }
    }
    return style;
  }

  paint(scheme: TerminalScheme, cursor: boolean): TerminalPaint {
    if (cursor) {
      return new TerminalPaint(scheme.backgroundHex(), scheme.foregroundHex());
    }
    const fg = this.ink(this.fg, scheme) ?? scheme.foreground;
    const ink = this.ink(this.bg, scheme);
    const paper = ink ?? scheme.background;
    const drawFg = this.inverse ? paper : fg;
    const drawBg = this.inverse ? fg : paper;
    const foreground = this.dim ? TerminalStyle.blend(drawFg, drawBg) : drawFg;
    return new TerminalPaint(TerminalScheme.hex(foreground),
      this.inverse || ink !== undefined ? TerminalScheme.hex(drawBg) : '#00000000');
  }

  private ink(ink: number, scheme: TerminalScheme): number | undefined {
    if (ink < 0) {
      return undefined;
    }
    if (ink < 16) {
      return scheme.ansi[ink];
    }
    if (ink < 232) {
      const cube = ink - 16;
      const steps = TerminalStyle.CUBE;
      return TerminalStyle.rgb(steps[Math.floor(cube / 36)], steps[Math.floor(cube / 6) % 6], steps[cube % 6]);
    }
    if (ink <= 255) {
      const gray = 8 + (ink - 232) * 10;
      return TerminalStyle.rgb(gray, gray, gray);
    }
    return ink >= TerminalStyle.RGB ? ink & 0xffffff : scheme.foreground;
  }

  private static rgb(red: number, green: number, blue: number): number {
    return (TerminalStyle.byte(red) << 16) | (TerminalStyle.byte(green) << 8) | TerminalStyle.byte(blue);
  }

  private static byte(value: number): number {
    return Math.min(255, Math.max(0, Math.round(value)));
  }

  private static blend(fg: number, bg: number): number {
    const channel = (shift: number): number => 0.6 * (fg >> shift & 255) + 0.4 * (bg >> shift & 255);
    return TerminalStyle.rgb(channel(16), channel(8), channel(0));
  }
}

export class TerminalPaint {
  readonly foreground: string;
  readonly background: string;

  constructor(foreground: string, background: string) {
    this.foreground = foreground;
    this.background = background;
  }
}

/** Walks over CSI, OSC and the other control strings in a host screen. */
export class TerminalAnsi {
  static pastEscape(text: string, from: number): number {
    const next = text.charAt(from + 1);
    let end = from + 2;
    if (next === '[') {
      while (end < text.length) {
        const last = text.charCodeAt(end++);
        if (last >= 0x40 && last <= 0x7e) {
          break;
        }
      }
    } else if (next === ']' || next === 'P' || next === '_' || next === '^' || next === 'X') {
      while (end < text.length) {
        const ch = text.charAt(end++);
        if (ch === '\u0007') {
          break;
        }
        if (ch === '\u001b' && text.charAt(end) === '\\') {
          end += 1;
          break;
        }
      }
    } else {
      // General ESC intermediate bytes, e.g. ESC ( B.
      while (end <= text.length && text.charCodeAt(end - 1) >= 0x20 && text.charCodeAt(end - 1) <= 0x2f) {
        end += 1;
      }
    }
    return Math.min(end, text.length);
  }
}
