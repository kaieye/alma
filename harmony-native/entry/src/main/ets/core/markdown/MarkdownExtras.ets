/**
 * The pieces the block splitter and inline parser need beyond common
 * Markdown: footnotes, LaTeX prose detection, and `<details>` tags.
 *
 * Port of `android-native/.../markdown/MarkdownExtras.kt` (`Footnotes`,
 * `TeXProse`) and `ios-native/Alma/Markdown/MarkdownExtras.swift` (same two
 * helpers), reduced to what the chat renderer consumes: footnotes become a
 * numbered list block and `[^id]` references become superscripts, while
 * `\[…\]` is only display math when its body reads as TeX rather than
 * escaped prose brackets.
 */

/** The text after footnote definitions were removed, with the notes list. */
export class FootnoteExtract {
  readonly text: string;
  /** The notes as a markdown ordered list ("1. …\n2. …"), empty when none. */
  readonly notes: string;

  constructor(text: string, notes: string) {
    this.text = text;
    this.notes = notes;
  }
}

/**
 * Footnotes: `[^id]` becomes a superscript number and the `[^id]: …` lines
 * move to a list at the end, numbered in order of first mention. A
 * reference with no definition (yet, while streaming) stays as written,
 * the way GitHub leaves it.
 */
export class Footnotes {
  private static readonly DEFINITION: RegExp = /^ {0,3}\[\^([^\]\s]+)\]:[ \t]?(.*)$/;

  static extract(raw: string): FootnoteExtract {
    if (raw.indexOf('[^') < 0) {
      return new FootnoteExtract(raw, '');
    }
    const lines = raw.split('\n');
    const defIds: string[] = [];
    const defBodies: string[] = [];
    const kept: string[] = [];
    let inFence = false;
    let lastWasDef = false;
    for (const line of lines) {
      if (MarkdownExtras.isFenceLine(line)) {
        inFence = !inFence;
      }
      const match = inFence ? null : Footnotes.DEFINITION.exec(line);
      if (match !== null) {
        defIds.push(match[1]);
        defBodies.push(match[2]);
        lastWasDef = true;
        continue;
      }
      // An indented line right under a definition continues it.
      if (lastWasDef && !inFence && line.startsWith('  ') && line.trim().length > 0) {
        const last = defBodies.length - 1;
        defBodies[last] = `${defBodies[last]} ${line.trim()}`;
        continue;
      }
      lastWasDef = false;
      kept.push(line);
    }
    if (defIds.length === 0) {
      return new FootnoteExtract(raw, '');
    }

    const order: string[] = [];
    inFence = false;
    const out: string[] = [];
    for (const line of kept) {
      if (MarkdownExtras.isFenceLine(line)) {
        inFence = !inFence;
        out.push(line);
        continue;
      }
      if (inFence || line.indexOf('[^') < 0) {
        out.push(line);
        continue;
      }
      out.push(Footnotes.replaceOutsideCode(line, defIds, order));
    }
    for (const id of defIds) {
      if (order.indexOf(id) < 0) {
        order.push(id);
      }
    }

    const bodies: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < defIds.length; i++) {
      if (!bodies.has(defIds[i])) {
        bodies.set(defIds[i], defBodies[i]);
      }
    }
    const notes: string[] = [];
    for (let i = 0; i < order.length; i++) {
      const body = bodies.get(order[i]);
      notes.push(`${i + 1}. ${body !== undefined ? body : ''}`);
    }
    return new FootnoteExtract(out.join('\n'), notes.join('\n'));
  }

  static superscript(n: number): string {
    const digits = '⁰¹²³⁴⁵⁶⁷⁸⁹';
    const text = `${n}`;
    let out = '';
    for (let i = 0; i < text.length; i++) {
      const d = text.charCodeAt(i) - 48;
      if (d >= 0 && d <= 9) {
        out += digits.charAt(d);
      }
    }
    return out;
  }

  /** `transform` applied to the parts of the line outside `code` spans. */
  private static replaceOutsideCode(line: string, known: string[], order: string[]): string {
    if (line.indexOf('`') < 0) {
      return Footnotes.replaceReferences(line, known, order);
    }
    const segments = line.split('`');
    const out: string[] = [];
    for (let i = 0; i < segments.length; i++) {
      out.push(i % 2 === 0 ? Footnotes.replaceReferences(segments[i], known, order) : segments[i]);
    }
    return out.join('`');
  }

  /** `[^id]` outside a definition replaced by its superscript number. */
  private static replaceReferences(segment: string, known: string[], order: string[]): string {
    let out = '';
    let i = 0;
    while (i < segment.length) {
      const open = segment.indexOf('[^', i);
      if (open < 0) {
        out += segment.substring(i);
        break;
      }
      const close = segment.indexOf(']', open + 2);
      if (close < 0) {
        out += segment.substring(i);
        break;
      }
      const next = close + 1 < segment.length ? segment.charAt(close + 1) : '';
      const id = segment.substring(open + 2, close);
      if (next === ':' || id.length === 0 || /\s/.test(id)) {
        out += segment.substring(i, open + 2);
        i = open + 2;
        continue;
      }
      let index = -1;
      for (let k = 0; k < known.length; k++) {
        if (known[k] === id) {
          index = k;
          break;
        }
      }
      if (index < 0) {
        out += segment.substring(i, close + 1);
        i = close + 1;
        continue;
      }
      let rank = order.indexOf(id);
      if (rank < 0) {
        order.push(id);
        rank = order.length - 1;
      }
      out += segment.substring(i, open);
      out += Footnotes.superscript(rank + 1);
      i = close + 1;
    }
    return out;
  }
}

/**
 * Prose between `\[` and `\]` or `\(` and `\)` is no TeX: the backslashes only
 * escape the brackets, as CommonMark reads them. Models escape brackets
 * around words, as Codex's memory citations do. The desktop parser's rule
 * (`proseInMath`), as both phones have it: none of the characters TeX is
 * written with, and a word of four letters or more, or two words of two
 * letters or more one of which has three, or two letters in a row of Han,
 * kana or Hangul. `\(x\)`, `\(dx dy\)`, `\(sin x\)` stay math.
 */
export class TeXProse {
  private static readonly TEX_CHARS: string = '\\^_{}=+<>|&$';
  private static readonly LETTER: RegExp = new RegExp('^\\p{L}$', 'u');
  private static readonly PUNCT: RegExp = new RegExp('^\\p{P}$', 'u');

  static isProse(text: string): boolean {
    for (let i = 0; i < text.length; i++) {
      if (TeXProse.TEX_CHARS.indexOf(text.charAt(i)) >= 0) {
        return false;
      }
    }
    // Two letters in a row of Han, kana or Hangul read as a word.
    let run = 0;
    let pos = 0;
    while (pos < text.length) {
      const cp = text.codePointAt(pos) ?? 0;
      if (TeXProse.isSpacelessLetter(cp)) {
        run += 1;
        if (run >= 2) {
          return true;
        }
      } else {
        run = 0;
      }
      pos += cp > 0xffff ? 2 : 1;
    }
    let words = 0;
    let three = false;
    for (const field of text.split(/\s+/)) {
      const word = TeXProse.trimPunct(field);
      let letters = 0;
      let j = 0;
      while (j < word.length) {
        const cp = word.codePointAt(j) ?? 0;
        if (TeXProse.isLetter(cp)) {
          letters += 1;
        } else if (cp !== 0x27 && cp !== 0x2d && cp !== 0x2019) {
          // sin(x), 2x: no word
          letters = 0;
          break;
        }
        j += cp > 0xffff ? 2 : 1;
      }
      if (letters >= 4) {
        return true;
      }
      if (letters >= 2) {
        words += 1;
        if (letters === 3) {
          three = true;
        }
      }
    }
    return words >= 2 && three;
  }

  /** Whether a line beginning `\[` opens display math: not when prose follows. */
  static opensBracketMath(bare: string): boolean {
    if (!bare.startsWith('\\[')) {
      return false;
    }
    const body = bare.substring(2);
    const end = body.indexOf('\\]');
    return !TeXProse.isProse(end >= 0 ? body.substring(0, end) : body);
  }

  private static isSpacelessLetter(cp: number): boolean {
    // Match the phone parsers' Han/kana/Hangul script ranges, including the
    // supplementary Han planes and half-width kana. Check the Unicode
    // category too so symbols inside a script block do not count as letters.
    return TeXProse.isUnicodeLetter(cp) && ((cp >= 0x4e00 && cp <= 0x9fff)
      || (cp >= 0x3400 && cp <= 0x4dbf)
      || (cp >= 0xf900 && cp <= 0xfaff)
      || (cp >= 0x3040 && cp <= 0x309f)
      || (cp >= 0x30a0 && cp <= 0x30ff)
      || (cp >= 0x31f0 && cp <= 0x31ff)
      || (cp >= 0xff66 && cp <= 0xff9f)
      || (cp >= 0x20000 && cp <= 0x323af)
      || (cp >= 0xac00 && cp <= 0xd7af)
      || (cp >= 0x1100 && cp <= 0x11ff)
      || (cp >= 0x3130 && cp <= 0x318f));
  }

  private static isLetter(cp: number): boolean {
    return TeXProse.isUnicodeLetter(cp);
  }

  private static isPunct(cp: number): boolean {
    return TeXProse.PUNCT.test(String.fromCodePoint(cp));
  }

  private static isUnicodeLetter(cp: number): boolean {
    return TeXProse.LETTER.test(String.fromCodePoint(cp));
  }

  private static trimPunct(text: string): string {
    let start = 0;
    let end = text.length;
    while (start < end) {
      const cp = text.codePointAt(start) ?? 0;
      if (!TeXProse.isPunct(cp)) break;
      start += cp > 0xffff ? 2 : 1;
    }
    while (end > start) {
      const last = text.charCodeAt(end - 1);
      const previous = last >= 0xdc00 && last <= 0xdfff && end - 2 >= start ? end - 2 : end - 1;
      const cp = text.codePointAt(previous) ?? 0;
      if (!TeXProse.isPunct(cp)) break;
      end = previous;
    }
    return text.substring(start, end);
  }
}

/** Shared helpers for the block splitter. */
export class MarkdownExtras {
  /** Whether a line looks like a code fence boundary (``` or ~~~). */
  static isFenceLine(line: string): boolean {
    const trimmed = line.replace(/^\s+/, '');
    return trimmed.startsWith('```') || trimmed.startsWith('~~~');
  }

  /**
   * The depth change `<details>` tags on one line make: an opening tag +1, a
   * closing tag -1, nested and same-line tags counted in order.
   */
  static detailsDepth(line: string): number {
    const tag = /<\/?details[^>]*>/gi;
    let depth = 0;
    let match = tag.exec(line);
    while (match !== null) {
      depth += match[0].startsWith('</') ? -1 : 1;
      match = tag.exec(line);
    }
    return depth;
  }

  /** The summary text of a `<details>` block and its body, tags removed. */
  static parseDetails(raw: string): DetailsParts {
    let joined = raw;
    let title = '';
    const summary = /<summary[^>]*>([\s\S]*?)<\/summary>/i.exec(joined);
    if (summary !== null) {
      title = summary[1].replace(/<[^>]+>/g, '').trim();
      joined = joined.substring(0, summary.index) + joined.substring(summary.index + summary[0].length);
    }
    joined = joined.replace(/<\/?details[^>]*>/gi, '');
    return new DetailsParts(title, joined.trim());
  }
}

/** The parsed summary and body of a `<details>` block. */
export class DetailsParts {
  readonly summary: string;
  readonly body: string;

  constructor(summary: string, body: string) {
    this.summary = summary;
    this.body = body;
  }
}
