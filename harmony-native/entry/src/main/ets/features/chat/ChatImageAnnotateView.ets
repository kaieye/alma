import { image } from '@kit.ImageKit';
import { resourceText } from '../../design/SafeText';
import {
  ImageAnnotation,
  ImageAnnotationGeometry,
  ImageAnnotationMark,
  ImageAnnotationPoint,
  ImageAnnotationRegion,
  ImageAnnotationResult,
  ImageAnnotationTool
} from '../../core/chat/ImageAnnotation';
import { Haptics } from '../../platform/Haptics';
import { IconButton } from '../../design/Controls';
import { Tokens } from '../../design/Tokens';

/** Port of the iOS/Android annotate-and-edit page. Marks use normalized image coordinates. */
@Component
export struct ChatImageAnnotateView {
  @Prop picture: image.PixelMap | undefined = undefined;
  @Prop imageBytes: Uint8Array = new Uint8Array(0);
  @Prop imageWidth: number = 0;
  @Prop imageHeight: number = 0;
  onCancel: (() => void) | undefined = undefined;
  onApply: ((result: ImageAnnotationResult) => Promise<void>) | undefined = undefined;

  @State private regions: ImageAnnotationRegion[] = [];
  @State private undone: ImageAnnotationRegion[] = [];
  @State private draft: ImageAnnotationGeometry | undefined = undefined;
  @State private tool: ImageAnnotationTool = ImageAnnotationTool.Brush;
  @State private colorHex: string = ImageAnnotation.colors[0];
  @State private note: string = '';
  @State private editingId: string = '';
  @State private editingNote: boolean = false;
  @State private fieldText: string = '';
  @State private applying: boolean = false;
  @State private failure: string = '';
  @State private stageWidth: number = 0;
  @State private stageHeight: number = 0;
  @State private zoom: number = 1;
  @State private panX: number = 0;
  @State private panY: number = 0;

  private readonly canvasSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly canvasContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private canvasReady: boolean = false;
  private drawing: boolean = false;
  private panning: boolean = false;
  private pinching: boolean = false;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private startPoint: ImageAnnotationPoint = new ImageAnnotationPoint(0, 0);
  private lastPoint: ImageAnnotationPoint = new ImageAnnotationPoint(0, 0);
  private pinchStartZoom: number = 1;
  private pinchStartPanX: number = 0;
  private pinchStartPanY: number = 0;
  private pinchStartCenterX: number = 0;
  private pinchStartCenterY: number = 0;

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private fitWidth(): number {
    if (this.stageWidth <= 0 || this.stageHeight <= 0 || this.imageWidth <= 0 || this.imageHeight <= 0) return 0;
    return Math.min(this.stageWidth, this.stageHeight * this.imageWidth / this.imageHeight);
  }

  private fitHeight(): number {
    if (this.stageWidth <= 0 || this.stageHeight <= 0 || this.imageWidth <= 0 || this.imageHeight <= 0) return 0;
    return Math.min(this.stageHeight, this.stageWidth * this.imageHeight / this.imageWidth);
  }

  private changed(): void {
    this.regions = this.regions.slice();
    this.undone = this.undone.slice();
    this.paint();
  }

  private paint(): void {
    if (!this.canvasReady || this.canvasContext.width <= 0 || this.canvasContext.height <= 0) return;
    const width = this.canvasContext.width;
    const height = this.canvasContext.height;
    this.canvasContext.clearRect(0, 0, width, height);
    for (const region of this.regions) this.paintRegion(region, width, height);
    if (this.draft !== undefined) {
      this.paintRegion(new ImageAnnotationRegion(this.regions.length + 1, this.draft, this.colorHex), width, height);
    }
  }

  private paintRegion(region: ImageAnnotationRegion, width: number, height: number): void {
    const context = this.canvasContext;
    const points = region.geometry.points;
    if (points.length === 0) return;
    const lineWidth = Math.max(2, Math.round(Math.min(width, height) * 0.006));
    const radius = Math.max(10, Math.round(Math.min(width, height) * 0.022));
    context.lineWidth = lineWidth;
    context.lineCap = 'round';
    context.lineJoin = 'round';
    context.strokeStyle = region.colorHex;
    context.fillStyle = region.colorHex;
    context.beginPath();
    if (region.geometry.tool === ImageAnnotationTool.Rect || region.geometry.tool === ImageAnnotationTool.Ellipse) {
      const a = points[0];
      const b = points[points.length - 1];
      const x = Math.min(a.x, b.x) * width;
      const y = Math.min(a.y, b.y) * height;
      const w = Math.abs(b.x - a.x) * width;
      const h = Math.abs(b.y - a.y) * height;
      if (region.geometry.tool === ImageAnnotationTool.Rect) context.rect(x, y, w, h);
      else context.ellipse(x + w / 2, y + h / 2, Math.max(w / 2, 0.5), Math.max(h / 2, 0.5), 0, 0, Math.PI * 2);
    } else {
      context.moveTo(points[0].x * width, points[0].y * height);
      for (let index = 1; index < points.length; index += 1) {
        context.lineTo(points[index].x * width, points[index].y * height);
      }
    }
    context.stroke();
    if (region.geometry.tool === ImageAnnotationTool.Arrow && points.length >= 2) {
      const a = points[0];
      const b = points[points.length - 1];
      const ax = a.x * width;
      const ay = a.y * height;
      const bx = b.x * width;
      const by = b.y * height;
      const angle = Math.atan2(by - ay, bx - ax);
      const head = Math.max(lineWidth * 3.5, 10);
      context.beginPath();
      context.moveTo(bx, by);
      context.lineTo(bx - head * Math.cos(angle - Math.PI / 6), by - head * Math.sin(angle - Math.PI / 6));
      context.lineTo(bx - head * Math.cos(angle + Math.PI / 6), by - head * Math.sin(angle + Math.PI / 6));
      context.closePath();
      context.fill();
    }
    const center = ImageAnnotation.badgeCenter(region.geometry, width, height);
    context.beginPath();
    context.arc(center.x, center.y, radius, 0, Math.PI * 2);
    context.fillStyle = region.colorHex;
    context.fill();
    context.lineWidth = Math.max(2, radius * 0.12);
    context.strokeStyle = 'rgba(0,0,0,0.35)';
    context.stroke();
    context.font = `bold ${radius * 1.25}px sans-serif`;
    context.textAlign = 'center';
    context.textBaseline = 'middle';
    context.fillStyle = this.isLight(region.colorHex) ? '#121212' : '#ffffff';
    context.fillText(`${region.index}`, center.x, center.y + radius * 0.05);
  }

  private isLight(hex: string): boolean {
    const value = hex.startsWith('#') ? hex.substring(1) : hex;
    if (value.length !== 6) return false;
    const red = parseInt(value.substring(0, 2), 16) / 255;
    const green = parseInt(value.substring(2, 4), 16) / 255;
    const blue = parseInt(value.substring(4, 6), 16) / 255;
    return 0.299 * red + 0.587 * green + 0.114 * blue > 0.63;
  }

  private normalized(x: number, y: number): ImageAnnotationPoint {
    const width = Math.max(1, this.fitWidth());
    const height = Math.max(1, this.fitHeight());
    return new ImageAnnotationPoint(Math.min(1, Math.max(0, x / width)), Math.min(1, Math.max(0, y / height)));
  }

  private touchStart(event: GestureEvent): void {
    const finger = event.fingerList[0];
    if (finger === undefined || this.editingId.length > 0 || this.editingNote) return;
    this.dragStartX = finger.localX;
    this.dragStartY = finger.localY;
    this.pinchStartPanX = this.panX;
    this.pinchStartPanY = this.panY;
    this.startPoint = this.normalized(finger.localX, finger.localY);
    this.lastPoint = this.startPoint;
    this.drawing = this.zoom <= 1.01;
    this.panning = !this.drawing;
    if (this.drawing) {
      this.draft = new ImageAnnotationGeometry(this.tool, [this.startPoint]);
      this.changed();
    }
  }

  private touchUpdate(event: GestureEvent): void {
    const finger = event.fingerList[0];
    if (finger === undefined) return;
    if (this.panning) {
      this.panX = this.pinchStartPanX + finger.localX - this.dragStartX;
      this.panY = this.pinchStartPanY + finger.localY - this.dragStartY;
      return;
    }
    if (!this.drawing || this.draft === undefined) return;
    const point = this.normalized(finger.localX, finger.localY);
    if (this.tool === ImageAnnotationTool.Brush) {
      const dx = (point.x - this.lastPoint.x) * this.fitWidth();
      const dy = (point.y - this.lastPoint.y) * this.fitHeight();
      if (Math.sqrt(dx * dx + dy * dy) < 2) return;
      this.draft.points.push(point);
    } else {
      this.draft.points = [this.startPoint, point];
    }
    this.lastPoint = point;
    this.changed();
  }

  private touchEnd(event: GestureEvent): void {
    if (this.panning) {
      this.panning = false;
      this.panX = this.clampPan(this.panX, this.fitWidth(), this.stageWidth);
      this.panY = this.clampPan(this.panY, this.fitHeight(), this.stageHeight);
      return;
    }
    if (!this.drawing || this.draft === undefined) return;
    this.drawing = false;
    const geometry = this.draft;
    this.draft = undefined;
    const bounds = geometry.bounds();
    const tiny = geometry.tool === ImageAnnotationTool.Brush
      ? geometry.points.length < 2 || (bounds.width < 0.01 && bounds.height < 0.01)
      : bounds.width < 0.01 && bounds.height < 0.01;
    if (tiny) {
      const region = this.hitRegion(this.lastPoint);
      if (region !== undefined) this.beginEditing(region.id);
      this.changed();
      return;
    }
    this.regions.push(new ImageAnnotationRegion(this.regions.length + 1, geometry, this.colorHex));
    this.undone = [];
    Haptics.light();
    this.changed();
    this.beginEditing(this.regions[this.regions.length - 1].id);
  }

  private clampPan(value: number, fitted: number, viewport: number): number {
    const overhang = Math.max(0, (fitted * this.zoom - viewport) / 2);
    return Math.min(overhang, Math.max(-overhang, value));
  }

  private beginPinch(event: GestureEvent): void {
    this.drawing = false;
    this.panning = false;
    this.pinching = true;
    this.draft = undefined;
    this.pinchStartZoom = this.zoom;
    this.pinchStartPanX = this.panX;
    this.pinchStartPanY = this.panY;
    const first = event.fingerList[0];
    const second = event.fingerList[1];
    if (first !== undefined && second !== undefined) {
      this.pinchStartCenterX = (first.localX + second.localX) / 2;
      this.pinchStartCenterY = (first.localY + second.localY) / 2;
    }
    this.changed();
  }

  private updatePinch(event: GestureEvent): void {
    if (!this.pinching || !Number.isFinite(event.scale)) return;
    const nextZoom = Math.max(0.8, Math.min(9.6, this.pinchStartZoom * event.scale));
    const first = event.fingerList[0];
    const second = event.fingerList[1];
    if (first !== undefined && second !== undefined) {
      const centerX = (first.localX + second.localX) / 2;
      const centerY = (first.localY + second.localY) / 2;
      const width = Math.max(1, this.fitWidth());
      const height = Math.max(1, this.fitHeight());
      const imageX = (this.pinchStartCenterX - width / 2 - this.pinchStartPanX) / (width * this.pinchStartZoom);
      const imageY = (this.pinchStartCenterY - height / 2 - this.pinchStartPanY) / (height * this.pinchStartZoom);
      this.panX = centerX - width / 2 - imageX * width * nextZoom;
      this.panY = centerY - height / 2 - imageY * height * nextZoom;
    }
    this.zoom = nextZoom;
  }

  private endPinch(): void {
    this.pinching = false;
    this.zoom = Math.max(1, Math.min(8, this.zoom));
    this.panX = this.clampPan(this.panX, this.fitWidth(), this.stageWidth);
    this.panY = this.clampPan(this.panY, this.fitHeight(), this.stageHeight);
  }

  private hitRegion(point: ImageAnnotationPoint): ImageAnnotationRegion | undefined {
    for (let index = this.regions.length - 1; index >= 0; index -= 1) {
      const region = this.regions[index];
      if (region.geometry.bounds().contains(point, 0.02)) return region;
    }
    return undefined;
  }

  private beginEditing(id: string): void {
    this.commitField();
    const region = this.regions.find((item: ImageAnnotationRegion) => item.id === id);
    if (region === undefined) return;
    this.editingId = id;
    this.editingNote = false;
    this.fieldText = region.label;
  }

  private commitField(): void {
    const text = this.fieldText.trim();
    if (this.editingNote) this.note = text;
    else if (this.editingId.length > 0) {
      const region = this.regions.find((item: ImageAnnotationRegion) => item.id === this.editingId);
      if (region !== undefined) region.label = text;
    }
    this.editingId = '';
    this.editingNote = false;
    this.changed();
  }

  private editNote(): void {
    this.commitField();
    this.editingId = '';
    this.editingNote = true;
    this.fieldText = this.note;
  }

  private removeEditingRegion(): void {
    if (this.editingId.length === 0) return;
    this.regions = this.regions.filter((region: ImageAnnotationRegion) => region.id !== this.editingId);
    for (let index = 0; index < this.regions.length; index += 1) this.regions[index].index = index + 1;
    this.editingId = '';
    this.editingNote = false;
    Haptics.light();
    this.changed();
  }

  private undo(): void {
    if (this.regions.length === 0) return;
    const last = this.regions.pop();
    if (last === undefined) return;
    this.undone.push(last);
    if (this.editingId === last.id) {
      this.editingId = '';
      this.fieldText = '';
    }
    Haptics.selection();
    this.changed();
  }

  private redo(): void {
    const next = this.undone.pop();
    if (next === undefined) return;
    next.index = this.regions.length + 1;
    this.regions.push(next);
    Haptics.selection();
    this.changed();
  }

  private canApply(): boolean {
    return !this.applying && (this.regions.some((region: ImageAnnotationRegion) => region.label.trim().length > 0) || this.note.trim().length > 0);
  }

  private async apply(): Promise<void> {
    if (!this.canApply() || this.onApply === undefined) return;
    if (this.editingId.length > 0 || this.editingNote) this.commitField();
    this.applying = true;
    this.failure = '';
    Haptics.medium();
    const snapshot = this.regions.map((region: ImageAnnotationRegion) =>
      new ImageAnnotationRegion(region.index, new ImageAnnotationGeometry(region.geometry.tool,
        region.geometry.points.map((point: ImageAnnotationPoint) => new ImageAnnotationPoint(point.x, point.y))),
      region.colorHex, region.label));
    const marks: ImageAnnotationMark[] = snapshot
      .filter((region: ImageAnnotationRegion) => region.label.trim().length > 0)
      .map((region: ImageAnnotationRegion) => new ImageAnnotationMark(region.index, region.colorHex, region.label.trim()));
    const note = this.note.trim();
    try {
      const flattened = await ImageAnnotation.flatten(this.imageBytes, snapshot);
      if (flattened === undefined) {
        throw new Error(this.label($r('app.string.chat_annotate_render_failed'), 'The image could not be rendered.'));
      }
      await this.onApply(new ImageAnnotationResult(flattened.data, flattened.mediaType, marks, note));
    } catch (e) {
      const failure = e as Error;
      this.failure = failure.message || this.label($r('app.string.chat_annotate_apply_failed'), 'Could not apply the image edit.');
      this.applying = false;
      Haptics.medium();
    }
  }

  private cancel(): void {
    Haptics.selection();
    this.onCancel?.();
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        IconButton({ icon: $r('sys.symbol.xmark'), immersive: true, label: this.label($r('app.string.chat_annotate_cancel'), 'Cancel'), dark: true,
          onTap: () => { this.cancel(); } })
        Blank()
        IconButton({ icon: $r('sys.symbol.arrow_left'), immersive: true, label: this.label($r('app.string.chat_annotate_undo'), 'Undo'), dark: true,
          interactive: this.regions.length > 0, onTap: () => { this.undo(); } })
        IconButton({ icon: $r('sys.symbol.arrow_right'), immersive: true, label: this.label($r('app.string.chat_annotate_redo'), 'Redo'), dark: true,
          interactive: this.undone.length > 0, onTap: () => { this.redo(); } })
        Button(this.label(this.applying ? $r('app.string.chat_annotate_sending') : $r('app.string.chat_annotate_apply'),
          this.applying ? 'Sending' : 'Apply'))
          .height(38).borderRadius(19).fontSize(Tokens.textCaption)
          .fontColor('#ffffff').backgroundColor('#2878e8')
          .enabled(this.canApply()).onClick(() => { this.apply(); })
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceXs })

      Stack({ alignContent: Alignment.Center }) {
        if (this.picture !== undefined && this.fitWidth() > 0 && this.fitHeight() > 0) {
          Stack() {
            Image(this.picture).width('100%').height('100%').objectFit(ImageFit.Fill)
            Canvas(this.canvasContext)
              .width('100%').height('100%')
              .onReady(() => { this.canvasReady = true; this.paint(); })
              .onAreaChange((_before: Area, _after: Area) => { this.paint(); })
              .accessibilityText(this.label($r('app.string.chat_annotate_area'), 'Image annotation drawing area'))
          }
          .width(this.fitWidth()).height(this.fitHeight())
          .scale({ x: this.zoom, y: this.zoom, centerX: 0, centerY: 0 })
          .translate({ x: this.panX, y: this.panY })
          .gesture(GestureGroup(GestureMode.Exclusive,
            PinchGesture({ fingers: 2 })
              .onActionStart((event: GestureEvent) => { this.beginPinch(event); })
              .onActionUpdate((event: GestureEvent) => { this.updatePinch(event); })
              .onActionEnd(() => { this.endPinch(); })
              .onActionCancel(() => { this.endPinch(); }),
            PanGesture({ fingers: 1, distance: 1 })
              .onActionStart((event: GestureEvent) => { this.touchStart(event); })
              .onActionUpdate((event: GestureEvent) => { this.touchUpdate(event); })
              .onActionEnd((event: GestureEvent) => { this.touchEnd(event); })
              .onActionCancel(() => { this.drawing = false; this.panning = false; this.draft = undefined; this.changed(); })
          ))
        }
      }
      .width('100%').layoutWeight(1).clip(true)
      .onAreaChange((_before: Area, after: Area) => {
        this.stageWidth = Number(after.width);
        this.stageHeight = Number(after.height);
      })

      if (this.regions.length > 0) {
        Scroll() {
          Row({ space: Tokens.spaceXs }) {
            ForEach(this.regions, (region: ImageAnnotationRegion) => {
              Button(`${region.index}  ${region.label.length > 0 ? region.label : this.label($r('app.string.chat_annotate_add_note'), 'Add a note')}`)
                .height(30).borderRadius(15).fontSize(Tokens.textCaption)
                .fontColor('#ffffff').backgroundColor('#c82c2c32')
                .onClick(() => { this.beginEditing(region.id); })
            }, (region: ImageAnnotationRegion) => region.id)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }

      if (this.failure.length > 0) {
        Text(this.failure).fontSize(Tokens.textCaption).fontColor('#ff8b8b').maxLines(2)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }

      if (this.editingId.length > 0 || this.editingNote) {
        Row({ space: Tokens.spaceXs }) {
          TextArea({ text: this.fieldText,
            placeholder: this.editingNote
              ? this.label($r('app.string.chat_annotate_overall_placeholder'), 'Overall note: style, lighting, keep unchanged…')
              : this.label($r('app.string.chat_annotate_mark_placeholder'), 'What to change here?') })
            .fontSize(Tokens.textBody).fontColor('#ffffff').backgroundColor('#222228')
            .layoutWeight(1).onChange((value: string) => { this.fieldText = value; })
          if (this.editingId.length > 0) {
            IconButton({ icon: $r('sys.symbol.trash'), label: this.label($r('app.string.chat_annotate_remove_mark'), 'Remove this mark'), dark: true,
              onTap: () => { this.removeEditingRegion(); } })
          }
          IconButton({ icon: $r('sys.symbol.checkmark'), label: this.label($r('app.string.chat_annotate_done'), 'Done'), dark: true,
            onTap: () => { this.commitField(); } })
        }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      } else {
        Scroll() {
          Row({ space: Tokens.spaceXs }) {
            ForEach(ImageAnnotation.colors, (hex: string) => {
              Stack({ alignContent: Alignment.Center }) {
                if (this.colorHex === hex) Circle().width(30).height(30).fill(Color.Transparent)
                  .border({ width: 2, color: '#ffffff' })
                Circle().width(22).height(22).fill(hex).stroke('#55000000').strokeWidth(1)
              }
              .width(34).height(34).onClick(() => { this.colorHex = hex; Haptics.selection(); })
            }, (hex: string) => hex)
          }.justifyContent(FlexAlign.Center).width('100%')
        }.width('100%').height(38).scrollBar(BarState.Off)

        Row({ space: Tokens.spaceXs }) {
          this.toolButton(ImageAnnotationTool.Rect, $r('app.string.chat_annotate_box'), 'Box', '▱')
          this.toolButton(ImageAnnotationTool.Ellipse, $r('app.string.chat_annotate_circle'), 'Circle', '○')
          this.toolButton(ImageAnnotationTool.Arrow, $r('app.string.chat_annotate_arrow'), 'Arrow', '↗')
          this.toolButton(ImageAnnotationTool.Brush, $r('app.string.chat_annotate_draw'), 'Draw', '✎')
          Blank().width(1).height(24).backgroundColor('#44ffffff')
          Button(this.label(this.note.length > 0 ? $r('app.string.chat_annotate_edit_note') : $r('app.string.chat_annotate_note'),
            this.note.length > 0 ? 'Edit note' : 'Note'))
            .height(42).borderRadius(14).fontSize(Tokens.textCaption)
            .fontColor(this.note.length > 0 ? '#73a9ff' : '#ffffff').backgroundColor('#24242b')
            .onClick(() => { this.editNote(); })
        }
        .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceXs, bottom: Tokens.spaceSm })
      }
    }
    .width('100%').height('100%').backgroundColor('#000000')
  }

  @Builder
  private toolButton(tool: ImageAnnotationTool, resource: Resource, fallback: string, symbol: string) {
    Button() {
      Column({ space: 2 }) {
        Text(symbol).fontSize(16).fontColor(this.tool === tool ? '#ffffff' : '#9a9aa1')
        Text(this.label(resource, fallback)).fontSize(Tokens.textCaption).fontColor(this.tool === tool ? '#ffffff' : '#99999f')
      }.justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    }
    .height(46).layoutWeight(1).borderRadius(12)
    .backgroundColor(this.tool === tool ? '#34343b' : '#1f1f24')
    .onClick(() => { this.tool = tool; Haptics.selection(); })
  }
}
