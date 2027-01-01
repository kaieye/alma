import { AppShell } from '../app/AppShell';
import { ThreadHomeBack } from '../core/threads/ThreadHome';
import { WindowChrome } from '../platform/WindowChrome';

/**
 * The ability's content root.
 *
 * ArkTS requires the `build()` of an `@Entry` component to have a single
 * container component as its root node, so the app shell is hosted inside a
 * `Column` here rather than being the root itself.
 *
 * The window is edge-to-edge (`platform/WindowChrome`): the app's own background
 * runs under the status bar and the navigation gesture bar, as both existing
 * phone clients draw, and the content itself sits inside the safe area.
 */
@Entry
@Component
struct Index {
  private back: ThreadHomeBack = new ThreadHomeBack();
  /** The system status-bar inset, in vp (`WindowChrome.TOP_KEY`). */
  @StorageProp(WindowChrome.TOP_KEY) private topInset: number = 0;
  /** The navigation gesture-bar inset, in vp (`WindowChrome.BOTTOM_KEY`). */
  @StorageProp(WindowChrome.BOTTOM_KEY) private bottomInset: number = 0;

  onBackPress(): boolean {
    return this.back.handle?.() ?? false;
  }

  build() {
    Column() {
      AppShell({ back: this.back })
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topInset, bottom: this.bottomInset })
  }
}
