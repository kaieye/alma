import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Logger } from './Logger';

/** Transparent system bars whose icons follow the app appearance. */
export class WindowChrome {
  static async install(stage: window.WindowStage, dark: boolean): Promise<void> {
    let main: window.Window;
    try {
      main = await stage.getMainWindow();
    } catch (e) {
      Logger.warn('could not get the main window');
      return;
    }
    await WindowChrome.paintBars(main, dark);
  }

  /**
   * Repaints the system bars for the current appearance. The bars are
   * transparent so the app's own background shows through, as both phone
   * clients set them; only the icon colour flips.
   */
  private static async paintBars(main: window.Window, dark: boolean): Promise<void> {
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

  /** Repaints the bars after the saved theme changed (Settings › Appearance). */
  static appearanceChanged(context: common.Context | undefined, dark: boolean): void {
    if (context === undefined) {
      return;
    }
    window.getLastWindow(context).then((main: window.Window) => {
      return WindowChrome.paintBars(main, dark);
    }).catch(() => {
      Logger.warn('could not repaint the system bars');
    });
  }
}
