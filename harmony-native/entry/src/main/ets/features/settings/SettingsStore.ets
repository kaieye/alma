import { common } from '@kit.AbilityKit';
import { accessibility } from '@kit.AccessibilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';
import { Appearance, AppearanceMode, TextSizeStep } from '../../design/Appearance';
import { SchemeChoice, TerminalFont, TerminalTextSize, TerminalWidth, TerminalWidthMode } from '../../design/TerminalPrefs';
import { ConnectionLog, ConnectionLogStore, LogEntry } from '../../core/logging/ConnectionLog';

/**
 * Remembered phone-local settings: the theme (system / light / dark), Alma's
 * text size, the terminal font / colour scheme / text size, and the connection
 * log.
 *
 * Both existing clients keep these in `UserDefaults` / `SharedPreferences`
 * (not on the host) under the same keys:
 *
 *   appearance                 system | light | dark
 *   textSize                   small | standard | large | xlarge
 *   terminal.font              jetbrains | hack | cascadia
 *   terminal.scheme            mac | alma | scheme:<id>
 *   terminal.macDarkTheme,
 *   terminal.macLightTheme     the computer's own theme names (from settings)
 *   agents.screen.fontSize     terminal text size (8..24)
 *   agents.screen.layout       terminal width mode (reflow | original | fit)
 *   connection.log             serialized lines (the native clients keep a
 *                              file in the cache dir)
 *
 * Stored together in one preferences store so the Settings pages and the
 * views' `Appearance` reads agree on one decode path. No secrets here.
 */
export class SettingsStore {
  private static readonly STORE: string = 'alma.settings';
  private static readonly THEME_KEY: string = 'appearance';
  private static readonly TEXT_SIZE_KEY: string = 'textSize';
  private static readonly FONT_KEY: string = 'terminal.font';
  private static readonly SCHEME_KEY: string = 'terminal.scheme';
  private static readonly MAC_DARK_KEY: string = 'terminal.macDarkTheme';
  private static readonly MAC_LIGHT_KEY: string = 'terminal.macLightTheme';
  private static readonly TERMINAL_SIZE_KEY: string = 'agents.screen.fontSize';
  private static readonly TERMINAL_WIDTH_KEY: string = TerminalWidth.DEFAULTS_KEY;
  private static readonly LOG_KEY: string = 'connection.log';
  private static readonly LIVE_TRANSLATION_MODE_KEY: string = 'liveTranslation.mode';
  private static readonly LIVE_TRANSLATION_EMPHASIS_KEY: string = 'liveTranslation.emphasis';
  private static readonly VISUAL_EFFECTS_KEY: string = 'chat.water';
  private static readonly CHAT_WATER_KEY: string = 'chat.waterEffect';
  private static readonly VOICE_READ_REPLIES_KEY: string = 'voiceOut.autoRead';
  private static readonly VOICE_PHONE_FIRST_KEY: string = 'voiceOut.phoneFirst';
  private static readonly DICTATION_ENGINE_KEY: string = 'dictation.engine';
  private static readonly DICTATION_ALMA_DEFAULT_KEY: string = 'dictation.engine.alma-default';
  private static readonly GAMES_HINT_OFF_KEY: string = 'agentGames.hintOff';

  /** Process-wide snapshot so a view can read synchronously after load. */
  private static theme: string = AppearanceMode.System;
  private static textSize: string = TextSizeStep.Standard;
  private static terminalFont: string = 'jetbrains';
  private static terminalScheme: string = 'mac';
  private static macDarkTheme: string | undefined = undefined;
  private static macLightTheme: string | undefined = undefined;
  private static terminalTextSize: number = 13;
  private static terminalWidthMode: TerminalWidthMode = TerminalWidthMode.Reflow;
  private static liveTranslationMode: string = 'off';
  private static liveTranslationFirst: boolean = false;
  private static visualEffects: boolean = true;
  private static chatWater: boolean = false;
  private static voiceReadReplies: boolean = false;
  private static voicePhoneFirst: boolean = false;
  private static dictationEngine: string = 'alma';
  private static gamesHintOff: boolean = false;

  private static loaded: boolean = false;
  private static reduceMotionInitialized: boolean = false;
  private static reduceMotion: boolean = false;
  private static listeners: Array<() => void> = [];

  /** Reads Harmony's system Reduce Motion setting when the SDK exposes it.
   *  One process-wide observer keeps already-open effect-aware surfaces in sync. */
  static reduceMotionEnabled(): boolean {
    if (SettingsStore.reduceMotionInitialized) {
      return SettingsStore.reduceMotion;
    }
    if (!canIUse('SystemCapability.BarrierFree.Accessibility.Core')) {
      SettingsStore.reduceMotionInitialized = true;
      return false;
    }
    try {
      SettingsStore.reduceMotionInitialized = true;
      SettingsStore.reduceMotion = accessibility.isAnimationReduceEnabledSync();
      accessibility.onAnimationReduceStateChange(() => {
        try {
          const enabled = accessibility.isAnimationReduceEnabledSync();
          if (enabled !== SettingsStore.reduceMotion) {
            SettingsStore.reduceMotion = enabled;
            SettingsStore.notify();
          }
        } catch (_) {
          // Keep the last readable state if the system setting is unavailable.
        }
      });
      return SettingsStore.reduceMotion;
    } catch (_) {
      return false;
    }
  }

  /** Subscribes to preference changes (theme / text size). Returns an
   *  unsubscribe function. */
  static onChange(listener: () => void): () => void {
    SettingsStore.listeners.push(listener);
    return () => {
      const at = SettingsStore.listeners.indexOf(listener);
      if (at >= 0) {
        SettingsStore.listeners.splice(at, 1);
      }
    };
  }

  private static notify(): void {
    for (const listener of SettingsStore.listeners.slice()) {
      listener();
    }
  }

  private static async opened(context: common.Context): Promise<preferences.Preferences | undefined> {
    try {
      return await preferences.getPreferences(context, SettingsStore.STORE);
    } catch (e) {
      Logger.warn('settings preferences unavailable');
      return undefined;
    }
  }

  /** Reads every remembered setting once; later calls are no-ops unless
   *  `reload` is true. */
  static async load(context: common.Context): Promise<void> {
    if (SettingsStore.loaded) {
      return;
    }
    SettingsStore.loaded = true;
    const store = await SettingsStore.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      SettingsStore.theme = Appearance.parseMode(String(store.get(SettingsStore.THEME_KEY, 'system')));
      SettingsStore.textSize = Appearance.parseTextSize(String(store.get(SettingsStore.TEXT_SIZE_KEY, 'standard')));
      SettingsStore.terminalFont = TerminalFont.parse(String(store.get(SettingsStore.FONT_KEY, 'jetbrains'))).rawValue;
      SettingsStore.terminalScheme = SchemeChoice.fromRaw(String(store.get(SettingsStore.SCHEME_KEY, 'mac'))).raw;
      const macDark = String(store.get(SettingsStore.MAC_DARK_KEY, ''));
      SettingsStore.macDarkTheme = macDark.length > 0 ? macDark : undefined;
      const macLight = String(store.get(SettingsStore.MAC_LIGHT_KEY, ''));
      SettingsStore.macLightTheme = macLight.length > 0 ? macLight : undefined;
      const size = Number(store.get(SettingsStore.TERMINAL_SIZE_KEY, '13'));
      SettingsStore.terminalTextSize = TerminalTextSize.clamped(size);
      SettingsStore.terminalWidthMode = TerminalWidth.parse(String(store.get(SettingsStore.TERMINAL_WIDTH_KEY, 'reflow')));
      SettingsStore.liveTranslationMode = SettingsStore.parseLiveTranslationMode(
        String(store.get(SettingsStore.LIVE_TRANSLATION_MODE_KEY, 'off')));
      SettingsStore.liveTranslationFirst = String(store.get(SettingsStore.LIVE_TRANSLATION_EMPHASIS_KEY, 'original')) === 'translation';
      SettingsStore.visualEffects = String(store.get(SettingsStore.VISUAL_EFFECTS_KEY, 'true')) !== 'false';
      SettingsStore.chatWater = String(store.get(SettingsStore.CHAT_WATER_KEY, 'false')) === 'true';
      SettingsStore.voiceReadReplies = String(store.get(SettingsStore.VOICE_READ_REPLIES_KEY, 'false')) === 'true';
      SettingsStore.voicePhoneFirst = String(store.get(SettingsStore.VOICE_PHONE_FIRST_KEY, 'false')) === 'true';
      const storedDictationEngine = String(store.get(SettingsStore.DICTATION_ENGINE_KEY, 'alma'));
      const dictationWasMigrated = String(store.get(SettingsStore.DICTATION_ALMA_DEFAULT_KEY, 'false')) === 'true';
      let dictationEngine = SettingsStore.parseDictationEngine(storedDictationEngine);
      // Both phone clients moved their former system recognizer default to
      // Alma once. The Harmony System engine is the platform equivalent of
      // iOS Apple and Android System, so migrate either stored spelling.
      if (!dictationWasMigrated && (storedDictationEngine === 'apple' || storedDictationEngine === 'system')) {
        dictationEngine = 'alma';
      }
      SettingsStore.dictationEngine = dictationEngine;
      if (!dictationWasMigrated) {
        try {
          await store.put(SettingsStore.DICTATION_ENGINE_KEY, dictationEngine);
          await store.put(SettingsStore.DICTATION_ALMA_DEFAULT_KEY, 'true');
          await store.flush();
        } catch (e) {
          Logger.warn('could not migrate the dictation engine preference');
        }
      }
      SettingsStore.gamesHintOff = store.getSync(SettingsStore.GAMES_HINT_OFF_KEY, false) === true;
      SettingsStore.restoreLog(String(store.get(SettingsStore.LOG_KEY, '')));
      SettingsStore.notify();
    } catch (e) {
      Logger.warn('settings preferences unreadable');
    }
  }

  // --- theme -------------------------------------------------------------

  static themeMode(): string {
    return SettingsStore.theme;
  }

  /** Resolves dark: saved choice first, system colour mode when "system". */
  static isDark(systemDark: boolean): boolean {
    if (SettingsStore.theme === 'dark') {
      return true;
    }
    if (SettingsStore.theme === 'light') {
      return false;
    }
    return systemDark;
  }

  static async setTheme(context: common.Context, mode: string): Promise<void> {
    const next = Appearance.parseMode(mode);
    if (next === SettingsStore.theme) {
      return;
    }
    SettingsStore.theme = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.THEME_KEY, next);
  }

  // --- text size ---------------------------------------------------------

  static textSizeKey(): string {
    return SettingsStore.textSize;
  }

  static textSizeScale(): number {
    return Appearance.textSizeScale(SettingsStore.textSize);
  }

  static async setTextSize(context: common.Context, key: string): Promise<void> {
    const next = Appearance.parseTextSize(key);
    if (next === SettingsStore.textSize) {
      return;
    }
    SettingsStore.textSize = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.TEXT_SIZE_KEY, next);
  }

  // --- terminal ----------------------------------------------------------

  static terminalFontKey(): string {
    return SettingsStore.terminalFont;
  }

  static terminalSchemeKey(): string {
    return SettingsStore.terminalScheme;
  }

  static terminalSchemeChoice(): SchemeChoice {
    return SchemeChoice.fromRaw(SettingsStore.terminalScheme);
  }

  static macDark(): string | undefined {
    return SettingsStore.macDarkTheme;
  }

  static macLight(): string | undefined {
    return SettingsStore.macLightTheme;
  }

  static terminalSize(): number {
    return SettingsStore.terminalTextSize;
  }

  static terminalWidth(): TerminalWidthMode {
    return SettingsStore.terminalWidthMode;
  }

  /** The computer's theme names arrive with `GET /api/settings`; keep them so
   *  "Same as Computer" paints what the Mac paints. */
  static async noteMacThemes(context: common.Context, dark: string | undefined, light: string | undefined): Promise<void> {
    const changed = dark !== SettingsStore.macDarkTheme || light !== SettingsStore.macLightTheme;
    if (!changed) {
      return;
    }
    SettingsStore.macDarkTheme = dark !== undefined && dark.length > 0 ? dark : undefined;
    SettingsStore.macLightTheme = light !== undefined && light.length > 0 ? light : undefined;
    SettingsStore.notify();
    const store = await SettingsStore.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      await store.put(SettingsStore.MAC_DARK_KEY, SettingsStore.macDarkTheme ?? '');
      await store.put(SettingsStore.MAC_LIGHT_KEY, SettingsStore.macLightTheme ?? '');
      await store.flush();
    } catch (e) {
      Logger.warn('could not save the computer theme names');
    }
  }

  static async setTerminalFont(context: common.Context, raw: string): Promise<void> {
    const next = TerminalFont.parse(raw).rawValue;
    if (next === SettingsStore.terminalFont) {
      return;
    }
    SettingsStore.terminalFont = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.FONT_KEY, next);
  }

  static async setTerminalScheme(context: common.Context, raw: string): Promise<void> {
    const next = SchemeChoice.fromRaw(raw).raw;
    if (next === SettingsStore.terminalScheme) {
      return;
    }
    SettingsStore.terminalScheme = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.SCHEME_KEY, next);
  }

  static async setTerminalSize(context: common.Context, size: number): Promise<void> {
    const next = TerminalTextSize.clamped(size);
    if (next === SettingsStore.terminalTextSize) {
      return;
    }
    SettingsStore.terminalTextSize = next;
    SettingsStore.notify();
    const store = await SettingsStore.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      await store.put(SettingsStore.TERMINAL_SIZE_KEY, String(next));
      await store.flush();
    } catch (e) {
      Logger.warn('could not save the terminal text size');
    }
  }

  static async setTerminalWidth(context: common.Context, mode: TerminalWidthMode): Promise<void> {
    const next = TerminalWidth.parse(mode);
    if (next === SettingsStore.terminalWidthMode) {
      return;
    }
    SettingsStore.terminalWidthMode = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.TERMINAL_WIDTH_KEY, next);
  }

  // --- live translation -------------------------------------------------

  static liveTranslationModeKey(): string {
    return SettingsStore.liveTranslationMode;
  }

  static liveTranslationEmphasizeTranslation(): boolean {
    return SettingsStore.liveTranslationFirst;
  }

  static async setLiveTranslationMode(context: common.Context, mode: string): Promise<void> {
    const next = SettingsStore.parseLiveTranslationMode(mode);
    if (next === SettingsStore.liveTranslationMode) {
      return;
    }
    SettingsStore.liveTranslationMode = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.LIVE_TRANSLATION_MODE_KEY, next);
  }

  static async setLiveTranslationEmphasis(context: common.Context, translation: boolean): Promise<void> {
    if (translation === SettingsStore.liveTranslationFirst) {
      return;
    }
    SettingsStore.liveTranslationFirst = translation;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.LIVE_TRANSLATION_EMPHASIS_KEY, translation ? 'translation' : 'original');
  }

  private static parseLiveTranslationMode(value: string): string {
    return value === 'translation' || value === 'bilingual' || value === 'on-demand' ? value : 'off';
  }

  // --- decorative effects -----------------------------------------------

  static visualEffectsEnabled(): boolean {
    return SettingsStore.visualEffects;
  }

  static chatWaterEnabled(): boolean {
    return SettingsStore.chatWater;
  }

  static async setVisualEffects(context: common.Context, enabled: boolean): Promise<void> {
    if (enabled === SettingsStore.visualEffects) {
      return;
    }
    SettingsStore.visualEffects = enabled;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.VISUAL_EFFECTS_KEY, enabled ? 'true' : 'false');
  }

  static async setChatWater(context: common.Context, enabled: boolean): Promise<void> {
    if (enabled === SettingsStore.chatWater) {
      return;
    }
    SettingsStore.chatWater = enabled;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.CHAT_WATER_KEY, enabled ? 'true' : 'false');
  }

  // --- voice -------------------------------------------------------------

  static voiceReadRepliesEnabled(): boolean {
    return SettingsStore.voiceReadReplies;
  }

  static voicePhoneFirstEnabled(): boolean {
    return SettingsStore.voicePhoneFirst;
  }

  static voiceDictationEngine(): string {
    return SettingsStore.dictationEngine;
  }

  static async setVoiceReadReplies(context: common.Context, enabled: boolean): Promise<void> {
    if (enabled === SettingsStore.voiceReadReplies) {
      return;
    }
    SettingsStore.voiceReadReplies = enabled;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.VOICE_READ_REPLIES_KEY, enabled ? 'true' : 'false');
  }

  static async setVoicePhoneFirst(context: common.Context, enabled: boolean): Promise<void> {
    if (enabled === SettingsStore.voicePhoneFirst) {
      return;
    }
    SettingsStore.voicePhoneFirst = enabled;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.VOICE_PHONE_FIRST_KEY, enabled ? 'true' : 'false');
  }

  static async setVoiceDictationEngine(context: common.Context, engine: string): Promise<void> {
    const next = SettingsStore.parseDictationEngine(engine);
    if (next === SettingsStore.dictationEngine) {
      return;
    }
    SettingsStore.dictationEngine = next;
    SettingsStore.notify();
    await SettingsStore.write(context, SettingsStore.DICTATION_ENGINE_KEY, next);
  }

  private static parseDictationEngine(engine: string): string {
    switch (engine) {
      case 'alma':
      case 'system':
      case 'streaming':
      case 'senseVoice':
      case 'fireRed':
      case 'doubao':
        return engine;
      case 'apple':
        return 'system';
      default:
        return 'alma';
    }
  }

  /** Settings → Games hint: the agents' game tip is shown unless turned off. */
  static gamesHintOffEnabled(): boolean {
    return SettingsStore.gamesHintOff;
  }

  static async setGamesHintOff(context: common.Context, off: boolean): Promise<void> {
    if (off === SettingsStore.gamesHintOff) {
      return;
    }
    SettingsStore.gamesHintOff = off;
    SettingsStore.notify();
    try {
      const store = await SettingsStore.opened(context);
      if (store !== undefined) {
        await store.put(SettingsStore.GAMES_HINT_OFF_KEY, off);
        await store.flush();
      }
    } catch (e) {
      Logger.warn('could not save Games hint preference');
    }
  }

  // --- connection log ----------------------------------------------------

  /** The process-wide connection log the shell, transports and logger append
   *  to (Settings → Connection log shows this buffer). */
  static log(): ConnectionLog {
    return ConnectionLogStore.log();
  }

  /** Loads the saved log lines into the shared buffer, if any. */
  private static restoreLog(text: string): void {
    if (text.length === 0 || SettingsStore.log().size() > 0) {
      return;
    }
    for (const line of text.split('\n')) {
      const parts = line.split('\t');
      if (parts.length < 4) {
        continue;
      }
      const at = Number(parts[0]);
      if (!Number.isFinite(at)) {
        continue;
      }
      const level = parts[1] === 'E' ? 'error' : 'info';
      SettingsStore.log().append(level, parts[2], parts.slice(3).join('\t'), at);
    }
  }

  private static serializeLog(): string {
    const lines: string[] = [];
    for (const entry of SettingsStore.log().snapshot()) {
      const message = entry.message.replace(/\n/g, ' ');
      lines.push(`${entry.at}\t${entry.isError() ? 'E' : 'I'}\t${entry.category}\t${message}`);
    }
    return lines.join('\n');
  }

  /** Persists the current connection log buffer (called after appends and
   *  on clear). */
  static async saveLog(context: common.Context): Promise<void> {
    await SettingsStore.write(context, SettingsStore.LOG_KEY, SettingsStore.serializeLog());
  }

  private static savedLogSize: number = -1;

  /** Persists the log when its size changed since the last save (called from
   *  the shell's periodic tick; one write per burst of lines). */
  static persistLogIfChanged(context: common.Context): void {
    const size = SettingsStore.log().size();
    if (size === SettingsStore.savedLogSize && size !== 0) {
      return;
    }
    SettingsStore.savedLogSize = size;
    SettingsStore.saveLog(context).catch(() => {
    });
  }

  // --- plumbing ----------------------------------------------------------

  private static async write(context: common.Context, key: string, value: string): Promise<void> {
    const store = await SettingsStore.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      await store.put(key, value);
      await store.flush();
    } catch (e) {
      Logger.warn(`could not save setting ${key}`);
    }
  }
}
