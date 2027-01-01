import { i18n } from '@kit.LocalizationKit';
import { HerdrFileNode, HerdrFolderListing, HerdrWorkspace } from '../../core/herdr/HerdrModels';
import { HerdrClient } from '../../core/networking/HerdrClient';
import { Palette, Tokens } from '../../design/Tokens';

/** New Workspace, Folders, and Worktree controls, following the iOS and
 * Android herdr sheets. Folder paths belong to the computer and are passed
 * back exactly as its file picker returned them. */
@Component
export struct WorkspaceManagementView {
  @Prop mode: string = 'new';
  @Prop client: HerdrClient | undefined = undefined;
  @Prop workspace: HerdrWorkspace | undefined = undefined;
  @Prop dark: boolean = false;
  onBack: (() => void) | undefined = undefined;
  onCreated: ((paneID: string | undefined, failure?: string) => void) | undefined = undefined;

  @State private zh: boolean = false;
  @State private page: string = 'form';
  @State private labelText: string = '';
  @State private installed: string[] = [];
  @State private startAgent: string = '';
  @State private folder: string = '';
  @State private extraDirs: string[] = [];
  @State private extraTyped: string = '';
  @State private worktreeOn: boolean = false;
  @State private base: string = '';
  @State private browseStack: string[] = [];
  @State private browsingExtra: boolean = false;
  @State private showHidden: boolean = false;
  @State private makingFolder: boolean = false;
  @State private newFolderName: string = '';
  @State private folders: HerdrFileNode[] = [];
  @State private folderListing: HerdrFolderListing | undefined = undefined;
  @State private loadingFolders: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    if (this.mode === 'new') {
      this.loadInstalledAgents();
    } else if (this.mode === 'folders' && this.workspace !== undefined) {
      this.extraDirs = this.workspace.extraDirs.slice();
    } else if (this.mode === 'worktree' && this.workspace !== undefined) {
      this.worktreeOn = this.workspace.worktree.on;
      this.base = this.workspace.worktree.base;
    }
  }

  build() {
    Column() {
      this.header()
      Divider().color(this.dark ? Palette.line2Dark : Palette.line2)
      if (this.page === 'browse') {
        this.folderBrowser()
      } else if (this.mode === 'new') {
        this.newWorkspaceForm()
      } else if (this.mode === 'folders') {
        this.foldersForm()
      } else {
        this.worktreeForm()
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: Tokens.spaceSm }) {
      Button(this.page === 'browse' ? this.label('Back', '返回') : this.label('Cancel', '取消'))
        .fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(Color.Transparent)
        .enabled(!this.busy).onClick(() => {
          if (this.page === 'browse') this.page = 'form';
          else this.onBack?.();
        })
      Text(this.page === 'browse' ? this.label('Choose Folder', '选择文件夹') : this.title())
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.page !== 'browse') {
        Button(this.actionTitle())
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
          .backgroundColor(Color.Transparent).enabled(!this.busy)
          .onClick(() => { this.submit(); })
      }
    }
    .width('100%').height(52).padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
  }

  @Builder
  private newWorkspaceForm() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        this.formRow(this.label('Folder', '文件夹'), this.folder.length > 0 ? this.folder : this.label('Home', '主目录'), () => {
          this.openBrowser(this.folder.length > 0 ? this.folder : '~', false);
        })
        Column({ space: 5 }) {
          Text(this.label('Name', '名称')).fontSize(Tokens.textCaption).fontColor(this.secondary())
          TextInput({ text: this.labelText, placeholder: this.folder.length > 0 ? this.basename(this.folder) : this.label('Name', '名称') })
            .fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(this.fieldColor())
            .onChange((value: string) => { this.labelText = value; this.error = ''; })
        }
        this.agentPickerRow()
        this.recentFolders()
        Column({ space: Tokens.spaceXs }) {
          Row() {
            Text(this.label('More Folders', '更多文件夹')).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
            Button(this.label('Browse', '浏览')).fontSize(Tokens.textCaption).fontColor(this.ink())
              .backgroundColor(this.pillColor()).onClick(() => { this.openBrowser('~', true); })
          }.width('100%')
          this.extraFolderEditor()
        }.width('100%')
        if (this.error.length > 0) this.errorText()
      }
      .width('100%').padding(Tokens.spaceMd)
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }

  @Builder
  private foldersForm() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Text(this.label('More folders passed to agents in this workspace.', '此工作区中的 agent 还会收到这些文件夹。'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        this.extraFolderEditor()
        if (this.error.length > 0) this.errorText()
      }.width('100%').padding(Tokens.spaceMd)
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }

  @Builder
  private worktreeForm() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Row({ space: Tokens.spaceSm }) {
          Text(this.label('New chats get their own worktree', '新聊天使用独立 worktree'))
            .fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.worktreeOn })
            .onChange((value: boolean) => { this.worktreeOn = value; this.error = ''; })
        }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.fieldColor()).borderRadius(12)
        Column({ space: 5 }) {
          Text(this.label('Base branch', '基准分支')).fontSize(Tokens.textCaption).fontColor(this.secondary())
          TextInput({ text: this.base, placeholder: this.label('Automatic', '自动') })
            .fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(this.fieldColor())
            .onChange((value: string) => { this.base = value; this.error = ''; })
        }
        if (this.error.length > 0) this.errorText()
      }.width('100%').padding(Tokens.spaceMd)
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }

  @Builder
  private folderBrowser() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceXs }) {
        Text(this.folderListing?.path ?? (this.browseStack.length > 0 ? this.browseStack[this.browseStack.length - 1] : '~'))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.folderListing !== undefined && this.folderListing.parent.length > 0) {
          Button('↑').fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(this.pillColor())
            .onClick(() => { this.openBrowser(this.folderListing?.parent ?? '', this.browsingExtra); })
        }
        Button(this.label('New Folder', '新建文件夹')).fontSize(Tokens.textCaption).fontColor(this.ink())
          .backgroundColor(this.pillColor()).enabled(this.folderListing?.drives !== true)
          .onClick(() => { this.makingFolder = !this.makingFolder; this.newFolderName = ''; this.error = ''; })
        Button(this.label('Home', '主目录')).fontSize(Tokens.textCaption).fontColor(this.ink())
          .backgroundColor(this.pillColor()).onClick(() => { this.openBrowser('~', this.browsingExtra); })
        Button(this.browsingExtra ? this.label('Add Folder', '添加文件夹') : this.label('Use This Folder', '选择此文件夹'))
          .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.pillColor())
          .enabled(this.folderListing?.drives !== true)
          .onClick(() => { this.pickCurrentFolder(); })
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm })
      if (this.makingFolder) {
        Row({ space: Tokens.spaceXs }) {
          TextInput({ text: this.newFolderName, placeholder: this.label('Folder name', '文件夹名称') })
            .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.fieldColor()).layoutWeight(1)
            .onChange((value: string) => { this.newFolderName = value; this.error = ''; })
          Button(this.label('Create', '创建')).fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(this.pillColor()).enabled(this.newFolderName.trim().length > 0 && !this.busy)
            .onClick(() => { this.makeFolder(); })
          Button(this.label('Cancel', '取消')).fontSize(Tokens.textCaption).fontColor(this.secondary())
            .backgroundColor(Color.Transparent).onClick(() => { this.makingFolder = false; this.error = ''; })
        }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Row({ space: Tokens.spaceXs }) {
        Text(this.label('Show hidden folders', '显示隐藏文件夹')).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.showHidden })
          .onChange((value: boolean) => { this.showHidden = value; this.loadFolders(); })
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      if (this.loadingFolders) {
        LoadingProgress().width(24).height(24).margin({ top: Tokens.spaceLg })
      } else if (this.error.length > 0) {
        this.errorText()
        Button(this.label('Try again', '重试')).onClick(() => { this.loadFolders(); })
      } else if (this.folders.length === 0) {
        Text(this.label('No folders here', '此处没有文件夹')).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .width('100%').textAlign(TextAlign.Center).padding(Tokens.spaceLg)
      } else {
        List() {
          ForEach(this.folders, (entry: HerdrFileNode) => {
            ListItem() {
              Row({ space: Tokens.spaceSm }) {
                SymbolGlyph($r('sys.symbol.folder')).fontSize(18).fontColor([this.dark ? Palette.primaryDark : Palette.primary])
                Text(entry.name).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([this.secondary()])
              }.width('100%').height(48).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
            }.onClick(() => { this.browseStack.push(entry.path); this.error = ''; this.loadFolders(); })
          }, (entry: HerdrFileNode) => entry.path)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private extraFolderEditor() {
    Column({ space: Tokens.spaceXs }) {
      ForEach(this.extraDirs, (dir: string) => {
        Row({ space: Tokens.spaceSm }) {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([this.secondary()])
          Text(dir).fontSize(Tokens.textCaption).fontColor(this.ink()).layoutWeight(1).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('×').fontSize(20).fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => { this.extraDirs = this.extraDirs.filter((item: string) => item !== dir); })
        }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceXs, top: 6, bottom: 6 })
          .backgroundColor(this.fieldColor()).borderRadius(8)
      }, (dir: string) => dir)
      Row({ space: Tokens.spaceXs }) {
        TextInput({ text: this.extraTyped, placeholder: this.label('Add folder path', '添加文件夹路径') })
          .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.fieldColor()).layoutWeight(1)
          .onChange((value: string) => { this.extraTyped = value; this.error = ''; })
        Button(this.label('Add', '添加')).fontSize(Tokens.textCaption).fontColor(this.ink())
          .backgroundColor(this.pillColor()).onClick(() => { this.addExtraFolder(); })
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private recentFolders() {
    if (this.recent().length > 0) {
      Column({ space: Tokens.spaceXs }) {
        Text(this.label('Recent Folders', '最近使用的文件夹')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        ForEach(this.recent().slice(0, 8), (path: string) => {
          Button(path).fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.fieldColor())
            .width('100%').onClick(() => { this.folder = path; })
        }, (path: string) => path)
      }.width('100%')
    }
  }

  @Builder
  private agentPickerRow() {
    Row({ space: Tokens.spaceSm }) {
      Text(this.label('Start', '启动')).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
      Button(this.startAgent.length > 0 ? this.agentTitle(this.startAgent) : this.label('Nothing', '不启动'))
        .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.pillColor())
        .onClick(() => { this.chooseAgent(); })
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.fieldColor()).borderRadius(12)
  }

  @Builder
  private formRow(title: string, value: string, action: () => void) {
    Row({ space: Tokens.spaceSm }) {
      Text(title).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
      Text(value).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([this.secondary()])
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.fieldColor()).borderRadius(12).onClick(action)
  }

  @Builder
  private errorText() {
    Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? '#ff9a9a' : '#b42318')
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
  }

  private title(): string {
    if (this.mode === 'new') return this.label('New Workspace', '新建工作区');
    if (this.mode === 'folders') return this.workspace?.title() ?? this.label('Folders', '文件夹');
    return this.workspace?.title() ?? this.label('Worktree', 'Worktree');
  }

  private actionTitle(): string {
    return this.busy ? this.label('Saving…', '保存中…') : this.label(this.mode === 'new' ? 'Create' : 'Save', this.mode === 'new' ? '创建' : '保存');
  }

  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private fieldColor(): string { return this.dark ? Palette.pillDark : Palette.pill; }
  private pillColor(): string { return this.dark ? Palette.pillDark : Palette.pill; }

  private basename(path: string): string {
    const clean = path.replace(/\\/g, '/').replace(/\/+$/, '');
    return clean.substring(clean.lastIndexOf('/') + 1) || clean;
  }

  private recent(): string[] {
    const counts = new Map<string, number>();
    const snap = this.client?.snapshot;
    if (snap === undefined) return [];
    for (const pane of snap.panes) {
      const cwd = pane.cwd;
      if (cwd.length > 0) counts.set(cwd, (counts.get(cwd) ?? 0) + 1);
    }
    return Array.from(counts.keys()).sort((a: string, b: string): number =>
      (counts.get(b) ?? 0) - (counts.get(a) ?? 0) || a.localeCompare(b));
  }

  private addExtraFolder(): void {
    const next = this.extraTyped.trim();
    if (next.length > 0 && !this.extraDirs.includes(next)) this.extraDirs = this.extraDirs.concat([next]);
    this.extraTyped = '';
  }

  private async loadInstalledAgents(): Promise<void> {
    const client = this.client;
    if (client === undefined) return;
    try {
      this.installed = await client.installedAgents();
      if (this.startAgent.length === 0 && this.installed.length > 0) {
        this.startAgent = this.installed.includes('claude') ? 'claude' : this.installed[0];
      }
    } catch (error) {
      this.installed = [];
    }
  }

  private chooseAgent(): void {
    const choices = [this.label('Nothing', '不启动')].concat(this.installed.map((kind: string) => this.agentTitle(kind)));
    const kinds = [''].concat(this.installed);
    const sheets: SheetInfo[] = choices.map((title: string, index: number): SheetInfo => ({
      title: title,
      action: () => { this.startAgent = kinds[index] ?? ''; }
    }));
    this.getUIContext().showActionSheet({
      title: this.label('Start', '启动'), message: '', autoCancel: true,
      confirm: { value: this.label('Cancel', '取消'), action: () => {} }, sheets: sheets
    });
  }

  private agentTitle(kind: string): string {
    switch (kind) {
      case 'claude': return 'Claude Code';
      case 'codex': return 'Codex';
      case 'pi': return 'pi';
      case 'omp': return 'omp';
      case 'amp': return 'Amp';
      case 'opencode': return 'OpenCode';
      case 'devin': return 'Devin';
      case 'hermes': return 'Hermes';
      case 'agy': return 'Antigravity';
      case 'grok': return 'Grok Build';
      default: return kind;
    }
  }

  private openBrowser(path: string, extra: boolean): void {
    this.browsingExtra = extra;
    this.browseStack = [path.length > 0 ? path : '~'];
    this.page = 'browse';
    this.error = '';
    this.loadFolders();
  }

  private async loadFolders(): Promise<void> {
    const client = this.client;
    if (client === undefined) return;
    const path = this.browseStack.length > 0 ? this.browseStack[this.browseStack.length - 1] : '~';
    this.loadingFolders = true;
    this.error = '';
    try {
      this.folderListing = await client.browseComputerFolders(path, this.showHidden);
      this.folders = this.folderListing.entries;
    } catch (error) {
      this.error = (error as Error).message;
    } finally {
      this.loadingFolders = false;
    }
  }

  private async makeFolder(): Promise<void> {
    const client = this.client;
    const name = this.newFolderName.trim();
    const parent = this.folderListing?.path ?? '';
    if (client === undefined || name.length === 0 || parent.length === 0 || this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      const created = await client.createComputerFolder(parent, name);
      this.makingFolder = false;
      this.newFolderName = '';
      this.browseStack.push(created);
      await this.loadFolders();
    } catch (error) {
      this.error = (error as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private pickCurrentFolder(): void {
    const current = this.folderListing?.path ?? (this.browseStack.length > 0 ? this.browseStack[this.browseStack.length - 1] : '~');
    if (this.browsingExtra) {
      if (!this.extraDirs.includes(current)) this.extraDirs = this.extraDirs.concat([current]);
    } else {
      this.folder = current;
      if (this.labelText.trim().length === 0) this.labelText = this.basename(current);
    }
    this.page = 'form';
  }

  private async submit(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      if (this.mode === 'new') {
        const dirs = this.extraDirs.slice();
        const typed = this.extraTyped.trim();
        if (typed.length > 0 && !dirs.includes(typed)) dirs.push(typed);
        const pane = await client.createWorkspace(this.labelText, this.folder, dirs);
        if (pane === undefined || pane.length === 0) throw new Error(this.label('The computer did not return the new workspace.', '电脑未返回新工作区。'));
        let failure = '';
        if (this.startAgent.length > 0) {
          try {
            await client.startAgent(pane, this.startAgent);
          } catch (error) {
            failure = (error as Error).message;
          }
        }
        this.onCreated?.(pane, failure);
      } else if (this.mode === 'folders') {
        if (this.workspace === undefined) throw new Error(this.label('Workspace is unavailable.', '工作区不可用。'));
        const dirs = this.extraDirs.slice();
        const typed = this.extraTyped.trim();
        if (typed.length > 0 && !dirs.includes(typed)) dirs.push(typed);
        await client.setWorkspaceDirs(this.workspace, dirs);
        this.onBack?.();
      } else {
        if (this.workspace === undefined) throw new Error(this.label('Workspace is unavailable.', '工作区不可用。'));
        await client.setWorktree(this.workspace, this.worktreeOn, this.base);
        this.onBack?.();
      }
    } catch (error) {
      this.error = (error as Error).message;
    } finally {
      this.busy = false;
    }
  }
}
