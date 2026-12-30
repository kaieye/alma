import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';

/**
 * Agents' waiting games and the reminder timing.
 *
 * Source: iOS `Alma/Agents/BubbleWrap.swift` (`AgentGame`, `GamesHint`,
 * `GamesHintDue`) and Android `agents/AgentGames.kt` plus
 * `agents/AgentPaneView.kt`. Keep the persisted names and the timing here
 * aligned with those clients; the game surfaces consume this catalog.
 */
export class AgentGameEntry {
  readonly key: string;
  readonly title: Resource;
  readonly symbol: string;
  readonly tip: Resource;

  constructor(key: string, title: Resource, symbol: string, tip: Resource) {
    this.key = key;
    this.title = title;
    this.symbol = symbol;
    this.tip = tip;
  }
}

export class AgentGames {
  static readonly STORAGE_KEY: string = 'agentGames.game';
  static readonly PREFS_NAME: string = 'alma.agentGames';
  static readonly ALL: AgentGameEntry[] = [
    new AgentGameEntry('bubbles', $r('app.string.agent_game_bubbles'), 'circle.grid.2x2', $r('app.string.agent_game_tip_bubbles')),
    new AgentGameEntry('firewood', $r('app.string.agent_game_firewood'), 'flame', $r('app.string.agent_game_tip_firewood')),
    new AgentGameEntry('cookie', $r('app.string.agent_game_cookie'), 'circle.hexagongrid', $r('app.string.agent_game_tip_cookie')),
    new AgentGameEntry('cat', $r('app.string.agent_game_cat'), 'cat', $r('app.string.agent_game_tip_cat'))
  ];

  static fromKey(raw: string): AgentGameEntry {
    for (const game of AgentGames.ALL) {
      if (game.key === raw) return game;
    }
    return AgentGames.ALL[0];
  }

  /** The phone clients store the last picked game locally across sheet closes. */
  static load(context: common.UIAbilityContext): string {
    try {
      const store = preferences.getPreferencesSync(context, { name: AgentGames.PREFS_NAME });
      const raw = String(store.getSync(AgentGames.STORAGE_KEY, 'bubbles') ?? 'bubbles');
      return AgentGames.ALL.some((game: AgentGameEntry) => game.key === raw) ? raw : 'bubbles';
    } catch (e) {
      Logger.warn('agent game preference unavailable');
      return 'bubbles';
    }
  }

  static async save(context: common.UIAbilityContext, key: string): Promise<void> {
    const valid = AgentGames.ALL.some((game: AgentGameEntry) => game.key === key) ? key : 'bubbles';
    try {
      const store = await preferences.getPreferences(context, { name: AgentGames.PREFS_NAME });
      await store.put(AgentGames.STORAGE_KEY, valid);
      await store.flush();
    } catch (e) {
      Logger.warn('could not save agent game preference');
    }
  }
}

/**
 * The games reminder is phone-local. The first clients keep one day of
 * snooze in UserDefaults / SharedPreferences under this same key.
 */
export class GamesHint {
  static readonly SNOOZED_UNTIL_KEY: string = 'agentGames.hintSnoozedUntil';
  static readonly SNOOZE_MS: number = 24 * 60 * 60 * 1000;
  static readonly AFTER_MS: number = 20 * 1000;
  /** Reject clock skew and stale turns the same way the working bar does. */
  static readonly MAX_TURN_AGE_MS: number = 6 * 60 * 60 * 1000;
  static readonly FUTURE_TOLERANCE_MS: number = 60 * 1000;

  static snoozedUntil(context: common.UIAbilityContext): number {
    try {
      const store = preferences.getPreferencesSync(context, { name: AgentGames.PREFS_NAME });
      const value = Number(store.getSync(GamesHint.SNOOZED_UNTIL_KEY, 0) ?? 0);
      return Number.isFinite(value) && value > 0 ? value : 0;
    } catch (e) {
      Logger.warn('could not read Games hint snooze');
      return 0;
    }
  }

  static async snooze(context: common.UIAbilityContext, now: number = Date.now()): Promise<void> {
    try {
      const store = await preferences.getPreferences(context, { name: AgentGames.PREFS_NAME });
      await store.put(GamesHint.SNOOZED_UNTIL_KEY, Math.round(now + GamesHint.SNOOZE_MS));
      await store.flush();
    } catch (e) {
      Logger.warn('could not save Games hint snooze');
    }
  }

  static shows(off: boolean, snoozedUntil: number, now: number = Date.now()): boolean {
    return !off && now >= snoozedUntil;
  }

  /** True when the chat opens after a turn already passed the 20 second mark. */
  static already(turnStart: number | undefined, now: number = Date.now()): boolean {
    if (turnStart === undefined) return false;
    const age = now - turnStart;
    return age >= GamesHint.AFTER_MS && age < GamesHint.MAX_TURN_AGE_MS;
  }

  /** The source clients fall back to when the working bar first appeared. */
  static usableTurnStart(turnStart: number | undefined, appearedAt: number): number {
    if (turnStart === undefined) return appearedAt;
    const age = appearedAt - turnStart;
    if (turnStart > appearedAt + GamesHint.FUTURE_TOLERANCE_MS ||
      age >= GamesHint.MAX_TURN_AGE_MS) {
      return appearedAt;
    }
    return turnStart;
  }
}

