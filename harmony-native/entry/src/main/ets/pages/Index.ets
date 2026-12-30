import { common } from '@kit.AbilityKit';
import { AppShell } from '../app/AppShell';
import { ThreadHomeBack } from '../core/threads/ThreadHome';
import { Palette } from '../design/Tokens';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';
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
  @State private dark: boolean = false;
  private appearanceUnsub: (() => void) | undefined = undefined;
  /** The system status-bar inset, in vp (`WindowChrome.TOP_KEY`). */
  @StorageProp(WindowChrome.TOP_KEY) private topInset: number = 0;
  /** The navigation gesture-bar inset, in vp (`WindowChrome.BOTTOM_KEY`). */
  @StorageProp(WindowChrome.BOTTOM_KEY) private bottomInset: number = 0;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    const update = (): void => {
      this.dark = SettingsStore.isDark(systemDark(context));
    };
    update();
    this.appearanceUnsub = SettingsStore.onChange(update);
    if (context !== undefined) {
      SettingsStore.load(context).then(update);
    }
  }

  aboutToDisappear(): void {
    this.appearanceUnsub?.();
    this.appearanceUnsub = undefined;
  }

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
    // Full-screen transparent system bars show this surface behind them.
    // Keep the padding for page content while painting the whole window so
    // the status bar does not sit over a different-coloured strip.
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }
}
