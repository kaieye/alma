import { preferences } from '@kit.ArkData';

/**
 * Screen scaling and coordinate transforms ported from iOS
 * `Artifacts/ScreenDisplayMode.swift` and Android `ScreenDisplayMode.kt`.
 * Pan offsets are measured from the centered image origin in vp.
 */
export interface WorkspaceScreenSize {
  width: number;
  height: number;
}

export interface WorkspaceScreenPoint {
  x: number;
  y: number;
}

export interface WorkspaceScreenRect extends WorkspaceScreenSize, WorkspaceScreenPoint {}

export interface WorkspaceScreenScaleState {
  zoom: number;
  panX: number;
  panY: number;
}

export class WorkspaceScreenScale {
  static readonly preferenceKey: string = 'screen.scaleMode';
  static readonly minZoom: number = 1;
  static readonly maxZoom: number = 5;
  static readonly snapToOneBelow: number = 1.03;

  static mode(raw: string | undefined): string {
    return raw === 'fill' || raw === 'original' ? raw : 'fit';
  }

  static restore(prefs: preferences.Preferences | undefined): string {
    if (prefs === undefined) return 'fit';
    try {
      return WorkspaceScreenScale.mode(String(prefs.getSync(WorkspaceScreenScale.preferenceKey, 'fit')));
    } catch (_) {
      return 'fit';
    }
  }

  static persist(prefs: preferences.Preferences | undefined, mode: string): string {
    const normalized = WorkspaceScreenScale.mode(mode);
    if (prefs !== undefined) {
      try {
        prefs.putSync(WorkspaceScreenScale.preferenceKey, normalized);
      } catch (_) {
      }
    }
    return normalized;
  }

  static next(raw: string | undefined): string {
    const mode = WorkspaceScreenScale.mode(raw);
    return mode === 'fit' ? 'fill' : mode === 'fill' ? 'original' : 'fit';
  }

  /** Base image size at 1× zoom, preserving the captured frame's aspect. */
  static contentSize(
    modeRaw: string | undefined,
    room: WorkspaceScreenSize,
    frame: WorkspaceScreenSize,
    display: WorkspaceScreenSize
  ): WorkspaceScreenSize {
    if (room.width <= 0 || room.height <= 0 || frame.width <= 0 || frame.height <= 0) {
      return { width: 0, height: 0 };
    }
    const aspect = frame.width / frame.height;
    if (aspect <= 0 || !Number.isFinite(aspect)) return { width: 0, height: 0 };
    const mode = WorkspaceScreenScale.mode(modeRaw);
    if (mode === 'fit') return WorkspaceScreenScale.fitSize(aspect, room);
    if (mode === 'fill') {
      if (room.width / room.height > aspect) {
        return { width: room.width, height: room.width / aspect };
      }
      return { width: room.height * aspect, height: room.height };
    }

    // The source clients use the host's logical display dimensions for 1:1.
    // If a phone-fitted capture has a slightly different aspect, preserve the
    // capture ratio just as ScreenScaleMode.contentSize does on both clients.
    if (display.width <= 0 || display.height <= 0) return WorkspaceScreenScale.fitSize(aspect, room);
    const displayAspect = display.width / display.height;
    if (Math.abs(displayAspect - aspect) <= aspect * 0.02) {
      return { width: display.width, height: display.height };
    }
    return { width: display.width, height: display.width / aspect };
  }

  static imageRect(
    mode: string | undefined,
    room: WorkspaceScreenSize,
    frame: WorkspaceScreenSize,
    display: WorkspaceScreenSize,
    state: WorkspaceScreenScaleState
  ): WorkspaceScreenRect {
    const base = WorkspaceScreenScale.contentSize(mode, room, frame, display);
    if (base.width <= 0 || base.height <= 0) return { x: 0, y: 0, width: 0, height: 0 };
    const zoom = WorkspaceScreenScale.clamp(state.zoom, WorkspaceScreenScale.minZoom, WorkspaceScreenScale.maxZoom);
    const width = base.width * zoom;
    const height = base.height * zoom;
    const pan = WorkspaceScreenScale.clampPan(room, { width, height }, { x: state.panX, y: state.panY });
    return {
      x: (room.width - width) / 2 + pan.x,
      y: (room.height - height) / 2 + pan.y,
      width,
      height
    };
  }

  /** Convert a local stage point to the remote frame fractions sent to host. */
  static frameFraction(local: WorkspaceScreenPoint, image: WorkspaceScreenRect): WorkspaceScreenPoint | undefined {
    if (image.width <= 0 || image.height <= 0) return undefined;
    return {
      x: WorkspaceScreenScale.clamp((local.x - image.x) / image.width, 0, 1),
      y: WorkspaceScreenScale.clamp((local.y - image.y) / image.height, 0, 1)
    };
  }

  /** The host cursor's hotspot in stage coordinates. */
  static cursorSpot(fraction: WorkspaceScreenPoint, image: WorkspaceScreenRect): WorkspaceScreenPoint {
    return { x: image.x + fraction.x * image.width, y: image.y + fraction.y * image.height };
  }

  /** Phone vp per host cursor point, including the source's 18 vp floor. */
  static cursorPointScale(
    imageAtZoomOne: WorkspaceScreenSize,
    display: WorkspaceScreenSize,
    zoom: number,
    cursorHeight: number,
    cursorScale: number
  ): number {
    if (display.width <= 0 || cursorHeight <= 0) return 0;
    const fit = Math.max(0, imageAtZoomOne.width / display.width) * Math.max(1, cursorScale);
    const floor = 18 / cursorHeight;
    return Math.max(fit, floor) * Math.max(1, zoom);
  }

  /** Pinch around the gesture's midpoint, keeping the same remote point under it. */
  static zoomAt(
    mode: string | undefined,
    room: WorkspaceScreenSize,
    frame: WorkspaceScreenSize,
    display: WorkspaceScreenSize,
    current: WorkspaceScreenScaleState,
    anchor: WorkspaceScreenPoint,
    factor: number
  ): WorkspaceScreenScaleState {
    const next = WorkspaceScreenScale.clamp(current.zoom * factor,
      WorkspaceScreenScale.minZoom, WorkspaceScreenScale.maxZoom);
    const zoom = next < WorkspaceScreenScale.snapToOneBelow ? 1 : next;
    const fromCenterX = anchor.x - room.width / 2 - current.panX;
    const fromCenterY = anchor.y - room.height / 2 - current.panY;
    const panX = anchor.x - room.width / 2 - fromCenterX * zoom / current.zoom;
    const panY = anchor.y - room.height / 2 - fromCenterY * zoom / current.zoom;
    const base = WorkspaceScreenScale.contentSize(mode, room, frame, display);
    const pan = WorkspaceScreenScale.clampPan(room,
      { width: base.width * zoom, height: base.height * zoom }, { x: panX, y: panY });
    return { zoom, panX: pan.x, panY: pan.y };
  }

  static panBy(
    room: WorkspaceScreenSize,
    image: WorkspaceScreenRect,
    current: WorkspaceScreenScaleState,
    dx: number,
    dy: number
  ): WorkspaceScreenScaleState {
    const pan = WorkspaceScreenScale.clampPan(room, image,
      { x: current.panX + dx, y: current.panY + dy });
    return { zoom: current.zoom, panX: pan.x, panY: pan.y };
  }

  static centered(mode: string | undefined, room: WorkspaceScreenSize, frame: WorkspaceScreenSize,
    display: WorkspaceScreenSize): WorkspaceScreenScaleState {
    const size = WorkspaceScreenScale.contentSize(mode, room, frame, display);
    const zoom = 1;
    const pan = WorkspaceScreenScale.clampPan(room, size, { x: 0, y: 0 });
    return { zoom, panX: pan.x, panY: pan.y };
  }

  private static fitSize(aspect: number, room: WorkspaceScreenSize): WorkspaceScreenSize {
    if (room.width / room.height > aspect) {
      return { width: room.height * aspect, height: room.height };
    }
    return { width: room.width, height: room.width / aspect };
  }

  private static clampPan(room: WorkspaceScreenSize, image: WorkspaceScreenSize,
    pan: WorkspaceScreenPoint): WorkspaceScreenPoint {
    const halfX = Math.max(0, (image.width - room.width) / 2);
    const halfY = Math.max(0, (image.height - room.height) / 2);
    return {
      x: WorkspaceScreenScale.clamp(pan.x, -halfX, halfX),
      y: WorkspaceScreenScale.clamp(pan.y, -halfY, halfY)
    };
  }

  private static clamp(value: number, min: number, max: number): number {
    return Math.max(min, Math.min(max, value));
  }
}
