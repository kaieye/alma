import { Wire } from '../herdr/HerdrModels';
import { WorkspacePoint } from './WorkspaceFrame';

export class BrowserTab {
  id: string = '';
  url: string = '';
  title: string = '';
  loading: boolean = false;
  agent: boolean = false;

  label(empty: string = 'New Tab'): string {
    return this.title || this.url || empty;
  }

  static from(raw: Record<string, Object>): BrowserTab | undefined {
    const id = Wire.str(raw, 'id');
    if (id === undefined || id.length === 0) {
      return undefined;
    }
    const tab = new BrowserTab();
    tab.id = id;
    tab.url = Wire.str(raw, 'url') ?? '';
    tab.title = Wire.str(raw, 'title') ?? '';
    tab.loading = Wire.bool(raw, 'loading') ?? false;
    tab.agent = Wire.bool(raw, 'agent') ?? false;
    return tab;
  }
}

export class BrowserVisit {
  url: string;
  title: string;

  constructor(url: string, title: string) {
    this.url = url;
    this.title = title;
  }
}

/** Local magnification around a pinch midpoint in the viewer. */
export class BrowserZoom {
  readonly scale: number;
  readonly x: number;
  readonly y: number;

  constructor(scale: number = 1, x: number = 0, y: number = 0) {
    this.scale = scale;
    this.x = x;
    this.y = y;
  }

  pinch(start: WorkspacePoint, current: WorkspacePoint, factor: number, width: number, height: number): BrowserZoom {
    const scale = Math.max(1, Math.min(4, this.scale * factor));
    const ratio = scale / this.scale;
    return this.clamped(scale, current.x - (start.x - this.x) * ratio,
      current.y - (start.y - this.y) * ratio, width, height);
  }

  pan(x: number, y: number, width: number, height: number): BrowserZoom {
    return this.clamped(this.scale, this.x + x, this.y + y, width, height);
  }

  local(x: number, y: number): WorkspacePoint {
    const point = new WorkspacePoint();
    point.x = (x - this.x) / this.scale;
    point.y = (y - this.y) / this.scale;
    return point;
  }

  private clamped(scale: number, x: number, y: number, width: number, height: number): BrowserZoom {
    return new BrowserZoom(scale, Math.min(0, Math.max(x, width * (1 - scale))),
      Math.min(0, Math.max(y, height * (1 - scale))));
  }
}

/** Recent pages on this phone, ordered newest first. */
export class BrowserHistory {
  static readonly LIMIT: number = 300;
  private static readonly SUGGESTIONS: number = 8;

  static decode(json: string): BrowserVisit[] {
    try {
      const values = JSON.parse(json) as Object;
      if (!Array.isArray(values)) {
        return [];
      }
      const visits: BrowserVisit[] = [];
      for (const value of (values as Object[]).slice(0, BrowserHistory.LIMIT)) {
        if (value === null || typeof value !== 'object' || Array.isArray(value)) {
          continue;
        }
        const raw = value as Record<string, Object>;
        const url = Wire.str(raw, 'url') ?? '';
        if (BrowserHistory.webURL(url)) {
          visits.push(new BrowserVisit(url, Wire.str(raw, 'title') ?? ''));
        }
      }
      return visits;
    } catch (_) {
      return [];
    }
  }

  static note(visits: BrowserVisit[], url: string, title: string): BrowserVisit[] {
    if (!BrowserHistory.webURL(url)) {
      return visits;
    }
    const previous = visits.find((visit: BrowserVisit) => visit.url === url);
    const name = title || previous?.title || '';
    if (visits[0]?.url === url && visits[0]?.title === name) {
      return visits;
    }
    const next: BrowserVisit[] = [new BrowserVisit(url, name)];
    for (const visit of visits) {
      if (visit.url !== url) next.push(visit);
    }
    return next.slice(0, BrowserHistory.LIMIT);
  }

  static matches(visits: BrowserVisit[], query: string, current: string): BrowserVisit[] {
    const typed = query.trim();
    if (typed.length === 0 || typed === current) {
      return visits.filter((visit: BrowserVisit) => visit.url !== current).slice(0, BrowserHistory.SUGGESTIONS);
    }
    const bare = BrowserHistory.bare(typed);
    const lower = typed.toLowerCase();
    const prefixes: BrowserVisit[] = [];
    const contains: BrowserVisit[] = [];
    for (const visit of visits) {
      const address = BrowserHistory.bare(visit.url);
      if (address.startsWith(bare) || visit.url.toLowerCase().startsWith(lower)) {
        if (address !== bare) {
          prefixes.push(visit);
        }
      } else if (address.includes(bare) || visit.title.toLowerCase().includes(lower)) {
        contains.push(visit);
      }
      if (prefixes.length >= BrowserHistory.SUGGESTIONS) {
        break;
      }
    }
    return prefixes.concat(contains).slice(0, BrowserHistory.SUGGESTIONS);
  }

  static bare(value: string): string {
    let address = value.toLowerCase();
    const scheme = address.indexOf('://');
    if (scheme >= 0) {
      address = address.substring(scheme + 3);
    }
    return address.replace(/^www\./, '').replace(/\/$/, '');
  }

  private static webURL(value: string): boolean {
    return value.startsWith('https://') || value.startsWith('http://');
  }
}
