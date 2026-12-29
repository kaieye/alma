import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { Wire } from '../../core/herdr/HerdrModels';
import { WorkspaceScreenPoint, WorkspaceScreenRect, WorkspaceScreenScale, WorkspaceScreenSize } from './WorkspaceScreenScale';

/** A decoded Mac cursor image. Size and hotspot stay in host display points. */
export interface WorkspaceScreenCursorShape {
  id: string;
  bitmap: image.PixelMap;
  width: number;
  height: number;
  hotX: number;
  hotY: number;
  scale: number;
}

/** Decodes server `cursor` messages and tracks the server's `pointer.phone` flag. */
export class WorkspaceScreenRemotePointer {
  phoneDrawsPointer: boolean = false;
  shape: WorkspaceScreenCursorShape | undefined = undefined;
  private decodeEpoch: number = 0;

  setPhoneDrawsPointer(on: boolean): void {
    this.phoneDrawsPointer = on;
  }

  async receiveCursor(message: Record<string, Object>): Promise<void> {
    const id = Wire.str(message, 'id');
    const encoded = Wire.str(message, 'png');
    const width = Wire.num(message, 'width');
    const height = Wire.num(message, 'height');
    if (id === undefined || encoded === undefined || width === undefined || height === undefined || width <= 0 || height <= 0) {
      return;
    }
    if (this.shape?.id === id) return;

    const epoch = ++this.decodeEpoch;
    let source: image.ImageSource | undefined = undefined;
    try {
      const bytes = await new util.Base64Helper().decode(encoded);
      if (epoch !== this.decodeEpoch) return;
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      source = image.createImageSource(buffer);
      const bitmap = await source.createPixelMap();
      if (epoch !== this.decodeEpoch) {
        await bitmap.release();
        return;
      }
      const old = this.shape;
      this.shape = {
        id,
        bitmap,
        width,
        height,
        hotX: Wire.num(message, 'hot_x') ?? 0,
        hotY: Wire.num(message, 'hot_y') ?? 0,
        scale: Math.max(1, Wire.num(message, 'scale') ?? 1)
      };
      if (old !== undefined) await old.bitmap.release().catch(() => {});
    } catch (_) {
      // The next cursor-id update can retry the frame; keep the last good shape.
    } finally {
      await source?.release().catch(() => {});
    }
  }

  async reset(): Promise<void> {
    this.decodeEpoch++;
    this.phoneDrawsPointer = false;
    const old = this.shape;
    this.shape = undefined;
    if (old !== undefined) await old.bitmap.release().catch(() => {});
  }

  cursorRect(fraction: WorkspaceScreenPoint, imageRect: WorkspaceScreenRect, baseImage: WorkspaceScreenSize,
    display: WorkspaceScreenSize, zoom: number): WorkspaceScreenRect | undefined {
    const shape = this.shape;
    if (shape === undefined || !this.phoneDrawsPointer) return undefined;
    const factor = WorkspaceScreenScale.cursorPointScale(baseImage, display, zoom, shape.height, shape.scale);
    const spot = WorkspaceScreenScale.cursorSpot(fraction, imageRect);
    return {
      x: spot.x - shape.hotX * factor,
      y: spot.y - shape.hotY * factor,
      width: shape.width * factor,
      height: shape.height * factor
    };
  }
}
