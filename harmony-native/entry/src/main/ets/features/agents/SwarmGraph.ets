import { SwarmEdge, SwarmMember, SwarmPost, SwarmSnapshot } from '../../core/herdr/SwarmModels';
import { Palette, Tokens } from '../../design/Tokens';
import { floatingEffects } from '../../design/Glass';
import { SettingsStore } from '../settings/SettingsStore';

class SwarmGraphNode {
  name: string;
  x: number;
  y: number;
  radius: number;
  member: SwarmMember | undefined;
  angle: number;

  constructor(name: string, x: number, y: number, radius: number, member: SwarmMember | undefined, angle: number) {
    this.name = name;
    this.x = x;
    this.y = y;
    this.radius = radius;
    this.member = member;
    this.angle = angle;
  }
}

class SwarmGraphLabel {
  x: number = 0;
  y: number = 0;
  width: number = 0;
  height: number = 16;
  crossed: boolean = false;
}

interface SwarmGraphPoint {
  x: number;
  y: number;
}

interface SwarmGraphFlight {
  from: string;
  to: string;
  time: number;
}

interface SwarmGraphCandidate {
  ux: number;
  uy: number;
  x: number;
  y: number;
}

interface SwarmGraphCurve {
  sx: number;
  sy: number;
  cx: number;
  cy: number;
  ex: number;
  ey: number;
}

/** Canvas port of the directed Swarm graph in iOS and Android. */
@Component
export struct SwarmGraph {
  @Prop @Watch('inputsChanged') snapshot: SwarmSnapshot = new SwarmSnapshot();
  @Prop @Watch('inputsChanged') arrived: Map<number, number> = new Map<number, number>();
  @Prop @Watch('inputsChanged') dark: boolean = false;
  @Prop @Watch('inputsChanged') zh: boolean = false;
  onOpenPane: ((paneID: string) => void) | undefined = undefined;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private replayStart: number = 0;
  private now: number = Date.now();
  private frameTimer: number = -1;
  @State private motionEffects: boolean = false;
  private settingsUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.refreshMotionEffects();
    this.settingsUnsubscribe = SettingsStore.onChange(() => this.refreshMotionEffects());
    this.ensureTicker();
  }

  aboutToDisappear(): void {
    this.settingsUnsubscribe?.();
    this.settingsUnsubscribe = undefined;
    this.stopTicker();
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.label('Who mentions whom', '成员之间的提及')).fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
      Stack({ alignContent: Alignment.Center }) {
        Canvas(this.context)
          .width('100%').height(390)
          .accessibilityText(this.accessibilityLabel())
          .onReady(() => { this.ready = true; this.paint(); })
          .onAreaChange((_before: Area, after: Area) => {
            this.canvasWidth = Number(after.width);
            this.canvasHeight = Number(after.height);
            this.paint();
          })
          .onTouch((event: TouchEvent) => { this.touch(event); })
        if (this.graphNodes().length <= 1) {
          Text(this.label('Mentions between members show up here', '成员之间的提及会显示在这里'))
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
            .padding(Tokens.spaceLg).width('100%')
        }
        if (this.isReplaying()) {
          Text(this.replayCaption()).fontSize(Tokens.textCaption).fontColor(this.ink()).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
            .backgroundColor(this.dark ? '#e61a1a1e' : '#e6ffffff').align(Alignment.Bottom)
        }
        if (this.snapshot.posts.length > 0) {
          Button(this.isReplaying() ? this.label('Stop', '停止') : this.label('Replay', '回放'))
            .height(30).fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
            .onClick(() => { this.toggleReplay(); })
            .align(Alignment.TopEnd).margin({ top: Tokens.spaceXs, right: Tokens.spaceMd })
        }
      }
      .width('100%').height(390).borderRadius(12).backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    }.width('100%').padding(Tokens.spaceMd)
  }

  private inputsChanged(): void {
    this.paint();
    this.ensureTicker();
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surfaceColor(): string { return this.dark ? Palette.backgroundDark : Palette.background; }
  private accent(): string { return this.dark ? Palette.primaryDark : Palette.primary; }

  private accessibilityLabel(): string {
    return this.snapshot.edges.map((edge: SwarmEdge) => `${edge.from} to ${edge.to}, ${edge.count}`).join(', ');
  }

  private refreshMotionEffects(): void {
    const context = this.getUIContext().getHostContext();
    this.motionEffects = floatingEffects(context, SettingsStore.visualEffectsEnabled()) &&
      !SettingsStore.reduceMotionEnabled();
    if (!this.shouldAnimate()) this.stopTicker();
    this.paint();
    this.ensureTicker();
  }

  private shouldAnimate(): boolean {
    // A user-started replay keeps its own 30 fps clock. Ambient working
    // pulses and post-arrival flights stop with Visual effects / Reduce Motion.
    if (this.replayStart > 0) return true;
    if (!this.motionEffects) return false;
    if (this.snapshot.members.some((member: SwarmMember) => member.state === 'working')) return true;
    for (const at of this.arrived.values()) if (this.now - at < 900) return true;
    return false;
  }

  private stopTicker(): void {
    if (this.frameTimer !== -1) clearInterval(this.frameTimer);
    this.frameTimer = -1;
  }

  private ensureTicker(): void {
    if (this.frameTimer !== -1 || !this.shouldAnimate()) return;
    this.frameTimer = setInterval(() => {
      this.now = Date.now();
      if (this.replayStart > 0 && this.now - this.replayStart >= (this.snapshot.posts.length + 4) * 260) this.replayStart = 0;
      this.paint();
      if (!this.shouldAnimate() && this.frameTimer !== -1) {
        clearInterval(this.frameTimer);
        this.frameTimer = -1;
      }
    }, 33);
  }

  private toggleReplay(): void {
    this.replayStart = this.isReplaying() ? 0 : Date.now();
    this.now = Date.now();
    this.paint();
    this.ensureTicker();
  }

  private isReplaying(): boolean {
    return this.replayStart > 0 && this.now - this.replayStart < (this.snapshot.posts.length + 4) * 260;
  }

  private replayIndex(): number {
    return this.isReplaying() ? Math.floor((this.now - this.replayStart) / 260) : -1;
  }

  private replayCaption(): string {
    const index = Math.min(this.replayIndex(), this.snapshot.posts.length - 1);
    const post = this.snapshot.posts[index];
    return post === undefined ? '' : `#${post.seq}  ${post.agent}: ${post.text.replace(/\n/g, ' ')}`;
  }

  private graphNodes(): SwarmGraphNode[] {
    const width = this.context.width > 0 ? this.context.width : this.canvasWidth;
    const height = this.context.height > 0 ? this.context.height : this.canvasHeight;
    if (width <= 0 || height <= 0) return [];
    const alive = this.snapshot.members.filter((member: SwarmMember) => !member.isKilled());
    const coordinator = alive.find((member: SwarmMember) => member.isCoordinator());
    const names = new Set<string>(alive.map((member: SwarmMember) => member.name));
    const helper = (member: SwarmMember): boolean => member.parent.length > 0 && member.parent !== coordinator?.name &&
      names.has(member.parent) && member.parent !== member.name;
    const ring = alive.filter((member: SwarmMember) => !member.isCoordinator() && !helper(member));
    const kids = (parent: string): SwarmMember[] => alive.filter((member: SwarmMember) => !member.isCoordinator() && helper(member) && member.parent === parent);
    const ringDepth = (name: string, depth: number): number => {
      if (depth >= 6) return depth - 1;
      const children = kids(name);
      if (children.length === 0) return depth - 1;
      let result = depth - 1;
      for (const child of children) result = Math.max(result, ringDepth(child.name, depth + 1));
      return result;
    };
    let deepest = 1;
    for (const member of ring) deepest = Math.max(deepest, ringDepth(member.name, 2));
    const withYou = this.snapshot.posts.some((post: SwarmPost) => post.agent === 'you' || post.names('you'));
    const top = 26;
    const foot = 44;
    let rx = Math.max(60, Math.min(width / 2 - 52, 250));
    let ry = Math.max(60, Math.min((height - top - foot) / 2 - 18, 250));
    rx = Math.min(rx, ry * 1.5);
    ry = Math.min(ry, rx * 1.35);
    if (deepest === 1) { rx *= 0.92; ry *= 0.88; }
    const lift = withYou ? 54 : 0;
    const cx = width / 2;
    const cy = Math.max(top + lift + ry, Math.min(height - foot - ry, (height + lift) / 2));
    const at = (depth: number, angle: number): SwarmGraphPoint => {
      const factor = deepest > 1 ? 0.62 + 0.38 * (depth - 1) / (deepest - 1) : 1;
      return { x: cx + rx * factor * Math.cos(angle), y: cy + ry * factor * Math.sin(angle) };
    };
    const out: SwarmGraphNode[] = [];
    const placed = new Set<string>();
    const put = (name: string, x: number, y: number, radius: number, member: SwarmMember | undefined, angle: number): void => {
      if (placed.has(name)) return;
      placed.add(name);
      out.push(new SwarmGraphNode(name, x, y, radius, member, angle));
    };
    if (coordinator !== undefined) put(coordinator.name, cx, cy, 22, coordinator, 0);
    const placeChildren = (parent: string, base: number, depth: number): void => {
      if (depth >= 6) return;
      const children = kids(parent);
      for (let index = 0; index < children.length; index += 1) {
        const child = children[index];
        if (child === undefined) continue;
        const angle = base + (0.42 / depth) * (index - (children.length - 1) / 2);
        const point = at(depth, angle);
        put(child.name, point.x, point.y, 14, child, angle);
        placeChildren(child.name, angle, depth + 1);
      }
    };
    for (let index = 0; index < ring.length; index += 1) {
      const member = ring[index];
      if (member === undefined) continue;
      const angle = -Math.PI / 2 + 2 * Math.PI * (index + 0.5) / Math.max(1, ring.length);
      const point = at(1, angle);
      put(member.name, point.x, point.y, 18, member, angle);
      placeChildren(member.name, angle, 2);
    }
    if (withYou) put('you', cx, Math.max(top, cy - ry - lift), 16, undefined, -Math.PI / 2);
    return out;
  }

  private graphEdges(upTo: number | undefined): SwarmEdge[] {
    if (upTo === undefined && this.snapshot.edges.length > 0) return this.snapshot.edges;
    const byPair: Map<string, SwarmEdge> = new Map<string, SwarmEdge>();
    for (let index = 0; index < this.snapshot.posts.length; index += 1) {
      const post = this.snapshot.posts[index];
      if (post === undefined) continue;
      if (upTo !== undefined && index > upTo) break;
      for (const to of post.to) {
        if (to === post.agent) continue;
        const key = `${post.agent}\u0001${to}`;
        const edge = byPair.get(key);
        if (edge === undefined) {
          const next = new SwarmEdge();
          next.from = post.agent;
          next.to = to;
          next.count = 1;
          next.last = post.seq;
          byPair.set(key, next);
        } else {
          edge.count += 1;
          edge.last = post.seq;
        }
      }
    }
    return Array.from(byPair.values());
  }

  private paint(): void {
    if (!this.ready || this.context.width <= 0 || this.context.height <= 0) return;
    const width = this.context.width;
    const height = this.context.height;
    this.context.clearRect(0, 0, width, height);
    const nodes = this.graphNodes();
    if (nodes.length <= 1) return;
    const byName: Map<string, SwarmGraphNode> = new Map<string, SwarmGraphNode>();
    for (const node of nodes) byName.set(node.name, node);
    const index = this.replayIndex();
    const replaying = this.isReplaying();
    const replayPost = this.snapshot.posts[Math.min(index, this.snapshot.posts.length - 1)];
    const edges = this.graphEdges(replaying ? index : undefined);
    const topSeq = replaying ? (replayPost?.seq ?? 0) : (this.snapshot.posts[this.snapshot.posts.length - 1]?.seq ?? 0);
    for (const edge of edges) this.drawEdge(edge, byName, topSeq);
    this.drawFlights(byName, index, replaying);
    this.drawNodes(nodes);
    this.drawLabels(nodes, this.layoutLabels(nodes, this.graphEdges(undefined)));
  }

  private drawEdge(edge: SwarmEdge, byName: Map<string, SwarmGraphNode>, topSeq: number): void {
    const from = byName.get(edge.from);
    const to = byName.get(edge.to);
    if (from === undefined || to === undefined || from.name === to.name) return;
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    const distance = Math.max(0.01, Math.sqrt(dx * dx + dy * dy));
    const ux = dx / distance;
    const uy = dy / distance;
    const startX = from.x + ux * (from.radius + 3);
    const startY = from.y + uy * (from.radius + 3);
    const endX = to.x - ux * (to.radius + 4);
    const endY = to.y - uy * (to.radius + 4);
    const controlX = (from.x + to.x) / 2 - uy * distance * 0.14;
    const controlY = (from.y + to.y) / 2 + ux * distance * 0.14;
    const freshness = Math.max(0, Math.min(1, 1 - Math.max(0, topSeq - edge.last) / 24));
    const opacity = (edge.from === 'you' || edge.to === 'you') ? 0.18 + 0.4 * freshness : 0.1 + 0.32 * freshness;
    const color = this.rgba(edge.from === 'you' || edge.to === 'you' ? this.accent() : this.ink(), opacity);
    const weight = 1 + Math.min(2.5, Math.log2(Math.max(1, edge.count)) * 0.8);
    this.context.beginPath();
    this.context.moveTo(startX, startY);
    this.context.quadraticCurveTo(controlX, controlY, endX, endY);
    this.context.strokeStyle = color;
    this.context.lineWidth = weight;
    this.context.lineCap = 'round';
    this.context.stroke();
    const vx = endX - controlX;
    const vy = endY - controlY;
    const vl = Math.max(0.01, Math.sqrt(vx * vx + vy * vy));
    const ax = vx / vl;
    const ay = vy / vl;
    const size = 4.5 + weight;
    const tipX = endX + ax * size * 0.35;
    const tipY = endY + ay * size * 0.35;
    this.context.beginPath();
    this.context.moveTo(tipX, tipY);
    this.context.lineTo(tipX - ax * size - ay * size * 0.55, tipY - ay * size + ax * size * 0.55);
    this.context.lineTo(tipX - ax * size + ay * size * 0.55, tipY - ay * size - ax * size * 0.55);
    this.context.closePath();
    this.context.fillStyle = color;
    this.context.fill();
  }

  private drawFlights(byName: Map<string, SwarmGraphNode>, index: number, replaying: boolean): void {
    const flights: SwarmGraphFlight[] = [];
    if (replaying) {
      const start = Math.max(0, index - 3);
      for (let postIndex = start; postIndex <= Math.min(index, this.snapshot.posts.length - 1); postIndex += 1) {
        const post = this.snapshot.posts[postIndex];
        if (post === undefined) continue;
        const time = (this.now - this.replayStart - postIndex * 260) / 900;
        if (time >= 0 && time <= 1) {
          for (const to of post.to) {
            const flight: SwarmGraphFlight = { from: post.agent, to: to, time: time };
            flights.push(flight);
          }
        }
      }
    } else if (this.motionEffects) {
      for (const post of this.snapshot.posts) {
        const at = this.arrived.get(post.seq);
        if (at === undefined) continue;
        const time = (this.now - at) / 900;
        if (time >= 0 && time <= 1) {
          for (const to of post.to) {
            const flight: SwarmGraphFlight = { from: post.agent, to: to, time: time };
            flights.push(flight);
          }
        }
      }
    }
    for (const flight of flights) {
      const from = byName.get(flight.from);
      const to = byName.get(flight.to);
      if (from === undefined || to === undefined || from.name === to.name) continue;
      const dx = to.x - from.x;
      const dy = to.y - from.y;
      const distance = Math.max(0.01, Math.sqrt(dx * dx + dy * dy));
      const ux = dx / distance;
      const uy = dy / distance;
      const sx = from.x + ux * (from.radius + 3);
      const sy = from.y + uy * (from.radius + 3);
      const ex = to.x - ux * (to.radius + 4);
      const ey = to.y - uy * (to.radius + 4);
      const cx = (from.x + to.x) / 2 - uy * distance * 0.14;
      const cy = (from.y + to.y) / 2 + ux * distance * 0.14;
      const t = 1 - Math.pow(1 - flight.time, 3);
      const u = 1 - t;
      const x = u * u * sx + 2 * u * t * cx + t * t * ex;
      const y = u * u * sy + 2 * u * t * cy + t * t * ey;
      const fade = flight.time > 0.85 ? (1 - flight.time) / 0.15 : 1;
      const color = flight.from === 'you' || flight.to === 'you' ? this.accent() : this.ink();
      this.circle(x, y, 7, this.rgba(color, 0.18 * fade));
      this.circle(x, y, 3.25, this.rgba(color, fade));
    }
  }

  private drawNodes(nodes: SwarmGraphNode[]): void {
    this.context.font = '12px sans-serif';
    this.context.textBaseline = 'middle';
    for (let index = 0; index < nodes.length; index += 1) {
      const node = nodes[index];
      if (node === undefined) continue;
      const member = node.member;
      const you = node.name === 'you';
      const coordinator = member?.isCoordinator() === true;
      const done = member?.done === true || (coordinator && this.snapshot.info.doneSeq !== undefined);
      const fill = you ? this.accent() : coordinator ? this.ink() : (this.dark ? '#2d2d33' : '#f1f1f4');
      const text = you ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground) : coordinator ? this.surfaceColor() : this.ink();
      this.circle(node.x, node.y, node.radius, fill);
      this.context.fillStyle = text;
      this.context.font = `bold ${Math.max(10, node.radius * 0.82)}px sans-serif`;
      this.context.textAlign = 'center';
      this.context.fillText(this.initial(node.name), node.x, node.y);
      if (member !== undefined && !done) {
        const color = this.memberState(member.state);
        const mx = node.x + node.radius * 0.7;
        const my = node.y + node.radius * 0.7;
        this.circle(mx, my, 5.75, this.surfaceColor());
        if (member.state === 'working' && this.motionEffects) {
          const phase = ((this.now + index * 340) % 1600) / 1600;
          const pulse = 0.5 - 0.5 * Math.cos(2 * Math.PI * phase);
          this.circle(mx, my, 4 + 3.5 * pulse, this.rgba(color, 0.22 * (1 - pulse)));
        }
        this.circle(mx, my, 3.75, color);
      } else if (done && member !== undefined) {
        const mx = node.x + node.radius * 0.7;
        const my = node.y + node.radius * 0.7;
        this.circle(mx, my, 7, this.surfaceColor());
        this.context.beginPath();
        this.context.moveTo(mx - 2.5, my + 0.2);
        this.context.lineTo(mx - 0.6, my + 2.1);
        this.context.lineTo(mx + 2.6, my - 1.7);
        this.context.strokeStyle = this.ink();
        this.context.lineWidth = 1.4;
        this.context.lineCap = 'round';
        this.context.lineJoin = 'round';
        this.context.stroke();
      }
    }
  }

  private layoutLabels(nodes: SwarmGraphNode[], edges: SwarmEdge[]): Map<string, SwarmGraphLabel> {
    const byName = new Map<string, SwarmGraphNode>();
    for (const node of nodes) byName.set(node.name, node);
    const line: SwarmGraphPoint[] = [];
    for (const edge of edges) {
      const from = byName.get(edge.from);
      const to = byName.get(edge.to);
      if (from === undefined || to === undefined || from.name === to.name) continue;
      const curve = this.curve(from, to);
      for (let sample = 0; sample <= 20; sample += 1) line.push(this.curveAt(curve, sample / 20));
    }
    const coordinator = nodes.find((node: SwarmGraphNode) => node.member?.isCoordinator() === true);
    const cx = coordinator?.x ?? this.context.width / 2;
    const cy = coordinator?.y ?? this.context.height / 2;
    const labels = new Map<string, SwarmGraphLabel>();
    const sorted = nodes.slice().sort((a: SwarmGraphNode, b: SwarmGraphNode) => a.name.localeCompare(b.name));
    for (const node of sorted) {
      const label = node.name === 'you' ? this.label('You', '你') : node.name;
      const width = Math.min(150, Math.max(8, label.length * 7.2));
      const height = 16;
      const awayX = node.x - cx;
      const awayY = node.y - cy;
      const length = Math.max(1, Math.sqrt(awayX * awayX + awayY * awayY));
      const bottomCandidate: SwarmGraphCandidate = {
        ux: 0, uy: 1, x: node.x - width / 2, y: node.y + node.radius + 5
      };
      const rightCandidate: SwarmGraphCandidate = {
        ux: 1, uy: 0, x: node.x + node.radius + 7, y: node.y - height / 2
      };
      const leftCandidate: SwarmGraphCandidate = {
        ux: -1, uy: 0, x: node.x - node.radius - 7 - width, y: node.y - height / 2
      };
      const topCandidate: SwarmGraphCandidate = {
        ux: 0, uy: -1, x: node.x - width / 2, y: node.y - node.radius - 4 - height
      };
      const candidates: SwarmGraphCandidate[] = [bottomCandidate, rightCandidate, leftCandidate, topCandidate];
      let bestCost = Number.MAX_VALUE;
      let best = new SwarmGraphLabel();
      for (const candidate of candidates) {
        const right = candidate.x + width;
        const bottom = candidate.y + height;
        let cost = 3 * (1 - (awayX * candidate.ux + awayY * candidate.uy) / length);
        if (candidate.x < 6 || candidate.y < 4 || right > this.context.width - 6 || bottom > this.context.height - 4) cost += 1000;
        let crossed = false;
        for (const point of line) {
          if (point.x >= candidate.x - 3 && point.x <= right + 3 && point.y >= candidate.y - 1 && point.y <= bottom + 1) {
            cost += 4;
            crossed = true;
          }
        }
        for (const other of nodes) {
          if (other.name === node.name) continue;
          const dx = Math.max(candidate.x - other.x, 0, other.x - right);
          const dy = Math.max(candidate.y - other.y, 0, other.y - bottom);
          if (Math.sqrt(dx * dx + dy * dy) < other.radius + 4) cost += 200;
          const placed = labels.get(other.name);
          if (placed !== undefined && candidate.x - 4 < placed.x + placed.width && right + 4 > placed.x &&
            candidate.y < placed.y + placed.height && bottom > placed.y) cost += 100;
        }
        if (cost < bestCost) {
          bestCost = cost;
          best.x = candidate.x;
          best.y = candidate.y;
          best.width = width;
          best.height = height;
          best.crossed = crossed;
        }
      }
      labels.set(node.name, best);
    }
    return labels;
  }

  private drawLabels(nodes: SwarmGraphNode[], labels: Map<string, SwarmGraphLabel>): void {
    const byName = new Map<string, SwarmGraphNode>();
    for (const node of nodes) byName.set(node.name, node);
    for (const entry of labels.entries()) {
      const name = entry[0];
      const box = entry[1];
      const node = byName.get(name);
      if (node === undefined) continue;
      if (box.crossed) {
        this.context.fillStyle = this.rgba(this.surfaceColor(), 0.9);
        this.context.fillRect(box.x - 3, box.y - 1, box.width + 6, box.height + 2);
      }
      this.context.font = '12px sans-serif';
      this.context.textAlign = 'left';
      this.context.textBaseline = 'top';
      this.context.fillStyle = node.member?.state === 'stopped' ? this.secondary() : this.rgba(this.ink(), 0.85);
      const label = name === 'you' ? this.label('You', '你') : name;
      this.context.fillText(label, box.x, box.y, 150);
    }
  }

  private curve(from: SwarmGraphNode, to: SwarmGraphNode): SwarmGraphCurve {
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    const distance = Math.max(0.01, Math.sqrt(dx * dx + dy * dy));
    const ux = dx / distance;
    const uy = dy / distance;
    return {
      sx: from.x + ux * (from.radius + 3), sy: from.y + uy * (from.radius + 3),
      ex: to.x - ux * (to.radius + 4), ey: to.y - uy * (to.radius + 4),
      cx: (from.x + to.x) / 2 - uy * distance * 0.14,
      cy: (from.y + to.y) / 2 + ux * distance * 0.14
    };
  }

  private curveAt(curve: SwarmGraphCurve, t: number): SwarmGraphPoint {
    const u = 1 - t;
    return { x: u * u * curve.sx + 2 * u * t * curve.cx + t * t * curve.ex,
      y: u * u * curve.sy + 2 * u * t * curve.cy + t * t * curve.ey };
  }

  private touch(event: TouchEvent): void {
    if (event.type !== TouchType.Up) return;
    const finger = event.touches[0];
    if (finger === undefined) return;
    const scaleX = this.canvasWidth > 0 ? this.context.width / this.canvasWidth : 1;
    const scaleY = this.canvasHeight > 0 ? this.context.height / this.canvasHeight : 1;
    const x = finger.x * scaleX;
    const y = finger.y * scaleY;
    for (const node of this.graphNodes()) {
      const dx = node.x - x;
      const dy = node.y - y;
      if (dx * dx + dy * dy > Math.pow(node.radius + 10, 2)) continue;
      if (node.member !== undefined && !node.member.isKilled() && node.member.pane.length > 0) this.onOpenPane?.(node.member.pane);
      return;
    }
  }

  private memberState(state: string): string {
    if (state === 'blocked') return this.dark ? '#cba887' : '#ae7d53';
    if (state === 'working') return this.dark ? '#7ba791' : '#5b8a74';
    if (state === 'starting') return this.dark ? '#9e94c2' : '#786ba3';
    if (state === 'stopped' || state === 'killed') return this.dark ? '#3f3f46' : '#85858d';
    return this.dark ? '#8b8b94' : '#85858d';
  }

  private initial(name: string): string {
    const clean = name.trim();
    return clean.length === 0 ? '?' : clean.substring(0, 1).toUpperCase();
  }

  private circle(x: number, y: number, radius: number, color: string): void {
    this.context.beginPath();
    this.context.arc(x, y, radius, 0, Math.PI * 2);
    this.context.fillStyle = color;
    this.context.fill();
  }

  private rgba(hex: string, alpha: number): string {
    const value = hex.startsWith('#') ? hex.substring(1) : hex;
    if (value.length !== 6) return hex;
    const red = parseInt(value.substring(0, 2), 16);
    const green = parseInt(value.substring(2, 4), 16);
    const blue = parseInt(value.substring(4, 6), 16);
    return `rgba(${red}, ${green}, ${blue}, ${Math.max(0, Math.min(1, alpha))})`;
  }
}
