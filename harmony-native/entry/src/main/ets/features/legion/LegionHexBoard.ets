import { LegionMember, LegionRegion } from '../../core/legion/LegionModels';
import { Palette } from '../../design/Tokens';

@Component
export struct LegionHexBoard {
  @Prop @Watch('onBoardChanged') regions: LegionRegion[] = [];
  @Prop @Watch('onBoardChanged') members: LegionMember[] = [];
  dark: boolean = false;

  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;

  build() {
    Canvas(this.context)
      .width('100%')
      .height(172)
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
  }

  private onBoardChanged(): void {
    if (this.ready) { this.draw(); }
  }

  private draw(): void {
    const context = this.context;
    const regions = this.regions;
    const cells = regions.flatMap((region: LegionRegion) => region.cells);
    const width = context.width;
    const height = context.height;
    context.clearRect(0, 0, width, height);
    if (cells.length === 0 || width <= 0 || height <= 0) { return; }

    let minX = Number.MAX_VALUE;
    let maxX = -Number.MAX_VALUE;
    let minY = Number.MAX_VALUE;
    let maxY = -Number.MAX_VALUE;
    cells.forEach((cell) => {
      const x = Math.sqrt(3) * (cell.q + cell.r / 2);
      const y = 1.5 * cell.r;
      minX = Math.min(minX, x - Math.sqrt(3) / 2);
      maxX = Math.max(maxX, x + Math.sqrt(3) / 2);
      minY = Math.min(minY, y - 1);
      maxY = Math.max(maxY, y + 1);
    });
    const spanX = Math.max(maxX - minX, 1);
    const spanY = Math.max(maxY - minY, 1);
    const unit = Math.min(width / spanX, height / spanY, 26);
    const ox = (width - spanX * unit) / 2 - minX * unit;
    const oy = (height - spanY * unit) / 2 - minY * unit;
    const ink = this.dark ? Palette.foregroundDark : Palette.foreground;
    const accent = this.dark ? Palette.primaryDark : Palette.primary;

    for (const region of regions) {
      const ownerIndex = this.members.findIndex((member: LegionMember) => member.callsign === region.owner);
      const shadeSteps: number[] = [0.62, 0.36, 0.5, 0.24, 0.44, 0.3];
      const alpha = ownerIndex < 0 ? 0.3 : shadeSteps[ownerIndex % shadeSteps.length];
      const owner = this.rgba(ink, alpha);
      const filled = region.state === 'taken' ? region.cells.length : Math.round(region.progress * region.cells.length);
      for (let index = 0; index < region.cells.length; index++) {
        const cell = region.cells[index];
        const centerX = Math.sqrt(3) * (cell.q + cell.r / 2) * unit + ox;
        const centerY = 1.5 * cell.r * unit + oy;
        const radius = unit * 0.9;
        this.hex(centerX, centerY, radius);
        if (!region.scouted) {
          context.fillStyle = this.rgba(ink, 0.05);
          context.fill();
          this.hatch(centerX, centerY, radius, ink);
        } else if (region.state === 'taken') {
          context.fillStyle = owner;
          context.fill();
        } else if (region.state === 'active' || region.state === 'conflict') {
          context.fillStyle = this.rgba(ink, index < filled ? alpha * 0.55 : alpha * 0.18);
          context.fill();
          this.hex(centerX, centerY, radius);
          context.strokeStyle = region.state === 'conflict' ? accent : this.rgba(ink, 0.6);
          context.lineWidth = region.state === 'conflict' ? 1.3 : 1.2;
          context.setLineDash(region.state === 'active' ? [2.5, 2] : []);
          context.stroke();
          context.setLineDash([]);
        } else {
          if (index < filled) {
            context.fillStyle = owner;
            context.fill();
          } else {
            context.fillStyle = this.rgba(ink, 0.05);
            context.fill();
          }
          this.hex(centerX, centerY, radius);
          context.strokeStyle = this.rgba(ink, 0.22);
          context.lineWidth = 0.8;
          context.stroke();
        }
      }
    }
  }

  private hex(centerX: number, centerY: number, radius: number): void {
    this.context.beginPath();
    for (let index = 0; index < 6; index++) {
      const angle = (index * 60 - 30) * Math.PI / 180;
      const x = centerX + radius * Math.cos(angle);
      const y = centerY + radius * Math.sin(angle);
      if (index === 0) { this.context.moveTo(x, y); }
      else { this.context.lineTo(x, y); }
    }
    this.context.closePath();
  }

  private hatch(centerX: number, centerY: number, radius: number, ink: string): void {
    const context = this.context;
    this.hex(centerX, centerY, radius);
    context.save();
    context.clip();
    context.strokeStyle = this.rgba(ink, 0.22);
    context.lineWidth = 0.5;
    for (let offset = -radius * 2; offset < radius * 2; offset += 3.5) {
      context.beginPath();
      context.moveTo(centerX - radius + offset, centerY + radius);
      context.lineTo(centerX + radius + offset, centerY - radius);
      context.stroke();
    }
    context.restore();
  }

  private rgba(color: string, alpha: number): string {
    const hex = color.startsWith('#') ? color.substring(1) : color;
    if (hex.length !== 6) { return `rgba(128,128,128,${alpha})`; }
    const red = parseInt(hex.substring(0, 2), 16);
    const green = parseInt(hex.substring(2, 4), 16);
    const blue = parseInt(hex.substring(4, 6), 16);
    return `rgba(${red},${green},${blue},${alpha})`;
  }
}
