import { common } from '@kit.AbilityKit';
import { ThreadSummary, Workspace } from '../../core/networking/AlmaApi';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';

/** Background runs and herdr follow-ups kept one row away from the main list. */
@Component
export struct BackgroundSessionsView {
  threads: ThreadSummary[] = [];
  workspaces: Workspace[] = [];
  themeMode: string = 'system';
  language: string = 'en';
  onClose: (() => void) | undefined = undefined;
  onOpen: ((thread: ThreadSummary) => void) | undefined = undefined;
  onThreadActions: ((thread: ThreadSummary) => void) | undefined = undefined;
  onToggleFavorite: ((thread: ThreadSummary) => void) | undefined = undefined;

  @State private query: string = '';

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹').fontSize(22).width(36).height(36).borderRadius(18)
          .fontColor(this.fg()).backgroundColor(Color.Transparent).onClick(() => { this.onClose?.(); })
        Text(this.zh() ? '后台会话' : 'Background Sessions').fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      TextInput({ placeholder: this.zh() ? '搜索' : 'Search', text: this.query })
        .width('100%').height(42).borderRadius(11).fontSize(Tokens.textBody)
        .fontColor(this.fg()).backgroundColor(this.surface())
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        .onChange((value: string) => { this.query = value; })

      const rows = this.filtered();
      if (rows.length === 0) {
        Column({ space: Tokens.spaceSm }) {
          Text(this.query.trim().length > 0 ? (this.zh() ? '没有搜索结果' : 'No results')
            : (this.zh() ? '没有后台会话' : 'No background sessions'))
            .fontSize(Tokens.textBody).fontColor(this.secondary())
          if (this.query.trim().length === 0) {
            Text(this.zh() ? '为后台任务启动的聊天会显示在这里。' : 'Chats Alma starts for background tasks show up here.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        List() {
          ForEach(rows, (thread: ThreadSummary) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                Column({ space: 3 }) {
                  Text(thread.title.trim().length > 0 ? thread.title : (this.zh() ? '新聊天' : 'New Chat'))
                    .fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(thread.isGenerating ? (this.zh() ? '正在工作…' : 'Working…') : this.projectName(thread))
                    .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button('☆').fontSize(20).width(36).height(36).borderRadius(18)
                  .fontColor(this.secondary()).backgroundColor(Color.Transparent)
                  .onClick(() => { this.onToggleFavorite?.(thread); })
              }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 9, bottom: 9 })
                .onClick(() => { this.onOpen?.(thread); })
                .gesture(LongPressGesture().onAction(() => { this.onThreadActions?.(thread); }))
            }
          }, (thread: ThreadSummary) => thread.id)
          ListItem() {
            Text(this.zh() ? 'Alma 为后台任务和 herdr 跟进启动的聊天会显示在这里。收藏后会保留在主列表中。'
              : 'Chats Alma started for background tasks and herdr follow-ups. Favorite one to keep it on the main list.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceMd })
          }
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }
    }.width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private filtered(): ThreadSummary[] {
    const query = this.query.trim().toLowerCase();
    return this.threads.filter((thread: ThreadSummary) => thread.isBackgroundRun && !thread.isFavorited && thread.sidebarPinSlot === undefined)
      .filter((thread: ThreadSummary) => query.length === 0 || thread.title.toLowerCase().includes(query)
        || this.projectName(thread).toLowerCase().includes(query))
      .sort((a: ThreadSummary, b: ThreadSummary) => (Date.parse(b.updatedAt) || 0) - (Date.parse(a.updatedAt) || 0));
  }

  private projectName(thread: ThreadSummary): string {
    if (thread.workspaceId === undefined) { return ''; }
    const workspace = this.workspaces.find((item: Workspace) => item.id === thread.workspaceId);
    return workspace?.displayName ?? '';
  }

  private zh(): boolean { return this.language.toLowerCase().startsWith('zh'); }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context as common.Context | undefined));
  }
  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark() ? Palette.pillDark : Palette.pill; }
}
