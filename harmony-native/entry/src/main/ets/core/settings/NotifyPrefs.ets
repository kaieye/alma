import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';
import { HerdrSnapshot } from '../herdr/HerdrModels';

/** The same phone-local notification choices as iOS NotifyPrefs and Android NotifySettings. */
export class NotifyPrefs {
  private static readonly STORE: string = 'alma.notify';
  private static readonly LEVEL_KEY: string = 'notify.level';
  private static readonly SOUND_KEY: string = 'notify.sound';
  private static readonly BATCH_KEY: string = 'notify.batch';
  static readonly BATCHES: number[] = [0, 5, 15, 60];

  private static levelValue: string = 'all';
  private static soundValue: boolean = true;
  private static batchValue: number = 0;
  private static lastRingAt: number = 0;
  private static loaded: boolean = false;
  private static listeners: Array<() => void> = [];

  /** Reads local preferences synchronously before the shell starts either live socket. */
  static load(context: common.Context): void {
    if (NotifyPrefs.loaded) {
      return;
    }
    NotifyPrefs.loaded = true;
    try {
      const store = preferences.getPreferencesSync(context, { name: NotifyPrefs.STORE });
      NotifyPrefs.levelValue = NotifyPrefs.parseLevel(String(store.getSync(NotifyPrefs.LEVEL_KEY, 'all')));
      NotifyPrefs.soundValue = store.getSync(NotifyPrefs.SOUND_KEY, true) === true;
      const rawBatch = Number(store.getSync(NotifyPrefs.BATCH_KEY, 0));
      NotifyPrefs.batchValue = NotifyPrefs.BATCHES.indexOf(rawBatch) >= 0 ? rawBatch : 0;
    } catch (e) {
      Logger.warn('notification preferences unreadable');
    }
  }

  static level(): string {
    return NotifyPrefs.levelValue;
  }

  static sound(): boolean {
    return NotifyPrefs.soundValue;
  }

  static batch(): number {
    return NotifyPrefs.batchValue;
  }

  /** Computers receive the choices and Herdr mesh mirrors with each registration. */
  static body(snapshots: HerdrSnapshot[], lang: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['level'] = NotifyPrefs.levelValue;
    body['sound'] = NotifyPrefs.soundValue;
    body['batch'] = NotifyPrefs.batchValue;
    body['mirrors'] = NotifyPrefs.mirrors(snapshots);
    body['lang'] = lang === 'zh' || lang === 'ko' ? lang : 'en';
    return body;
  }

  /** Herdr Cores that own terminals also visible on another paired computer. */
  static mirrors(snapshots: HerdrSnapshot[]): string[] {
    const ids = new Set<string>();
    for (const snapshot of snapshots) {
      for (const pane of snapshot.panes) {
        if (pane.meshKey?.own === true && pane.machineID.length > 0) ids.add(pane.machineID);
      }
    }
    return Array.from(ids).sort().slice(0, 32);
  }

  static onChange(listener: () => void): () => void {
    NotifyPrefs.listeners.push(listener);
    return () => {
      const at = NotifyPrefs.listeners.indexOf(listener);
      if (at >= 0) NotifyPrefs.listeners.splice(at, 1);
    };
  }

  /** The native clients' gate: Needs only passes events waiting on the user. */
  static allows(urgent: boolean): boolean {
    if (NotifyPrefs.levelValue === 'off') {
      return false;
    }
    return NotifyPrefs.levelValue !== 'needs' || urgent;
  }

  /**
   * Decides whether a local event is omitted, quiet or alerting. Non-urgent
   * events after the configured interval remain in the shade without sound;
   * urgent events always alert when sound is enabled.
   */
  static delivery(urgent: boolean): string {
    if (!NotifyPrefs.allows(urgent)) {
      return 'none';
    }
    if (!NotifyPrefs.soundValue) {
      return 'quiet';
    }
    if (urgent || NotifyPrefs.batchValue <= 0) {
      return 'sound';
    }
    const now = Date.now();
    if (NotifyPrefs.lastRingAt > 0 && now - NotifyPrefs.lastRingAt < NotifyPrefs.batchValue * 60 * 1000) {
      return 'quiet';
    }
    NotifyPrefs.lastRingAt = now;
    return 'sound';
  }

  static set(context: common.Context, level: string, sound: boolean, batch: number): void {
    const nextLevel = NotifyPrefs.parseLevel(level);
    const nextBatch = NotifyPrefs.BATCHES.indexOf(batch) >= 0 ? batch : 0;
    const changed = nextLevel !== NotifyPrefs.levelValue || sound !== NotifyPrefs.soundValue || nextBatch !== NotifyPrefs.batchValue;
    NotifyPrefs.levelValue = nextLevel;
    NotifyPrefs.soundValue = sound;
    NotifyPrefs.batchValue = nextBatch;
    try {
      const store = preferences.getPreferencesSync(context, { name: NotifyPrefs.STORE });
      store.putSync(NotifyPrefs.LEVEL_KEY, nextLevel);
      store.putSync(NotifyPrefs.SOUND_KEY, sound);
      store.putSync(NotifyPrefs.BATCH_KEY, nextBatch);
      store.flush().catch(() => {
        Logger.warn('could not save notification preferences');
      });
    } catch (e) {
      Logger.warn('could not save notification preferences');
    }
    if (changed) {
      for (const listener of NotifyPrefs.listeners.slice()) listener();
    }
  }

  private static parseLevel(raw: string): string {
    return raw === 'needs' || raw === 'off' ? raw : 'all';
  }
}
