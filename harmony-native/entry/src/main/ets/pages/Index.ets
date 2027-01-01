import { common } from '@kit.AbilityKit';
import { AppShell } from '../app/AppShell';
import { ThreadHomeBack } from '../core/threads/ThreadHome';
import { Palette } from '../design/Tokens';
import { SettingsStore } from '../features/settings/SettingsStore';
import { systemDark } from '../features/settings/SettingsTheme';

/**
 * ArkUI lays out the shell inside the system safe area. The background
 * extends under the system bars so they blend into the page.
 */
@Entry
@Component
struct Index {
  private back: ThreadHomeBack = new ThreadHomeBack();
  @State private dark: boolean = false;
  private appearanceUnsub: (() => void) | undefined = undefined;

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
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {}
      .width('100%')
      .height('100%')
      .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      AppShell({ back: this.back })
    }
    .width('100%')
    .height('100%')
  }
}
