import { TrashedThread } from '../../core/networking/AlmaApi';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

/** Status-preserving response from the host, so a legacy 404 stays distinct
 *  from a supported but empty trash list. */
export class TrashedLoadResult {
  status: number = 0;
  rows: TrashedThread[] = [];
  message: string = '';
}

/** A host restore or permanent-delete response. Non-2xx results stay visible
 *  to the page instead of being reduced to `false`. */
export class TrashedActionResult {
  status: number = 0;
  message: string = '';
}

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
  loadTrash: (() => Promise<TrashedThread[] | TrashedLoadResult>) | undefined = undefined;
  /** `POST /api/trash/threads/:id/restore`, supplied by the shell. */
  onRestore: ((id: string) => Promise<boolean | TrashedActionResult>) | undefined = undefined;
  /** `DELETE /api/trash/threads/:id`, supplied by the shell. */
  onPurge: ((id: string) => Promise<boolean | TrashedActionResult>) | undefined = undefined;
  /** Incremented when another device changes Recently Deleted. */
  @Prop @Watch('deletedTickChanged') deletedTick: number = 0;
  onClose: (() => void) | undefined = undefined;

  @State private rows: TrashedThread[] = [];
  @State private loading: boolean = true;
  @State private refreshing: boolean = false;
  @State private loadFailed: boolean = false;
  @State private failed: string = '';
  @State private unsupported: boolean = false;
  /** The chat a restore or delete is on its way for. */
  @State private busy: string = '';

  aboutToAppear(): void {
    this.reload();
  }

  private deletedTickChanged(): void {
    this.reload(true);
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 44,
          immersive: true, tint: this.fg(), dark: this.dark(), label: 'Back', onTap: () => { this.onClose?.(); } })
        Text('Recently Deleted')
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      Refresh({ refreshing: this.refreshing }) {
        List() {
          if (this.loading) {
            ListItem() {
              Column() {
                LoadingProgress()
                  .width(28)
                  .height(28)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
            .height('100%')
          } else if (this.loadFailed) {
            ListItem() {
              Column({ space: 10 }) {
                Text($r('app.string.threads_trash_load_error_title'))
                  .fontSize(Tokens.textBody)
                  .fontColor(this.fg())
                if (this.failed.length > 0) {
                  Text(this.failed)
                    .fontSize(Tokens.textCaption)
                    .fontColor(this.secondary())
                    .textAlign(TextAlign.Center)
                    .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
                }
                Button('Try again')
                  .fontSize(Tokens.textBody)
                  .constraintSize({ minHeight: 44 })
                  .borderRadius(10)
                  .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
                  .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
                  .onClick(() => {
                    this.reload();
                  })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
            .height('100%')
          } else if (this.rows.length === 0) {
            ListItem() {
              Column({ space: 8 }) {
                Text('No Recently Deleted Chats')
                  .fontSize(Tokens.textBody)
                  .fontColor(this.secondary())
                if (this.unsupported) {
                  Text($r('app.string.threads_trash_unsupported'))
                    .fontSize(Tokens.textCaption)
                    .fontColor(this.secondary())
                    .textAlign(TextAlign.Center)
                    .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
                }
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
            .height('100%')
          } else {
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
                .accessibilityGroup(true)
                .accessibilityText(`${row.displayTitle()}, ${TrashedThread.daysLeftLabel(row.daysLeft())}`)
                .accessibilityDescription(this.busy.length > 0 ? 'Please wait' : 'Show restore or delete options')
                .onClick(() => {
                  if (this.busy.length === 0) {
                    this.rowActions(row);
                  }
                })
              }
              .swipeAction({
                start: { builder: () => { this.restoreSwipeAction(row); } },
                end: { builder: () => { this.purgeSwipeAction(row); } }
              })
            }, (row: TrashedThread) => row.id)
          }
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .onRefreshing(() => { this.reload(true); })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private restoreSwipeAction(row: TrashedThread) {
    Row() {
      Text($r('app.string.threads_trash_swipe_restore'))
        .fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium)
        .fontColor('#ffffff')
    }
    .width(84)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.dark() ? '#5b7b68' : '#557461')
    .accessibilityGroup(true)
    .onClick(() => this.restore(row))
  }

  @Builder
  private purgeSwipeAction(row: TrashedThread) {
    Row() {
      Text($r('app.string.threads_trash_swipe_delete_now'))
        .fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium)
        .fontColor('#ffffff')
    }
    .width(96)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(Palette.destructive)
    .accessibilityGroup(true)
    .onClick(() => this.confirmPurge(row))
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

  private reload(refresh: boolean = false): void {
    const load = this.loadTrash;
    if (load === undefined) {
      this.loading = false;
      this.refreshing = false;
      this.loadFailed = true;
      return;
    }
    this.refreshing = refresh;
    if (!refresh) {
      this.loading = true;
    }
    this.failed = '';
    this.loadFailed = false;
    this.unsupported = false;
    load()
      .then((answer: TrashedThread[] | TrashedLoadResult) => {
        const result = answer instanceof TrashedLoadResult ? answer : undefined;
        if (result !== undefined && (result.status < 200 || result.status > 299)) {
          this.loading = false;
          this.refreshing = false;
          if (result.status === 404) {
            this.rows = [];
            this.unsupported = true;
          } else if (this.rows.length === 0) {
            this.loadFailed = true;
            this.failed = result.message;
          }
          return;
        }
        const rows = result === undefined ? answer as TrashedThread[] : result.rows;
        // Android sorts deleted chats newest first. Missing or invalid dates
        // fall to the end, matching its Instant.EPOCH fallback.
        this.rows = rows.slice().sort((a: TrashedThread, b: TrashedThread) => {
          const aDate = Date.parse(a.deletedAt);
          const bDate = Date.parse(b.deletedAt);
          const aTime = Number.isNaN(aDate) ? 0 : aDate;
          const bTime = Number.isNaN(bDate) ? 0 : bDate;
          return bTime - aTime;
        });
        this.loading = false;
        this.refreshing = false;
        this.loadFailed = false;
      })
      .catch((error: Error) => {
        this.loading = false;
        this.refreshing = false;
        if (this.rows.length === 0) {
          this.loadFailed = true;
          this.failed = error.message;
        }
      });
  }

  private restore(row: TrashedThread): void {
    const act = this.onRestore;
    if (act === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = row.id;
    act(row.id)
      .then((answer: boolean | TrashedActionResult) => {
        this.busy = '';
        const result = answer instanceof TrashedActionResult ? answer : undefined;
        const status = result === undefined ? (answer ? 200 : 0) : result.status;
        const message = result?.message ?? '';
        if (status >= 200 && status <= 299) {
          this.rows = this.rows.filter((r: TrashedThread) => r.id !== row.id);
        } else {
          // Already gone (restored elsewhere, or its 30 days ran out): catch up.
          this.reload();
          this.showActionFailure(true, message);
        }
      })
      .catch((error: Error) => {
        this.busy = '';
        Logger.warn(`could not restore the chat: ${error.message}`);
        this.showActionFailure(true, error.message);
      });
  }

  private purge(row: TrashedThread): void {
    const act = this.onPurge;
    if (act === undefined || this.busy.length > 0) {
      return;
    }
    this.busy = row.id;
    act(row.id)
      .then((answer: boolean | TrashedActionResult) => {
        this.busy = '';
        const result = answer instanceof TrashedActionResult ? answer : undefined;
        const status = result === undefined ? (answer ? 200 : 0) : result.status;
        const message = result?.message ?? '';
        if (status >= 200 && status <= 299) {
          this.rows = this.rows.filter((r: TrashedThread) => r.id !== row.id);
        } else if (status === 404) {
          // iOS treats an already-purged row as gone; Android shows its API
          // error. Keep the iOS behavior for this existing platform difference.
          this.rows = this.rows.filter((r: TrashedThread) => r.id !== row.id);
        } else {
          this.reload();
          this.showActionFailure(false, message);
        }
      })
      .catch((error: Error) => {
        this.busy = '';
        Logger.warn(`could not delete the chat for good: ${error.message}`);
        this.showActionFailure(false, error.message);
      });
  }

  private showActionFailure(restore: boolean, message: string): void {
    this.getUIContext().showAlertDialog({
      title: restore ? $r('app.string.threads_trash_restore_error_title') : $r('app.string.threads_trash_delete_error_title'),
      message: message,
      autoCancel: true,
      primaryButton: { value: 'OK', action: () => {} }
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
