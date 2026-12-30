import { IncomingShare, SharedFile } from '../../platform/ShareInbox';
import { ThreadSummary } from '../../core/networking/AlmaApi';
import { Palette, Tokens } from '../../design/Tokens';

/** Searchable destination picker for content received through Share Kit. */
@Component
export struct ShareTargetPicker {
  @Prop share: IncomingShare = new IncomingShare();
  @Prop threads: ThreadSummary[] = [];
  @Prop personalThreadId: string = '';
  @Prop dark: boolean = false;
  onCancel: (() => void) | undefined = undefined;
  /** Empty id means create a new conversation. */
  onPick: ((threadId: string) => void) | undefined = undefined;

  @State private query: string = '';

  aboutToAppear(): void {
    this.query = '';
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Button($r('app.string.share_cancel'))
          .height(36).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .backgroundColor(Color.Transparent).onClick(() => { this.onCancel?.(); })
        Text($r('app.string.share_send_to'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).textAlign(TextAlign.Center)
        Blank().width(52)
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })

      this.preview()

      TextInput({ text: this.query, placeholder: $r('app.string.share_search') })
        .width('100%').height(44).fontSize(Tokens.textBody).fontColor(this.fg())
        .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        .onChange((value: string) => { this.query = value; })

      if (this.filteredThreads().length === 0 && this.query.trim().length > 0) {
        Column() {
          Text($r('app.string.share_no_results'))
            .fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        List() {
          if (this.query.trim().length === 0) {
            ListItem() {
              this.destinationRow('', '', 'new')
            }
            if (this.personalThreadId.length > 0) {
              ListItem() { this.destinationRow(this.personalThreadId, 'Alma', 'personal') }
            }
          }
          ForEach(this.filteredThreads(), (thread: ThreadSummary) => {
            ListItem() {
              this.destinationRow(thread.id,
                thread.title.trim().length > 0 ? thread.title : 'Untitled', 'chat')
            }
          }, (thread: ThreadSummary) => thread.id)
        }
        .width('100%').layoutWeight(1).divider({ strokeWidth: 0 })
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private preview() {
    Column({ space: 5 }) {
      if (this.share.text.trim().length > 0) {
        Text(this.share.text.trim()).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
      ForEach(this.share.files.slice(0, 4), (file: SharedFile) => {
        Text(`▤  ${file.filename}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }, (file: SharedFile, index: number) => `${index}-${file.filename}`)
      if (this.share.files.length > 4) {
        Text(`+${this.share.files.length - 4}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
  }

  @Builder
  private destinationRow(id: string, title: string, kind: string) {
    Row({ space: Tokens.spaceSm }) {
      if (kind === 'new') {
        SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(19).fontColor([Palette.primary])
      } else if (kind === 'personal') {
        SymbolGlyph($r('sys.symbol.envelope')).fontSize(19).fontColor([Palette.primary])
      } else {
        SymbolGlyph($r('sys.symbol.doc_text')).fontSize(19).fontColor([Palette.primary])
      }
      if (kind === 'new') {
        Text($r('app.string.share_new_chat')).fontSize(Tokens.textBody).fontColor(this.fg())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      } else {
        Text(title).fontSize(Tokens.textBody).fontColor(this.fg())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }
    }
    .width('100%').height(48).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    .onClick(() => { this.onPick?.(id); })
  }

  private filteredThreads(): ThreadSummary[] {
    const query = this.query.trim().toLocaleLowerCase();
    const rows = this.threads
      .filter((thread: ThreadSummary) => !thread.isBackgroundRun && !thread.isArchived() &&
        thread.id !== this.personalThreadId)
      .sort((a: ThreadSummary, b: ThreadSummary) => b.updatedAt.localeCompare(a.updatedAt));
    if (query.length === 0) {
      return rows.slice(0, 40);
    }
    return rows.filter((thread: ThreadSummary) => thread.title.toLocaleLowerCase().includes(query));
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }
}
