import { AppShell } from '../app/AppShell';

/**
 * The ability's content root.
 *
 * ArkTS requires the `build()` of an `@Entry` component to have a single
 * container component as its root node, so the app shell is hosted inside a
 * `Column` here rather than being the root itself.
 */
@Entry
@Component
struct Index {
  build() {
    Column() {
      AppShell()
    }
    .width('100%')
    .height('100%')
  }
}
