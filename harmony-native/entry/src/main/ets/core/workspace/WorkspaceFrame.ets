import { Wire } from '../herdr/HerdrModels';

/** The JPEG image and dimensions sent by a workspace viewer on the computer. */
export class WorkspaceFrame {
  base64: string = '';
  bytes: Uint8Array | undefined = undefined;
  width: number = 0;
  height: number = 0;
  sequence: number = 0;
  private static readonly MAX_BYTES: number = 16 * 1024 * 1024;

  static fromJson(raw: Record<string, Object>): WorkspaceFrame | undefined {
    const data = Wire.str(raw, 'data') ?? '';
    const width = Wire.num(raw, 'width') ?? 0;
    const height = Wire.num(raw, 'height') ?? 0;
    if (data.length === 0 || data.length > WorkspaceFrame.MAX_BYTES || !Number.isFinite(width) || !Number.isFinite(height)
      || width <= 0 || height <= 0) {
      return undefined;
    }
    const frame = new WorkspaceFrame();
    frame.base64 = data;
    frame.width = width;
    frame.height = height;
    frame.sequence = Wire.num(raw, 'seq') ?? 0;
    return frame;
  }

  /** /ws/screen binary JPEG wire: marker, sequence, width, height, image. */
  static fromBinary(packet: ArrayBuffer): WorkspaceFrame | undefined {
    if (packet.byteLength <= 9 || packet.byteLength > WorkspaceFrame.MAX_BYTES) {
      return undefined;
    }
    const wire = new DataView(packet);
    const width = wire.getUint16(5);
    const height = wire.getUint16(7);
    if (wire.getUint8(0) !== 1 || width === 0 || height === 0) {
      return undefined;
    }
    const frame = new WorkspaceFrame();
    frame.bytes = new Uint8Array(packet, 9);
    frame.sequence = wire.getUint32(1);
    frame.width = width;
    frame.height = height;
    return frame;
  }
}

export class WorkspacePoint {
  x: number = 0;
  y: number = 0;
}

/** Inverts the fitted frame rectangle to the host page's CSS-pixel coordinates. */
export class WorkspaceViewport {
  static scale(width: number, height: number, frameWidth: number, frameHeight: number): number {
    if (width <= 0 || height <= 0 || frameWidth <= 0 || frameHeight <= 0) {
      return 0;
    }
    return Math.min(width / frameWidth, height / frameHeight);
  }

  static point(x: number, y: number, width: number, height: number, frameWidth: number,
    frameHeight: number): WorkspacePoint | undefined {
    const point = WorkspaceViewport.fraction(x, y, width, height, frameWidth, frameHeight);
    if (point !== undefined) {
      point.x = Math.min(Math.round(point.x * frameWidth), Math.ceil(frameWidth) - 1);
      point.y = Math.min(Math.round(point.y * frameHeight), Math.ceil(frameHeight) - 1);
    }
    return point;
  }

  /** Position within the fitted display, in the screen protocol's [0, 1) space. */
  static fraction(x: number, y: number, width: number, height: number, frameWidth: number,
    frameHeight: number): WorkspacePoint | undefined {
    const scale = WorkspaceViewport.scale(width, height, frameWidth, frameHeight);
    if (!Number.isFinite(scale) || scale <= 0 || !Number.isFinite(x) || !Number.isFinite(y)) {
      return undefined;
    }
    const remoteX = (x - (width - frameWidth * scale) / 2) / scale;
    const remoteY = (y - (height - frameHeight * scale) / 2) / scale;
    if (remoteX < 0 || remoteY < 0 || remoteX >= frameWidth || remoteY >= frameHeight) {
      return undefined;
    }
    const point = new WorkspacePoint();
    point.x = remoteX / frameWidth;
    point.y = remoteY / frameHeight;
    return point;
  }
}
