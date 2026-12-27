import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { DeepLink } from '../platform/DeepLink';
import { WindowChrome } from '../platform/WindowChrome';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';

const DOMAIN: number = 0x0000;
const TAG: string = 'AlmaHarmony';

/**
 * The single UIAbility of the Alma HarmonyOS client.
 *
 * It owns nothing but the window lifecycle: app wiring lives in
 * `app/Dependencies.ets` and the view tree starts at `app/AppShell.ets`,
 * so a page never reaches for a long-lived connection itself.
 */
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onCreate');
    // A pairing link opened the app: keep it until the shell is up and can
    // show the confirm dialog.
    DeepLink.accept(want.uri);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // The app draws under the status and navigation bars, as both existing
    // phone clients do (iOS `ignoresSafeArea` at the root, Android
    // `enableEdgeToEdge`); the safe-area insets land in AppStorage for the
    // shell to pad with. The saved appearance decides the bar icons, loaded
    // first so a dark-saved app does not flash dark-on-dark bars.
    SettingsStore.load(this.context)
      .catch(() => {
        hilog.warn(DOMAIN, TAG, '%{public}s', 'Could not read the appearance preferences');
      })
      .then(() => {
        WindowChrome.install(windowStage, SettingsStore.isDark(systemDark(this.context)));
      });
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'Succeeded in loading the content');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onForeground');
    AppStorage.setOrCreate('alma.foreground', true);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // A deep link arriving while the app is already running.
    DeepLink.accept(want.uri);
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'EntryAbility onBackground');
    AppStorage.setOrCreate('alma.foreground', false);
  }
}
