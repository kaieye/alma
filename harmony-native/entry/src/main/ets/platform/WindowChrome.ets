import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Logger } from './Logger';

/**
 * The window's edge-to-edge setup: full-screen layout with transparent system
 * bars, and the safe-area insets the shell pads its top and bottom with.
 *
 * Both existing mobile clients draw under the status bar and the navigation
 * gesture bar and let their own backgrounds show through:
 *   - iOS: `Theme.Surface.background.ignoresSafeArea()` at the root
 *     (`RootView.swift:79`), with the list and composer inset by the safe area;
 *   - Android: `enableEdgeToEdge(bar, bar)` with a transparent
 *     `SystemBarStyle` (`AlmaActivity.kt:106`).
 *
 * HarmonyOS does neither by default, so the Livo app's proven sequence is used
 * as the visual reference (`Livo-Harmony/entry/…/EntryAbility.ets`):
 * `setWindowLayoutFullScreen(true)`, transparent bar colours, a dark/light
 * status-bar content colour from the saved appearance, and the avoid area
 * mirrored into `AppStorage` so a view can pad itself without asking for a
 * window handle.
 *
 * The keys are the names that app keeps, so a screen reads the same value on
 * either project: `topAvoidArea` / `bottomAvoidArea`, in vp.
 */
export class WindowChrome {
  /** The system status-bar inset, in vp. */
  static readonly TOP_KEY: string = 'topAvoidArea';
  /** The navigation gesture-bar inset, in vp. */
  static readonly BOTTOM_KEY: string = 'bottomAvoidArea';

  /**
   * Applies the edge-to-edge layout to a window stage's main window. A device
   * that refuses the call (an older SDK, a test previewer) is left with the
   * default layout rather than an exception.
   */
  static async install(stage: window.WindowStage, dark: boolean): Promise<void> {
    let main: window.Window;
    try {
      main = await stage.getMainWindow();
    } catch (e) {
      Logger.warn('could not get the main window');
      return;
    }
    try {
      // Finish the layout and system-bar handoff before Index measures its
      // safe content. Loading a page first can preserve the non-edge-to-edge
      // geometry on the first frame, which looks like a separate status bar.
      await main.setWindowLayoutFullScreen(true);
      await WindowChrome.paintBars(main, dark);
      main.on('avoidAreaChange', () => {
        WindowChrome.syncInsets(main);
      });
      WindowChrome.syncInsets(main);
    } catch (e) {
      Logger.warn('could not set the edge-to-edge window layout');
    }
  }

  /**
   * Repaints the system bars for the current appearance. The bars are
   * transparent so the app's own background shows through, as both phone
   * clients set them; only the icon colour flips.
   */
  static async paintBars(main: window.Window, dark: boolean): Promise<void> {
    try {
      await main.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        isStatusBarLightIcon: dark,
        isNavigationBarLightIcon: dark,
        statusBarContentColor: dark ? '#ffffff' : '#000000',
        navigationBarContentColor: dark ? '#ffffff' : '#000000'
      });
    } catch (e) {
      Logger.warn('could not paint the system bars');
    }
  }

  /** Mirrors the system avoid area into AppStorage, in vp. */
  static syncInsets(main: window.Window): void {
    try {
      const avoid = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const context = main.getUIContext();
      AppStorage.setOrCreate(WindowChrome.TOP_KEY, context.px2vp(avoid.topRect.height));
      AppStorage.setOrCreate(WindowChrome.BOTTOM_KEY, context.px2vp(avoid.bottomRect.height));
    } catch (e) {
      Logger.warn('could not read the window avoid area');
    }
  }

  /** The status-bar inset a view should pad its content with, in vp. */
  static topInset(): number {
    const value = AppStorage.get<number>(WindowChrome.TOP_KEY);
    return typeof value === 'number' && value > 0 ? value : 0;
  }

  /** The navigation-bar inset a view should pad its content with, in vp. */
  static bottomInset(): number {
    const value = AppStorage.get<number>(WindowChrome.BOTTOM_KEY);
    return typeof value === 'number' && value > 0 ? value : 0;
  }

  /** Repaints the bars after the saved theme changed (Settings › Appearance). */
  static appearanceChanged(context: common.Context | undefined, dark: boolean): void {
    if (context === undefined) {
      return;
    }
    window.getLastWindow(context).then(async (main: window.Window) => {
      await WindowChrome.paintBars(main, dark);
      WindowChrome.syncInsets(main);
    }).catch(() => {
      Logger.warn('could not repaint the system bars');
    });
  }
}
