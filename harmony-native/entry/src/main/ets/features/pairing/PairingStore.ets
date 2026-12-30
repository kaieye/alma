import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Pairing } from '../../features/pairing/Pairing';
import { PairingLink } from '../../features/pairing/PairingLink';
import { Logger } from '../../platform/Logger';
import { SecretStore } from './SecretStore';

/**
 * Where the paired hosts live between launches.
 *
 * Key names and row shape follow the other two clients exactly
 * (`ios-native/Alma/Pairing/PairingLink.swift:101-110`,
 * `android-native/.../pairing/PairingLink.kt:117-123`):
 *
 *   `pairings.v2`     the rows, as JSON
 *   `pairings.active` the one on screen
 *
 * The connect code is NOT here — it is a secret and belongs in the platform
 * keystore (`@ohos.security.asset`), which is the next step. This store keeps
 * the non-secret row only, as both existing clients do, so a row is recoverable
 * while its code is not.
 */
export class PairingStore {
  private static readonly STORE: string = 'alma.pairing';
  private static readonly LIST_KEY: string = 'pairings.v2';
  private static readonly ACTIVE_KEY: string = 'pairings.active';

  private store: preferences.Preferences | undefined = undefined;

  /**
   * Opens the store once. `preferences.getPreferences` and the calls below can
   * throw; each public method wraps them so a storage failure reads as "no
   * pairing" instead of an unhandled rejection that kills the call.
   */
  private async opened(context: common.Context): Promise<preferences.Preferences | undefined> {
    try {
      if (this.store === undefined) {
        this.store = await preferences.getPreferences(context, PairingStore.STORE);
      }
      return this.store;
    } catch (e) {
      Logger.warn('preferences unavailable');
      return undefined;
    }
  }

  /**
   * Rows, with the E2E ones whose code is missing dropped — the rule both
   * clients apply, so a half-restored pairing never pretends to work.
   */
  async loadAll(context: common.Context): Promise<Pairing[]> {
    const store = await this.opened(context);
    if (store === undefined) {
      return [];
    }
    let raw: preferences.ValueType;
    try {
      // `preferences.Preferences.get(key, def)` is asynchronous in this API
      // (Promise<ValueType>) — without await it returns a Promise, String()
      // turns it into "[object Promise]" and every saved pairing is lost on
      // the next launch. Use getSync: the value is already in memory once the
      // store is opened.
      raw = store.getSync(PairingStore.LIST_KEY, '[]');
    } catch (e) {
      Logger.warn('pairing store is unreadable');
      return [];
    }

    // The stored value is a string we wrote ourselves; a corrupt one yields no
    // pairings rather than a crash on first launch after an upgrade.
    let rows: Pairing[] = [];
    try {
      rows = PairingStore.decode(String(raw));
    } catch (e) {
      Logger.warn('pairings.v2 is unreadable, starting empty');
      return [];
    }

    // Restore each E2E row's code from the keystore. A row whose code is gone
    // is dropped, as both existing clients do: a pairing that cannot dial is
    // worse than no row at all.
    const restored: Pairing[] = [];
    for (const row of rows) {
      if (!row.link.e2e) {
        restored.push(row);
        continue;
      }
      const code = await SecretStore.get(row.id);
      if (code === undefined || code.length === 0) {
        Logger.warn(`dropping pairing ${row.id}: its code is gone`);
        continue;
      }
      restored.push(new Pairing(row.id, new PairingLink(row.link.target, row.link.e2e, code), row.pairedAt));
    }
    return restored;
  }

  /** The pairing that was on screen last, if it still exists. */
  async activeId(context: common.Context): Promise<string | undefined> {
    const store = await this.opened(context);
    if (store === undefined) {
      return undefined;
    }
    try {
      const id = store.getSync(PairingStore.ACTIVE_KEY, '');
      return String(id).length > 0 ? String(id) : undefined;
    } catch (e) {
      return undefined;
    }
  }

  async setActiveId(context: common.Context, id: string): Promise<void> {
    const store = await this.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      await store.put(PairingStore.ACTIVE_KEY, id);
      await store.flush();
    } catch (e) {
      Logger.warn('could not record the active pairing');
    }
  }

  /**
   * Adds a pairing, reusing the row that pairs the same host with the same
   * code, so re-pairing the same desktop does not pile up duplicates
   * (`isSameMac` on both clients).
   */
  async save(context: common.Context, link: PairingLink): Promise<Pairing> {
    const store = await this.opened(context);
    if (store === undefined) {
      // No store: still return a usable pairing so the session can continue,
      // it simply will not survive a restart.
      const transient = new Pairing(PairingStore.newId(), link, Date.now());
      Logger.warn('pairing not persisted');
      return transient;
    }
    const existing = await this.loadAll(context);

    let row: Pairing | undefined = undefined;
    for (const candidate of existing) {
      if (candidate.link.target === link.target && candidate.link.code === link.code) {
        row = candidate;
        break;
      }
    }

    if (row === undefined) {
      row = new Pairing(PairingStore.newId(), link, Date.now());
      existing.push(row);
    }

    // E2E codes are secrets: the keystore holds them, preferences hold only the
    // non-secret row. A direct pairing has no code to keep.
    if (link.e2e && link.code.length > 0) {
      await SecretStore.put(row.id, link.code);
    }

    try {
      await store.put(PairingStore.LIST_KEY, PairingStore.encode(existing));
      await store.put(PairingStore.ACTIVE_KEY, row.id);
      await store.flush();
    } catch (e) {
      Logger.warn('could not save the pairing to disk');
    }
    Logger.info(`saved pairing ${row.id}`);
    return row;
  }

  async forget(context: common.Context, id: string): Promise<void> {
    const store = await this.opened(context);
    if (store === undefined) {
      return;
    }
    const kept: Pairing[] = [];
    for (const row of await this.loadAll(context)) {
      if (row.id !== id) {
        kept.push(row);
      }
    }
    await SecretStore.remove(id);
    await SecretStore.removeScreenUnlockPassword(id);
    try {
      await store.put(PairingStore.LIST_KEY, PairingStore.encode(kept));
      if (String(store.getSync(PairingStore.ACTIVE_KEY, '')) === id) {
        await store.put(PairingStore.ACTIVE_KEY, '');
      }
      await store.flush();
    } catch (e) {
      Logger.warn('could not remove the pairing from disk');
    }
  }

  /**
   * Records what `/api/health` taught about the host (its name and device id)
   * on the saved row, as both clients do (`PairingStore.setIdentity` in
   * `PairingLink.swift` / `PairingLink.kt`). The name is what a later re-pair
   * of the same computer matches on (`Pairing.supersedes`).
   */
  async setIdentity(context: common.Context, id: string, name: string | undefined,
    deviceId: string | undefined): Promise<void> {
    const store = await this.opened(context);
    if (store === undefined) {
      return;
    }
    const rows = await this.loadAll(context);
    let changed = false;
    for (const row of rows) {
      if (row.id !== id) {
        continue;
      }
      if (name !== undefined && name.length > 0 && row.name !== name) {
        row.name = name;
        changed = true;
      }
      if (deviceId !== undefined && deviceId.length > 0 && row.deviceId !== deviceId) {
        row.deviceId = deviceId;
        changed = true;
      }
    }
    if (!changed) {
      return;
    }
    try {
      await store.put(PairingStore.LIST_KEY, PairingStore.encode(rows));
      await store.flush();
    } catch (e) {
      Logger.warn('could not record the host identity');
    }
  }

  /**
   * The ids to remove so each proved computer has one pairing. Keep the
   * current row when possible; otherwise keep the most recently paired row.
   * This mirrors iOS and Android's device-id / shared-E2E-code test. In
   * particular, equal names or relay targets are never enough: postmortem 477
   * depends on keeping the replacement pairing when a computer changes relays.
   */
  static duplicates(pairings: Pairing[], active: string | undefined): string[] {
    const drop: string[] = [];
    const seen: Set<string> = new Set<string>();
    for (const pairing of pairings) {
      if (seen.has(pairing.id)) {
        continue;
      }
      const group = pairings.filter((candidate: Pairing) => candidate.id === pairing.id ||
        (!seen.has(candidate.id) && candidate.isSameComputer(pairing)));
      for (const member of group) {
        seen.add(member.id);
      }
      if (group.length < 2) {
        continue;
      }
      let keep = group.find((member: Pairing) => member.id === active);
      if (keep === undefined) {
        keep = group.reduce((latest: Pairing, member: Pairing) => member.pairedAt > latest.pairedAt ? member : latest);
      }
      for (const member of group) {
        if (member.id !== keep.id) {
          drop.push(member.id);
        }
      }
    }
    return drop;
  }

  /**
   * Deletes duplicate rows and their keystore entries, returning the rows
   * that should remain visible to the shell. Call after saving the latest
   * `/api/health` identity so the comparison includes the newly learned id.
   */
  async foldSameComputers(context: common.Context, active: string | undefined): Promise<Pairing[]> {
    const rows = await this.loadAll(context);
    for (const id of PairingStore.duplicates(rows, active)) {
      await this.forget(context, id);
    }
    return this.loadAll(context);
  }

  /**
   * The rows a new pairing supersedes: same relay, same computer name, a
   * different (old) code. The caller still has to prove the old code was
   * replaced before dropping it (`PairingReplaced`), as Android does.
   */
  static superseded(newer: Pairing, among: Pairing[]): Pairing[] {
    const out: Pairing[] = [];
    for (const older of among) {
      if (newer.supersedes(older)) {
        out.push(older);
      }
    }
    return out;
  }

  private static newId(): string {
    // Upper case, as both clients keep their ids.
    const raw = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
    return raw.toUpperCase();
  }

  /** JSON rows, written with only the fields the other clients persist. */
  private static encode(rows: Pairing[]): string {
    const out: PairingRow[] = [];
    for (const row of rows) {
      out.push({
        id: row.id,
        target: row.link.target,
        e2e: row.link.e2e,
        pairedAt: row.pairedAt,
        name: row.name,
        deviceId: row.deviceId
      } as PairingRow);
    }
    return JSON.stringify(out);
  }

  /** Test seam for the persisted-row JSON codec. */
  static decodeForTests(text: string): Pairing[] {
    return PairingStore.decode(text);
  }

  private static decode(text: string): Pairing[] {
    const parsed = JSON.parse(text) as PairingRow[];
    const out: Pairing[] = [];
    for (const row of parsed) {
      // A row whose e2e flag is set but whose code is gone cannot be dialled;
      // the code is read from the keystore on the next step, so for now an E2E
      // row is kept but marked unusable by an empty code.
      const link = new PairingLink(row.target, row.e2e, '');
      const pairing = new Pairing(row.id, link, row.pairedAt);
      pairing.name = row.name;
      pairing.deviceId = row.deviceId;
      out.push(pairing);
    }
    return out;
  }
}

/** One persisted row. Field names match the two existing clients. */
interface PairingRow {
  id: string;
  target: string;
  e2e: boolean;
  pairedAt: number;
  name?: string;
  deviceId?: string;
}
