import display from '@ohos.display';

/** Mirrors Android Fold.tabletop and iOS ScreenLaptopPosture.across. */
export class WorkspaceScreenFold {
  private foldStatusListener: ((status: display.FoldStatus) => void) | undefined = undefined;

  start(onChange: () => void): void {
    this.stop();
    try {
      if (!display.isFoldable()) return;
      this.foldStatusListener = (_status: display.FoldStatus): void => { onChange(); };
      display.on('foldStatusChange', this.foldStatusListener);
    } catch (_) {
      this.foldStatusListener = undefined;
    }
  }

  stop(): void {
    const listener = this.foldStatusListener;
    this.foldStatusListener = undefined;
    if (listener === undefined) return;
    try {
      display.off('foldStatusChange', listener);
    } catch (_) {
    }
  }

  isTabletop(width: number, height: number): boolean {
    try {
      // Harmony's half-folded status maps to Android's HALF_OPENED posture.
      if (!display.isFoldable() || display.getFoldStatus() !== display.FoldStatus.FOLD_STATUS_HALF_FOLDED) {
        return false;
      }
      try {
        // A horizontal crease is the tabletop; a vertical crease is the book posture.
        const creaseRects = display.getDefaultDisplaySync().getLiveCreaseRegion().creaseRects;
        for (let i = 0; i < creaseRects.length; i++) {
          const crease = creaseRects[i];
          if (crease.width > 0 || crease.height > 0) return crease.width > crease.height;
        }
      } catch (_) {
      }
      return height > width;
    } catch (_) {
      return false;
    }
  }
}
