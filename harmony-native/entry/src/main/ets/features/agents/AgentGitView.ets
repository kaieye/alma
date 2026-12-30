import { taskpool } from '@kit.ArkTS';
import {
  GitChange, GitStatus, WorkspaceClient, WorkspaceCommit, WorkspaceGitAction
} from '../../core/networking/WorkspaceClient';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { FileDiffLine, FileDiffPreview } from '../../core/workspace/WorkspaceFileChanges';
import { WorkspaceFilePath } from '../../core/workspace/WorkspaceFiles';
import { workspaceUnifiedDiffJson } from '../../core/workspace/WorkspacePreviewWorker';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { WorkspaceDiffLineView, WorkspaceDiffMoreLines } from '../workspace/WorkspaceDiffLineView';

class AgentGitDiffRows implements IDataSource {
  private rows: FileDiffLine[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.rows.length; }
  getData(index: number): FileDiffLine { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener);
  }

  replace(rows: FileDiffLine[]): void {
    this.rows = rows;
    for (const listener of this.listeners) listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
  }
}

/** Git operations on the workspace resolved from the open agent pane. */
@Component
export struct AgentGitView {
  workspaceId: string = '';
  client: WorkspaceClient | undefined = undefined;
  back: ThreadHomeBack | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop @Watch('refreshRequested') selected: boolean = true;
  @Prop @Watch('refreshRequested') revision: number = 0;

  @State private status: GitStatus | undefined = undefined;
  @State private commits: WorkspaceCommit[] = [];
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private error: string = '';
  @State private statusError: string = '';
  @State private diff: GitChange | undefined = undefined;
  @State private diffLoading: boolean = false;
  @State private diffError: string = '';
  @State private diffMore: number = 0;
  private readonly diffRows: AgentGitDiffRows = new AgentGitDiffRows();
  private statusRequest: number = 0;
  private diffRequest: number = 0;
  private timer: number = -1;
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    if (this.back !== undefined) {
      this.back.handle = () => this.closeDiff();
    }
    this.refresh();
    this.timer = setInterval(() => {
      if (this.selected && !this.busy && this.diff === undefined) {
        this.refresh();
      }
    }, 5000);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.statusRequest++;
    this.diffRequest++;
    clearInterval(this.timer);
    if (this.back !== undefined) {
      this.back.handle = undefined;
    }
  }

  refreshRequested(): void {
    if (this.visible && this.selected && !this.busy) {
      this.refresh();
    }
  }

  private async refresh(): Promise<void> {
    const client = this.client;
    if (client === undefined || !this.visible || this.loading) {
      return;
    }
    const request = ++this.statusRequest;
    this.loading = true;
    try {
      const status = await client.gitStatus(this.workspaceId);
      if (request !== this.statusRequest) {
        return;
      }
      this.status = status;
      this.statusError = '';
      if (status.isGitRepo) {
        const commits = await client.gitLog(this.workspaceId).catch(() => this.commits);
        if (request === this.statusRequest) {
          this.commits = commits;
        }
      } else {
        this.commits = [];
      }
    } catch (error) {
      if (request === this.statusRequest) {
        this.statusError = (error as Error).message || 'Could not read Git status.';
      }
    } finally {
      if (request === this.statusRequest) {
        this.loading = false;
      }
    }
  }

  private async run(action: WorkspaceGitAction, body: Record<string, Object> = {}): Promise<void> {
    const client = this.client;
    if (!this.visible || this.busy || client === undefined) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.statusRequest++;
    this.loading = false;
    try {
      const remotes = await this.perform(client, action, body);
      if (remotes !== undefined && this.visible && this.selected) {
        this.busy = false;
        this.choosePushRemote(remotes, this.status?.branch ?? '');
      }
    } catch (error) {
      if (this.visible) {
        this.error = (error as Error).message || 'Git could not complete the operation.';
      }
    } finally {
      if (this.visible && this.busy) {
        await this.refresh();
        this.busy = false;
      }
    }
  }

  private async perform(client: WorkspaceClient, action: WorkspaceGitAction,
    body: Record<string, Object>): Promise<string[] | undefined> {
    if (action === WorkspaceGitAction.Fetch) {
      body['prune'] = true;
    }
    if (action === WorkspaceGitAction.Push && this.status?.upstream === '' && body['remote'] === undefined) {
      const branch = this.status?.branch ?? '';
      if (!branch || branch === 'HEAD') {
        throw new Error('Switch to a branch before setting an upstream.');
      }
      const remotes = await client.gitRemotes(this.workspaceId);
      if (!this.visible) {
        return undefined;
      }
      if (remotes.length === 0) {
        throw new Error('Add a Git remote on your computer before pushing this branch.');
      }
      if (remotes.length > 1) {
        return remotes;
      }
      body['remote'] = remotes[0];
      body['branch'] = branch;
      body['setUpstream'] = true;
    }
    const result = await client.gitAction(this.workspaceId, action, body);
    if (!this.visible) {
      return undefined;
    }
    return undefined;
    if (action === WorkspaceGitAction.Commit) {
      this.message = '';
    } else if (action === WorkspaceGitAction.GenerateMessage) {
      if (result.length > 0) {
        this.message = result;
      } else {
        this.error = 'The computer returned no commit message.';
      }
    }
  }

  private choosePushRemote(remotes: string[], branch: string): void {
    const sheets: SheetInfo[] = remotes.map((remote: string): SheetInfo => ({
      title: remote,
      action: () => {
        if (this.status?.branch !== branch) {
          this.error = 'The branch changed. Review its status and try again.';
          return;
        }
        const body: Record<string, Object> = {};
        body['remote'] = remote;
        body['branch'] = branch;
        body['setUpstream'] = true;
        this.run(WorkspaceGitAction.Push, body);
      }
    }));
    this.getUIContext().showActionSheet({ title: 'Push to Remote', message: branch, sheets: sheets, autoCancel: true });
  }

  private writeIndex(action: WorkspaceGitAction, change: GitChange): void {
    const body: Record<string, Object> = {};
    body['paths'] = [change.path];
    this.run(action, body);
  }

  private confirmDiscard(change: GitChange): void {
    this.getUIContext().showAlertDialog({
      title: `Discard changes to ${WorkspaceFilePath.basename(change.path)}?`,
      message: change.isUntracked() ? 'The file will be deleted. This cannot be undone.'
        : 'The uncommitted changes will be lost. This cannot be undone.',
      autoCancel: true,
      primaryButton: { value: 'Cancel', action: () => {} },
      secondaryButton: { value: 'Discard Changes', fontColor: this.danger(),
        action: () => { this.writeIndex(WorkspaceGitAction.Discard, change); } }
    });
  }

  private canCommit(): boolean {
    return !this.busy && (this.status?.staged.length ?? 0) > 0 && this.message.trim().length > 0;
  }

  private commit(): void {
    if (this.canCommit()) {
      const body: Record<string, Object> = {};
      body['message'] = this.message.trim();
      this.run(WorkspaceGitAction.Commit, body);
    }
  }

  private async openDiff(change: GitChange): Promise<void> {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    const request = ++this.diffRequest;
    this.diff = change;
    this.diffLoading = true;
    this.diffError = '';
    this.diffRows.replace([]);
    this.diffMore = 0;
    try {
      const text = await client.diff(this.workspaceId, change.path, change.staged);
      const result = await taskpool.execute(workspaceUnifiedDiffJson, text) as string;
      if (request === this.diffRequest) {
        const page = JSON.parse(result) as FileDiffPreview;
        this.diffRows.replace(page.lines);
        this.diffMore = page.more;
      }
    } catch (error) {
      if (request === this.diffRequest) {
        this.diffError = (error as Error).message || 'Could not read the diff.';
      }
    } finally {
      if (request === this.diffRequest) {
        this.diffLoading = false;
      }
    }
  }

  private closeDiff(): boolean {
    if (this.diff === undefined) {
      return false;
    }
    this.diffRequest++;
    this.diff = undefined;
    this.diffRows.replace([]);
    this.diffMore = 0;
    return true;
  }

  build() {
    Column() {
      if (this.diff !== undefined) {
        this.diffPage()
      } else if (this.status?.isGitRepo === true) {
        this.changes()
      } else {
        Column({ space: Tokens.spaceSm }) {
          if (this.loading) {
            LoadingProgress().width(28).height(28)
          } else if (this.statusError.length > 0) {
            Text(this.statusError).fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center)
            Button('Try Again').onClick(() => { this.refresh(); })
          } else {
            Text('Not a Git repository').fontSize(Tokens.textBody).fontColor(this.secondary())
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private changes() {
    List() {
      ListItem() {
        this.branchBar()
      }
      if (this.error.length > 0 || this.statusError.length > 0) {
        ListItem() {
          Text(this.error || this.statusError).fontSize(Tokens.textCaption).fontColor(this.danger()).padding(Tokens.spaceMd)
        }
      }
      if ((this.status?.staged.length ?? 0) > 0 || this.message.length > 0) {
        ListItem() {
          this.commitBox()
        }
      }
      if (this.status?.changes().length === 0) {
        ListItem() {
          Text('No uncommitted changes').fontSize(Tokens.textBody).fontColor(this.secondary())
            .width('100%').textAlign(TextAlign.Center).padding(Tokens.spaceLg)
        }
      }
      this.fileSection('Conflicts', undefined)
      this.fileSection('Staged Changes', WorkspaceGitAction.UnstageAll)
      this.fileSection('Changes', WorkspaceGitAction.StageAll)
      if (this.commits.length > 0) {
        ListItem() {
          Text('Commits').fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd)
        }
        ForEach(this.commits, (commit: WorkspaceCommit) => {
          ListItem() {
            Row({ space: Tokens.spaceSm }) {
              Text(commit.subject).layoutWeight(1).fontSize(Tokens.textCaption).fontColor(this.ink())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(commit.shortHash).fontFamily('monospace').fontSize(Tokens.textCaption).fontColor(this.secondary())
            }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm }).width('100%')
          }
        }, (commit: WorkspaceCommit) => commit.hash)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private branchBar() {
    Row({ space: Tokens.spaceXs }) {
      Text(this.status?.branch || 'No branch').fontSize(Tokens.textBody).fontColor(this.ink())
        .fontWeight(FontWeight.Medium).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if ((this.status?.ahead ?? 0) > 0 || (this.status?.behind ?? 0) > 0) {
        Text(`↑${this.status?.ahead ?? 0} ↓${this.status?.behind ?? 0}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      if (this.busy) {
        LoadingProgress().width(22).height(22)
      } else if ((this.status?.behind ?? 0) > 0) {
        this.actionButton('Pull', WorkspaceGitAction.Pull)
      } else if ((this.status?.ahead ?? 0) > 0 || (this.status?.upstream === '' && !!this.status?.branch && this.commits.length > 0)) {
        this.actionButton('Push', WorkspaceGitAction.Push)
      }
      Button('⋯').fontSize(20).width(36).height(36).fontColor(this.ink()).backgroundColor(Color.Transparent)
        .accessibilityText('Sync').enabled(!this.busy).bindMenu(this.syncMenu)
    }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm })
  }

  @Builder
  private syncMenu() {
    Menu() {
      MenuItem({ content: 'Pull' }).onClick(() => { this.run(WorkspaceGitAction.Pull); })
      MenuItem({ content: this.status?.upstream ? 'Push' : 'Push and Set Upstream' })
        .onClick(() => { this.run(WorkspaceGitAction.Push); })
      MenuItem({ content: 'Fetch' }).onClick(() => { this.run(WorkspaceGitAction.Fetch); })
    }
  }

  @Builder
  private commitBox() {
    Column({ space: Tokens.spaceXs }) {
      TextArea({ text: this.message, placeholder: 'Commit message' }).fontSize(Tokens.textBody)
        .height(64).width('100%').fontColor(this.ink()).backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
        .enabled(!this.busy).onChange((value: string) => { this.message = value; })
      Row({ space: Tokens.spaceXs }) {
        Blank()
        Button('Generate message').height(34).fontSize(Tokens.textCaption)
          .fontColor(this.ink()).backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
          .enabled(!this.busy && (this.status?.staged.length ?? 0) > 0)
          .onClick(() => { this.run(WorkspaceGitAction.GenerateMessage); })
        Button('Commit').height(34).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(this.canCommit()).onClick(() => { this.commit(); })
      }.width('100%')
    }.padding(Tokens.spaceMd).width('100%')
  }

  @Builder
  private actionButton(label: string, action: WorkspaceGitAction) {
    Button(label).height(32).fontSize(Tokens.textCaption).fontColor(this.ink())
      .backgroundColor(this.dark ? Palette.pillDark : Palette.pill).enabled(!this.busy)
      .onClick(() => { this.run(action); })
  }

  @Builder
  private fileSection(label: string, all: WorkspaceGitAction | undefined) {
    if (this.files(all).length > 0) {
      ListItem() {
        Row({ space: Tokens.spaceSm }) {
          Text(label + ' ' + this.files(all).length).layoutWeight(1).fontSize(Tokens.textCaption)
            .fontWeight(FontWeight.Medium).fontColor(this.secondary())
          if (all !== undefined) {
            this.actionButton(all === WorkspaceGitAction.StageAll ? 'Stage All' : 'Unstage All', all)
          }
        }.width('100%').padding(Tokens.spaceMd)
      }
      ForEach(this.files(all), (change: GitChange) => {
        ListItem() {
          Row({ space: Tokens.spaceXs }) {
            Row({ space: Tokens.spaceSm }) {
              Text(change.letter()).width(20).fontFamily('monospace').fontSize(Tokens.textCaption).fontColor(this.secondary())
              Text(change.path).layoutWeight(1).fontSize(Tokens.textBody).fontColor(this.ink())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).onClick(() => { this.openDiff(change); })
            Button(change.staged ? 'Unstage' : 'Stage').height(32).fontSize(Tokens.textCaption)
              .fontColor(this.ink()).backgroundColor(Color.Transparent).enabled(!this.busy)
              .onClick(() => { this.writeIndex(change.staged ? WorkspaceGitAction.Unstage : WorkspaceGitAction.Stage, change); })
            if (all === WorkspaceGitAction.StageAll) {
              Button('Discard').height(32).fontSize(Tokens.textCaption).fontColor(this.danger())
                .backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => { this.confirmDiscard(change); })
            }
          }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, bottom: Tokens.spaceXs })
        }
      }, (change: GitChange) => label + ':' + change.path + ':' + change.status)
    }
  }

  private files(all: WorkspaceGitAction | undefined): GitChange[] {
    if (all === WorkspaceGitAction.StageAll) {
      return this.status?.unstaged ?? [];
    }
    if (all === WorkspaceGitAction.UnstageAll) {
      return this.status?.staged ?? [];
    }
    return this.status?.conflicted ?? [];
  }

  @Builder
  private diffPage() {
    Row({ space: Tokens.spaceXs }) {
      IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
        immersive: true, tint: this.ink(), dark: this.dark, label: 'Back to Git', onTap: () => { this.closeDiff(); } })
      Text(this.diff?.path ?? '').fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').padding({ right: Tokens.spaceMd })
    if (this.diffLoading) {
      LoadingProgress().width(28).height(28)
    } else if (this.diffError.length > 0) {
      Text(this.diffError).fontSize(Tokens.textBody).fontColor(this.danger())
        .width('100%').layoutWeight(1).textAlign(TextAlign.Center).padding(Tokens.spaceMd)
    } else if (this.diffRows.totalCount() === 0) {
      Text('No changes to show').fontSize(Tokens.textBody).fontColor(this.secondary())
        .width('100%').layoutWeight(1).textAlign(TextAlign.Center)
    } else {
      List() {
        LazyForEach(this.diffRows, (line: FileDiffLine, index: number) => {
          ListItem() {
            WorkspaceDiffLineView({ line: line, path: this.diff?.path ?? '', dark: this.dark, syntax: false })
          }
        }, (line: FileDiffLine, index: number) => `${index}:${line.mark}:${line.oldNumber}:${line.newNumber}:${line.gapCount}`)
        if (this.diffMore > 0) {
          ListItem() { WorkspaceDiffMoreLines({ count: this.diffMore, dark: this.dark }) }
        }
      }
      .width('100%').layoutWeight(1).listDirection(Axis.Vertical)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.None)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    }
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private danger(): string { return this.dark ? '#f28b82' : '#d64545'; }
}
