/** The agents under one Agents-home chat, as a tree at any depth. */
export class AgentKidTreeRow {
  readonly id: string;
  readonly parent: number;
  end: number;
  done: boolean = false;
  kept: boolean = false;

  constructor(id: string, parent: number) {
    this.id = id;
    this.parent = parent;
    this.end = 0;
  }
}

export class AgentKidTreeLine {
  readonly id: string;
  readonly step: number;
  readonly finished: boolean;
  readonly total: number;
  readonly hidden: number;
  readonly folded: boolean;
  readonly stem: boolean;

  constructor(id: string, step: number, finished: boolean, total: number = 0,
    hidden: number = 0, folded: boolean = false, stem: boolean = false) {
    this.id = id;
    this.step = step;
    this.finished = finished;
    this.total = total;
    this.hidden = hidden;
    this.folded = folded;
    this.stem = stem;
  }
}

/** Port of the phones' KidTree, with the three-step phone limit. */
export class AgentKidTree {
  static readonly maxStep: number = 3;
  readonly home: string;
  readonly rows: AgentKidTreeRow[] = [];

  constructor(home: string, kids: string[], parents: Map<string, string>,
    done: (id: string) => boolean, kept: (id: string) => boolean) {
    this.home = home;
    if (kids.length === 0) return;
    const at = new Map<string, number>();
    for (let i = 0; i < kids.length; i++) {
      if (!at.has(kids[i])) at.set(kids[i], i);
    }
    const below = new Map<number, number[]>();
    const top = -1;
    for (let i = 0; i < kids.length; i++) {
      const parentTab = parents.get(kids[i]);
      const up = parentTab === undefined ? top : (at.get(parentTab) ?? top);
      const parent = up === i ? top : up;
      const list = below.get(parent) ?? [];
      list.push(i);
      below.set(parent, list);
    }
    const placed: boolean[] = new Array<boolean>(kids.length).fill(false);
    const put = (i: number, under: number): void => {
      if (placed[i]) return;
      placed[i] = true;
      const row = this.rows.length;
      const item = new AgentKidTreeRow(kids[i], under);
      item.end = row + 1;
      this.rows.push(item);
      for (const child of below.get(i) ?? []) put(child, row);
      item.end = this.rows.length;
    };
    for (const child of below.get(top) ?? []) put(child, top);
    for (let i = 0; i < kids.length; i++) put(i, top);
    for (let i = this.rows.length - 1; i >= 0; i--) {
      let allDone = done(this.rows[i].id);
      let anyKept = kept(this.rows[i].id);
      let next = i + 1;
      while (next < this.rows[i].end) {
        allDone = allDone && this.rows[next].done;
        anyKept = anyKept || this.rows[next].kept;
        next = this.rows[next].end;
      }
      this.rows[i].done = allDone;
      this.rows[i].kept = anyKept;
    }
  }

  hidden(at: number): number {
    const start = at < 0 ? 0 : at + 1;
    const end = at < 0 ? this.rows.length : this.rows[at].end;
    let count = 0;
    for (let i = start; i < end; i++) if (!this.rows[i].kept) count++;
    return count;
  }

  lines(folded: Set<string>, opened: Set<string>): AgentKidTreeLine[] {
    const out: AgentKidTreeLine[] = [];
    if (this.rows.length > 0) {
      this.draw(-1, 1, this.home, folded.has(this.home), folded, opened, out);
    }
    return out;
  }

  private draw(at: number, step: number, key: string, shut: boolean,
    folded: Set<string>, opened: Set<string>, out: AgentKidTreeLine[]): void {
    const flat = step >= AgentKidTree.maxStep;
    const end = at < 0 ? this.rows.length : this.rows[at].end;
    const group: number[] = [];
    let finished = 0;
    let next = at + 1;
    while (next < end) {
      group.push(next);
      if (this.rows[next].done) finished += flat ? 1 : this.rows[next].end - next;
      next = flat ? next + 1 : this.rows[next].end;
    }
    if (finished < 2) finished = 0;
    const open = finished === 0 || opened.has(key);
    const away: boolean[] = new Array<boolean>(group.length).fill(false);
    const on: boolean[] = new Array<boolean>(group.length).fill(false);
    for (let n = 0; n < group.length; n++) {
      const i = group[n];
      const row = this.rows[i];
      const gone = flat && row.parent !== at ? away[row.parent - at - 1] : shut;
      on[n] = gone ? (row.kept || this.descendantKept(i)) : open || !row.done;
      away[n] = gone && (flat || on[n]) || row.end > i + 1 && folded.has(row.id);
    }
    if (shut) finished = 0;
    let last = -1;
    for (let n = 0; n < group.length; n++) if (on[n]) last = n;
    if (finished > 0) last = -1;
    for (let n = 0; n < group.length; n++) {
      if (!on[n]) continue;
      const i = group[n];
      const row = this.rows[i];
      const parent = row.end > i + 1;
      const put = parent && folded.has(row.id);
      const here = out.length;
      out.push(new AgentKidTreeLine(row.id, step, false, row.end - i - 1,
        put ? this.hidden(i) : 0, put, n !== last));
      if (!parent || flat) continue;
      this.draw(i, step + 1, row.id, away[n], folded, opened, out);
      if (out.length > here + 1) {
        const line = out[here];
        out[here] = new AgentKidTreeLine(line.id, line.step, line.finished, line.total, line.hidden, line.folded, true);
      }
    }
    if (finished > 0) out.push(new AgentKidTreeLine(key, step, true, finished, 0, false, false));
  }

  private descendantKept(at: number): boolean {
    let next = at + 1;
    while (next < this.rows[at].end) {
      if (this.rows[next].kept) return true;
      next = this.rows[next].end;
    }
    return false;
  }
}
