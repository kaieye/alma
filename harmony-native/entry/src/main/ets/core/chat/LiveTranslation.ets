import { AlmaApi } from '../networking/AlmaApi';

/** Harmony's four live translation choices (the first three mirror iOS/Android). */
export enum LiveTranslationMode {
  Off = 'off',
  Translation = 'translation',
  Bilingual = 'bilingual',
  OnDemand = 'on-demand'
}

export class LiveTranslationLanguage {
  readonly code: string;
  readonly name: string;

  constructor(code: string, name: string) {
    this.code = code;
    this.name = name;
  }
}

export class LiveTranslationLanguages {
  static readonly sources: LiveTranslationLanguage[] = [
    new LiveTranslationLanguage('auto', 'Auto-detect'),
    new LiveTranslationLanguage('en', 'English'),
    new LiveTranslationLanguage('zh-Hans', '简体中文'),
    new LiveTranslationLanguage('zh-Hant', '繁體中文'),
    new LiveTranslationLanguage('ja', '日本語'),
    new LiveTranslationLanguage('ko', '한국어'),
    new LiveTranslationLanguage('es', 'Español'),
    new LiveTranslationLanguage('fr', 'Français'),
    new LiveTranslationLanguage('de', 'Deutsch')
  ];

  static readonly targets: LiveTranslationLanguage[] = [
    new LiveTranslationLanguage('zh-Hans', '简体中文'),
    new LiveTranslationLanguage('zh-Hant', '繁體中文'),
    new LiveTranslationLanguage('ja', '日本語'),
    new LiveTranslationLanguage('ko', '한국어'),
    new LiveTranslationLanguage('en', 'English'),
    new LiveTranslationLanguage('fr', 'Français'),
    new LiveTranslationLanguage('de', 'Deutsch'),
    new LiveTranslationLanguage('es', 'Español')
  ];

  static title(code: string, source: boolean): string {
    const rows = source ? LiveTranslationLanguages.sources : LiveTranslationLanguages.targets;
    for (const language of rows) {
      if (language.code === code) {
        return language.name;
      }
    }
    return code;
  }
}

/**
 * Per-session cache and request de-duplication for translated blocks. Text is
 * included in the key so revisiting a chat doesn't pay for the same block a
 * second time; language and host identity keep results safely separated.
 */
export class LiveTranslation {
  private static readonly values: Map<string, string> = new Map<string, string>();
  private static readonly skipped: Set<string> = new Set<string>();
  private static readonly asked: Set<string> = new Set<string>();
  private static readonly inFlight: Map<string, Array<(value: string | undefined) => void>> =
    new Map<string, Array<(value: string | undefined) => void>>();
  private static readonly failedAt: Map<string, number> = new Map<string, number>();

  static key(scope: string, source: string, target: string, text: string): string {
    return `${scope}\u0000${source}\u0000${target}\u0000${text}`;
  }

  static value(scope: string, source: string, target: string, text: string): string | undefined {
    return LiveTranslation.values.get(LiveTranslation.key(scope, source, target, text));
  }

  static isSkipped(scope: string, source: string, target: string, text: string): boolean {
    return LiveTranslation.skipped.has(LiveTranslation.key(scope, source, target, text));
  }

  static isPending(scope: string, source: string, target: string, text: string): boolean {
    return LiveTranslation.inFlight.has(LiveTranslation.key(scope, source, target, text));
  }

  static isAsked(scope: string, source: string, target: string, text: string): boolean {
    return LiveTranslation.asked.has(LiveTranslation.key(scope, source, target, text));
  }

  static toggleAsked(scope: string, source: string, target: string, text: string): boolean {
    const key = LiveTranslation.key(scope, source, target, text);
    if (LiveTranslation.asked.has(key)) {
      LiveTranslation.asked.delete(key);
      return false;
    }
    LiveTranslation.asked.add(key);
    return true;
  }

  /** Only send blocks with enough natural-language letters to be useful. */
  static worthTranslating(text: string): boolean {
    const prose = text.replace(/`[^`]*`/g, ' ').replace(/https?:\/\/\S+/g, ' ')
      .replace(/[A-Za-z0-9_.-]+\.[A-Za-z]{1,5}(?::\d+)?\b/g, ' ');
    const letters = prose.match(/[A-Za-z\u00c0-\u024f\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]/g);
    return letters !== null && letters.length >= 3;
  }

  /** Splits expanded thinking into blank-line paragraphs, keeping fenced code
   *  together like the iOS and Android LiveChunks.paragraphs helpers. */
  static paragraphs(source: string): string[] {
    const out: string[] = [];
    const current: string[] = [];
    let fenceCharacter = '';
    let fenceLength = 0;
    const close = (): void => {
      if (current.length > 0) out.push(current.join('\n'));
      current.length = 0;
    };
    for (const line of source.split('\n')) {
      const bare = line.trim();
      const character = bare.length > 0 ? bare.charAt(0) : '';
      const fenceTick = String.fromCharCode(96);
      let run = 0;
      if (character === fenceTick || character === '~') {
        while (run < bare.length && bare.charAt(run) === character) run++;
      }
      if (fenceLength > 0) {
        if (character === fenceCharacter && run >= fenceLength && run === bare.length) fenceLength = 0;
      } else if (run >= 3) {
        fenceCharacter = character;
        fenceLength = run;
      } else if (bare.length === 0) {
        close();
        continue;
      }
      current.push(line);
    }
    close();
    return out;
  }

  /** Returns a cached answer immediately, otherwise queues the request once. */
  static request(scope: string, api: AlmaApi, source: string, target: string, text: string,
    onComplete: (value: string | undefined) => void): void {
    const key = LiveTranslation.key(scope, source, target, text);
    if (LiveTranslation.values.has(key) || LiveTranslation.skipped.has(key)) {
      return;
    }
    const now = Date.now();
    const failed = LiveTranslation.failedAt.get(key);
    if (failed !== undefined && now - failed < 120000) {
      return;
    }
    const callbacks = LiveTranslation.inFlight.get(key);
    if (callbacks !== undefined) {
      callbacks.push(onComplete);
      return;
    }
    LiveTranslation.inFlight.set(key, [onComplete]);
    api.translateLive([text], source, target).then((answer) => {
      const waiting = LiveTranslation.inFlight.get(key) ?? [];
      LiveTranslation.inFlight.delete(key);
      const translated = answer?.translations.length === 1 ? answer.translations[0] : '';
      if (answer?.skipped.length === 1 && answer.skipped[0]) {
        LiveTranslation.skipped.add(key);
      } else if (translated !== undefined && translated.length > 0) {
        LiveTranslation.values.set(key, translated);
        LiveTranslation.failedAt.delete(key);
      } else {
        LiveTranslation.failedAt.set(key, Date.now());
      }
      const value = LiveTranslation.values.get(key);
      for (const callback of waiting) {
        callback(value);
      }
    }).catch(() => {
      const waiting = LiveTranslation.inFlight.get(key) ?? [];
      LiveTranslation.inFlight.delete(key);
      LiveTranslation.failedAt.set(key, Date.now());
      for (const callback of waiting) {
        callback(undefined);
      }
    });
  }
}
