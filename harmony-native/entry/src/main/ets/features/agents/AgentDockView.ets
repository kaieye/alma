import { preferences } from '@kit.ArkData';
import { Workspace } from '../../core/networking/AlmaApi';
import { WorkspaceClient } from '../../core/networking/WorkspaceClient';
import { HerdrClient } from '../../core/networking/HerdrClient';
import { HostTransport } from '../../core/networking/HostTransport';
import { AgentDockChanges, AgentDockLiveTools } from '../../core/herdr/AgentDockChanges';
import { AgentChatItem, AgentChatKind, HerdrChatAnswer, HerdrChatPage } from '../../core/herdr/HerdrModels';
import { ChatPageMerge } from '../../core/herdr/HerdrModel';
import { WorkspaceChangeGroup } from '../../core/workspace/WorkspaceFileChanges';
import { WorkspaceFileNode, WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { TerminalNotice } from '../../core/workspace/TerminalClient';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';
import { WorkspaceFilePreview } from '../workspace/WorkspaceFilePreview';
import { WorkspaceChangeDetail } from '../workspace/WorkspaceChangeDetail';
import { WorkspaceTerminalView } from '../workspace/WorkspaceTerminalView';
import { AgentGitView } from './AgentGitView';

const SHOW_HIDDEN = 'agentFiles.showHidden';

/** The pane's Files, Changes, Git and Terminal surfaces. */
@Component
export struct AgentDockView {
  paneId: string = '';
  cwd: string = '';
  initialTab: string = 'files';
  liveTools: AgentDockLiveTools | undefined = undefined;
  sessionID: string = '';
  herdr: HerdrClient | undefined = undefined;
  client: WorkspaceClient | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  back: ThreadHomeBack | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop themeMode: string = 'system';
  @Prop showGit: boolean = true;
  @Prop showTerminal: boolean = true;
  @Prop notice: TerminalNotice = TerminalNotice.none();

  @State private tab: string = 'files';
  @State private workspace: Workspace | undefined = undefined;
  @State private resolveError: string = '';
  @State private resolving: boolean = false;
  @State private gitOpened: boolean = false;
  @State private gitRevision: number = 0;
  @State private folder: string = '';
  @State private file: string = '';
  @State private files: WorkspaceFileNode[] = [];
  @State private showHidden: boolean = false;
  @State private fileError: string = '';
  @State private filesLoading: boolean = false;
  @State private changes: WorkspaceChangeGroup[] = [];
  @State private activeChange: WorkspaceChangeGroup | undefined = undefined;
  @State private historyLoading: boolean = false;
  @State private historyError: string = '';
  private history: AgentChatItem[] = [];
  private historyLoaded: boolean = false;
  private historyRequest: number = 0;
  private gitBack: ThreadHomeBack = new ThreadHomeBack();
  private folders: Map<string, WorkspaceFileNode[]> = new Map<string, WorkspaceFileNode[]>();
  private store: preferences.Preferences | undefined = undefined;
  private fileRequest: number = 0;
  private resolveRequest: number = 0;

  aboutToAppear(): void {
    if (this.back !== undefined) {
      this.back.handle = () => this.goBack();
    }
    if (this.liveTools !== undefined) {
      this.liveTools.onChange = () => {
        if (this.tab === 'changes') {
          this.updateChanges();
        }
      };
    }
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      try {
        this.store = preferences.getPreferencesSync(context, { name: 'alma.workspace' });
        this.showHidden = this.store.getSync(SHOW_HIDDEN, false) === true;
      } catch (_) {
        Logger.warn('Could not read agent file preferences.');
      }
    }
    this.selectTab(this.initialTab);
  }

  aboutToDisappear(): void {
    this.fileRequest++;
    this.resolveRequest++;
    this.historyRequest++;
    if (this.liveTools !== undefined) {
      this.liveTools.onChange = undefined;
    }
    if (this.back !== undefined) {
      this.back.handle = undefined;
    }
  }

  private goBack(): boolean {
    if (this.tab === 'git' && this.gitBack.handle?.() === true) {
      return true;
    }
    if (this.file.length > 0) {
      this.file = '';
      return true;
    }
    if (this.activeChange !== undefined) {
      this.activeChange = undefined;
      return true;
    }
    if (this.tab === 'files' && this.folder.length > 0) {
      this.openFolder(WorkspaceFilePath.parent(this.folder));
      return true;
    }
    return false;
  }

  private selectTab(tab: string): void {
    if (this.tab === 'git' && tab !== 'git') {
      this.gitBack.handle?.();
    }
    this.tab = tab;
    if (tab === 'files') {
      this.openFolder(this.folder);
      return;
    }
    if (tab === 'changes') {
      this.updateChanges();
      if (!this.historyLoaded && !this.historyLoading) {
        this.loadHistory();
      }
      return;
    }
    if (tab === 'git') {
      this.gitOpened = true;
    }
    if (this.workspace === undefined && !this.resolving) {
      this.resolveWorkspace();
    }
  }

  private updateChanges(): void {
    const items = ChatPageMerge.upsert(this.history, this.liveTools?.items ?? []);
    this.changes = AgentDockChanges.collect(items, this.cwd);
    const prior = this.activeChange?.path;
    if (prior !== undefined) {
      this.activeChange = this.changes.find((change: WorkspaceChangeGroup) => change.path === prior);
    }
  }

  private async loadHistory(): Promise<void> {
    const client = this.herdr;
    if (client === undefined) {
      this.historyError = 'Not connected to your computer.';
      return;
    }
    const request = ++this.historyRequest;
    this.historyLoading = true;
    this.historyError = '';
    const pages: AgentChatItem[][] = [];
    let before: number | undefined = undefined;
    let sessionID = this.sessionID;
    try {
      for (let i = 0; i < 20; i++) {
        const answer: HerdrChatAnswer = await client.chat(this.paneId, 400, before);
        if (request !== this.historyRequest || this.liveTools?.onChange === undefined) {
          return;
        }
        if (sessionID.length > 0 && answer.sessionID.length > 0 && answer.sessionID !== sessionID) {
          return;
        }
        sessionID = answer.sessionID || sessionID;
        const page: HerdrChatPage | undefined = answer.page;
        if (page === undefined) {
          if (before === undefined && answer.errorCode === 'no_agent_session') {
            break;
          }
          throw new Error(answer.errorMessage || 'Could not load the agent’s history.');
        }
        pages.unshift(page.items.filter((item: AgentChatItem) => item.kind === AgentChatKind.Tool && item.tool !== undefined));
        if (page.start <= 0 || page.items.length === 0 || (before !== undefined && page.start >= before)) {
          break;
        }
        before = page.start;
      }
      this.historyLoaded = true;
    } catch (error) {
      if (request !== this.historyRequest || this.liveTools?.onChange === undefined) {
        return;
      }
      this.historyError = (error as Error).message || 'Could not load the agent’s history.';
    } finally {
      if (request === this.historyRequest && this.liveTools?.onChange !== undefined) {
        this.historyLoading = false;
      }
    }
    if (this.historyLoaded || (pages.length > 0 && this.history.length === 0)) {
      this.history = ChatPageMerge.replace(pages.flat());
      if (this.tab === 'changes') {
        this.updateChanges();
      }
    }
  }

  private async resolveWorkspace(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.cwd.length === 0) {
      this.resolveError = 'This agent has no folder on the computer.';
      return;
    }
    const request = ++this.resolveRequest;
    this.resolveError = '';
    this.resolving = true;
    try {
      const workspace = await client.resolveWorkspace(this.cwd);
      if (request === this.resolveRequest) {
        this.workspace = workspace;
      }
    } catch (error) {
      if (request === this.resolveRequest) {
        this.resolveError = (error as Error).message || 'Could not find the agent’s folder.';
      }
    } finally {
      if (request === this.resolveRequest) {
        this.resolving = false;
      }
    }
  }

  private async openFolder(folder: string, refresh: boolean = false): Promise<void> {
    this.folder = folder;
    this.file = '';
    this.fileError = '';
    const request = ++this.fileRequest;
    const cached = this.folders.get(folder);
    this.files = cached ?? [];
    if (cached !== undefined && !refresh) {
      this.filesLoading = false;
      return;
    }
    const herdr = this.herdr;
    if (herdr === undefined) {
      this.fileError = 'Not connected to your computer.';
      return;
    }
    this.filesLoading = true;
    try {
      const files = await herdr.files(this.paneId, folder, this.showHidden);
      if (request === this.fileRequest) {
        this.folders.set(folder, files);
        this.files = files;
      }
    } catch (error) {
      if (request === this.fileRequest) {
        this.fileError = (error as Error).message || 'Could not read the folder.';
      }
    } finally {
      if (request === this.fileRequest) {
        this.filesLoading = false;
      }
    }
  }

  private toggleHidden(): void {
    this.showHidden = !this.showHidden;
    this.folders.clear();
    try {
      this.store?.putSync(SHOW_HIDDEN, this.showHidden);
      this.store?.flush().catch(() => { Logger.warn('Could not save agent file preferences.'); });
    } catch (_) {
      Logger.warn('Could not save agent file preferences.');
    }
    this.openFolder(this.folder, true);
  }

  build() {
    Column() {
      if (this.file.length === 0 && this.activeChange === undefined) {
        this.header()
        if (this.folder.length === 0 || this.tab !== 'files') {
          Row({ space: Tokens.spaceSm }) {
            this.tabButton('files', 'Files')
            this.tabButton('changes', 'Changes')
            if (this.showGit || this.tab === 'git') {
              this.tabButton('git', 'Git')
            }
            if (this.showTerminal || this.tab === 'terminal') {
              this.tabButton('terminal', 'Terminal')
            }
          }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        }
      }
      Stack() {
        if (this.file.length > 0) {
          Column() {
            WorkspaceFilePreview({
              path: this.file,
              readText: this.herdr === undefined ? undefined : (path: string) => this.herdr!.fileContent(this.paneId, path),
              readBytes: this.herdr === undefined ? undefined : (path: string) => this.herdr!.fileBytes(this.paneId, path),
              onBack: () => { this.file = ''; }
            })
          }.width('100%').height('100%')
        } else if (this.tab === 'files') {
          Column() {
            this.fileList()
          }.width('100%').height('100%')
        } else if (this.tab === 'changes') {
          Column() {
            if (this.activeChange !== undefined) {
              WorkspaceChangeDetail({
                path: this.activeChange.path,
                dark: this.dark,
                writes: this.activeChange.writes,
                relativePath: this.activeChange.relativePath(this.cwd),
                onBack: () => { this.activeChange = undefined; },
                onOpenFile: (path: string) => { this.file = path; }
              })
            } else {
              this.changeList()
            }
          }.width('100%').height('100%')
        }
        if (this.gitOpened && this.workspace !== undefined) {
          Column() {
            AgentGitView({
              workspaceId: this.workspace.id,
              client: this.client,
              selected: this.tab === 'git',
              dark: this.dark,
              revision: this.gitRevision,
              back: this.gitBack
            })
          }.height('100%').width('100%').visibility(this.tab === 'git' ? Visibility.Visible : Visibility.Hidden)
        }
        if (this.tab === 'terminal' && this.workspace !== undefined) {
          Column() {
            WorkspaceTerminalView({
              workspaceId: this.workspace.id,
              threadId: 'hd:local:' + this.paneId,
              cwd: this.cwd,
              transport: this.transport,
              themeMode: this.themeMode,
              notice: this.notice
            })
          }.width('100%').height('100%')
        }
        if ((this.tab === 'git' || this.tab === 'terminal') && this.workspace === undefined) {
          Column({ space: Tokens.spaceSm }) {
            if (this.resolving) {
              LoadingProgress().width(28).height(28)
            } else {
              Text(this.resolveError).fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center)
              Button('Try Again').onClick(() => { this.resolveWorkspace(); })
            }
          }.width('100%').height('100%').justifyContent(FlexAlign.Center).padding(Tokens.spaceMd)
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: Tokens.spaceXs }) {
      if (this.tab === 'files' && this.folder.length > 0) {
        Button('‹').fontSize(22).width(36).height(36).backgroundColor(Color.Transparent).fontColor(this.ink())
          .accessibilityText('Back').onClick(() => { this.goBack(); })
      }
      if (this.tab !== 'terminal') {
        Button('⋯').fontSize(20).width(36).height(36).backgroundColor(Color.Transparent).fontColor(this.ink())
          .accessibilityText('More').bindMenu(this.dockMenu)
      }
      Text(WorkspaceFilePath.basename(this.tab === 'files' && this.folder.length > 0 ? this.folder : this.cwd) || 'Files')
        .layoutWeight(1).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button('Done').height(36).fontSize(Tokens.textBody).backgroundColor(Color.Transparent).fontColor(this.ink())
        .onClick(() => { this.onClose?.(); })
    }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private dockMenu() {
    Menu() {
      if (this.tab === 'files') {
        MenuItem({ content: 'Show Hidden Files' }).selectIcon(true).selected(this.showHidden)
          .onClick(() => { this.toggleHidden(); })
      }
      MenuItem({ content: 'Refresh' }).onClick(() => {
        if (this.tab === 'files') {
          this.openFolder(this.folder, true);
        } else if (this.tab === 'changes') {
          this.loadHistory();
        } else if (this.workspace === undefined) {
          this.resolveWorkspace();
        } else {
          this.gitRevision++;
        }
      })
    }
  }

  @Builder
  private changeList() {
    if (this.changes.length === 0 && this.historyError.length === 0) {
      Column() {
        if (this.historyLoading) {
          LoadingProgress().width(28).height(28)
        } else {
          Text('No changes').fontSize(Tokens.textBody).fontColor(this.secondary())
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else {
      List() {
        if (this.historyError.length > 0) {
          ListItem() {
            Column({ space: Tokens.spaceXs }) {
              Text(this.historyError).fontSize(Tokens.textCaption).fontColor(this.secondary())
              Button('Try Again').onClick(() => { this.loadHistory(); })
            }.width('100%').padding(Tokens.spaceMd)
          }
        }
        ForEach(this.changes, (change: WorkspaceChangeGroup) => {
          ListItem() {
            Row({ space: Tokens.spaceSm }) {
              Column({ space: Tokens.spaceXs }) {
                Text(WorkspaceFilePath.basename(change.path)).fontSize(Tokens.textBody).fontColor(this.ink())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(WorkspaceFilePath.parent(change.relativePath(this.cwd) || change.path)).fontSize(Tokens.textCaption)
                  .fontColor(this.secondary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text('+' + change.added).fontSize(Tokens.textCaption).fontColor(this.dark ? '#81c995' : '#217a3c')
              Text('−' + change.removed).fontSize(Tokens.textCaption).fontColor(this.dark ? '#f28b82' : '#b23a3a')
              Text('›').fontSize(18).fontColor(this.secondary())
            }.width('100%').padding(Tokens.spaceMd).onClick(() => { this.activeChange = change; })
          }
        }, (change: WorkspaceChangeGroup) => change.path)
      }.width('100%').layoutWeight(1)
    }
  }

  @Builder
  private tabButton(tab: string, title: string) {
    Button(title).height(34).layoutWeight(1).fontSize(Tokens.textCaption).borderRadius(9)
      .backgroundColor(this.tab === tab ? (this.dark ? Palette.primaryDark : Palette.primary) : Color.Transparent)
      .fontColor(this.tab === tab ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.secondary())
      .onClick(() => { if (this.tab !== tab) { this.selectTab(tab); } })
  }

  @Builder
  private fileList() {
    if (this.files.length === 0) {
      Column({ space: Tokens.spaceSm }) {
        if (this.filesLoading) {
          LoadingProgress().width(28).height(28)
        } else if (this.fileError.length > 0) {
          Text(this.fileError).fontColor(this.secondary()).fontSize(Tokens.textBody).textAlign(TextAlign.Center)
          Button('Try Again').onClick(() => { this.openFolder(this.folder, true); })
        } else {
          Text('Empty folder').fontColor(this.secondary()).fontSize(Tokens.textBody)
        }
      }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceMd)
    } else {
      Refresh({ refreshing: this.filesLoading }) {
        List() {
          if (this.fileError.length > 0) {
            ListItem() {
              Text(this.fileError).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd)
            }
          }
          ForEach(this.files, (node: WorkspaceFileNode) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                Text(node.isDirectory ? '▸' : '·').width(24).fontSize(Tokens.textBody).fontColor(this.secondary())
                Text(node.name).layoutWeight(1).fontSize(Tokens.textBody).fontColor(this.ink())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('›').fontSize(18).fontColor(this.secondary())
              }.width('100%').padding(Tokens.spaceMd)
                .onClick(() => {
                  if (node.isDirectory) {
                    this.openFolder(node.path);
                  } else {
                    this.file = node.path;
                  }
                })
            }
          }, (node: WorkspaceFileNode) => node.path)
        }.width('100%').height('100%')
      }.width('100%').layoutWeight(1).onRefreshing(() => { this.openFolder(this.folder, true); })
    }
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}
