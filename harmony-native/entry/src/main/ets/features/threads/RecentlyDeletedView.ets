import { TrashedThread } from '../../core/networking/AlmaApi';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

/**
 * Recently Deleted: chats deleted on the list wait on the host for 30 days
 * (`GET /api/trash/threads`), to restore or delete for good before then.
 *
 * Behaviour reference: `ios-native/Alma/Threads/RecentlyDeletedView.swift`
 * and `android-native/.../threads/RecentlyDeleted.kt`: a row says how long
 * it has left; tapping asks Restore or Delete Now (which asks again).
 */
@Component
export struct RecentlyDeletedView {
  /** `GET /api/trash/threads`, supplied by the shell. */
  loadTrash: (() => Promise<TrashedThread[]>) | undefined = undefined;
  /** `POST /api/trash/threads/:id/restore`, supplied by the shell. */
  onRestore: ((id: string) => Promise<boolean>) | undefined = undefined;
  /** `DELETE /api/trash/threads/:id`, supplied by the shell. */
  onPurge: ((id: string) => Promise<boolean>) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private rows: TrashedThread[] = [];
  @State private loading: boolean = true;
  @State private failed: string = '';
  /** The chat a restore or delete is on its way for. */
  @State private busy: string = '';

  aboutToAppear(): void {
    this.reload();
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('‹')
          .fontSize(22)
          .width(36)
          .height(36)
          .borderRadius(18)
          .fontColor(this.fg())
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.onClose?.();
          })
        Text('Recently Deleted')
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.failed.length > 0) {
        Column({ space: 10 }) {
          Text("Couldn't Load Recently Deleted")
            .fontSize(Tokens.textBody)
            .fontColor(this.fg())
          Text(this.failed)
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .textAlign(TextAlign.Center)
            .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
          Button('Try again')
            .fontSize(Tokens.textBody)
            .height(40)
            .borderRadius(10)
            .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
            .onClick(() => {
              this.reload();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.rows.length === 0) {
        Column({ space: 8 }) {
          Text('No Recently Deleted Chats')
            .fontSize(Tokens.textBody)
            .fontColor(this.secondary())
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.rows, (row: TrashedThread) => {
            ListItem() {
              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(row.displayTitle())
                    .fontSize(Tokens.textBody)
                    .fontColor(this.fg())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(TrashedThread.daysLeftLabel(row.daysLeft()))
                    .fontSize(Tokens.textCaption)
                    .fontColor(this.secondary())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (this.busy === row.id) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                }
              }
              .width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 12, bottom: 12 })
              .onClick(() => {
                if (this.busy.length === 0) {
                  this.rowActions(row);
                }
              })
            }
          }, (row: TrashedThread) => row.id)
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  /** Tapped: Restore, or Delete Now (which asks again). */
  private rowActions(row: TrashedThread): void {
    const sheets: SheetInfo[] = [
      {
        title: 'Restore',
        action: () => {
          this.restore(row);
        }
      },
      {
        title: 'Delete Now',
        action: () => {
          this.confirmPurge(row);
        }
      }
    ];
    this.getUIContext().showActionSheet({
      title: row.displayTitle(),
      message: 'Choose an action',
      autoCancel: true,
      confirm: {
        value: 'Cancel',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  /** The second ask before a chat goes for good, as both clients show. */
  private confirmPurge(row: TrashedThread): void {
    this.getUIContext().showAlertDialog({
      title: 'Delete Now?',
      message: "This chat will be deleted for good. This can't be undone.",
      autoCancel: true,
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Delete',
        action: () => {
          this.purge(row);
        }
      }
    });
  }

  private reload(): void {
    const load = this.loadTrash;
    if (load === undefined) {
      this.loading = false;
      return;
    }
    this.loading = true;
    this.failed = '';
    load()
      .then((rows: TrashedThread[]) => {
        this.rows = rows;
        this.loading = false;
      })
      .catch(() => {
        this.loading = false;
        this.failed = 'Not connected to the computer.';
      });
  }

  private restore(row: TrashedThread): void {
    const act = this.onRestore;
    if (act === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = row.id;
    act(row.id)
      .then((ok: boolean) => {
        this.busy = '';
        if (ok) {
          this.rows = this.rows.filter((r: TrashedThread) => r.id !== row.id);
        } else {
          // Already gone (restored elsewhere, or its 30 days ran out): catch up.
          this.reload();
        }
      })
      .catch(() => {
        this.busy = '';
        Logger.warn('could not restore the chat');
      });
  }

  private purge(row: TrashedThread): void {
    const act = this.onPurge;
    if (act === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = row.id;
    act(row.id)
      .then((ok: boolean) => {
        this.busy = '';
        if (ok) {
          this.rows = this.rows.filter((r: TrashedThread) => r.id !== row.id);
        } else {
          this.reload();
        }
      })
      .catch(() => {
        this.busy = '';
        Logger.warn('could not delete the chat for good');
      });
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
