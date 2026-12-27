import { WorkspaceClient, FolderListing, FolderEntry, GitStatus, GitChange } from '../../core/networking/WorkspaceClient';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';

/**
 * One chat's project as the desktop's workspace panel: the project's Files and
 * its Changes (the git status and a path's diff).
 *
 * Behaviour reference: `android-native/.../artifacts/WorkspacePageView.kt` /
 * `FilePreviewView.kt` / `FileChangesView.kt` and iOS
 * `Artifacts/WorkspacePageView.swift` / `FilePreviewView.swift` /
 * `FileChangesView.swift`, reduced to the two panels a phone needs (Files, and
 * Changes with a unified diff). The routes live in `WorkspaceClient`.
 *
 * Not ported here: the Browser / Terminal / Screen panels (the pane terminal
 * lives in the herdr agent chat; screen streaming and the in-app browser are
 * their own surfaces).
 */
@Component
export struct WorkspaceView {
  /** The project this chat runs in; empty for a chat with no project. */
  workspaceId: string = '';
  /** The folder the Files panel starts at (the project's path). */
  startPath: string = '';
  /** The client, supplied by the shell (plain property: `@Prop` deep-copies
   *  class instances and loses their methods). */
  client: WorkspaceClient | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private tab: string = 'files';
  @State private listing: FolderListing | undefined = undefined;
  @State private currentPath: string = '';
  @State private fileContent: string | undefined = undefined;
  @State private filePath: string = '';
  @State private status: GitStatus = new GitStatus();
  @State private diffText: string = '';
  @State private diffPath: string = '';
  @State private loading: boolean = false;
  @State private error: string = '';

  aboutToAppear(): void {
    this.currentPath = this.startPath;
    this.loadFolder(this.startPath);
    this.loadStatus();
  }

  private loadFolder(path: string): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.loading = true;
    client.browse(path)
      .then((listing: FolderListing | undefined) => {
        this.loading = false;
        if (listing === undefined) {
          this.error = 'Could not read this folder.';
          return;
        }
        this.listing = listing;
        this.currentPath = listing.path.length > 0 ? listing.path : path;
        this.error = '';
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message.length > 0 ? e.message : 'Could not read this folder.';
      });
  }

  /**
   * Tapping a row: a folder opens in the Files list, a file opens in the
   * preview. The host's `/api/fs/browse` answer carries only a name and a path
   * (no directory flag, as on Android), so the folder is tried first: a 400
   * from the browse route means it is a file, and the file route answers.
   */
  private openEntry(entry: FolderEntry): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.loading = true;
    client.browse(entry.path)
      .then((listing: FolderListing | undefined) => {
        if (listing !== undefined) {
          this.loading = false;
          this.listing = listing;
          this.currentPath = listing.path;
          this.fileContent = undefined;
          this.filePath = '';
          this.error = '';
          return;
        }
        client.readFile(entry.path)
          .then((content: string | undefined) => {
            this.loading = false;
            if (content === undefined) {
              this.error = 'Could not open this entry.';
              return;
            }
            this.filePath = entry.path;
            this.fileContent = content;
            this.error = '';
          })
          .catch((e: Error) => {
            this.loading = false;
            this.error = e.message.length > 0 ? e.message : 'Could not read this file.';
          });
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message.length > 0 ? e.message : 'Could not read this folder.';
      });
  }

  private loadStatus(): void {
    const client = this.client;
    if (client === undefined || this.workspaceId.length === 0) {
      return;
    }
    client.gitStatus(this.workspaceId)
      .then((status: GitStatus) => {
        this.status = status;
      })
      .catch(() => {
        Logger.warn('could not read the git status');
      });
  }

  private openDiff(change: GitChange): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.loading = true;
    client.diff(this.workspaceId, change.path, change.staged)
      .then((text: string) => {
        this.loading = false;
        this.diffPath = change.path;
        this.diffText = text.length > 0 ? text : `(no diff text for ${change.path})`;
        this.error = '';
      })
      .catch((e: Error) => {
        this.loading = false;
        this.error = e.message.length > 0 ? e.message : 'Could not read the diff.';
      });
  }

  build() {
    Column({ space: 6 }) {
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
        Text(this.status.branch.length > 0 ? `Workspace · ${this.status.branch}` : 'Workspace')
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      // Files / Changes, as the desktop's workspace tabs.
      Row({ space: 6 }) {
        Button('Files')
          .fontSize(Tokens.textCaption)
          .height(32)
          .borderRadius(9)
          .fontColor(this.tab === 'files'
            ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            : this.secondary())
          .backgroundColor(this.tab === 'files'
            ? (this.dark() ? Palette.primaryDark : Palette.primary)
            : Color.Transparent)
          .onClick(() => {
            this.tab = 'files';
          })
        Button(`Changes ${this.status.changes().length}`)
          .fontSize(Tokens.textCaption)
          .height(32)
          .borderRadius(9)
          .fontColor(this.tab === 'changes'
            ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            : this.secondary())
          .backgroundColor(this.tab === 'changes'
            ? (this.dark() ? Palette.primaryDark : Palette.primary)
            : Color.Transparent)
          .onClick(() => {
            this.tab = 'changes';
            this.loadStatus();
          })
        Blank()
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })

      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.danger())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }

      if (this.tab === 'files') {
        this.filesPanel()
      } else {
        this.changesPanel()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private filesPanel() {
    if (this.fileContent !== undefined) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Button('‹')
            .fontSize(18)
            .width(30)
            .height(30)
            .borderRadius(15)
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.fileContent = undefined;
              this.filePath = '';
              this.loadFolder(dirname(this.filePath));
            })
          Text(basename(this.filePath))
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        Scroll() {
          Text(this.fileContent)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(this.fg())
            .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      .width('100%')
      .layoutWeight(1)
    } else {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.currentPath.length > 0 ? shortenPath(this.currentPath) : 'Files')
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.loading) {
            LoadingProgress()
              .width(16)
              .height(16)
          }
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: 4 })
        List() {
          ForEach(this.listing !== undefined ? this.listing.entries : [], (entry: FolderEntry) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(entry.isDirectory ? '▸' : '·')
                  .fontSize(Tokens.textCaption)
                  .fontColor(this.secondary())
                  .width(14)
                Text(entry.name)
                  .fontSize(Tokens.textBody)
                  .fontColor(this.fg())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
              .onClick(() => {
                this.openEntry(entry);
              })
            }
          }, (entry: FolderEntry) => entry.path)
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  private changesPanel() {
    if (this.diffPath.length > 0) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Button('‹')
            .fontSize(18)
            .width(30)
            .height(30)
            .borderRadius(15)
            .fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.diffPath = '';
              this.diffText = '';
            })
          Text(this.diffPath)
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        Scroll() {
          Text(this.diffText)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(this.fg())
            .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      .width('100%')
      .layoutWeight(1)
    } else if (!this.status.isGitRepo) {
      Text(this.workspaceId.length === 0
        ? 'This chat has no project, so there is nothing to show here.'
        : 'This project is not a git repository.')
        .fontSize(Tokens.textBody)
        .fontColor(this.secondary())
        .textAlign(TextAlign.Center)
        .width('100%')
        .layoutWeight(1)
        .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg })
    } else if (this.status.changes().length === 0) {
      Text('Nothing changed.')
        .fontSize(Tokens.textBody)
        .fontColor(this.secondary())
        .width('100%')
        .layoutWeight(1)
        .padding({ top: Tokens.spaceLg })
        .textAlign(TextAlign.Center)
    } else {
      List() {
        ForEach(this.status.changes(), (change: GitChange) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(change.status.length > 0 ? change.status : '?')
                .fontSize(Tokens.textCaption)
                .fontFamily('monospace')
                .fontColor(change.staged ? this.fg() : this.secondary())
                .width(18)
              Text(change.path)
                .fontSize(Tokens.textBody)
                .fontColor(this.fg())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (change.staged) {
                Text('staged')
                  .fontSize(10)
                  .fontColor(this.secondary())
              }
            }
            .width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
            .onClick(() => {
              this.openDiff(change);
            })
          }
        }, (change: GitChange) => `${change.staged ? 's' : 'u'}:${change.path}`)
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  private fg(): string {
    return this.dark() ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private danger(): string {
    return this.dark() ? '#f28b82' : '#d64545';
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}

/** The last path segment, for a file's title. */
function basename(path: string): string {
  const at = path.lastIndexOf('/');
  return at < 0 ? path : path.substring(at + 1);
}

/** The folder above a file. */
function dirname(path: string): string {
  const at = path.lastIndexOf('/');
  return at <= 0 ? path : path.substring(0, at);
}

/** A folder path shortened from the left with `~/`, for a header line. */
function shortenPath(path: string): string {
  const parts = path.split('/');
  if (parts.length <= 3) {
    return path;
  }
  return `…/${parts.slice(parts.length - 2).join('/')}`;
}
