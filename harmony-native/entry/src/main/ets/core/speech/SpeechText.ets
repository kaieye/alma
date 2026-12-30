/**
 * Markdown as a voice says it, and the sentence-sized pieces a reader speaks,
 * ported from `android-native/.../chat/VoiceOut.kt`'s `SpeechText` (itself the
 * same rules as `ios-native/Alma/Chat/VoiceOut.swift`).
 *
 * Pure logic, so it is unit-tested on the host previewer. The platform TTS
 * (`platform/Speech.ets`) feeds the pieces out; the chapter's chunk limits and
 * punctuation rules are the contract the other clients share.
 */
export class SpeechText {
  private static readonly MAX_HAN: number = 30;
  private static readonly MAX_LATIN: number = 80;
  private static readonly LETTER_RE: RegExp = /\p{L}/u;
  private static readonly ALPHANUMERIC_RE: RegExp = /[\p{L}\p{N}]/u;

  /** Markdown as a voice says it: no code, no URLs, no markup. */
  static spoken(markdown: string): string {
    let s = markdown;
    if (s.indexOf('```') >= 0) {
      s = s.replace(/```[\s\S]*?(```|$)/g, '\n');
    }
    if (s.indexOf('![') >= 0) {
      s = s.replace(/!\[[^\]]*\]\([^)]*\)/g, '');
    }
    if (s.indexOf('[') >= 0) {
      s = s.replace(/@?\[([^\]]*)\]\([^)]*\)/g, '$1');
    }
    if (s.indexOf('http') >= 0) {
      s = s.replace(/https?:\/\/[^\s)）]+/g, '');
    }
    if (s.indexOf('<') >= 0) {
      s = s.replace(/<\/?[A-Za-z][^>\n]*>/g, '');
    }
    if (s.indexOf('`') >= 0) {
      s = s.replace(/`([^`\n]*)`/g, '$1');
    }
    const lines: string[] = [];
    for (const raw of s.split('\n')) {
      // Table rules and horizontal rules say nothing.
      if (/^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$/.test(raw)) {
        continue;
      }
      if (/^\s*([-*_]\s*){3,}$/.test(raw)) {
        continue;
      }
      let line = raw;
      if (raw.indexOf('#') >= 0) {
        line = raw.replace(/^\s{0,3}#{1,6}\s+/, '');
      }
      if (line.indexOf('>') >= 0) {
        line = line.replace(/^\s*>\s?/, '');
      }
      line = line.replace(/^\s*([-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?/, '');
      if (line.indexOf('|') >= 0) {
        line = line.replace(/\|/g, ' ');
      }
      lines.push(line);
    }
    s = lines.join('\n');
    s = s.replace(/(\*\*|__|~~|\*)/g, '');
    s = s.replace(/[ \t]+/g, ' ');
    return s.trim();
  }

  /** Sentence-sized pieces of already spoken text, in order. */
  static chunks(text: string): string[] {
    const out: string[] = [];
    for (const sentence of SpeechText.sentences(text)) {
      const max = SpeechText.isMostlyHan(sentence) ? SpeechText.MAX_HAN : SpeechText.MAX_LATIN;
      for (const piece of SpeechText.cut(sentence, max)) {
        const t = piece.trim();
        if (t.length === 0) {
          continue;
        }
        if (!SpeechText.hasContent(t)) {
          // A lone "……" or emoji rides with the sentence before it.
          if (out.length > 0) {
            out[out.length - 1] = out[out.length - 1] + t;
          }
          continue;
        }
        out.push(t);
      }
    }
    return out;
  }

  private static readonly ENDERS: string = '。！？!?；;…';
  private static readonly CLOSERS: string = '”’」』）)……"\'》】';
  private static readonly SOFT_BREAKS: string = '，,、：: ';

  /** Grapheme-ish units: code points, enough for punctuation checks. */
  private static units(s: string): string[] {
    const out: string[] = [];
    let i = 0;
    while (i < s.length) {
      const code = s.codePointAt(i);
      const n = code !== undefined && code > 0xffff ? 2 : 1;
      out.push(s.substring(i, i + n));
      i += n;
    }
    return out;
  }

  static sentences(text: string): string[] {
    const chars = SpeechText.units(text);
    const out: string[] = [];
    let current = '';
    let i = 0;
    const emit = (() => {
      const t = current.trim();
      if (t.length > 0) {
        out.push(t);
      }
      current = '';
    });
    while (i < chars.length) {
      const c = chars[i];
      if (c === '\n') {
        emit();
        i += 1;
        continue;
      }
      current += c;
      const next = i + 1 < chars.length ? chars[i + 1] : undefined;
      // A full stop ends a sentence only before a space or the end:
      // "3.14" and "v1.2" stay whole.
      const ends = SpeechText.ENDERS.indexOf(c) >= 0
        || (c === '.' && (next === undefined || next.trim().length === 0));
      i += 1;
      if (ends) {
        // "？！", "……" and a closing quote stay with their sentence.
        while (i < chars.length && (SpeechText.ENDERS.indexOf(chars[i]) >= 0
          || SpeechText.CLOSERS.indexOf(chars[i]) >= 0 || chars[i] === '.')) {
          current += chars[i];
          i += 1;
        }
        emit();
      }
    }
    emit();
    return out;
  }

  private static cut(sentence: string, max: number): string[] {
    let rest = SpeechText.units(sentence);
    const out: string[] = [];
    while (rest.length > max) {
      // The last comma (or space) inside the limit, not too early.
      let at = -1;
      const floor = Math.floor(max / 3);
      for (let j = max - 1; j >= floor; j--) {
        if (SpeechText.SOFT_BREAKS.indexOf(rest[j]) >= 0) {
          at = j;
          break;
        }
      }
      const end = at >= 0 ? at + 1 : max;
      out.push(rest.slice(0, end).join(''));
      rest = rest.slice(end);
    }
    if (rest.length > 0) {
      out.push(rest.join(''));
    }
    return out;
  }

  static hasContent(s: string): boolean {
    for (let i = 0; i < s.length; i++) {
      const code = s.codePointAt(i);
      if (code === undefined) {
        continue;
      }
      if (code > 0xffff) {
        i += 1;
      }
      const c = String.fromCodePoint(code);
      // iOS CharacterSet.alphanumerics and Android Character.isLetterOrDigit
      // both include non-Latin scripts and numeral systems.
      if (SpeechText.ALPHANUMERIC_RE.test(c)) {
        return true;
      }
    }
    return false;
  }

  static isHan(cp: number): boolean {
    return (cp >= 0x4e00 && cp <= 0x9fff) || (cp >= 0x3400 && cp <= 0x4dbf) || (cp >= 0x3040 && cp <= 0x30ff);
  }

  static isMostlyHan(s: string): boolean {
    let han = 0;
    let latin = 0;
    let i = 0;
    while (i < s.length) {
      const cp = s.codePointAt(i);
      if (cp === undefined) {
        break;
      }
      i += cp > 0xffff ? 2 : 1;
      if (SpeechText.isHan(cp)) {
        han += 1;
      } else if (SpeechText.LETTER_RE.test(String.fromCodePoint(cp))) {
        latin += 1;
      }
    }
    // A Han character carries about a word; a Latin letter a fifth of one.
    return han * 5 >= latin && han > 0;
  }

  /** The language tag for a piece: Chinese unless it is plainly English or Japanese. */
  static language(s: string): string {
    let hasKana = false;
    let hasHan = false;
    let hasLetter = false;
    let i = 0;
    while (i < s.length) {
      const cp = s.codePointAt(i);
      if (cp === undefined) {
        break;
      }
      i += cp > 0xffff ? 2 : 1;
      if (cp >= 0x3040 && cp <= 0x30ff) {
        hasKana = true;
      } else if (SpeechText.isHan(cp)) {
        hasHan = true;
      } else if (SpeechText.LETTER_RE.test(String.fromCodePoint(cp))) {
        hasLetter = true;
      }
    }
    if (hasKana) {
      return 'ja-JP';
    }
    if (hasHan) {
      return 'zh-CN';
    }
    if (hasLetter) {
      return 'en-US';
    }
    return 'zh-CN';
  }
}
