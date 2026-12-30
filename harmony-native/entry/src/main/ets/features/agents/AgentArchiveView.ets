import { HerdrClient, HerdrEvent } from '../../core/networking/HerdrClient';
import { HerdrArchive, HerdrArchiveHits, HerdrArchivedChat, HerdrSnapshot } from '../../core/herdr/HerdrModels';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { common } from '@kit.AbilityKit';
import { IconButton } from '../../design/Controls';

/** Archived herdr chats, searched by name locally and by transcript on host. */
@Component
export struct AgentArchiveView {
  @Prop herdr: HerdrClient | undefined = undefined;
  @Prop snapshot: HerdrSnapshot = HerdrSnapshot.empty();
  themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;
  onOpenPane: ((paneID: string) => void) | undefined = undefined;

  @State private archive: HerdrArchive | undefined = undefined;
  @State private hits: HerdrArchiveHits = new HerdrArchiveHits();
  @State private query: string = '';
  @State private loading: boolean = true;
  @State private searching: boolean = false;
  @State private busyID: string = '';
  @State private failure: string = '';
  private searchSequence: number = 0;
  private searchTimer: number = -1;
  private archiveSequence: number = 0;
  private unsubscribeEvents: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.unsubscribeEvents = this.herdr?.onEvent((event: HerdrEvent) => {
      if (event.type === 'archived') this.load();
    });
    this.load();
  }

  aboutToDisappear(): void {
    this.archiveSequence += 1;
    this.unsubscribeEvents?.();
    this.unsubscribeEvents = undefined;
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true,
          dark: this.dark(), label: 'Back', onTap: () => { this.onBack?.(); }
        })
        Text($r('app.string.archive_title'))
          .fontSize(this.fs(Tokens.textTitle)).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).maxLines(1)
        Button($r('app.string.archive_refresh')).fontSize(this.fs(Tokens.textCaption)).height(34)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.load(); })
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceXs })

      TextInput({ text: this.query, placeholder: $r('app.string.archive_search') })
        .fontSize(this.fs(Tokens.textBody)).height(44).width('100%')
        .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceSm })
        .onChange((value: string) => { this.query = value; this.scheduleSearch(value); })

      if (this.loading && this.archive === undefined) {
        Column() {
          LoadingProgress().width(28).height(28)
          Text($r('app.string.archive_loading')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.archive === undefined) {
        Column({ space: Tokens.spaceSm }) {
          Text($r('app.string.archive_load_failed')).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
          Text(this.failure).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).textAlign(TextAlign.Center)
          Button($r('app.string.archive_try_again')).onClick(() => { this.load(); })
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
      } else if (this.visibleChats().length === 0) {
        Column({ space: Tokens.spaceXs }) {
          Text(this.query.trim().length > 0 ? $r('app.string.archive_no_matches') : $r('app.string.archive_empty'))
            .fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
          if (this.searching) {
            Text($r('app.string.archive_searching')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
          }
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.visibleChats(), (chat: HerdrArchivedChat) => {
            ListItem() { this.chatRow(chat); }
          }, (chat: HerdrArchivedChat) => chat.id)
          if (this.searching) {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                LoadingProgress().width(14).height(14)
                Text($r('app.string.archive_searching_contents')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
              }.padding(Tokens.spaceMd)
            }
          } else if (this.hits.note.length > 0 && this.query.trim().length >= 2) {
            ListItem() {
              Text(this.hits.note).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
                .textAlign(TextAlign.Center).width('100%').padding(Tokens.spaceMd)
            }
          }
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private chatRow(chat: HerdrArchivedChat) {
    Column({ space: 4 }) {
      Row({ space: Tokens.spaceSm }) {
        Text(this.busyID === chat.id ? $r('app.string.archive_opening') : chat.displayTitle())
          .fontSize(this.fs(Tokens.textBody)).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button('⋯').fontSize(18).width(32).height(30).fontColor(this.secondary())
          .backgroundColor(Color.Transparent).accessibilityText($r('app.string.archive_options'))
          .bindMenu(this.archiveMenu(chat))
      }
      Text(this.chatSnippet(chat))
        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary())
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
    }
    .alignItems(HorizontalAlign.Start).width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: 10, bottom: 10 })
    .onClick(() => { this.reopen(chat); })
  }

  @Builder
  private archiveMenu(chat: HerdrArchivedChat) {
    Menu() {
      MenuItem({ content: $r('app.string.archive_reopen') }).onClick(() => { this.reopen(chat); })
      MenuItem({ content: $r('app.string.archive_forget') }).onClick(() => { this.forget(chat); })
    }
  }

  private chatSubtitle(chat: HerdrArchivedChat): string {
    const parts: string[] = [];
    if (chat.workspace.length > 0) parts.push(chat.workspace);
    if (chat.agent.length > 0) parts.push(chat.agent);
    return parts.join(' · ');
  }

  private chatSnippet(chat: HerdrArchivedChat): string {
    const snippet = this.hits.said.get(chat.id);
    return snippet !== undefined && this.query.trim().length >= 2 ? snippet : this.chatSubtitle(chat);
  }

  private visibleChats(): HerdrArchivedChat[] {
    const chats = this.archive?.chats ?? [];
    const asked = this.query.trim().toLowerCase();
    if (asked.length === 0) return chats;
    return chats.filter((chat: HerdrArchivedChat) => {
      const local = `${chat.displayTitle()} ${chat.workspace} ${chat.tab} ${chat.agent}`.toLowerCase().indexOf(asked) >= 0;
      return local || this.hits.said.has(chat.id);
    });
  }

  private scheduleSearch(query: string): void {
    this.searchSequence += 1;
    const sequence = this.searchSequence;
    if (this.searchTimer !== -1) clearTimeout(this.searchTimer);
    const asked = query.trim();
    if (asked.length < 2 || this.archive === undefined || this.herdr === undefined) {
      this.searching = false;
      this.hits = new HerdrArchiveHits();
      this.searchTimer = -1;
      return;
    }
    this.searching = true;
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.search(asked, sequence);
    }, 300);
  }

  private async search(query: string, sequence: number): Promise<void> {
    const client = this.herdr;
    const archive = this.archive;
    if (client === undefined || archive === undefined) return;
    const ids: string[] = archive.chats.map((chat: HerdrArchivedChat) => chat.id);
    const hits = await client.searchArchive(query, ids);
    if (sequence !== this.searchSequence) return;
    this.hits = hits;
    this.searching = false;
  }

  private async load(): Promise<void> {
    const sequence = ++this.archiveSequence;
    const client = this.herdr;
    if (client === undefined) {
      if (sequence !== this.archiveSequence) return;
      this.loading = false;
      this.failure = 'Connect to a computer with herdr to view archived chats.';
      return;
    }
    this.loading = true;
    this.failure = '';
    try {
      const archive = await client.archivedChats();
      if (sequence !== this.archiveSequence) return;
      this.archive = archive;
      this.failure = '';
      if (this.query.trim().length >= 2) this.scheduleSearch(this.query);
    } catch (error) {
      if (sequence !== this.archiveSequence) return;
      this.failure = (error as Error).message;
    } finally {
      if (sequence === this.archiveSequence) this.loading = false;
    }
  }

  private async reopen(chat: HerdrArchivedChat): Promise<void> {
    const client = this.herdr;
    if (client === undefined || this.busyID.length > 0) return;
    this.busyID = chat.id;
    this.failure = '';
    try {
      const paneID = await client.reopenArchived(chat);
      await this.load();
      this.onOpenPane?.(paneID);
    } catch (error) {
      this.failure = (error as Error).message;
      this.getUIContext().showAlertDialog({ title: $r('app.string.archive_reopen_failed'), message: this.failure,
        autoCancel: true, primaryButton: { value: 'OK', action: () => {} } });
    } finally {
      this.busyID = '';
    }
  }

  private async forget(chat: HerdrArchivedChat): Promise<void> {
    const client = this.herdr;
    if (client === undefined || this.busyID.length > 0) return;
    this.busyID = chat.id;
    try {
      await client.forgetArchived(chat);
      await this.load();
    } catch (error) {
      this.failure = (error as Error).message;
      this.getUIContext().showAlertDialog({ title: $r('app.string.archive_forget_failed'), message: this.failure,
        autoCancel: true, primaryButton: { value: 'OK', action: () => {} } });
    } finally {
      this.busyID = '';
    }
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private fs(size: number): number { return Math.round(size * SettingsStore.textSizeScale() * 10) / 10; }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.themeMode === 'dark') return true;
    if (this.themeMode === 'light') return false;
    return systemDark(context);
  }
}
