import { image } from '@kit.ImageKit';

/** The drawing tools and wire format shared by the iOS and Android annotators. */
export enum ImageAnnotationTool {
  Rect = 'rect',
  Ellipse = 'ellipse',
  Arrow = 'arrow',
  Brush = 'brush'
}

export class ImageAnnotationPoint {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

export class ImageAnnotationBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(left: number, top: number, right: number, bottom: number) {
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }

  get width(): number { return this.right - this.left; }
  get height(): number { return this.bottom - this.top; }

  contains(point: ImageAnnotationPoint, padding: number = 0): boolean {
    return point.x >= this.left - padding && point.x <= this.right + padding &&
      point.y >= this.top - padding && point.y <= this.bottom + padding;
  }
}

/** A region stores normalized image coordinates, so zooming never changes its position. */
export class ImageAnnotationGeometry {
  tool: ImageAnnotationTool;
  points: ImageAnnotationPoint[];

  constructor(tool: ImageAnnotationTool, points: ImageAnnotationPoint[]) {
    this.tool = tool;
    this.points = points;
  }

  bounds(): ImageAnnotationBounds {
    if (this.points.length === 0) return new ImageAnnotationBounds(0, 0, 0, 0);
    let left = this.points[0].x;
    let right = left;
    let top = this.points[0].y;
    let bottom = top;
    for (let index = 1; index < this.points.length; index += 1) {
      const point = this.points[index];
      left = Math.min(left, point.x);
      right = Math.max(right, point.x);
      top = Math.min(top, point.y);
      bottom = Math.max(bottom, point.y);
    }
    return new ImageAnnotationBounds(left, top, right, bottom);
  }

  badgeAnchor(): ImageAnnotationPoint {
    if (this.points.length === 0) return new ImageAnnotationPoint(0, 0);
    if (this.tool === ImageAnnotationTool.Arrow || this.tool === ImageAnnotationTool.Brush) {
      return this.points[0];
    }
    const bounds = this.bounds();
    return new ImageAnnotationPoint(bounds.left, bounds.top);
  }
}

export class ImageAnnotationRegion {
  id: string;
  index: number;
  geometry: ImageAnnotationGeometry;
  colorHex: string;
  label: string;

  constructor(index: number, geometry: ImageAnnotationGeometry, colorHex: string, label: string = '', id: string = '') {
    this.id = id.length > 0 ? id : `${Date.now()}-${Math.random()}`;
    this.index = index;
    this.geometry = geometry;
    this.colorHex = colorHex;
    this.label = label;
  }
}

export class ImageAnnotationMark {
  index: number;
  colorHex: string;
  label: string;

  constructor(index: number, colorHex: string, label: string) {
    this.index = index;
    this.colorHex = colorHex;
    this.label = label;
  }
}

export class ImageAnnotationResult {
  data: Uint8Array;
  mediaType: string;
  marks: ImageAnnotationMark[];
  note: string;

  constructor(data: Uint8Array, mediaType: string, marks: ImageAnnotationMark[], note: string) {
    this.data = data;
    this.mediaType = mediaType;
    this.marks = marks;
    this.note = note;
  }

  filename(): string {
    return this.mediaType === 'image/png' ? 'annotated-edit.png' : 'annotated-edit.jpg';
  }
}

export class ImageAnnotationFlattened {
  data: Uint8Array;
  mediaType: string;

  constructor(data: Uint8Array, mediaType: string) {
    this.data = data;
    this.mediaType = mediaType;
  }
}

/** A workspace annotation awaiting the mounted chat's normal send path. */
export class ImageEditHandoff {
  id: string;
  threadId: string;
  result: ImageAnnotationResult;
  private resolveHandler: (() => void) | undefined;
  private rejectHandler: ((error: Error) => void) | undefined;
  private finished: boolean = false;

  constructor(threadId: string, result: ImageAnnotationResult,
    resolveHandler: () => void, rejectHandler: (error: Error) => void) {
    this.id = `${Date.now()}-${Math.random()}`;
    this.threadId = threadId;
    this.result = result;
    this.resolveHandler = resolveHandler;
    this.rejectHandler = rejectHandler;
  }

  complete(): void {
    if (this.finished) return;
    this.finished = true;
    const resolve = this.resolveHandler;
    this.resolveHandler = undefined;
    this.rejectHandler = undefined;
    resolve?.();
  }

  fail(error: Error): void {
    if (this.finished) return;
    this.finished = true;
    const reject = this.rejectHandler;
    this.resolveHandler = undefined;
    this.rejectHandler = undefined;
    reject?.(error);
  }
}

/** Geometry, palette, rendering and instruction format ported from both mobile clients. */
export class ImageAnnotation {
  static readonly colors: string[] = ['#ef4444', '#f59e0b', '#84cc16', '#06b6d4', '#d946ef', '#ffffff'];
  static readonly maxExportSide: number = 2200;
  static readonly jpegQuality: number = 0.88;
  private static readonly circled: string[] = Array.from('①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳');

  static badgeCenter(geometry: ImageAnnotationGeometry, width: number, height: number): ImageAnnotationPoint {
    const radius = Math.max(10, Math.round(Math.min(width, height) * 0.022));
    const anchor = geometry.badgeAnchor();
    return new ImageAnnotationPoint(
      Math.min(Math.max(anchor.x * width, radius), width - radius),
      Math.min(Math.max(anchor.y * height, radius), height - radius)
    );
  }

  /** Render at the source's full resolution (capped at 2200 px), then encode once. */
  static async flatten(bytes: Uint8Array, regions: ImageAnnotationRegion[]): Promise<ImageAnnotationFlattened | undefined> {
    if (bytes.length === 0) return undefined;
    const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset,
      bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
    let bitmap: image.PixelMap | undefined = undefined;
    try {
      const info = await source.getImageInfo();
      if (info.size.width <= 0 || info.size.height <= 0) return undefined;
      const scale = Math.min(1, ImageAnnotation.maxExportSide / Math.max(info.size.width, info.size.height));
      const width = Math.max(1, Math.round(info.size.width * scale));
      const height = Math.max(1, Math.round(info.size.height * scale));
      bitmap = await source.createPixelMap({ desiredSize: { width, height } });

      const transparency = ImageAnnotation.hasTransparency(bitmap);
      const canvas = new OffscreenCanvas(width, height);
      const context = canvas.getContext('2d', { antialias: true });
      if (context === undefined) return undefined;
      context.drawImage(bitmap, 0, 0, width, height);
      const lineWidth = Math.max(2, Math.round(Math.min(width, height) * 0.006));
      const radius = Math.max(10, Math.round(Math.min(width, height) * 0.022));
      context.lineCap = 'round';
      context.lineJoin = 'round';
      for (const region of regions) {
        ImageAnnotation.drawRegion(context, region, width, height, lineWidth, radius);
      }
      const mediaType = transparency ? 'image/png' : 'image/jpeg';
      const rendered: image.PixelMap = context.getPixelMap(0, 0, width, height);
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        let packed: ArrayBuffer;
        try {
          packed = await packer.packToData(rendered, {
            format: mediaType,
            quality: Math.round(ImageAnnotation.jpegQuality * 100)
          });
        } catch (_) {
          return undefined;
        }
        const data = new Uint8Array(packed);
        return data.length === 0 ? undefined : new ImageAnnotationFlattened(data, mediaType);
      } finally {
        await packer.release().catch(() => {});
        await rendered.release().catch(() => {});
      }
    } finally {
      if (bitmap !== undefined) await bitmap.release().catch(() => {});
      await source.release().catch(() => {});
    }
  }

  private static hasTransparency(bitmap: image.PixelMap): boolean {
    const canvas = new OffscreenCanvas(64, 64);
    const context = canvas.getContext('2d', { antialias: false });
    if (context === undefined) return false;
    context.drawImage(bitmap, 0, 0, 64, 64);
    const pixels = context.getImageData(0, 0, 64, 64).data;
    for (let index = 3; index < pixels.length; index += 4) {
      if (pixels[index] < 250) return true;
    }
    return false;
  }

  private static drawRegion(context: OffscreenCanvasRenderingContext2D, region: ImageAnnotationRegion,
    width: number, height: number, lineWidth: number, radius: number): void {
    const points = region.geometry.points;
    if (points.length === 0) return;
    context.lineWidth = lineWidth;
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
    context.fillStyle = ImageAnnotation.isLight(region.colorHex) ? '#121212' : '#ffffff';
    context.fillText(`${region.index}`, center.x, center.y + radius * 0.05);
  }

  private static isLight(hex: string): boolean {
    const clean = hex.startsWith('#') ? hex.substring(1) : hex;
    if (clean.length !== 6) return false;
    const red = parseInt(clean.substring(0, 2), 16) / 255;
    const green = parseInt(clean.substring(2, 4), 16) / 255;
    const blue = parseInt(clean.substring(4, 6), 16) / 255;
    return 0.299 * red + 0.587 * green + 0.114 * blue > 0.63;
  }

  static markLine(mark: ImageAnnotationMark): string {
    const number = mark.index >= 1 && mark.index <= 20 ? ImageAnnotation.circled[mark.index - 1] : `${mark.index}.`;
    return `${number} ${mark.label}`;
  }
}

/** Same protocol card and reminder text sent by iOS and Android. */
export class ImageEditInstruction {
  static build(marks: ImageAnnotationMark[], note: string, sourcePath: string | undefined, language: string): string {
    const lang = language.toLowerCase();
    const traditional = lang.startsWith('zh-hant') || lang.startsWith('zh-tw') || lang.startsWith('zh-hk');
    let directive = 'Please edit this annotated image directly (use image editing on the original — do NOT generate a new image).';
    let sourceLabel = 'Local path of the source image (use it as the edit input): ';
    let header = '🖌️ Please edit this image per the marks below (numbers match the regions on the image):';
    let overall = 'Overall: ';
    if (traditional) {
      directive = '請直接編輯下面這張已標註的圖片（務必用影像編輯能力在原圖上修改，不要重新產生一張新圖）。';
      sourceLabel = '要編輯的來源圖片本機路徑（請用它作為編輯輸入）：';
      header = '🖌️ 請按下面的標註修改這張圖片（編號對應圖上的區域）：';
      overall = '整體說明：';
    } else if (lang.startsWith('zh')) {
      directive = '请直接编辑下面这张已标注的图片（务必用图像编辑能力在原图上修改，不要重新生成一张新图）。';
      sourceLabel = '要编辑的源图片本地路径（请用它作为编辑输入）：';
      header = '🖌️ 请按下面的标注修改这张图片（序号对应图上的区域）：';
      overall = '整体说明：';
    } else if (lang.startsWith('ja')) {
      directive = 'この注釈付き画像を直接編集してください（元画像を画像編集で修正し、新しい画像を生成しないでください）。';
      sourceLabel = '編集元画像のローカルパス（編集入力に使用）：';
      header = '🖌️ 下記の注釈に従ってこの画像を編集してください（番号は画像上の領域に対応）：';
      overall = '全体：';
    } else if (lang.startsWith('ko')) {
      directive = '주석이 표시된 이 이미지를 직접 편집해 주세요(원본에 이미지 편집 기능을 사용하고, 새 이미지를 생성하지 마세요).';
      sourceLabel = '원본 이미지의 로컬 경로(편집 입력으로 사용하세요): ';
      header = '🖌️ 아래 표시에 따라 이 이미지를 편집해 주세요(번호는 이미지의 영역과 일치해요):';
      overall = '전체: ';
    }

    const visible: string[] = [];
    if (marks.length > 0) {
      const lines: string[] = marks.map((mark: ImageAnnotationMark) => ImageAnnotation.markLine(mark));
      visible.push(`**${header}**\n\n${lines.join('  \n')}`);
    }
    if (note.length > 0) visible.push(`${overall}${note}`);
    const entries: Record<string, Object>[] = marks.map((mark: ImageAnnotationMark): Record<string, Object> => {
      const entry: Record<string, Object> = {};
      entry['i'] = mark.index;
      entry['c'] = mark.colorHex;
      entry['l'] = mark.label;
      return entry;
    });
    const card: Record<string, Object> = {};
    card['r'] = entries;
    if (note.length > 0) card['n'] = note;
    const reminder: string[] = [`alma-image-edit:${JSON.stringify(card)}`, directive];
    if (sourcePath !== undefined && sourcePath.length > 0) reminder.push(sourceLabel + sourcePath);
    return `${visible.join('\n\n')}\n\n<system-reminder>\n${reminder.join('\n')}\n</system-reminder>`;
  }
}
