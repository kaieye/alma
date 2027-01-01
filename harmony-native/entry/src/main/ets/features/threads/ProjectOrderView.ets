import { Workspace } from '../../core/networking/AlmaApi';
import { ProjectOrder } from '../../core/threads/ProjectOrder';
import { Haptics } from '../../platform/Haptics';
import { SettingsPageHeader, SettingsStyle, SettingsSectionFooter } from '../settings/SettingsTheme';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * Arrange projects for this phone. The list follows the computer's sidebar
 * order until the reader moves something here; from then on the phone keeps
 * its own order (the computer's is left alone) until "Restore Computer
 * Order". Port of iOS `Threads/ProjectOrderView.swift` and Android
 * `threads/ProjectOrderView.kt`.
 */
@Component
export struct ProjectOrderView {
  projects: Workspace[] = [];
  /** The order the list shows now (the phone's, else the computer's). */
  order: string[] = [];
  /** True when the phone follows the computer (`phoneProjectOrder` empty). */
  followsComputer: boolean = true;
  dark: boolean = false;
  zh: boolean = false;
  onSave: ((ids: string[]) => void) | undefined = undefined;
  onRestore: (() => void) | undefined = undefined;
  onBack: (() => void) | undefined = undefined;

  @State private ids: string[] = [];
  @State private dragging: string = '';
  @State private hoverIndex: number = -1;

  aboutToAppear(): void {
    this.ids = ProjectOrder.arrange(this.projects, (item: Workspace) => item.id, this.order)
      .map((item: Workspace) => item.id);
  }

  build() {
    Column() {
      SettingsPageHeader({
        title: this.zh ? '项目' : 'Projects',
        dark: this.dark,
        trailing: this.zh ? '完成' : 'Done',
        onBack: () => this.onBack?.(),
        onTrailing: () => this.finish()
      })
      List() {
        ForEach(this.ids, (id: string, index: number) => {
          ListItem() {
            Row({ space: 12 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(15)
                .fontColor([SettingsStyle.secondary(this.dark)])
                .width(22)
              Text(this.nameOf(id))
                .fontSize(SettingsStyle.text(Tokens.textBody))
                .fontColor(SettingsStyle.fg(this.dark))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.line_3_horizontal'))
                .fontSize(16)
                .fontColor([SettingsStyle.secondary(this.dark)])
            }
            .width('100%')
            .height(SettingsStyle.ROW_MIN_HEIGHT)
            .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
            .backgroundColor(this.dragging === id ? SettingsStyle.input(this.dark) : SettingsStyle.cell(this.dark))
          }
          .onDragStart(() => {
            this.dragging = id;
            Haptics.selection();
          })
          .onDrop(() => {
            if (this.dragging.length > 0 && this.dragging !== id) {
              const from = this.ids.indexOf(this.dragging);
              if (from >= 0) {
                this.ids = ProjectOrder.moved(this.ids, from, index);
                Haptics.selection();
              }
            }
            this.dragging = '';
            return true;
          })
        }, (id: string) => id)
        ListItem() {
          SettingsSectionFooter({
            text: this.followsComputer
              ? (this.zh ? '当前跟随电脑上的顺序。拖动可为这台设备单独排序。'
                : 'Following the order on your computer. Drag to arrange projects for this device only.')
              : (this.zh ? '已在这台设备上排序，电脑保留它自己的顺序。'
                : 'Arranged on this device. Your computer keeps its own order.'),
            dark: this.dark
          })
        }
        ListItem() {
          Row() {
            Text(this.zh ? '恢复电脑顺序' : 'Restore Computer Order')
              .fontSize(SettingsStyle.text(Tokens.textBody))
              .fontColor(this.followsComputer ? SettingsStyle.secondary(this.dark) : SettingsStyle.danger(this.dark))
              .layoutWeight(1)
          }
          .width('100%')
          .height(SettingsStyle.ROW_MIN_HEIGHT)
          .padding({ left: SettingsStyle.PAGE_PAD_X, right: SettingsStyle.PAGE_PAD_X })
          .backgroundColor(SettingsStyle.cell(this.dark))
          .onClick(() => {
            if (this.followsComputer) {
              return;
            }
            Haptics.selection();
            this.onRestore?.();
          })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .divider({ strokeWidth: 0.5, color: SettingsStyle.border(this.dark) })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(SettingsStyle.bg(this.dark))
  }

  private nameOf(id: string): string {
    const workspace = this.projects.find((item: Workspace) => item.id === id);
    if (workspace === undefined) {
      return id;
    }
    const name = workspace.name ?? '';
    return name.length > 0 ? name : workspace.path;
  }

  private finish(): void {
    if (this.dragging.length === 0) {
      this.onSave?.(this.ids);
    }
    this.onBack?.();
  }
}
