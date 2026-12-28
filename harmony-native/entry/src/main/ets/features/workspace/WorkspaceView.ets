import { preferences } from '@kit.ArkData';
import { WorkspaceClient, WorkspaceRequestError, GitStatus, GitChange } from '../../core/networking/WorkspaceClient';
import { HostTransport } from '../../core/networking/HostTransport';
import { Wire } from '../../core/herdr/HerdrModels';
import { LiveWorkspaceConnection } from '../../core/workspace/LiveWorkspaceConnection';
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import { WorkspaceFileNode, WorkspaceFilePath, WorkspaceFileTree } from '../../core/workspace/WorkspaceFiles';
import { WorkspaceChangeGroup } from '../../core/workspace/WorkspaceFileChanges';
import { AppSettings, Feature } from '../../core/settings/AppSettings';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';
import { WorkspaceFilePreview } from './WorkspaceFilePreview';
import { WorkspaceTerminalView } from './WorkspaceTerminalView';
import { WorkspaceBrowserView } from './WorkspaceBrowserView';
import { WorkspaceScreenView } from './WorkspaceScreenView';
import { WorkspaceChangeDetail } from './WorkspaceChangeDetail';

const SHOW_HIDDEN_KEY = 'workspace.showHidden';

/** One chat's project. Files follows the mobile Artifacts/WorkspaceSheet. */
@Component
export struct WorkspaceView {
  /** The project this chat runs in; empty for a chat with no project. */
  workspaceId: string = '';
  /** Project name fallback from the chat header's known workspace path. */
  startPath: string = '';
  /** The client, supplied by the shell (plain property: `@Prop` deep-copies
   *  class instances and loses their methods). */
  client: WorkspaceClient | undefined = undefined;
  /** The paired transport for the Terminal tab's own socket; the shell owns
   *  it. */
  transport: HostTransport | undefined = undefined;
  /** The chat's own title, shown as the sheet's name. A temporary project's
   *  folder is named after its id (`chat-my44wnlp`), so the folder's basename
   *  is a poor title; iOS keeps the chat's name here. */
  threadTitle: string = '';
  /** The chat these terminals belong to (the terminal listing is per thread). */
  threadId: string = '';
  /** The host's settings, for which tabs the user has shown (Terminal hides
   *  when Features to Show turned it off, as both phones do). */
  hostSettings: AppSettings | undefined = undefined;
  /** Mirrored from SettingsStore so a theme change repaints the terminal. */
  themeMode: string = 'system';
  /** The chat's terminal broadcasts, passed straight to the Terminal tab. */
  terminalNotice: TerminalNotice = TerminalNotice.none();
  @Prop canShowScreen: boolean = false;
  @Prop screenOpen: boolean = false;
  @Prop @Watch('turnChanged') turnRevision: number = 0;
  encrypted: boolean = false;
  back: ThreadHomeBack | undefined = undefined;
  onScreen: ((open: boolean) => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;

  @State private tab: string = 'files';
  @State private tree: WorkspaceFileTree | undefined = undefined;
  @State private folderPath: string = '';
  @State private filePath: string = '';
  @State private previewRevision: number = 0;
  @State private filesLoading: boolean = false;
  @State private filesError: string = '';
  @State private workspaceMissing: boolean = false;
  @State private showHidden: boolean = false;
  @State private status: GitStatus = new GitStatus();
  @State private changeGroups: WorkspaceChangeGroup[] = [];
  @State private changePath: string = '';
  @State private changesLoading: boolean = false;
  @State private changesError: string = '';
  @State private diffText: string = '';
  @State private diffPath: string = '';
  @State private error: string = '';
  @State private browserAddress: string = '';
  private settings: preferences.Preferences | undefined = undefined;
  private filesRequest: number = 0;
  private statusRequest: number = 0;
  private changesRequest: number = 0;
  private diffRequest: number = 0;
  private fileWatch: LiveWorkspaceConnection | undefined = undefined;
  private fileRefresh: number = -1;
  private watchedOnce: boolean = false;

  aboutToAppear(): void {
    if (this.back !== undefined) {
      this.back.handle = () => this.goBack();
    }
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      try {
        this.settings = preferences.getPreferencesSync(context, { name: 'alma.workspace' });
        this.showHidden = this.settings.getSync(SHOW_HIDDEN_KEY, false) === true;
      } catch (e) {
        Logger.warn('Could not read workspace preferences.');
      }
    }
    this.loadFiles();
    if (this.featureShown(Feature.Git.id)) {
      this.loadChanges();
    }
    this.watchFiles();
  }

  aboutToDisappear(): void {
    if (this.back !== undefined) {
      this.back.handle = undefined;
    }
    this.filesRequest += 1;
    this.statusRequest += 1;
    this.changesRequest += 1;
    this.diffRequest += 1;
    this.fileWatch?.stop();
    this.fileWatch = undefined;
    if (this.fileRefresh !== -1) {
      clearTimeout(this.fileRefresh);
      this.fileRefresh = -1;
    }
  }

  private watchFiles(): void {
    if (this.transport === undefined || this.workspaceId.length === 0) {
      return;
    }
    this.fileWatch = new LiveWorkspaceConnection(this.transport, '/ws/workspace/' + encodeURIComponent(this.workspaceId),
      () => {
        if (this.watchedOnce) {
          this.refreshOpenFile();
          if (this.showHidden) {
            this.loadFiles();
          }
        }
        this.watchedOnce = true;
      },
      () => {},
      (packet: string | ArrayBuffer) => {
        if (typeof packet === 'string') {
          this.applyFileEvent(packet);
        }
      });
    this.fileWatch.start();
  }

  private applyFileEvent(packet: string): void {
    const event = Wire.parseObject(packet);
    if (event === undefined) {
      return;
    }
    if (Wire.str(event, 'type') === 'file_tree_sync' && !this.showHidden) {
      const tree = WorkspaceFileTree.from(event);
      if (tree !== undefined) {
        this.filesRequest += 1;
        tree.workspacePath = this.tree?.workspacePath || this.startPath;
        this.tree = tree;
        this.filesLoading = false;
        this.filesError = '';
        this.workspaceMissing = false;
      }
    } else if (Wire.str(event, 'type') === 'file_change') {
      const path = Wire.str(event, 'path')?.replace(/\\/g, '/');
      if (this.filePath.length > 0 && (path === this.filePath || path === '' || path === '.'
        || (path !== undefined && this.filePath.startsWith(path + '/')))) {
        this.refreshOpenFile();
      }
      // The watcher sends the default tree. For the opt-in hidden-file view,
      // reload with the explicit REST option even when the default tree is unchanged.
      if (this.showHidden && this.fileRefresh === -1) {
        this.fileRefresh = setTimeout(() => {
          this.fileRefresh = -1;
          if (this.showHidden) {
            this.loadFiles();
          }
        }, 1000);
      }
    }
  }

  private refreshOpenFile(): void {
    if (this.filePath.length > 0) {
      this.previewRevision += 1;
    }
  }

  private goBack(): boolean {
    if (this.filePath.length > 0) {
      this.filePath = '';
    } else if (this.tab === 'files' && this.folderPath.length > 0) {
      this.folderPath = WorkspaceFilePath.parent(this.folderPath);
    } else if (this.tab === 'changes' && this.changePath.length > 0) {
      this.changePath = '';
    } else if (this.tab === 'git' && this.diffPath.length > 0) {
      this.closeDiff();
    } else if (this.tab === 'git') {
      this.tab = 'changes';
      this.error = '';
    } else {
      return false;
    }
    return true;
  }

  turnChanged(): void {
    if (this.featureShown(Feature.Git.id)) {
      this.loadChanges();
    }
  }

  private async loadChanges(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.threadId.length === 0) {
      return;
    }
    const request = ++this.changesRequest;
    this.changesLoading = true;
    this.changesError = '';
    try {
      const groups = await client.threadChanges(this.threadId);
      if (request === this.changesRequest) {
        this.changeGroups = groups;
      }
    } catch (error) {
      if (request === this.changesRequest) {
        this.changesError = (error as Error).message || 'Could not load the changes.';
      }
    } finally {
      if (request === this.changesRequest) {
        this.changesLoading = false;
      }
    }
  }

  private closeDiff(): void {
    this.diffRequest += 1;
    this.diffPath = '';
    this.diffText = '';
  }

  private async loadFiles(refresh: boolean = false): Promise<void> {
    if (this.workspaceId.length === 0) {
      return;
    }
    const client = this.client;
    if (client === undefined) {
      this.filesError = 'Not connected to your computer.';
      return;
    }
    const request = ++this.filesRequest;
    this.filesLoading = true;
    this.filesError = '';
    this.workspaceMissing = false;
    try {
      const tree = await client.files(this.workspaceId, this.showHidden, refresh);
      if (request === this.filesRequest) {
        this.tree = tree;
      }
    } catch (e) {
      if (request === this.filesRequest) {
        if (e instanceof WorkspaceRequestError && e.status === 404) {
          this.workspaceMissing = true;
          this.tree = undefined;
        } else {
          this.filesError = (e as Error).message || 'Could not read the project files.';
        }
      }
    } finally {
      if (request === this.filesRequest) {
        this.filesLoading = false;
      }
    }
  }

  private toggleHidden(): void {
    this.showHidden = !this.showHidden;
    this.tree = undefined;
    try {
      this.settings?.putSync(SHOW_HIDDEN_KEY, this.showHidden);
      this.settings?.flush().catch(() => Logger.warn('Could not save the hidden-files preference.'));
    } catch (e) {
      Logger.warn('Could not save the hidden-files preference.');
    }
    this.loadFiles();
  }

  private loadStatus(): void {
    const client = this.client;
    if (client === undefined || this.workspaceId.length === 0) {
      return;
    }
    const request = ++this.statusRequest;
    client.gitStatus(this.workspaceId)
      .then((status: GitStatus) => {
        if (request === this.statusRequest) {
          this.status = status;
        }
      })
      .catch((error: Error) => {
        if (request === this.statusRequest) {
          this.error = error.message || 'Could not read Git status.';
        }
      });
  }

  private openDiff(change: GitChange): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    const request = ++this.diffRequest;
    this.error = '';
    client.diff(this.workspaceId, change.path, change.staged)
      .then((text: string) => {
        if (request === this.diffRequest) {
          this.diffPath = change.path;
          this.diffText = text.length > 0 ? text : `(no diff text for ${change.path})`;
        }
      })
      .catch((e: Error) => {
        if (request === this.diffRequest) {
          this.error = e.message.length > 0 ? e.message : 'Could not read the diff.';
        }
      });
  }

  build() {
    Stack() {
      this.workspaceContent()
      if (this.screenOpen) {
        WorkspaceScreenView({
          dark: this.dark(),
          transport: this.transport,
          encrypted: this.encrypted,
          onClose: () => { this.onScreen?.(false); }
        })
      }
    }.width('100%').height('100%')
  }

  @Builder
  private workspaceContent() {
    Column({ space: 6 }) {
      if (this.filePath.length > 0) {
        WorkspaceFilePreview({
          path: this.filePath,
          revision: this.previewRevision,
          readText: this.client === undefined ? undefined : (path: string) => this.client!.fileContent(this.workspaceId, path),
          readBytes: this.client === undefined ? undefined : (path: string) => this.client!.fileBytes(this.workspaceId, path),
          startPreview: this.client === undefined ? undefined : (path: string) => this.client!.startStaticPreview(this.workspaceId, path),
          onOpenBrowser: this.featureShown(Feature.Browser.id) ? (address: string) => {
            this.browserAddress = address;
            this.filePath = '';
            this.tab = 'browser';
          } : undefined,
          onBack: () => { this.goBack(); }
        })
      } else if (this.tab === 'changes' && this.changePath.length > 0) {
        WorkspaceChangeDetail({
          path: this.changePath,
          dark: this.dark(),
          writes: this.changeGroups.find((group: WorkspaceChangeGroup) => group.path === this.changePath)?.writes ?? [],
          relativePath: this.selectedChangeFile(),
          onBack: () => { this.goBack(); },
          onOpenFile: (path: string) => { this.filePath = path; }
        })
      } else if (this.tab === 'files' && this.folderPath.length > 0) {
        Row({ space: 8 }) {
          Button('‹')
            .accessibilityText('Back')
            .fontSize(22)
            .width(36)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.goBack(); })
          Text(WorkspaceFilePath.basename(this.folderPath))
            .fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.fg())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm })
        this.filesPanel()
      } else {
        this.workspaceRoot()
      }
    }
    .width('100%')
    .height('100%')
    .visibility(this.screenOpen ? Visibility.Hidden : Visibility.Visible)
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private workspaceMenu() {
    Menu() {
      if (this.workspaceId.length > 0) {
        MenuItem({ content: 'Show Hidden Files' })
          .selectIcon(true)
          .selected(this.showHidden)
          .onClick(() => this.toggleHidden())
      }
      MenuItem({ content: 'Refresh' })
        .onClick(() => {
          this.loadFiles(true);
          if (this.featureShown(Feature.Git.id)) {
            this.loadChanges();
          }
          if (this.tab === 'git') {
            this.loadStatus();
          }
        })
      if (this.workspaceId.length > 0 && this.featureShown(Feature.Git.id)) {
        MenuItem({ content: 'Git Changes' }).onClick(() => {
          this.tab = 'git';
          this.closeDiff();
          this.error = '';
          this.loadStatus();
        })
      }
    }
  }

  @Builder
  private workspaceRoot() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.workspaceId.length > 0 || this.featureShown(Feature.Git.id)) {
          Button('⋯')
            .accessibilityText('More')
            .fontSize(22)
            .width(36)
            .height(36)
            .fontColor(this.fg())
            .backgroundColor(Color.Transparent)
            .bindMenu(this.workspaceMenu)
        }
        Text(this.threadTitle.length > 0
          ? this.threadTitle
          : (WorkspaceFilePath.basename(this.tree?.workspacePath || this.startPath) || 'Workspace'))
          .fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button('Done')
          .fontSize(Tokens.textBody)
          .height(36)
          .fontColor(this.fg())
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.onClose?.(); })
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      Scroll() {
        Row({ space: 6 }) {
          this.workspaceTab('files', 'Files')
          if (this.tab === 'changes' || this.featureShown(Feature.Git.id)) {
            this.workspaceTab('changes', 'Changes')
          }
          if (this.tab === 'git') {
            this.workspaceTab('git', 'Git Changes')
          }
          if (this.tab === 'browser' || this.featureShown(Feature.Browser.id)) {
            this.workspaceTab('browser', 'Browser')
          }
          if (this.tab === 'terminal' || this.featureShown(Feature.Terminal.id)) {
            this.workspaceTab('terminal', 'Terminal')
          }
          if (this.canShowScreen) {
            Button('Screen').height(32).borderRadius(9).fontSize(Tokens.textCaption)
              .fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .onClick(() => { this.onScreen?.(true); })
          }
        }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)

      if (this.tab === 'git' && this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.danger())
          .width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }

      if (this.tab === 'files') {
        this.filesPanel()
      } else if (this.tab === 'browser') {
        WorkspaceBrowserView({
          threadId: this.threadId,
          dark: this.dark(),
          transport: this.transport,
          initialAddress: this.browserAddress
        })
      } else if (this.tab === 'terminal') {
        WorkspaceTerminalView({
          workspaceId: this.workspaceId,
          threadId: this.threadId,
          transport: this.transport,
          themeMode: this.themeMode,
          notice: this.terminalNotice
        })
      } else if (this.tab === 'git') {
        this.gitChangesPanel()
      } else {
        this.threadChangesPanel()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private workspaceTab(tab: string, label: string) {
    Button(tab === 'changes' && this.changeGroups.length > 0 ? `Changes ${this.changeGroups.length}` : label)
      .fontSize(Tokens.textCaption).height(32).borderRadius(9)
      .fontColor(this.tab === tab
        ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.secondary())
      .backgroundColor(this.tab === tab ? (this.dark() ? Palette.primaryDark : Palette.primary) : Color.Transparent)
      .onClick(() => {
        if (this.tab !== tab) {
          this.browserAddress = '';
          this.tab = tab;
          this.closeDiff();
          this.changePath = '';
          this.error = '';
        }
      })
  }

  private featureShown(id: string): boolean {
    const settings = this.hostSettings;
    return settings === undefined || Feature.shows(settings.hiddenFeatures, id);
  }

  @Builder
  private filesPanel() {
    if (this.workspaceId.length === 0 || this.workspaceMissing) {
      this.filesMessage('No project', 'This chat has no project files to browse.')
    } else if (this.tree === undefined && this.filesLoading) {
      Column() {
        LoadingProgress().width(28).height(28)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.tree === undefined) {
      this.filesMessage('Couldn’t load files', this.filesError, true)
    } else if (this.tree.childrenAt(this.folderPath) === undefined) {
      this.filesMessage('Couldn’t load files', 'This folder is no longer in the project file list.', true)
    } else {
      Column({ space: 4 }) {
        if (this.filesError.length > 0) {
          Text(this.filesError)
            .fontColor(this.danger())
            .fontSize(Tokens.textCaption)
            .width('100%')
            .padding(Tokens.spaceMd)
        } else if (this.tree?.truncated === true && this.folderPath.length === 0) {
          Text('The computer returned part of this project’s file list.')
            .fontColor(this.secondary())
            .fontSize(Tokens.textCaption)
            .width('100%')
            .padding(Tokens.spaceMd)
        }
        Refresh({ refreshing: this.filesLoading }) {
          if (this.tree?.childrenAt(this.folderPath)?.length === 0) {
            Column({ space: 8 }) {
              Text('Empty folder')
                .fontSize(Tokens.textBody)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.fg())
              Text('Nothing here yet.')
                .fontSize(Tokens.textCaption)
                .fontColor(this.secondary())
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.tree?.childrenAt(this.folderPath) ?? [], (entry: WorkspaceFileNode) => {
                ListItem() {
                  Row({ space: 8 }) {
                    Text(entry.isDirectory ? '▸' : '·')
                      .fontSize(Tokens.textBody)
                      .fontColor(this.secondary())
                      .width(16)
                    Text(entry.name)
                      .fontSize(Tokens.textBody)
                      .fontColor(this.fg())
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    Text('›').fontSize(Tokens.textBody).fontColor(this.secondary())
                  }
                  .width('100%')
                  .height(52)
                  .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
                  .onClick(() => {
                    if (entry.isDirectory) {
                      this.folderPath = entry.path;
                    } else {
                      this.filePath = entry.path;
                    }
                  })
                }
              }, (entry: WorkspaceFileNode) => entry.path)
            }
            .width('100%')
            .height('100%')
            .divider({ strokeWidth: 0.5, color: this.dark() ? Palette.borderDark : Palette.border,
              startMargin: Tokens.spaceMd, endMargin: Tokens.spaceMd })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .onRefreshing(() => { this.loadFiles(true); })
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  private filesMessage(title: string, detail: string, retry: boolean = false) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
      Text(detail)
        .fontSize(Tokens.textCaption)
        .fontColor(this.secondary())
        .textAlign(TextAlign.Center)
      if (retry) {
        Button('Try Again').onClick(() => { this.loadFiles(true); })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding(Tokens.spaceMd)
  }

  @Builder
  private threadChangesPanel() {
    if (this.changeGroups.length === 0) {
      Column({ space: Tokens.spaceSm }) {
        if (this.changesLoading) {
          LoadingProgress().width(28).height(28)
        } else if (this.changesError.length > 0) {
          Text(this.changesError).fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center)
          Button('Try Again').onClick(() => { this.loadChanges(); })
        } else {
          Text('No changes yet').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
          Text('Files the agent writes or edits in this chat will show up here.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
    } else {
      Refresh({ refreshing: this.changesLoading }) {
        List() {
          if (this.changesError.length > 0) {
            ListItem() {
              Text(this.changesError).fontSize(Tokens.textCaption).fontColor(this.danger()).padding(Tokens.spaceMd)
            }
          }
          ListItem() {
            Row({ space: Tokens.spaceXs }) {
              this.changeCounts(this.totalChanges(true), this.totalChanges(false))
              Text(`in ${this.changeGroups.length} ${this.changeGroups.length === 1 ? 'file' : 'files'}`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary())
            }.width('100%').padding(Tokens.spaceMd)
          }
          ForEach(this.changeGroups, (group: WorkspaceChangeGroup) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                Column({ space: 3 }) {
                  Text(WorkspaceFilePath.basename(group.path)).fontSize(Tokens.textBody).fontColor(this.fg())
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.changeSubtitle(group)).fontSize(Tokens.textCaption).fontColor(this.secondary())
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                this.changeCounts(group.added, group.removed)
                Text('›').fontSize(18).fontColor(this.secondary())
              }.width('100%').padding(Tokens.spaceMd).onClick(() => { this.changePath = group.path; })
            }
          }, (group: WorkspaceChangeGroup) => group.path + ':' + group.writes.length + ':' + group.added + ':' + group.removed)
        }.width('100%').height('100%')
      }.width('100%').layoutWeight(1).onRefreshing(() => { this.loadChanges(); })
    }
  }

  @Builder
  private changeCounts(added: number, removed: number) {
    Text('+' + added).fontSize(Tokens.textCaption).fontColor(this.dark() ? '#79d599' : '#207843')
    Text('−' + removed).fontSize(Tokens.textCaption).fontColor(this.danger())
  }

  private totalChanges(added: boolean): number {
    return this.changeGroups.reduce((total: number, group: WorkspaceChangeGroup) => total + (added ? group.added : group.removed), 0);
  }

  private changeSubtitle(group: WorkspaceChangeGroup): string {
    const folder = WorkspaceFilePath.parent(group.relativePath(this.tree?.workspacePath || this.startPath) || group.path);
    if (group.writes.length < 2) {
      return folder;
    }
    return (folder.length > 0 ? folder + ' · ' : '') + group.writes.length + ' changes';
  }

  private selectedChangeFile(): string {
    if (this.workspaceId.length === 0) {
      return '';
    }
    const group = this.changeGroups.find((item: WorkspaceChangeGroup) => item.path === this.changePath);
    return group?.relativePath(this.tree?.workspacePath || this.startPath) ?? '';
  }

  @Builder
  private gitChangesPanel() {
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
            .onClick(() => { this.goBack(); })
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
              Text(change.letter())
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
    if (this.themeMode === 'dark' || this.themeMode === 'light') {
      return this.themeMode === 'dark';
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    return context.resourceManager.getConfigurationSync().colorMode === 0;
  }
}
