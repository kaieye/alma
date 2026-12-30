import { image } from '@kit.ImageKit';

/** A current live frame and connection state for one Workspace surface.
 *  `pixelMap` is borrowed: subscribers must replace their stored reference
 *  synchronously in `WorkspacePreviewCallback`; the view releases the prior
 *  frame after that callback returns, and releases the last frame after a
 *  clear update (`pixelMap === undefined`). Subscribers must not release it.
 */
export class WorkspacePreviewUpdate {
  surface: 'screen' | 'browser' = 'screen';
  pixelMap: image.PixelMap | undefined = undefined;
  width: number = 0;
  height: number = 0;
  sequence: number = 0;
  connected: boolean = false;
  bound: boolean = false;
  failed: boolean = false;
  error: string = '';
  videoActive: boolean = false;

  static make(surface: 'screen' | 'browser', pixelMap: image.PixelMap | undefined, width: number, height: number,
    sequence: number, connected: boolean, bound: boolean, failed: boolean, error: string,
    videoActive: boolean): WorkspacePreviewUpdate {
    const update = new WorkspacePreviewUpdate();
    update.surface = surface;
    update.pixelMap = pixelMap;
    update.width = width;
    update.height = height;
    update.sequence = sequence;
    update.connected = connected;
    update.bound = bound;
    update.failed = failed;
    update.error = error;
    update.videoActive = videoActive;
    return update;
  }
}

/** Parent callback used by Chat's live PIP to follow Workspace frames. */
export type WorkspacePreviewCallback = (update: WorkspacePreviewUpdate) => void;
