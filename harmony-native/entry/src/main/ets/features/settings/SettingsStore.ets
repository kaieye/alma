import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';
import { Appearance, AppearanceMode, TextSizeStep } from '../../design/Appearance';
import { SchemeChoice, TerminalFont, TerminalTextSize } from '../../design/TerminalPrefs';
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
  private static readonly LOG_KEY: string = 'connection.log';

  /** Process-wide snapshot so a view can read synchronously after load. */
  private static theme: string = AppearanceMode.System;
  private static textSize: string = TextSizeStep.Standard;
  private static terminalFont: string = 'jetbrains';
  private static terminalScheme: string = 'mac';
  private static macDarkTheme: string | undefined = undefined;
  private static macLightTheme: string | undefined = undefined;
  private static terminalTextSize: number = 13;

  private static loaded: boolean = false;
  private static listeners: Array<() => void> = [];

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
      SettingsStore.restoreLog(String(store.get(SettingsStore.LOG_KEY, '')));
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
