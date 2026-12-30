import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { WorkspaceFrame } from '../core/workspace/WorkspaceFrame';

/** One native JPEG decode at a time and one waiting frame, always the newest. */
export class WorkspaceFrameDecoder {
  private readonly onFrame: (picture: image.PixelMap, frame: WorkspaceFrame) => void;
  private readonly onError: () => void;
  private pending: WorkspaceFrame | undefined = undefined;
  private decoding: boolean = false;
  private epoch: number = 0;

  constructor(onFrame: (picture: image.PixelMap, frame: WorkspaceFrame) => void, onError: () => void) {
    this.onFrame = onFrame;
    this.onError = onError;
  }

  enqueue(frame: WorkspaceFrame): void {
    this.pending = frame;
    this.decode();
  }

  reset(): void {
    this.epoch += 1;
    this.pending = undefined;
  }

  private async decode(): Promise<void> {
    const frame = this.pending;
    if (this.decoding || frame === undefined) {
      return;
    }
    this.decoding = true;
    this.pending = undefined;
    const epoch = this.epoch;
    let source: image.ImageSource | undefined = undefined;
    try {
      const bytes = frame.bytes ?? await new util.Base64Helper().decode(frame.base64);
      if (epoch !== this.epoch) {
        return;
      }
      source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      const picture = await source.createPixelMap();
      if (epoch === this.epoch) {
        this.onFrame(picture, frame);
      } else {
        await picture.release();
      }
    } catch (_) {
      if (epoch === this.epoch) {
        this.onError();
      }
    } finally {
      await source?.release().catch(() => {});
      this.decoding = false;
      this.decode();
    }
  }
}
