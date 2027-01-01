import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { HerdrFleet } from '../../core/herdr/HerdrFleet';
import { ThreadHomeBack } from '../../core/threads/ThreadHome';
import { resourceText } from '../../design/SafeText';
import {
  AgentLaunchCatalog,
  AgentLaunchCommand,
  AgentLaunchModel,
  AgentLaunchPick,
  AgentLaunchPrefs,
  AgentLaunchAttachmentHandoff,
  AgentLaunchHandoff,
  HerdrAccount,
  HerdrLaunchResult
} from '../../core/herdr/AgentLaunch';
import { HerdrWorkspace } from '../../core/herdr/HerdrModels';
import { PromptInfo } from '../../core/settings/AppSettings';
import { Palette, Tokens } from '../../design/Tokens';
import { SettingsStore } from '../settings/SettingsStore';
import { systemDark } from '../settings/SettingsTheme';
import { ChatFilePicker } from '../../platform/ChatFilePicker';
import { ImagePicker } from '../../platform/ImagePicker';
import { PickedImage } from '../../platform/ImagePicker';

class AgentLaunchAttachment {
  readonly id: string;
  readonly name: string;
  readonly mediaType: string;
  path: string = '';

  constructor(name: string, mediaType: string) {
    this.name = name;
    this.mediaType = mediaType;
    this.id = `${Date.now()}-${Math.floor(Math.random() * 1000000)}`;
  }
}

/** The chat-capable agents have a lazy first-message composer on iOS and
 *  Android; the others still open a terminal directly. */
export function agentOpensInChat(kind: string): boolean {
  return ['claude', 'codex', 'pi', 'omp', 'agy', 'opencode', 'grok'].indexOf(kind) >= 0;
}

/** First-message and launch controls, matching both mobile Agents flows. */
@Component
export struct AgentLaunchView {
  @Prop workspace: HerdrWorkspace = new HerdrWorkspace();
  @Prop fleet: HerdrFleet = new HerdrFleet([]);
  @Prop kind: string = '';
  @Prop cwd: string = '';
  @Prop wantsWorktree: boolean = false;
  @Prop themeMode: string = 'system';
  agentBack: ThreadHomeBack | undefined = undefined;
  onBack: (() => void) | undefined = undefined;
  onOpenPane: ((paneID: string, handoff?: AgentLaunchHandoff) => void) | undefined = undefined;

  @State private catalog: AgentLaunchCatalog | undefined = undefined;
  @State private accounts: HerdrAccount[] = [];
  @State private selectedModel: string = '';
  @State private selectedEffort: string = '';
  @State private customModel: boolean = false;
  @State private customModelText: string = '';
  @State private permissionMode: string = '';
  @State private selectedAccount: string = '';
  @State private draft: string = '';
  @State private commands: AgentLaunchCommand[] = [];
  @State private mentions: AgentLaunchCommand[] = [];
  @State private savedPrompts: PromptInfo[] = [];
  @State private promptsLoaded: boolean = false;
  @State private attachments: AgentLaunchAttachment[] = [];
  @State private uploadError: string = '';
  @State private launchError: string = '';
  @State private progress: string = '';
  @State private modelSearch: string = '';
  @State private showModels: boolean = false;
  @State private showEfforts: boolean = false;
  @State private showPermissions: boolean = false;
  @State private showAccounts: boolean = false;
  @State private loading: boolean = true;
  @State private attaching: boolean = false;
  @State private submitting: boolean = false;
  @State private createdPaneID: string = '';
  @State private createdPromptNeedsReview: boolean = false;
  @State private createdHandoff: AgentLaunchHandoff | undefined = undefined;
  @State private launchUncertain: boolean = false;
  private store: preferences.Preferences | undefined = undefined;
  private previousBack: (() => boolean) | undefined = undefined;
  private launchBackHandler: (() => boolean) | undefined = undefined;

  aboutToAppear(): void {
    this.installBackHandler();
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context !== undefined) {
      try {
        this.store = preferences.getPreferencesSync(context, { name: 'alma.herdr.launch' });
        this.restorePick();
      } catch (_e) {
        this.store = undefined;
      }
    }
    this.loadOptions();
  }

  aboutToDisappear(): void {
    if (this.agentBack !== undefined && this.launchBackHandler !== undefined &&
      this.agentBack.handle === this.launchBackHandler) {
      this.agentBack.handle = this.previousBack;
    }
    this.launchBackHandler = undefined;
    this.previousBack = undefined;
  }

  private installBackHandler(): void {
    const back = this.agentBack;
    if (back === undefined) return;
    this.previousBack = back.handle;
    this.launchBackHandler = () => {
      this.onBack?.();
      return true;
    };
    back.handle = this.launchBackHandler;
  }

  private async loadOptions(): Promise<void> {
    this.loading = true;
    try {
      const fast = await this.fleet.launchCatalog(this.workspace.id, this.kind, this.cwd, true);
      if (fast !== undefined) {
        this.catalog = this.kind === 'agy' ? fast.agyNormalized() : fast;
        if (fast.loading) {
          const full = await this.fleet.launchCatalog(this.workspace.id, this.kind, this.cwd, false);
          if (full !== undefined) this.catalog = this.kind === 'agy' ? full.agyNormalized() : full;
        }
      }
    } catch (error) {
      this.launchError = error instanceof Error ? error.message : String(error);
    }
    try {
      this.accounts = await this.fleet.accounts(this.workspace.id, this.kind);
    } catch (_e) {
      this.accounts = [];
    }
    if (this.selectedAccount.length > 0 && !this.accounts.some((account: HerdrAccount) => account.id === this.selectedAccount)) {
      this.selectedAccount = '';
    }
    try {
      this.commands = await this.fleet.agentCommands(this.workspace.id, this.kind, this.cwd, false);
    } catch (_e) {
      this.commands = [];
    }
    if (AgentLaunchCommand.mentionSigil(this.kind).length > 0) {
      try {
        this.mentions = await this.fleet.agentCommands(this.workspace.id, this.kind, this.cwd, true);
      } catch (_e) {
        this.mentions = [];
      }
    }
    this.loading = false;
  }

  private restorePick(): void {
    const store = this.store;
    if (store === undefined) return;
    const saved = AgentLaunchPrefs.load(store, this.kind);
    if (saved !== undefined) {
      this.selectedModel = saved.model;
      this.selectedEffort = saved.effort;
      this.customModel = saved.custom;
      this.customModelText = saved.custom ? saved.model : '';
      this.permissionMode = saved.permissionMode;
    }
    this.selectedAccount = AgentLaunchPrefs.loadAccount(store, this.kind);
  }

  private savePick(): void {
    const store = this.store;
    if (store === undefined) return;
    const pick = new AgentLaunchPick();
    pick.model = this.selectedModel;
    pick.effort = this.selectedEffort;
    pick.custom = this.customModel;
    pick.permissionMode = this.permissionMode;
    AgentLaunchPrefs.save(store, this.kind, pick);
    AgentLaunchPrefs.saveAccount(store, this.kind, this.selectedAccount);
  }

  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.themeMode === 'dark') return true;
    if (this.themeMode === 'light') return false;
    return systemDark(context);
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark() ? Palette.cardDark : Palette.card; }
  private input(): string { return this.dark() ? Palette.pillDark : Palette.pill; }
  private fs(size: number): number { return Math.round(size * SettingsStore.textSizeScale() * 10) / 10; }

  private modelLabel(): string {
    if (this.selectedModel.length > 0) {
      return this.catalog?.namedModel(this.selectedModel)?.title() ?? this.selectedModel;
    }
    return this.catalog?.currentModelName() ?? '';
  }

  private effortLabel(): string {
    return this.selectedEffort.length > 0 ? this.selectedEffort : this.catalog?.currentEffort(this.selectedModel) ?? '';
  }

  private effectivePermission(): string {
    return this.permissionMode.length > 0 ? this.permissionMode : this.catalog?.defaultPermissionMode ?? '';
  }

  private chooseModel(id: string, custom: boolean = false): void {
    this.selectedModel = id;
    this.customModel = custom;
    this.customModelText = custom ? id : '';
    const options = this.catalog?.effortOptions(id) ?? [];
    if (this.selectedEffort.length > 0 && options.indexOf(this.selectedEffort) < 0) this.selectedEffort = '';
    this.showModels = false;
    this.savePick();
  }

  private chooseEffort(level: string): void {
    this.selectedEffort = level;
    this.showEfforts = false;
    this.savePick();
  }

  private launchArgs(): string[] {
    if (this.catalog === undefined) return [];
    const pick = new AgentLaunchPick();
    pick.model = this.selectedModel;
    pick.effort = this.selectedEffort;
    pick.custom = this.customModel;
    return this.catalog.launchArgs(pick);
  }

  private async changeDraft(value: string): Promise<void> {
    this.draft = value;
    this.launchError = '';
    const query = AgentLaunchCommand.slashQuery(value);
    if (query !== undefined && !this.promptsLoaded) {
      this.promptsLoaded = true;
      try { this.savedPrompts = await this.fleet.savedPrompts(this.workspace.id); } catch (_e) { this.promptsLoaded = false; }
    }
  }

  private slashMatches(): AgentLaunchCommand[] {
    const query = AgentLaunchCommand.slashQuery(this.draft);
    if (query === undefined) return [];
    const all = AgentLaunchCommand.builtIn(this.kind);
    const seen = new Set<string>();
    for (const command of all) seen.add(command.name);
    for (const command of this.commands) if (!seen.has(command.name)) all.push(command);
    return AgentLaunchCommand.matching(query, all).slice(0, 8);
  }

  private promptMatches(): PromptInfo[] {
    const query = AgentLaunchCommand.slashQuery(this.draft);
    if (query === undefined) return [];
    const q = query.toLowerCase();
    return this.savedPrompts.map((prompt: PromptInfo) => prompt).filter((prompt: PromptInfo) =>
      q.length === 0 || prompt.name.toLowerCase().includes(q) || prompt.content.toLowerCase().includes(q))
      .sort((a: PromptInfo, b: PromptInfo) => {
        const score = (prompt: PromptInfo): number => prompt.name.toLowerCase().startsWith(q) ? 0 :
          prompt.name.toLowerCase().includes(q) ? 1 : 2;
        return score(a) - score(b);
      }).slice(0, 8);
  }

  private mentionMatches(): AgentLaunchCommand[] {
    const sigil = AgentLaunchCommand.mentionSigil(this.kind);
    if (sigil.length === 0 || AgentLaunchCommand.slashQuery(this.draft) !== undefined) return [];
    const query = AgentLaunchCommand.mentionQuery(this.draft, sigil);
    return query === undefined ? [] : AgentLaunchCommand.matchingMentions(query.query, this.mentions, sigil).slice(0, 8);
  }

  private chooseCommand(command: AgentLaunchCommand): void {
    this.draft = `/${command.name} `;
  }

  private choosePrompt(prompt: PromptInfo): void {
    this.draft = prompt.content;
  }

  private chooseMention(command: AgentLaunchCommand): void {
    const sigil = AgentLaunchCommand.mentionSigil(this.kind);
    const query = AgentLaunchCommand.mentionQuery(this.draft, sigil);
    if (query === undefined) return;
    this.draft = `${this.draft.substring(0, query.start)}${AgentLaunchCommand.mentionText(command.name, sigil)} `;
  }

  private async addAttachment(name: string, mediaType: string, data: Uint8Array, image: boolean): Promise<void> {
    if (this.attachments.length >= 6 || this.attaching) return;
    this.attaching = true;
    this.uploadError = '';
    const attachment = new AgentLaunchAttachment(name, mediaType);
    this.attachments = this.attachments.concat([attachment]);
    try {
      attachment.path = image
        ? await this.fleet.uploadBytes(this.workspace.id, data, mediaType)
        : await this.fleet.uploadFile(this.workspace.id, data, mediaType, name);
      this.attachments = this.attachments.slice();
    } catch (error) {
      this.attachments = this.attachments.filter((item: AgentLaunchAttachment) => item.id !== attachment.id);
      this.uploadError = error instanceof Error ? error.message : String(error);
    }
    this.attaching = false;
  }

  private async attachFiles(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined || this.attaching || this.attachments.length >= 6) return;
    this.attaching = true;
    try {
      const picked = await ChatFilePicker.pick(context);
      this.attaching = false;
      const room = Math.max(0, 6 - this.attachments.length);
      for (const file of picked.slice(0, room)) await this.addAttachment(file.filename, file.mediaType, file.data, false);
    } catch (error) {
      this.attaching = false;
      this.uploadError = error instanceof Error ? error.message : this.label($r('app.string.agent_launch_file_picker_failed'), 'Could not open the file picker.');
    }
  }

  private async attachPhoto(): Promise<void> {
    if (this.attaching || this.attachments.length >= 6) return;
    this.attaching = true;
    try {
      const photo: PickedImage | undefined = await ImagePicker.pick();
      this.attaching = false;
      if (photo !== undefined) await this.addAttachment(photo.filename, photo.mediaType, photo.data, true);
    } finally {
      this.attaching = false;
    }
  }

  private removeAttachment(id: string): void {
    this.attachments = this.attachments.filter((item: AgentLaunchAttachment) => item.id !== id);
  }

  private composeMessage(): string {
    return this.composeMessageFrom(this.draft, this.attachments);
  }

  private composeMessageFrom(text: string, attachments: AgentLaunchAttachment[]): string {
    const paths = attachments.map((attachment: AgentLaunchAttachment) => attachment.path)
      .filter((path: string) => path.length > 0)
      .map((path: string) => path.indexOf(' ') >= 0 ? `"${path}"` : path);
    const normalized = text.trim();
    if (normalized.length > 0) paths.push(normalized);
    return paths.join(' ');
  }

  private async submit(): Promise<void> {
    if (this.submitting || this.attachments.some((attachment: AgentLaunchAttachment) => attachment.path.length === 0)) return;
    if (this.launchUncertain) return;
    if (this.createdPaneID.length > 0) {
      this.openCreatedPane();
      return;
    }
    const firstText = this.draft.trim();
    const firstAttachments = this.attachments.slice();
    const message = this.composeMessage();
    if (message.length === 0) return;
    // The launch owns the first prompt now. Keep this composer available for
    // a follow-up while the computer creates the pane.
    this.draft = '';
    this.attachments = [];
    await this.startLaunch(message, this.wantsWorktree, firstText, firstAttachments);
  }

  private async startLaunch(message: string, useWorktree: boolean, firstText: string,
    firstAttachments: AgentLaunchAttachment[]): Promise<void> {
    this.submitting = true;
    this.launchError = '';
    this.launchUncertain = false;
    this.progress = useWorktree ? 'repo' : 'open';
    const effectivePermission = this.effectivePermission();
    try {
      const result: HerdrLaunchResult | undefined = await this.fleet.launchFirstMessage(
        this.workspace, this.cwd, this.kind, this.agentTitle(), useWorktree, message,
        this.launchArgs(), effectivePermission, this.selectedAccount,
        (step: string, detail: string) => { this.progress = detail.length > 0 ? `${step} ${detail}` : step; }
      );
      if (result === undefined || result.paneID.length === 0) {
        this.launchError = this.label($r('app.string.agent_launch_missing_tab'), 'The computer did not return the new tab.');
        this.launchUncertain = true;
        this.restoreSubmittedDraft(firstText, firstAttachments);
        return;
      }
      await this.waitForPane(result.paneID);
      if (result.promptError.length > 0) {
        this.createdPaneID = result.paneID;
        this.createdPromptNeedsReview = result.typed;
        this.launchError = result.promptError;
        const handoff = this.makeHandoff(result.paneID,
          result.typed ? '' : firstText, result.typed ? [] : firstAttachments, result.promptError, result.typed);
        this.createdHandoff = handoff;
        // The pane now owns recovery. The mobile flows hand over creation
        // time follow-up only after a successful first prompt.
        this.draft = '';
        this.attachments = [];
        this.onOpenPane?.(result.paneID, handoff);
        return;
      }
      await this.waitForAttachments();
      // Match PendingTabs.composeMessage on Android: attachment paths become
      // part of the follow-up draft handed to the created pane.
      const followUp = this.composeMessage();
      const handoff = this.makeHandoff(result.paneID, followUp, []);
      this.draft = '';
      this.attachments = [];
      this.onOpenPane?.(result.paneID, handoff);
    } catch (error) {
      this.launchError = error instanceof Error ? error.message : String(error);
      this.launchUncertain = true;
      this.restoreSubmittedDraft(firstText, firstAttachments);
    } finally {
      this.submitting = false;
      this.progress = '';
    }
  }

  private restoreSubmittedDraft(text: string, attachments: AgentLaunchAttachment[]): void {
    const followUp = this.draft.trim();
    this.draft = text.length > 0 && followUp.length > 0 ? `${text}\n\n${followUp}` : (text.length > 0 ? text : followUp);
    this.attachments = attachments.concat(this.attachments);
  }

  private makeHandoff(paneID: string, text: string, attachments: AgentLaunchAttachment[], notice: string = '',
    typed: boolean = false): AgentLaunchHandoff | undefined {
    const files: AgentLaunchAttachmentHandoff[] = attachments
      .filter((attachment: AgentLaunchAttachment) => attachment.path.length > 0)
      .map((attachment: AgentLaunchAttachment) => new AgentLaunchAttachmentHandoff(
        attachment.name, attachment.mediaType, attachment.path));
    if (text.trim().length === 0 && files.length === 0 && notice.length === 0 && !typed) return undefined;
    return new AgentLaunchHandoff(paneID, text, files, notice, typed);
  }

  private async waitForAttachments(): Promise<void> {
    while (this.attaching) {
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
    }
  }

  private openCreatedPane(): void {
    if (this.createdPaneID.length === 0) return;
    this.onOpenPane?.(this.createdPaneID, this.createdHandoff);
  }

  private async waitForPane(paneID: string): Promise<void> {
    for (let attempt = 0; attempt < 120; attempt++) {
      if (this.fleet.snapshot().pane(paneID) !== undefined) return;
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
    }
  }

  private retryWithoutWorktree(): void {
    if (this.launchUncertain) return;
    const message = this.composeMessage();
    if (message.length > 0 && this.createdPaneID.length === 0) {
      const text = this.draft.trim();
      const attachments = this.attachments.slice();
      this.draft = '';
      this.attachments = [];
      this.startLaunch(message, false, text, attachments);
    }
  }

  private agentTitle(): string {
    switch (this.kind) {
      case 'claude': return 'Claude';
      case 'codex': return 'Codex';
      case 'pi': return 'pi';
      case 'omp': return 'omp';
      case 'amp': return 'Amp';
      case 'opencode': return 'OpenCode';
      case 'devin': return 'Devin';
      case 'hermes': return 'Hermes';
      case 'agy': return 'Antigravity';
      case 'grok': return 'Grok';
      default: return this.kind;
    }
  }

  private selectedAccountName(): string {
    for (const account of this.accounts) if (account.id === this.selectedAccount) return account.name;
    return this.label($r('app.string.agent_launch_default_account'), 'Default account');
  }

  private filteredModels(): AgentLaunchModel[] {
    const query = this.modelSearch.trim().toLowerCase();
    if (query.length === 0) return this.catalog?.models ?? [];
    return (this.catalog?.models ?? []).filter((model: AgentLaunchModel) =>
      model.id.toLowerCase().includes(query) || model.title().toLowerCase().includes(query) || model.group.toLowerCase().includes(query) || model.description.toLowerCase().includes(query));
  }

  @Builder
  private modelChoices() {
    Column({ space: 6 }) {
      TextInput({ placeholder: $r('app.string.agent_launch_search_models'), text: this.modelSearch })
        .height(40).padding({ left: 10, right: 10 }).borderRadius(10).backgroundColor(this.input()).fontColor(this.fg())
        .onChange((value: string) => { this.modelSearch = value; })
      Button(this.catalog?.currentModelName().length ? `${this.label($r('app.string.agent_launch_default'), 'Default')} · ${this.catalog?.currentModelName()}` : this.label($r('app.string.agent_launch_default'), 'Default'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.input()).onClick(() => this.chooseModel(''))
      Scroll() {
        Column({ space: 4 }) {
          ForEach(this.filteredModels(), (model: AgentLaunchModel) => {
            Column({ space: 2 }) {
              Text(model.title()).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg()).width('100%')
              if (model.group.length > 0 || model.description.length > 0) {
                Text(model.group.length > 0 ? `${model.group}${model.description.length > 0 ? ` · ${model.description}` : ''}` : model.description)
                  .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%').maxLines(2)
              }
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(9).borderRadius(10)
            .backgroundColor(model.id === this.selectedModel ? (this.dark() ? Palette.selectionDark : Palette.selection) : this.input())
            .onClick(() => this.chooseModel(model.id))
          }, (model: AgentLaunchModel) => model.id)
        }
      }.height(210).scrollBar(BarState.Auto)
      Row({ space: 8 }) {
        TextInput({ placeholder: $r('app.string.agent_launch_custom_model'), text: this.customModelText })
          .type(InputType.Normal).layoutWeight(1).height(40).padding({ left: 10, right: 10 })
          .borderRadius(10).backgroundColor(this.input()).fontColor(this.fg())
          .onChange((value: string) => { this.customModelText = value; })
        Button($r('app.string.agent_launch_use_model'))
          .fontSize(this.fs(Tokens.textCaption)).height(40).onClick(() => {
            const value = this.customModelText.trim();
            if (AgentLaunchCatalog.validModelID(value)) this.chooseModel(value, this.catalog?.namedModel(value) === undefined);
          })
      }
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(this.surface())
  }

  @Builder
  private effortChoices() {
    Column({ space: 4 }) {
      Button($r('app.string.agent_launch_default_effort'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.input()).onClick(() => this.chooseEffort(''))
      ForEach(this.catalog?.effortOptions(this.selectedModel) ?? [], (level: string) => {
        Button(level).width('100%').fontColor(this.fg()).backgroundColor(level === this.selectedEffort ?
          (this.dark() ? Palette.selectionDark : Palette.selection) : this.input()).onClick(() => this.chooseEffort(level))
      }, (level: string) => level)
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(this.surface())
  }

  @Builder
  private permissionChoices() {
    Column({ space: 4 }) {
      Button($r('app.string.agent_launch_host_default'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.input()).onClick(() => {
          this.permissionMode = '';
          this.showPermissions = false;
          this.savePick();
        })
      Button($r('app.string.agent_launch_ask'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.permissionMode === 'ask' ?
          (this.dark() ? Palette.selectionDark : Palette.selection) : this.input()).onClick(() => {
          this.permissionMode = 'ask';
          this.showPermissions = false;
          this.savePick();
        })
      Button($r('app.string.agent_launch_full_access'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.permissionMode === 'bypass' ?
          (this.dark() ? Palette.selectionDark : Palette.selection) : this.input()).onClick(() => {
          this.permissionMode = 'bypass';
          this.showPermissions = false;
          this.savePick();
        })
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(this.surface())
  }

  @Builder
  private accountChoices() {
    Column({ space: 4 }) {
      Button($r('app.string.agent_launch_default_account'))
        .width('100%').fontColor(this.fg()).backgroundColor(this.input()).onClick(() => {
          this.selectedAccount = '';
          this.showAccounts = false;
          this.savePick();
        })
      ForEach(this.accounts, (account: HerdrAccount) => {
        Button(account.name).width('100%').fontColor(this.fg()).backgroundColor(account.id === this.selectedAccount ?
          (this.dark() ? Palette.selectionDark : Palette.selection) : this.input()).onClick(() => {
          this.selectedAccount = account.id;
          this.showAccounts = false;
          this.savePick();
        })
      }, (account: HerdrAccount) => account.id)
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(this.surface())
  }

  @Builder
  private suggestions() {
    if (this.slashMatches().length > 0 || this.promptMatches().length > 0 || this.mentionMatches().length > 0) {
      Column({ space: 4 }) {
        ForEach(this.slashMatches(), (command: AgentLaunchCommand) => {
          Row({ space: 8 }) {
            Text(`/${command.name}`).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
            if (command.description.length > 0) Text(command.description).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
          }
          .width('100%').padding(8).borderRadius(8).backgroundColor(this.input()).onClick(() => this.chooseCommand(command))
        }, (command: AgentLaunchCommand) => `slash-${command.name}`)
        ForEach(this.promptMatches(), (prompt: PromptInfo) => {
          Column({ space: 2 }) {
            Text(prompt.name).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg()).width('100%')
            if (prompt.content.length > 0) Text(prompt.content).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(2).width('100%')
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(8).borderRadius(8).backgroundColor(this.input())
          .onClick(() => this.choosePrompt(prompt))
        }, (prompt: PromptInfo) => `prompt-${prompt.id}`)
        ForEach(this.mentionMatches(), (command: AgentLaunchCommand) => {
          Row({ space: 8 }) {
            Text(`${AgentLaunchCommand.mentionSigil(this.kind)}${command.name}`).fontSize(this.fs(Tokens.textBody)).fontColor(this.fg())
            if (command.description.length > 0) Text(command.description).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).maxLines(1)
          }
          .width('100%').padding(8).borderRadius(8).backgroundColor(this.input()).onClick(() => this.chooseMention(command))
        }, (command: AgentLaunchCommand) => `mention-${command.name}`)
      }
      .width('100%').padding(8).borderRadius(12).backgroundColor(this.surface())
    }
  }

  @Builder
  private composer() {
    Column({ space: 8 }) {
      this.suggestions()
      if (this.attachments.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.attachments, (attachment: AgentLaunchAttachment) => {
              Row({ space: 4 }) {
                Text(attachment.name).fontSize(this.fs(Tokens.textCaption)).fontColor(this.fg()).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 180 })
                Button('×').height(24).width(24).fontColor(this.secondary()).backgroundColor(Color.Transparent)
                  .onClick(() => this.removeAttachment(attachment.id))
              }
              .padding({ left: 10, right: 4, top: 5, bottom: 5 }).borderRadius(10).backgroundColor(this.input())
            }, (attachment: AgentLaunchAttachment) => attachment.id)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      }
      TextArea({ placeholder: $r('app.string.agent_launch_prompt'), text: this.draft })
        .width('100%').height(130).padding(12).borderRadius(12).backgroundColor(this.input()).fontColor(this.fg())
        .enabled(this.createdPaneID.length === 0)
        .onChange((value: string) => { this.changeDraft(value); })
      if (this.uploadError.length > 0) {
        Text(this.uploadError).fontSize(this.fs(Tokens.textCaption)).fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive).width('100%')
      }
      Row({ space: 8 }) {
        Button($r('app.string.agent_launch_photo'))
          .height(38).fontSize(this.fs(Tokens.textCaption))
          .enabled(this.createdPaneID.length === 0 && !this.launchUncertain && !this.attaching && this.attachments.length < 6)
          .onClick(() => { this.attachPhoto(); })
        Button($r('app.string.agent_launch_file'))
          .height(38).fontSize(this.fs(Tokens.textCaption))
          .enabled(this.createdPaneID.length === 0 && !this.launchUncertain && !this.attaching && this.attachments.length < 6)
          .onClick(() => { this.attachFiles(); })
        Blank().layoutWeight(1)
        Button(this.submitting ? $r('app.string.agent_launch_starting') : $r('app.string.agent_launch_send'))
          .height(40).padding({ left: 16, right: 16 }).borderRadius(20)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.submitting && !this.launchUncertain && this.createdPaneID.length === 0 &&
            !this.attaching && this.attachments.every((item: AgentLaunchAttachment) => item.path.length > 0) &&
            this.composeMessage().length > 0)
          .onClick(() => { this.submit(); })
      }
      if (this.progress.length > 0) {
        Text(this.progressText()).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
      }
      if (this.launchError.length > 0) {
        Text(this.launchError).fontSize(this.fs(Tokens.textCaption)).fontColor(this.dark() ? Palette.destructiveDark : Palette.destructive).width('100%')
        if (this.createdPaneID.length > 0) {
          if (this.createdPromptNeedsReview) {
            Text($r('app.string.agent_launch_message_may_be_typed'))
              .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
          }
          Button($r('app.string.agent_launch_open_tab')).height(38).onClick(() => { this.openCreatedPane(); })
        } else if (this.wantsWorktree && !this.launchUncertain) {
          Button($r('app.string.agent_launch_without_worktree')).height(38).onClick(() => { this.retryWithoutWorktree(); })
        }
      }
    }
    .width('100%')
  }

  private progressText(): string {
    const raw = this.progress;
    const detailAt = raw.indexOf(' ');
    const step = detailAt < 0 ? raw : raw.substring(0, detailAt);
    const detail = detailAt < 0 ? '' : raw.substring(detailAt + 1);
    switch (step) {
      case 'repo': return this.label($r('app.string.agent_launch_checking_repository'), 'Checking repository');
      case 'fetch': return `${this.label($r('app.string.agent_launch_pulling_latest'), 'Pulling latest from')} ${detail}`;
      case 'base': return `${this.label($r('app.string.agent_launch_starting_from'), 'Starting from')} ${detail}`;
      case 'dir': return `${this.label($r('app.string.agent_launch_creating_folder'), 'Creating folder')} ${detail}`;
      case 'branch': return `${this.label($r('app.string.agent_launch_preparing_worktree'), 'Preparing the worktree')} ${detail}`;
      case 'open': return this.label($r('app.string.agent_launch_opening_tab'), 'Opening the tab');
      case 'agent': return `${this.label($r('app.string.agent_launch_starting_agent'), 'Starting')} ${detail}`;
      case 'send': return this.label($r('app.string.agent_launch_sending_first_message'), 'Sending the first message');
      default: return raw;
    }
  }

  private label(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  @Builder
  private launchControls() {
    Column({ space: 8 }) {
      if (this.catalog?.canPickModel() === true) {
        Row({ space: 8 }) {
          Text($r('app.string.agent_launch_model')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).layoutWeight(1)
          Button(this.modelLabel().length > 0 ? this.modelLabel() : this.label($r('app.string.agent_launch_default'), 'Default'))
            .height(36).fontSize(this.fs(Tokens.textCaption)).onClick(() => { this.showModels = !this.showModels; this.showEfforts = false; })
        }.width('100%')
        if (this.showModels) this.modelChoices()
      }
      if (this.catalog?.canPickEffort(this.selectedModel) === true) {
        Row({ space: 8 }) {
          Text($r('app.string.agent_launch_effort')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).layoutWeight(1)
          Button(this.effortLabel().length > 0 ? this.effortLabel() : this.label($r('app.string.agent_launch_default'), 'Default'))
            .height(36).fontSize(this.fs(Tokens.textCaption)).onClick(() => { this.showEfforts = !this.showEfforts; })
        }.width('100%')
        if (this.showEfforts) this.effortChoices()
      }
      if (this.accounts.length > 0) {
        Row({ space: 8 }) {
          Text($r('app.string.agent_launch_account')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).layoutWeight(1)
          Button(this.selectedAccountName()).height(36).fontSize(this.fs(Tokens.textCaption))
            .onClick(() => { this.showAccounts = !this.showAccounts; })
        }.width('100%')
        if (this.showAccounts) this.accountChoices()
      }
      if (this.catalog?.canPickModel() === true || this.catalog?.canPickEffort(this.selectedModel) === true ||
        (this.catalog?.defaultPermissionMode.length ?? 0) > 0 || this.permissionMode.length > 0) {
        Row({ space: 8 }) {
          Text($r('app.string.agent_launch_permission')).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).layoutWeight(1)
          Button(this.effectivePermission() === 'bypass' ? $r('app.string.agent_launch_full_access') :
            this.effectivePermission() === 'ask' ? $r('app.string.agent_launch_ask') : $r('app.string.agent_launch_host_default'))
            .height(36).fontSize(this.fs(Tokens.textCaption)).onClick(() => { this.showPermissions = !this.showPermissions; })
        }.width('100%')
        if (this.showPermissions) this.permissionChoices()
      }
      if (this.catalog !== undefined && this.catalog.problem.length > 0) Text(this.catalog.problem)
        .fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
    }
    .width('100%').padding(12).borderRadius(Tokens.radiusCard).backgroundColor(this.surface())
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Button('‹').width(38).height(38).fontSize(26).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .enabled(!this.submitting).onClick(() => { this.onBack?.(); })
        Column({ space: 2 }) {
          Text($r('app.string.agent_launch_new_chat')).fontSize(this.fs(Tokens.textTitle)).fontColor(this.fg()).width('100%')
          Text(`${this.agentTitle()} · ${this.workspace.title()}`).fontSize(this.fs(Tokens.textCaption)).fontColor(this.secondary()).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) {
            LoadingProgress().width(24).height(24)
          }
          this.launchControls()
          this.composer()
        }
        .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
      }
      .layoutWeight(1).width('100%').scrollBar(BarState.Auto)
    }
    .width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }
}
