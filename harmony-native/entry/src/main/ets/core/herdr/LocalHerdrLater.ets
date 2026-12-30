/** A phone's Later entries for herdr hosts that do not expose `/api/herdr/later`. */
export class LocalHerdrLater {
  /** Reads a JSON object of tab id to Unix milliseconds. Invalid and expired values are ignored. */
  static parse(raw: string, now: number = Date.now()): Map<string, number> {
    const out = new Map<string, number>();
    try {
      const value = JSON.parse(raw) as Object;
      if (value === null || typeof value !== 'object' || Array.isArray(value)) return out;
      const tabs = value as Record<string, Object>;
      for (const key of Object.keys(tabs)) {
        const tabID = key.trim();
        const until = tabs[key];
        if (tabID.length > 0 && typeof until === 'number' && Number.isFinite(until) && until > now) {
          out.set(tabID, Math.round(until));
        }
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  /** Writes a stable, compact JSON object for local Preferences storage. */
  static encode(tabs: Map<string, number>): string {
    const raw: Record<string, Object> = {};
    const ids = Array.from(tabs.keys()).sort();
    for (const id of ids) {
      const until = tabs.get(id);
      if (until !== undefined && Number.isFinite(until) && until > 0) raw[id] = until;
    }
    return JSON.stringify(raw);
  }

  /** Merges host and local Later entries; for collisions, keep the later expiry. */
  static active(
    local: Map<string, number>,
    remote: Map<string, number> | undefined,
    now: number = Date.now()
  ): Map<string, number> {
    const out = new Map<string, number>();
    for (const id of local.keys()) {
      const until = local.get(id);
      if (until === undefined) continue;
      if (until > now) out.set(id, until);
    }
    if (remote !== undefined) {
      for (const id of remote.keys()) {
        const until = remote.get(id);
        if (until === undefined) continue;
        if (until <= now) continue;
        const localUntil = out.get(id);
        out.set(id, localUntil !== undefined && localUntil > until ? localUntil : until);
      }
    }
    return out;
  }

  /** Local entries that still need a host write; host entries never get shortened. */
  static toSync(
    local: Map<string, number>,
    remote: Map<string, number>,
    now: number = Date.now()
  ): Map<string, number> {
    const out = new Map<string, number>();
    for (const id of local.keys()) {
      const until = local.get(id);
      if (until === undefined) continue;
      if (until > now && until > (remote.get(id) ?? 0)) out.set(id, until);
    }
    return out;
  }
}
