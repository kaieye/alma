import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { Board, BoardCard, BoardColumn, BoardDetail, BoardGather, BOARD_COLUMNS, movePatch, parallelPatch } from '../../core/boards/BoardModels';
import { BoardAttachment, BoardModelCatalog, BoardModelOption, BoardModelRules, BoardProject, BoardProjectSync, BoardWorkspaceChoice } from '../../core/boards/BoardModels';
import { BoardText } from '../../core/boards/BoardText';
import { BoardsClient, BoardsRequestError } from '../../core/networking/BoardsClient';
import { WorkspaceFileTransfer } from '../../core/workspace/WorkspaceFileTransfer';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';
import { AgentSubagentMarkdown } from '../agents/AgentSubagentSheet';

const BOARD_HOST_RETRY_DELAYS_MS: number[] = [2000, 5000, 15000, 30000, 60000];

/** Boards entry point: one lane at a time keeps all four columns usable on a phone. */
@Component
export struct BoardsView {
  /** The Boards REST client (a plain property: @Prop would deep-copy the
   *  class instance and lose its methods). */
  client: BoardsClient | undefined = undefined;
  @Prop workspaces: BoardWorkspaceChoice[] = [];
  @Prop themeMode: string = 'system';
  /** Increments for each board_changed event received by the shell. */
  @Prop @Watch('onRevisionChanged') revision: number = 0;
  /** Optional Board route requested by an Agents pane's title menu. */
  @Prop @Watch('onInitialBoardIDChanged') initialBoardID: string = '';
  onBack: (() => void) | undefined = undefined;
  /** Opens a live herdr chat after leaving this board page. */
  onOpenChat: ((paneID: string) => void) | undefined = undefined;

  @State private boards: Board[] = [];
  @State private current: BoardDetail | undefined = undefined;
  @State private selected: BoardCard | undefined = undefined;
  @State private columnIndex: number = 0;
  @State private loading: boolean = false;
  @State private sourceRefreshing: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private loadError: string = '';
  @State private unsupportedHost: boolean = false;
  @State private canRetryLoad: boolean = false;
  @State private retryKind: string = '';
  @State private retryBoardID: string = '';
  @State private creating: boolean = false;
  @State private settingsOpen: boolean = false;
  @State private addingCard: boolean = false;
  @State private settingsBoard: Board | undefined = undefined;
  @State private newBoardName: string = '';
  @State private boardWorkspaceDraft: string = '';
  @State private boardFolderDraft: string = '';
  @State private boardAgentDraft: string = '';
  @State private boardModelDraft: string = '';
  @State private boardAutoRunDraft: boolean = true;
  @State private boardParallelDraft: number = 5;
  @State private boardFollowDraft: boolean = false;
  @State private boardProjectDraft: boolean = false;
  @State private boardIssuesDraft: boolean = false;
  @State private boardIssueLabelDraft: string = '';
  @State private boardCloseIssuesDraft: boolean = true;
  @State private boardProjectChoice: BoardProject | undefined = undefined;
  @State private projectPickerOpen: boolean = false;
  @State private boardProjects: BoardProject[] = [];
  @State private boardProjectsLoading: boolean = false;
  @State private boardProjectsError: string = '';
  @State private boardAdvanced: boolean = false;
  @State private boardModelCatalog: BoardModelCatalog | undefined = undefined;
  private boardModelCatalogKey: string = '';
  @State private titleDraft: string = '';
  @State private bodyDraft: string = '';
  @State private bodyEditing: boolean = false;
  @State private workspaceDraft: string = '';
  @State private folderDraft: string = '';
  @State private agentDraft: string = '';
  @State private modelDraft: string = '';
  @State private effortDraft: string = '';
  @State private reviewNote: string = '';
  @State private advanced: boolean = false;
  @State private modelCatalog: BoardModelCatalog | undefined = undefined;
  @State private previewImage: image.PixelMap | undefined = undefined;
  @State private previewName: string = '';
  @State private dragCardID: string = '';
  @State private parallelValue: number = 5;
  private refreshTimer: number = -1;
  private boardRequestID: number = 0;
  private detailRequestID: number = 0;
  private projectRequestID: number = 0;
  private openBoardSession: number = 0;
  private issueAutoSyncKey: string = '';
  private projectAutoSyncKey: string = '';
  private editEpoch: number = 0;
  private editsInFlight: number = 0;
  private refreshRequested: boolean = false;
  private viewActive: boolean = false;
  private loadRetryTimer: number = -1;
  private loadRetryAttempt: number = 0;
  private openedInitialBoardID: string = '';

  aboutToAppear(): void {
    this.viewActive = true;
    if (this.initialBoardID.trim().length > 0) {
      this.openInitialBoard(this.initialBoardID);
    } else {
      this.reloadBoards(true);
    }
    this.refreshTimer = setInterval(() => this.refreshVisible(), 15_000);
  }

  onInitialBoardIDChanged(): void {
    const boardID = this.initialBoardID.trim();
    if (boardID.length === 0) {
      this.openedInitialBoardID = '';
      return;
    }
    if (boardID === this.openedInitialBoardID) return;
    this.openInitialBoard(boardID);
  }

  aboutToDisappear(): void {
    this.viewActive = false;
    this.clearLoadRetry(false);
    if (this.refreshTimer !== -1) {
      clearInterval(this.refreshTimer);
      this.refreshTimer = -1;
    }
    const picture = this.previewImage;
    this.previewImage = undefined;
    picture?.release().catch(() => {});
  }

  onRevisionChanged(): void {
    if (this.loading || this.creating) {
      this.refreshRequested = true;
      return;
    }
    this.refreshVisible();
  }

  private refreshVisible(): void {
    if (this.loading || this.creating || this.editsInFlight > 0) {
      return;
    }
    if (this.loadRetryTimer !== -1) return;
    if (this.unsupportedHost && this.current === undefined) return;
    if (this.current !== undefined) {
      this.reloadDetail();
    } else {
      this.reloadBoards();
    }
  }

  build() {
    if (this.addingCard) {
      Column() {
        this.header()
        this.newCardPage()
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor('#c0392b')
            .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        }
      }
      .width('100%').height('100%')
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    } else if (this.projectPickerOpen) {
      Column() {
        this.header()
        this.boardProjectPickerPage()
      }
      .width('100%').height('100%')
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    } else if (this.creating || this.settingsOpen) {
      Column() {
        this.header()
        this.boardSettingsPage()
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor('#c0392b')
            .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        }
      }
      .width('100%').height('100%')
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    } else if (this.previewImage !== undefined) {
      this.previewPage()
    } else {
      Column() {
        this.header()
        if (this.selected !== undefined && this.current !== undefined) {
          this.cardDetail(this.selected)
        } else if (this.current !== undefined) {
          this.boardPage(this.current)
        } else {
          this.boardList()
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor('#c0392b')
            .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
        }
        if (this.loadError.length > 0) this.loadErrorNotice()
      }
      .width('100%').height('100%')
      .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    }
  }

  @Builder
  private previewPage() {
    Column({ space: Tokens.spaceSm }) {
      Row() {
        Button($r('app.string.boards_done')).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => this.closePreview())
        Text(this.previewName).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').padding(Tokens.spaceMd)
      if (this.previewImage !== undefined) {
        Image(this.previewImage).objectFit(ImageFit.Contain).layoutWeight(1).width('100%')
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark() ? '#101014' : '#101014')
  }

  @Builder
  private loadErrorNotice() {
    Row({ space: Tokens.spaceSm }) {
      Text(this.loadError).fontSize(Tokens.textCaption).fontColor('#c0392b')
        .layoutWeight(1).maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.canRetryLoad) {
        Button($r('app.string.chat_send_retry')).height(32).fontSize(Tokens.textCaption)
          .fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => this.retryLoad())
      }
    }
    .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
  }

  @Builder
  private header() {
    Row({ space: Tokens.spaceSm }) {
      IconButton({
        icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
        immersive: true,
        dark: this.dark(), label: this.stringValue('boards_back'), onTap: () => this.back()
      })
      Text(this.addingCard ? this.stringValue('boards_new_card') : (this.projectPickerOpen ? this.stringValue('boards_sync_project') : (this.creating ? this.stringValue('boards_new_board')
        : (this.settingsOpen ? this.stringValue('boards_settings') : (this.selected?.title ?? this.current?.board.name ?? 'Boards'))))
      )
        .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.addingCard) {
        Button($r('app.string.boards_cancel')).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.addingCard = false; this.error = ''; })
        Button($r('app.string.boards_add')).height(34).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .enabled(this.titleDraft.trim().length > 0 && !this.busy).onClick(() => this.createCard())
      } else if (this.projectPickerOpen) {
        Button($r('app.string.boards_cancel')).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.projectPickerOpen = false; })
      } else if (this.creating || this.settingsOpen) {
        Button($r('app.string.boards_cancel')).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => this.closeBoardSettings())
        Button(this.creating ? $r('app.string.boards_create') : $r('app.string.boards_save')).height(34)
          .fontColor(this.fg()).backgroundColor(Color.Transparent)
          .enabled(this.newBoardName.trim().length > 0 && !this.busy)
          .onClick(() => this.saveBoardSettings())
      } else if (this.selected !== undefined) {
        Button($r('app.string.boards_done')).height(34).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => this.saveAndCloseCard())
      } else if (this.current === undefined) {
        Button(`+ ${this.stringValue('boards_new')}`).height(34).borderRadius(10).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => this.startBoardSettings(undefined));
      } else {
        Button($r('app.string.boards_settings')).height(34).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => this.startBoardSettings(this.current?.board));
      }
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private boardList() {
    if (this.loading && this.boards.length === 0) {
      LoadingProgress().width(28).height(28).margin({ top: Tokens.spaceLg })
    } else if (this.boards.length === 0 && this.loadError.length === 0) {
      Text($r('app.string.boards_empty')).fontSize(Tokens.textBody).fontColor(this.secondary())
        .width('100%').textAlign(TextAlign.Center).padding({ top: Tokens.spaceLg })
    } else if (this.boards.length === 0) {
      Blank().layoutWeight(1)
    } else {
      List() {
        ForEach(this.boards, (board: Board) => {
          ListItem() {
            Column({ space: 4 }) {
              Text(board.name).fontSize(Tokens.textBody).fontColor(this.fg()).fontWeight(FontWeight.Medium)
              Text(`${board.counts.todo} to do · ${board.counts.doing} in progress · ${board.counts.review} review · ${board.counts.done} done`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary())
              if (board.counts.needsYou > 0) {
                Text(`${board.counts.needsYou} need you`).fontSize(Tokens.textCaption).fontColor('#bf6b18')
              }
            }
            .width('100%').padding(Tokens.spaceMd).borderRadius(Tokens.radiusCard)
            .backgroundColor(this.cardBg()).onClick(() => this.openBoard(board))
          }
        }, (board: Board) => board.id)
      }
      .width('100%').layoutWeight(1).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    }
  }

  @Builder
  private boardSettingsPage() {
    Scroll() {
      Column({ space: Tokens.spaceSm }) {
        Text($r('app.string.boards_name')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        TextInput({ placeholder: $r('app.string.boards_name'), text: this.newBoardName })
          .width('100%').height(44).borderRadius(Tokens.radiusCard).fontColor(this.fg()).backgroundColor(this.cardBg())
          .onChange((value: string) => { this.newBoardName = value; })

        Text($r('app.string.boards_workspace')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        Select(this.boardPlaceOptions(this.boardPlaces()))
          .value(BoardModelRules.placeLabel(this.boardSelectedPlace(true), this.workspaces) || this.stringValue('boards_default'))
          .fontColor(this.fg())
          .onSelect((index: number) => {
            this.boardWorkspaceDraft = this.boardPlaces()[index] ?? '';
            this.loadBoardSettingsModels();
          })
        if (this.boardWorkspaceDraft.length === 0) {
          Text($r('app.string.boards_folder')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          TextInput({ placeholder: '~/projects/app', text: this.boardFolderDraft })
            .width('100%').height(44).borderRadius(Tokens.radiusCard).fontColor(this.fg()).backgroundColor(this.cardBg())
            .onChange((value: string) => { this.boardFolderDraft = value; this.loadBoardSettingsModels(); })
        }

        Button(this.boardAdvanced ? `⌄ ${this.stringValue('boards_advanced')}` : `› ${this.stringValue('boards_advanced')}`)
          .width('100%').fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.boardAdvanced = !this.boardAdvanced; if (this.boardAdvanced) this.loadBoardSettingsModels(); })
        if (this.boardAdvanced) {
          Text($r('app.string.boards_agent')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          Select(this.boardAgentOptions())
            .value(this.agentLabel(this.boardAgentDraft)).fontColor(this.fg())
            .onSelect((index: number) => {
              this.setBoardAgent(this.agentValues()[index] ?? '');
            })
          if (this.boardModelCatalog?.canPickModel() === true) {
            Text($r('app.string.boards_model')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            Select(this.boardModelSelectOptions(this.boardModelOptions(this.boardModelCatalog.models)))
              .value(this.settingsModelTitle()).fontColor(this.fg())
              .onSelect((index: number) => {
                this.boardModelDraft = index === 0 ? '' : (this.boardModelCatalog?.models[index - 1]?.id ?? '');
              })
          }
          TextInput({ placeholder: $r('app.string.boards_model_id'), text: this.boardModelDraft })
            .width('100%').height(44).borderRadius(Tokens.radiusCard).fontColor(this.fg()).backgroundColor(this.cardBg())
            .onChange((value: string) => { this.boardModelDraft = value; })

          Row({ space: Tokens.spaceSm }) {
            Text($r('app.string.boards_auto_run')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.boardAutoRunDraft })
              .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
              .onChange((on: boolean) => { this.boardAutoRunDraft = on; })
          }.width('100%').padding({ top: 6, bottom: 6 })
          if (this.boardAutoRunDraft) {
            Row({ space: Tokens.spaceSm }) {
              Text($r('app.string.boards_at_once')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
              Button('−').width(34).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .onClick(() => { this.boardParallelDraft = Math.max(1, this.boardParallelDraft - 1); })
              Text(`${this.boardParallelDraft}`).fontSize(Tokens.textBody).fontColor(this.fg()).width(24).textAlign(TextAlign.Center)
              Button('+').width(34).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .onClick(() => { this.boardParallelDraft = Math.min(20, this.boardParallelDraft + 1); })
            }.width('100%')
          }
          Row({ space: Tokens.spaceSm }) {
            Text($r('app.string.boards_personal_follows')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.boardFollowDraft })
              .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
              .onChange((on: boolean) => { this.boardFollowDraft = on; })
          }.width('100%').padding({ top: 6, bottom: 6 })
          if (this.boardWorkspaceDraft.length > 0 || this.boardFolderDraft.trim().length > 0) {
            Row({ space: Tokens.spaceSm }) {
              Text($r('app.string.boards_store_in_project')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.boardProjectDraft })
                .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .onChange((on: boolean) => { this.boardProjectDraft = on; })
            }.width('100%').padding({ top: 6, bottom: 6 })
          }
          if (this.settingsBoard?.issueRemote !== undefined) {
            Row({ space: Tokens.spaceSm }) {
              Text($r('app.string.boards_sync_issues')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.boardIssuesDraft })
                .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
                .onChange((on: boolean) => { this.boardIssuesDraft = on; })
            }.width('100%').padding({ top: 6, bottom: 6 })
            if (this.boardIssuesDraft) {
              Text($r('app.string.boards_issue_label')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
              TextInput({ placeholder: $r('app.string.boards_all_issues'), text: this.boardIssueLabelDraft })
                .width('100%').height(44).borderRadius(Tokens.radiusCard).fontColor(this.fg()).backgroundColor(this.cardBg())
                .onChange((value: string) => { this.boardIssueLabelDraft = value; })
              Row({ space: Tokens.spaceSm }) {
                Text($r('app.string.boards_close_issues')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.boardCloseIssuesDraft })
                  .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
                  .onChange((on: boolean) => { this.boardCloseIssuesDraft = on; })
              }.width('100%').padding({ top: 6, bottom: 6 })
            }
          }
          if (this.settingsBoard?.canSyncProject() === true) {
            Button(`${this.stringValue('boards_sync_project')}: ${this.boardProjectChoice?.name() ?? this.stringValue('boards_project_off')}`)
              .width('100%').fontColor(this.fg()).backgroundColor(this.cardBg())
              .onClick(() => { this.projectPickerOpen = true; this.loadBoardProjects(this.settingsBoard!); })
          }
          if (this.settingsBoard !== undefined && this.settingsBoard.issuesError.length > 0) {
            Text(this.settingsBoard.issuesError).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
          if (this.settingsBoard !== undefined && this.settingsBoard.projectSyncError.length > 0) {
            Text(this.settingsBoard.projectSyncError).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
        }
        if (!this.creating) {
          Button($r('app.string.boards_delete_board')).width('100%').fontColor('#c0392b').backgroundColor(Color.Transparent)
            .onClick(() => this.confirmDeleteBoard())
        }
        if (this.busy || this.boardProjectsLoading) LoadingProgress().width(24).height(24)
      }
      .width('100%').padding(Tokens.spaceMd)
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private newCardPage() {
    Scroll() {
      Column({ space: Tokens.spaceSm }) {
        TextInput({ placeholder: $r('app.string.boards_title'), text: this.titleDraft })
          .fontSize(Tokens.textTitle).fontColor(this.fg()).backgroundColor(this.cardBg())
          .onChange((value: string) => { this.titleDraft = value; })
        TextArea({ placeholder: $r('app.string.boards_task'), text: this.bodyDraft })
          .fontColor(this.fg()).backgroundColor(this.cardBg()).width('100%')
          .onChange((value: string) => { this.bodyDraft = value; })
        Button(this.advanced ? `⌄ ${this.stringValue('boards_advanced')}` : `› ${this.stringValue('boards_advanced')}`)
          .width('100%').fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.advanced = !this.advanced; if (this.advanced) this.loadCardModels(); })
        if (this.advanced) this.cardLaunchFields(new BoardCard())
        if (this.busy) LoadingProgress().width(24).height(24)
      }
      .width('100%').padding(Tokens.spaceMd)
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  private startNewCard(): void {
    this.addingCard = true;
    this.titleDraft = '';
    this.bodyDraft = '';
    this.workspaceDraft = '';
    this.folderDraft = '';
    this.agentDraft = '';
    this.modelDraft = '';
    this.effortDraft = '';
    this.advanced = false;
    this.modelCatalog = undefined;
    this.modelCatalogKey = '';
    this.error = '';
  }

  @Builder
  private boardProjectPickerPage() {
    List() {
      ListItem() {
        Row() {
          Text($r('app.string.boards_project_off')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
          if (this.boardProjectChoice === undefined) Text('✓').fontColor(this.dark() ? Palette.primaryDark : Palette.primary)
        }.width('100%').padding(Tokens.spaceMd).onClick(() => { this.boardProjectChoice = undefined; this.projectPickerOpen = false; })
      }
      ForEach(this.boardProjectOptions(), (project: BoardProject) => {
        ListItem() {
          Row() {
            Column({ space: 2 }) {
              Text(project.name()).fontSize(Tokens.textBody).fontColor(project.closed ? this.secondary() : this.fg()).maxLines(2)
              Text(project.ref()).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (this.boardProjectChoice?.id() === project.id()) Text('✓').fontColor(this.dark() ? Palette.primaryDark : Palette.primary)
          }.width('100%').padding(Tokens.spaceMd).onClick(() => { this.boardProjectChoice = project; this.projectPickerOpen = false; })
        }
      }, (project: BoardProject) => project.id())
      if (this.boardProjectsLoading) {
        ListItem() { LoadingProgress().width(24).height(24).margin(Tokens.spaceMd) }
      } else if (this.boardProjectsError.length > 0) {
        ListItem() { Text(this.boardProjectsError).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd) }
      } else if (this.boardProjects.length === 0 && this.boardProjectChoice === undefined) {
        ListItem() { Text($r('app.string.boards_no_projects')).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceMd) }
      }
    }
    .width('100%').layoutWeight(1)
  }

  @Builder
  private boardPage(detail: BoardDetail) {
    Row({ space: 6 }) {
      Text($r('app.string.boards_auto_run_short')).fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: detail.board.parallel > 0 })
        .selectedColor(this.dark() ? Palette.primaryDark : Palette.primary)
        .onChange((on: boolean) => this.setParallel(on))
      if (detail.board.parallel > 0) {
        // The stepper is the app's own: plain glyphs, no filled buttons.
        Button('−')
          .fontSize(Tokens.textBody)
          .width(30)
          .height(30)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => this.setParallelCount(this.parallelValue - 1))
        Text(`${this.parallelValue}`)
          .fontSize(Tokens.textBody)
          .fontColor(this.fg())
          .width(24)
          .textAlign(TextAlign.Center)
        Button('+')
          .fontSize(Tokens.textBody)
          .width(30)
          .height(30)
          .fontColor(this.secondary())
          .backgroundColor(Color.Transparent)
          .onClick(() => this.setParallelCount(this.parallelValue + 1))
        Text($r('app.string.boards_parallel')).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
    }
    .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
    Row({ space: 4 }) {
      ForEach(BOARD_COLUMNS, (column: BoardColumn, index: number) => {
        Button(`${column.shortTitle} ${detail.lane(column.id).length}`)
          .fontSize(11)
          .height(34)
          .layoutWeight(1)
          .fontColor(this.columnIndex === index
            ? (this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
            : this.secondary())
          .backgroundColor(this.columnIndex === index
            ? (this.dark() ? Palette.primaryDark : Palette.primary)
            : this.cardBg())
          .borderRadius(9)
          .onDrop(() => { this.finishDrop(column.id, undefined); return true; })
          .onClick(() => {
            this.columnIndex = index;
          })
      }, (column: BoardColumn) => column.id)
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
    Button(`+ ${this.stringValue('boards_add_card')}`)
      .fontSize(Tokens.textBody).height(40).borderRadius(10)
      .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
      .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
      .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      .onClick(() => this.startNewCard())
    if (BOARD_COLUMNS[this.columnIndex].id === 'todo') {
      ForEach(detail.board.syncErrors(), (message: string) => {
        Text(message).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }, (message: string) => message)
    }
    this.boardLane(detail)
    Row({ space: Tokens.spaceSm }) {
      Button($r('app.string.boards_sync_agents')).fontColor(this.fg()).backgroundColor(Color.Transparent)
        .enabled(!this.busy).onClick(() => this.syncFromAgents())
    }.width('100%').padding(Tokens.spaceMd)
    Text($r('app.string.boards_chat_stops_review')).fontSize(Tokens.textCaption).fontColor(this.secondary())
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
  }

  @Builder
  private boardLane(detail: BoardDetail) {
    Refresh({ refreshing: this.sourceRefreshing }) {
      List() {
        if (detail.lane(BOARD_COLUMNS[this.columnIndex].id).length === 0) {
          ListItem() {
            Column({ space: 6 }) {
              Text('▤').fontSize(26).fontColor(this.secondary())
              Text($r('app.string.boards_lane_title'))
                .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
              Text($r('app.string.boards_lane_empty'))
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
            }
            .width('100%').height('100%').justifyContent(FlexAlign.Center)
            .padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, bottom: Tokens.spaceLg })
          }
          .width('100%').height('100%')
        } else {
          ForEach(detail.lane(BOARD_COLUMNS[this.columnIndex].id), (card: BoardCard, index: number) => {
            ListItem() {
              Column({ space: 5 }) {
                Row({ space: 6 }) {
                  if (card.title.length > 0) {
                    Text(card.title).fontSize(Tokens.textBody).fontColor(this.fg()).fontWeight(FontWeight.Medium)
                      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  } else {
                    Text($r('app.string.boards_untitled')).fontSize(Tokens.textBody).fontColor(this.fg())
                      .fontWeight(FontWeight.Medium).maxLines(2).layoutWeight(1)
                  }
                  if (card.issue !== undefined) {
                    Text(`#${card.issue.number}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
                  }
                  if (card.attachments.length > 0) {
                    Text(`▧ ${card.attachments.length}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
                  }
                }.width('100%')
                Text(card.statusLabel())
                  .fontSize(Tokens.textCaption).fontColor(card.needsYou ? '#bf6b18' : this.secondary())
                if (card.chatTitle.length > 0) {
                  Text(card.chatTitle).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
                }
                if (card.column === 'review' && card.lastReply.length > 0) {
                  Text(BoardText.plain(card.lastReply)).fontSize(Tokens.textCaption).fontColor(this.secondary())
                    .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                } else if (!card.hasLiveChat() && card.body.trim().length > 0) {
                  Text(BoardText.plain(card.body)).fontSize(Tokens.textCaption).fontColor(this.secondary())
                    .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                if (card.error.length > 0) {
                  Text(card.error).fontSize(Tokens.textCaption).fontColor('#c0392b').maxLines(2)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(Tokens.spaceMd)
              .borderRadius(Tokens.radiusCard)
              .backgroundColor(this.cardBg())
              .onClick(() => {
                this.selectCard(card);
              })
            }
            .onDragStart(() => { this.dragCardID = card.id; })
            .onDrop(() => { this.finishDrop(BOARD_COLUMNS[this.columnIndex].id, index); return true; })
          }, (card: BoardCard) => card.id)
        }
      }
      .width('100%').height('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    }
    .width('100%').layoutWeight(1)
    .onRefreshing(() => { this.refreshBoardSources(); })
  }

  @Builder
  private cardDetail(card: BoardCard) {
    Scroll() {
      Column({ space: Tokens.spaceSm }) {
        TextInput({ placeholder: $r('app.string.boards_title'), text: this.titleDraft })
          .fontSize(Tokens.textTitle).fontColor(this.fg()).backgroundColor(this.cardBg())
          .onChange((value: string) => { this.titleDraft = value; })
        Text(card.statusLabel()).fontSize(Tokens.textCaption).fontColor(card.needsYou ? '#bf6b18' : this.secondary()).width('100%')
        Row() {
          Blank().layoutWeight(1)
          Button(this.bodyEditing ? $r('app.string.boards_done') : $r('app.string.chat_mermaid_show_source'))
            .fontSize(Tokens.textCaption).height(30).fontColor(this.secondary())
            .backgroundColor(Color.Transparent)
            .onClick(() => { this.bodyEditing = !this.bodyEditing; })
        }.width('100%')
        if (this.bodyEditing) {
          TextArea({ placeholder: $r('app.string.boards_task'), text: this.bodyDraft })
            .fontSize(Tokens.textBody).fontColor(this.fg()).backgroundColor(this.cardBg()).width('100%')
            .onChange((value: string) => { this.bodyDraft = value; })
        } else if (this.bodyDraft.length > 0) {
          AgentSubagentMarkdown({ text: this.bodyDraft, dark: this.dark() })
        }
        if (card.attachments.length > 0) {
          Text($r('app.string.boards_files')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          Scroll() {
            Row({ space: Tokens.spaceSm }) {
              ForEach(card.attachments, (attachment: BoardAttachment) => {
                BoardAttachmentTile({
                  client: this.client, cardID: card.id, attachment: attachment, dark: this.dark(),
                  onOpen: () => this.openAttachment(card, attachment)
                })
              }, (attachment: BoardAttachment) => attachment.id)
            }.padding({ top: 4, bottom: 4 })
          }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        }
        if (card.issue !== undefined) {
          Button(`#${card.issue.number} · ${card.issue.remote.repo}${card.issue.closed ? ' ✓' : ''}`)
            .fontColor(this.fg()).backgroundColor(this.cardBg()).width('100%')
            .onClick(() => this.openLink(card.issue?.url ?? ''))
        }
        if (card.lastReply.length > 0) {
          Text('Last reply:').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          AgentSubagentMarkdown({ text: card.lastReply, dark: this.dark() })
        }
        if (card.error.length > 0) {
          Text(card.error).fontSize(Tokens.textCaption).fontColor('#c0392b').width('100%')
        }
        if (card.hasLiveChat()) {
          Button(card.needsYou ? $r('app.string.boards_answer_in_chat') : $r('app.string.boards_open_chat'))
            .width('100%').onClick(() => this.openChat(card))
        }
        if (card.column === 'review') {
          TextArea({ placeholder: $r('app.string.boards_not_yet'), text: this.reviewNote })
            .fontColor(this.fg()).backgroundColor(this.cardBg()).width('100%')
            .onChange((value: string) => { this.reviewNote = value; })
          Button($r('app.string.boards_send_back')).width('100%')
            .enabled(this.reviewNote.trim().length > 0 && card.paneId.length > 0 && !this.busy)
            .onClick(() => this.sendCard(card))
          Button($r('app.string.boards_accept')).width('100%').fontColor('#27834a')
            .onClick(() => this.moveCard(card, 'done'))
        }
        if (card.column === 'todo' && !card.hasLiveChat()) {
          Button($r('app.string.boards_start')).width('100%').enabled(!this.busy)
            .onClick(() => this.runCard(card))
        }
        Button(this.advanced ? `⌄ ${this.stringValue('boards_advanced')}` : `› ${this.stringValue('boards_advanced')}`)
          .width('100%').fontColor(this.secondary())
          .backgroundColor(Color.Transparent).onClick(() => {
            this.advanced = !this.advanced;
            if (this.advanced) this.loadCardModels();
          })
        if (this.advanced) {
          this.cardLaunchFields(card)
        }
        if (card.issue === undefined && this.current?.board.issueRemote !== undefined) {
          Button($r('app.string.boards_create_issue')).width('100%').onClick(() => this.createIssue(card))
        }
        if (card.canAddToProject(this.current?.board)) {
          Button($r('app.string.boards_add_to_project')).width('100%').onClick(() => this.addToProject(card))
        }
        Text($r('app.string.boards_move_to')).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        Scroll() {
          Row({ space: 8 }) {
            ForEach(BOARD_COLUMNS, (column: BoardColumn) => {
              Button(column.title).fontSize(Tokens.textCaption).height(34)
                .padding({ left: 12, right: 12 }).borderRadius(17)
                .fontColor(column.id === card.column ? this.fg() : this.secondary())
                .backgroundColor(column.id === card.column ? (this.dark() ? Palette.pillDark : Palette.pill) : Color.Transparent)
                .onDrop(() => { this.finishDrop(column.id, undefined); return true; })
                .onClick(() => this.moveCard(card, column.id))
            }, (column: BoardColumn) => column.id)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Button($r('app.string.boards_delete_card')).width('100%').fontColor('#c0392b').backgroundColor(Color.Transparent)
          .onClick(() => this.confirmDeleteCard(card))
        if (this.busy) {
          LoadingProgress().width(24).height(24)
        }
      }
      .width('100%').padding(Tokens.spaceMd)
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private cardLaunchFields(card: BoardCard) {
    Text($r('app.string.boards_workspace')).fontSize(Tokens.textCaption).fontColor(this.secondary())
    Select(this.boardPlaceOptions(this.boardPlaces()))
      .value(BoardModelRules.placeLabel(this.boardSelectedPlace(false), this.workspaces) || this.stringValue('boards_default'))
      .fontColor(this.fg())
      .onSelect((index: number) => {
        this.workspaceDraft = this.boardPlaces()[index] ?? '';
        this.loadCardModels();
      })
    if (this.workspaceDraft.length === 0) {
      Text($r('app.string.boards_folder')).fontSize(Tokens.textCaption).fontColor(this.secondary())
      TextInput({ placeholder: '~/code/app', text: this.folderDraft }).fontColor(this.fg()).backgroundColor(this.cardBg())
        .onChange((value: string) => { this.folderDraft = value; this.loadCardModels(); })
    }
    Text($r('app.string.boards_agent')).fontSize(Tokens.textCaption).fontColor(this.secondary())
    Select(this.boardAgentOptions())
      .value(this.agentLabel(this.agentDraft)).fontColor(this.fg())
      .onSelect((index: number) => this.setDraftAgent(this.agentValues()[index] ?? ''))
    if (this.current?.board !== undefined) {
      if (this.modelCatalog?.canPickModel()) {
        Text($r('app.string.boards_model')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Select(this.boardModelSelectOptions(this.cardModelOptions(this.modelCatalog.models)))
          .value(this.cardModelTitle(this.modelCatalog.models)).fontColor(this.fg())
          .onSelect((index: number) => {
            this.modelDraft = index === 0 ? '' : (this.modelCatalog!.models[index - 1]?.id ?? '');
            this.loadCardModels();
          })
      }
      TextInput({ placeholder: $r('app.string.boards_model_id'), text: this.modelDraft }).fontColor(this.fg()).backgroundColor(this.cardBg())
        .onChange((value: string) => { this.modelDraft = value; this.loadCardModels(); })
      if (this.modelCatalog?.canPickEffort(this.cardEffectiveModel()) === true) {
        Text($r('app.string.boards_effort')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Select(this.cardEffortOptions(this.modelCatalog.effortsFor(this.cardEffectiveModel())))
          .value(this.effortLabel(this.effortDraft)).fontColor(this.fg())
          .onSelect((index: number) => {
            this.effortDraft = this.cardEffortAt(index);
          })
      }
    }
  }

  private async back(): Promise<void> {
    if (this.addingCard) {
      this.addingCard = false;
      this.error = '';
      return;
    }
    if (this.projectPickerOpen) {
      this.projectPickerOpen = false;
      return;
    }
    if (this.creating || this.settingsOpen) {
      this.closeBoardSettings();
      return;
    }
    if (this.selected !== undefined) {
      await this.saveAndCloseCard();
    } else if (this.current !== undefined) {
      this.current = undefined;
      this.reloadBoards();
    } else {
      this.onBack?.();
    }
  }

  private reloadBoards(probe: boolean = false, continuingProbe: boolean = false): void {
    if (!continuingProbe) this.clearLoadRetry();
    if (!continuingProbe) {
      this.retryKind = 'boards';
      this.retryBoardID = '';
    }
    const client = this.client;
    if (client === undefined) {
      this.error = 'Boards are unavailable.';
      this.loading = false;
      return;
    }
    const requestID = ++this.boardRequestID;
    this.loading = true;
    client.boards().then((boards: Board[]) => {
      if (requestID !== this.boardRequestID) { return; }
      this.boards = boards;
      this.unsupportedHost = false;
      this.loadError = '';
      this.loading = false;
      this.clearLoadRetry();
      this.refreshIfRequested();
    }).catch((e: Error) => {
      if (requestID !== this.boardRequestID) { return; }
      const unsupported = e instanceof BoardsRequestError && e.isUnsupportedHost();
      this.unsupportedHost = unsupported;
      this.loadError = e.message;
      this.canRetryLoad = !unsupported;
      this.loading = false;
      this.refreshRequested = false;
      if (probe && !unsupported) this.scheduleLoadRetry('boards', '');
    });
  }

  private openBoard(board: Board): void {
    this.openBoardByID(board.id);
  }

  private openInitialBoard(boardID: string): void {
    const id = boardID.trim();
    if (id.length === 0) return;
    this.openedInitialBoardID = id;
    this.openBoardByID(id, true);
  }

  private openBoardByID(boardID: string, probe: boolean = false, continuingProbe: boolean = false): void {
    if (!continuingProbe) this.clearLoadRetry();
    if (!continuingProbe) {
      this.retryKind = 'board';
      this.retryBoardID = boardID;
    }
    const client = this.client;
    if (client === undefined) {
      this.loadError = 'Boards are unavailable.';
      this.canRetryLoad = true;
      return;
    }
    this.openBoardSession += 1;
    this.issueAutoSyncKey = '';
    this.projectAutoSyncKey = '';
    this.boardRequestID += 1;
    const requestID = ++this.detailRequestID;
    this.loading = true;
    this.current = undefined;
    this.selected = undefined;
    this.loadError = '';
    client.board(boardID).then((detail: BoardDetail) => {
      if (requestID !== this.detailRequestID) { return; }
      this.current = detail;
      this.parallelValue = detail.board.parallel > 0 ? detail.board.parallel : 5;
      this.columnIndex = 0;
      this.unsupportedHost = false;
      this.loadError = '';
      this.loading = false;
      this.clearLoadRetry();
      this.syncBoardSourcesIfNeeded(detail.board);
      this.refreshIfRequested();
    }).catch((e: Error) => {
      if (requestID !== this.detailRequestID) { return; }
      const unsupported = e instanceof BoardsRequestError && e.isUnsupportedHost();
      this.unsupportedHost = unsupported;
      this.loadError = e.message;
      this.canRetryLoad = !unsupported;
      this.loading = false;
      this.refreshRequested = false;
      if (probe && !unsupported) this.scheduleLoadRetry('board', boardID);
    });
  }

  private retryLoad(): void {
    if (!this.canRetryLoad) return;
    const kind = this.retryKind;
    const boardID = this.retryBoardID;
    if (kind === 'board' && boardID.length > 0) this.openBoardByID(boardID, true);
    else this.reloadBoards(true);
  }

  private scheduleLoadRetry(kind: string, boardID: string): void {
    this.retryKind = kind;
    this.retryBoardID = boardID;
    this.canRetryLoad = true;
    if (!this.viewActive || this.loadRetryAttempt >= BOARD_HOST_RETRY_DELAYS_MS.length) return;
    const delay = BOARD_HOST_RETRY_DELAYS_MS[this.loadRetryAttempt];
    this.loadRetryAttempt += 1;
    this.loadRetryTimer = setTimeout(() => {
      this.loadRetryTimer = -1;
      if (!this.viewActive || this.retryKind !== kind || this.retryBoardID !== boardID) return;
      if (kind === 'board') this.openBoardByID(boardID, true, true);
      else this.reloadBoards(true, true);
    }, delay);
  }

  private clearLoadRetry(resetAttempt: boolean = true): void {
    if (this.loadRetryTimer !== -1) {
      clearTimeout(this.loadRetryTimer);
      this.loadRetryTimer = -1;
    }
    if (resetAttempt) {
      this.loadRetryAttempt = 0;
      this.retryKind = '';
      this.retryBoardID = '';
      this.canRetryLoad = false;
    }
  }

  private refreshIfRequested(): void {
    if (!this.refreshRequested) { return; }
    this.refreshRequested = false;
    this.refreshVisible();
  }

  /** Mirrors iOS pull-to-refresh: reload the board list, sync configured
   *  sources, then refresh the open board detail. */
  private async refreshBoardSources(): Promise<void> {
    if (this.sourceRefreshing || this.loading || this.creating || this.busy || this.editsInFlight > 0) { return; }
    const client = this.client;
    const detail = this.current;
    if (client === undefined || detail === undefined) { return; }
    const session = this.openBoardSession;
    const boardID = detail.board.id;
    this.sourceRefreshing = true;
    try {
      try {
        const boards = await client.boards();
        if (session === this.openBoardSession) this.boards = boards;
      } catch (e) {
        if (session === this.openBoardSession) this.error = (e as Error).message;
      }
      if (session !== this.openBoardSession || this.current?.board.id !== boardID) { return; }
      await this.syncBoardSources(client, boardID, session,
        detail.board.issues !== undefined, detail.board.projectSync !== undefined);
    } finally {
      this.sourceRefreshing = false;
    }
  }

  private reloadDetail(): void {
    const id = this.current?.board.id;
    if (this.client === undefined || id === undefined || this.editsInFlight > 0) { return; }
    const requestID = ++this.detailRequestID;
    const editEpoch = this.editEpoch;
    this.client.board(id).then((detail: BoardDetail) => {
      if (requestID !== this.detailRequestID || editEpoch !== this.editEpoch ||
        this.editsInFlight > 0 || this.current?.board.id !== id) {
        return;
      }
      this.current = detail;
      if (this.selected !== undefined) {
        this.selected = detail.cards.find((card: BoardCard) => card.id === this.selected?.id);
      }
      this.syncBoardSourcesIfNeeded(detail.board);
    }).catch((e: Error) => {
      if (requestID === this.detailRequestID && editEpoch === this.editEpoch && this.current?.board.id === id) {
        this.error = e.message;
      }
    });
  }

  /** Invalidate older snapshots before a local mutation can reach the host. */
  private beginEdit(): void {
    this.editEpoch += 1;
    this.detailRequestID += 1;
    this.editsInFlight += 1;
  }

  /** Let the next board_changed event, or the explicit reload, fetch anew. */
  private endEdit(): void {
    this.editsInFlight = Math.max(0, this.editsInFlight - 1);
    this.editEpoch += 1;
    this.detailRequestID += 1;
  }

  private setParallel(on: boolean): void {
    if (this.current === undefined || this.client === undefined) { return; }
    const value = on ? this.parallelValue : 0;
    this.beginEdit();
    this.client.updateBoard(this.current.board.id, parallelPatch(on, value === 0 ? this.parallelValue : value))
      .then((board: Board) => {
        this.endEdit();
        this.applyBoard(board);
        this.parallelValue = board.parallel > 0 ? board.parallel : this.parallelValue;
        this.reloadDetail();
      })
      .catch((e: Error) => { this.endEdit(); this.error = e.message; this.reloadDetail(); });
  }

  private setParallelCount(value: number): void {
    this.parallelValue = Math.max(1, Math.min(20, value));
    if (this.current === undefined || this.client === undefined || this.current.board.parallel === 0) { return; }
    this.beginEdit();
    this.client.updateBoard(this.current.board.id, parallelPatch(true, this.parallelValue))
      .then((board: Board) => { this.endEdit(); this.applyBoard(board); this.reloadDetail(); })
      .catch((e: Error) => { this.endEdit(); this.error = e.message; this.reloadDetail(); });
  }

  private syncFromAgents(): void {
    const client = this.client;
    const board = this.current?.board;
    if (client === undefined || board === undefined || this.busy) return;
    this.busy = true;
    this.error = '';
    client.gather(board.id).then((result: BoardGather) => {
      if (result.board !== undefined) this.applyBoard(result.board);
      if (result.error.length > 0) this.error = result.error;
      this.reloadDetail();
      this.busy = false;
    }).catch((e: Error) => {
      this.error = e.message;
      this.busy = false;
      this.reloadDetail();
    });
  }

  /** Android syncs each configured source once when its board screen opens;
   *  iOS does the same as part of pull-to-refresh. Re-run only when a source
   *  becomes enabled during this screen session, not on each detail refresh. */
  private syncBoardSourcesIfNeeded(board: Board): void {
    const session = this.openBoardSession;
    const issueKey = `${session}\n${board.id}\n${board.issues !== undefined}`;
    const projectKey = `${session}\n${board.id}\n${board.projectSync !== undefined}`;
    const syncIssues = issueKey !== this.issueAutoSyncKey && board.issues !== undefined;
    const syncProject = projectKey !== this.projectAutoSyncKey && board.projectSync !== undefined;
    this.issueAutoSyncKey = issueKey;
    this.projectAutoSyncKey = projectKey;
    if (!syncIssues && !syncProject) return;
    const client = this.client;
    if (client === undefined) return;
    this.syncBoardSources(client, board.id, session, syncIssues, syncProject);
  }

  private async syncBoardSources(client: BoardsClient, boardID: string, session: number,
    issues: boolean, project: boolean): Promise<void> {
    if (issues) {
      try {
        await client.syncIssues(boardID);
      } catch (_e) {
        // Android keeps the board visible when a background sync can't reach the host.
      }
    }
    if (project) {
      try {
        await client.syncProject(boardID);
      } catch (_e) {
        // Android keeps the board visible when a background sync can't reach the host.
      }
    }
    if (this.openBoardSession === session && this.current?.board.id === boardID) this.reloadDetail();
  }

  private applyBoard(board: Board): void {
    const existing = this.current;
    if (existing === undefined) { return; }
    const replacement = new BoardDetail(board);
    replacement.cards = existing.cards;
    this.current = replacement;
    this.syncBoardSourcesIfNeeded(board);
  }

  private startBoardSettings(board: Board | undefined): void {
    this.settingsBoard = board;
    this.creating = board === undefined;
    this.settingsOpen = board !== undefined;
    this.projectPickerOpen = false;
    this.newBoardName = board?.name ?? '';
    this.boardWorkspaceDraft = board === undefined ? '' : BoardModelRules.place(board.workspace, board.workspaceFolder);
    this.boardFolderDraft = board?.cwd ?? '';
    this.boardAgentDraft = board?.agent ?? '';
    this.boardModelDraft = board?.model ?? '';
    this.boardAutoRunDraft = board === undefined || board.parallel > 0;
    this.boardParallelDraft = board !== undefined && board.parallel > 0 ? board.parallel : 5;
    this.boardFollowDraft = board?.follow ?? false;
    this.boardProjectDraft = board !== undefined && board.projectDir.length > 0;
    this.boardIssuesDraft = board?.issues !== undefined;
    this.boardIssueLabelDraft = board?.issues?.label ?? '';
    this.boardCloseIssuesDraft = board?.issues?.close ?? true;
    this.boardProjectChoice = this.projectFromSync(board?.projectSync);
    this.boardProjects = [];
    this.boardProjectsLoading = false;
    this.boardProjectsError = '';
    this.boardAdvanced = false;
    this.boardModelCatalog = undefined;
    this.boardModelCatalogKey = '';
    this.error = '';
    if (this.settingsBoard?.canSyncProject() === true) this.loadBoardProjects(this.settingsBoard!);
  }

  private closeBoardSettings(): void {
    if (this.projectPickerOpen) {
      this.projectPickerOpen = false;
      return;
    }
    this.projectRequestID += 1;
    this.projectPickerOpen = false;
    this.creating = false;
    this.settingsOpen = false;
    this.settingsBoard = undefined;
    this.boardProjectsLoading = false;
    this.error = '';
  }

  private projectFromSync(sync: BoardProjectSync | undefined): BoardProject | undefined {
    if (sync === undefined) return undefined;
    const project = new BoardProject();
    project.owner = sync.owner;
    project.number = sync.number;
    project.repo = sync.repo;
    project.title = sync.title;
    return project;
  }

  private boardProjectOptions(): BoardProject[] {
    const options = this.boardProjects.slice();
    const selected = this.boardProjectChoice;
    if (selected !== undefined && !options.some((project: BoardProject) => project.id() === selected.id())) {
      options.unshift(selected);
    }
    return options;
  }

  private loadBoardProjects(board: Board): void {
    if (this.client === undefined || !board.canSyncProject()) return;
    const requestID = ++this.projectRequestID;
    this.boardProjectsLoading = true;
    this.boardProjectsError = '';
    this.client.projects(board.id).then((projects: BoardProject[]) => {
      if (requestID !== this.projectRequestID || this.settingsBoard?.id !== board.id) return;
      this.boardProjects = projects;
      this.boardProjectsLoading = false;
    }).catch((e: Error) => {
      if (requestID !== this.projectRequestID || this.settingsBoard?.id !== board.id) return;
      this.boardProjectsError = e.message;
      this.boardProjectsLoading = false;
    });
  }

  private loadBoardSettingsModels(): void {
    const client = this.client;
    if (client === undefined) return;
    const emptyBoard = new Board();
    const cwd = BoardModelRules.folder(this.boardWorkspaceDraft, this.boardFolderDraft, emptyBoard, this.workspaces);
    const key = `${this.boardAgentDraft}\n${cwd}`;
    if (key === this.boardModelCatalogKey && this.boardModelCatalog !== undefined) return;
    this.boardModelCatalogKey = key;
    this.boardModelCatalog = undefined;
    client.models(this.boardAgentDraft, cwd).then((catalog: BoardModelCatalog | undefined) => {
      if (this.boardModelCatalogKey === key && (this.creating || this.settingsOpen)) this.boardModelCatalog = catalog;
    });
  }

  private boardSettingsPatch(): Record<string, Object | null> {
    const fields: Record<string, Object | null> = {};
    const name = this.newBoardName.trim();
    fields['name'] = name;
    const placeFields = BoardModelRules.fields(this.boardWorkspaceDraft);
    fields['workspace'] = placeFields['workspace'] ?? null;
    fields['workspaceFolder'] = placeFields['workspaceFolder'] ?? null;
    const cwd = this.boardWorkspaceDraft.length === 0 ? this.boardFolderDraft.trim() : '';
    fields['cwd'] = cwd.length > 0 ? cwd : null;
    fields['agent'] = this.boardAgentDraft.length > 0 ? this.boardAgentDraft : null;
    const model = this.boardModelDraft.trim();
    fields['model'] = model.length > 0 ? model : null;
    fields['parallel'] = this.boardAutoRunDraft ? Math.min(20, Math.max(1, this.boardParallelDraft)) : 0;
    fields['follow'] = this.boardFollowDraft;

    const board = this.settingsBoard;
    const hasPlace = this.boardWorkspaceDraft.trim().length > 0 || this.boardFolderDraft.trim().length > 0;
    if (board === undefined) {
      if (hasPlace && this.boardProjectDraft) fields['project'] = true;
      return fields;
    }
    if (hasPlace && this.boardProjectDraft !== (board.projectDir.length > 0)) fields['project'] = this.boardProjectDraft;
    if (board.issueRemote !== undefined) {
      const was = board.issues;
      if (!this.boardIssuesDraft) {
        if (was !== undefined) fields['issues'] = false;
      } else if (was === undefined || was.label !== this.boardIssueLabelDraft.trim() || was.close !== this.boardCloseIssuesDraft) {
        const issuePatch: Record<string, Object> = {};
        issuePatch['label'] = this.boardIssueLabelDraft.trim();
        issuePatch['close'] = this.boardCloseIssuesDraft;
        fields['issues'] = issuePatch;
      }
    }
    if (board.canSyncProject()) {
      const pick = this.boardProjectChoice;
      if (pick === undefined) {
        if (board.projectSync !== undefined) fields['projectSync'] = false;
      } else if (!pick.linked(board.projectSync)) {
        fields['projectSync'] = pick.patch();
      }
    }
    return fields;
  }

  private saveBoardSettings(): void {
    const client = this.client;
    if (client === undefined || this.newBoardName.trim().length === 0 || this.busy) return;
    this.busy = true;
    this.error = '';
    const board = this.settingsBoard;
    const fields = this.boardSettingsPatch();
    if (board === undefined) {
      const createFields: Record<string, Object | null> = {};
      for (const key of Object.keys(fields)) {
        const value = fields[key];
        if (value !== null && value !== undefined) createFields[key] = value;
      }
      client.createBoard(createFields).then((created: Board) => {
        this.busy = false;
        this.creating = false;
        this.settingsBoard = undefined;
        this.openBoard(created);
      }).catch((e: Error) => { this.busy = false; this.error = e.message; });
      return;
    }
    client.updateBoard(board.id, fields).then((updated: Board) => {
      this.busy = false;
      this.settingsOpen = false;
      this.settingsBoard = undefined;
      this.projectRequestID += 1;
      this.boardProjectsLoading = false;
      this.applyBoard(updated);
      this.reloadDetail();
    }).catch((e: Error) => { this.busy = false; this.error = e.message; });
  }

  private confirmDeleteBoard(): void {
    const board = this.settingsBoard;
    if (board === undefined) return;
    this.getUIContext().showAlertDialog({
      title: $r('app.string.boards_delete_board_confirm'),
      message: $r('app.string.boards_delete_board_message'),
      autoCancel: true,
      primaryButton: { value: $r('app.string.boards_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.boards_delete_board'), action: () => { this.deleteBoardFromSettings(board); } }
    });
  }

  private deleteBoardFromSettings(board: Board): void {
    if (this.client === undefined || this.busy) return;
    this.busy = true;
    this.client.deleteBoard(board.id).then(() => {
      this.busy = false;
      this.settingsOpen = false;
      this.settingsBoard = undefined;
      this.projectRequestID += 1;
      this.boardProjectsLoading = false;
      this.current = undefined;
      this.reloadBoards();
    }).catch((e: Error) => { this.busy = false; this.error = e.message; });
  }

  private createCard(): void {
    if (this.client === undefined || this.current === undefined || this.titleDraft.trim().length === 0 || this.busy) { return; }
    this.busy = true;
    this.beginEdit();
    const fields: Record<string, Object | null> = {};
    fields['title'] = this.titleDraft.trim();
    const body = this.bodyDraft.trim();
    if (body.length > 0) fields['body'] = body;
    if (this.workspaceDraft.length > 0) {
      const place = BoardModelRules.fields(this.workspaceDraft);
      fields['workspace'] = place['workspace'] ?? null;
      fields['workspaceFolder'] = place['workspaceFolder'] ?? null;
    } else if (this.folderDraft.trim().length > 0) {
      fields['cwd'] = this.folderDraft.trim();
    }
    if (this.agentDraft.length > 0) fields['agent'] = this.agentDraft;
    if (this.modelDraft.trim().length > 0) fields['model'] = this.modelDraft.trim();
    const board = this.current.board;
    const model = this.modelDraft.trim().length > 0 ? this.modelDraft.trim() : BoardModelRules.inheritedModel(this.agentDraft, board);
    const catalog = this.modelCatalog;
    const efforts = catalog?.effortsFor(model) ?? [];
    if (this.effortDraft.length > 0 && catalog?.canPickEffort(model) === true && efforts.indexOf(this.effortDraft) >= 0) {
      fields['reasoningEffort'] = this.effortDraft;
    }
    this.client.createCard(board.id, fields)
      .then((card: BoardCard) => {
        this.endEdit();
        this.addingCard = false;
        this.titleDraft = '';
        this.bodyDraft = '';
        this.columnIndex = 0;
        this.busy = false;
        this.reloadDetail();
      })
      .catch((e: Error) => { this.endEdit(); this.error = e.message; this.busy = false; this.reloadDetail(); });
  }

  private selectCard(card: BoardCard): void {
    this.selected = card;
    this.titleDraft = card.title;
    this.bodyDraft = card.body;
    this.bodyEditing = false;
    this.workspaceDraft = BoardModelRules.place(card.workspace, card.workspaceFolder);
    this.folderDraft = card.cwd;
    this.agentDraft = card.agent;
    this.modelDraft = card.model;
    this.effortDraft = card.reasoningEffort;
    this.reviewNote = '';
    this.advanced = false;
    this.modelCatalog = undefined;
    this.modelCatalogKey = '';
  }

  private cardDraftPatch(card: BoardCard): Record<string, Object | null> {
    const patch: Record<string, Object | null> = {};
    const title = this.titleDraft.trim();
    if (title.length > 0 && title !== card.title) patch['title'] = title;
    if (this.bodyDraft !== card.body) patch['body'] = this.bodyDraft;
    if (this.workspaceDraft !== BoardModelRules.place(card.workspace, card.workspaceFolder)) {
      const fields = BoardModelRules.fields(this.workspaceDraft);
      patch['workspace'] = fields['workspace'];
      patch['workspaceFolder'] = fields['workspaceFolder'];
    }
    const cwd = this.workspaceDraft.length === 0 ? this.folderDraft.trim() : '';
    if (cwd !== card.cwd) patch['cwd'] = cwd.length > 0 ? cwd : null;
    if (this.agentDraft !== card.agent) patch['agent'] = this.agentDraft.length > 0 ? this.agentDraft : null;
    if (this.modelDraft.trim() !== card.model) patch['model'] = this.modelDraft.trim().length > 0 ? this.modelDraft.trim() : null;
    if (this.effortDraft !== card.reasoningEffort) patch['reasoningEffort'] = this.effortDraft.length > 0 ? this.effortDraft : null;
    return patch;
  }

  private async saveCardDraft(card: BoardCard): Promise<BoardCard> {
    const client = this.client;
    if (client === undefined || this.selected?.id !== card.id) return card;
    const patch = this.cardDraftPatch(card);
    if (Object.keys(patch).length === 0) return card;
    this.beginEdit();
    try {
      const updated = await client.updateCard(card.id, patch);
      this.replaceCard(updated);
      if (this.selected?.id === updated.id) this.selected = updated;
      this.error = '';
      return updated;
    } finally {
      this.endEdit();
    }
  }

  private async saveAndCloseCard(): Promise<void> {
    const card = this.selected;
    if (card === undefined || this.busy) return;
    this.busy = true;
    try {
      await this.saveCardDraft(card);
      this.selected = undefined;
      this.reloadDetail();
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private replaceCard(card: BoardCard): void {
    const detail = this.current;
    if (detail === undefined) return;
    const replacement = new BoardDetail(detail.board);
    replacement.cards = detail.cards.map((item: BoardCard) => item.id === card.id ? card : item);
    this.current = replacement;
  }

  private async moveCard(card: BoardCard, column: string, index?: number): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true;
    try {
      const base = await this.saveCardDraft(card);
      this.beginEdit();
      let updated: BoardCard;
      try {
        updated = await client.updateCard(base.id, movePatch(column, index));
      } finally {
        this.endEdit();
      }
      this.replaceCard(updated);
      if (this.selected?.id === updated.id) this.selected = updated;
      this.error = '';
      this.reloadDetail();
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private finishDrop(column: string, rowIndex: number | undefined): void {
    const detail = this.current;
    const draggedID = this.dragCardID;
    if (detail === undefined || draggedID.length === 0) return;
    const lane = detail.lane(column);
    const target = rowIndex === undefined ? undefined : lane[rowIndex];
    const rest = lane.filter((card: BoardCard) => card.id !== draggedID);
    if (target?.id === draggedID) {
      this.dragCardID = '';
      return;
    }
    const index = target === undefined ? rest.length : Math.max(0, rest.findIndex((card: BoardCard) => card.id === target.id));
    const dragged = detail.cards.find((card: BoardCard) => card.id === draggedID);
    this.dragCardID = '';
    if (dragged !== undefined) this.moveCard(dragged, column, index);
  }

  private async runCard(card: BoardCard): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    try {
      const base = await this.saveCardDraft(card);
      this.beginEdit();
      let updated: BoardCard;
      try { updated = await client.runCard(base.id); } finally { this.endEdit(); }
      this.replaceCard(updated);
      if (this.selected?.id === updated.id) this.selected = updated;
      this.error = '';
      this.reloadDetail();
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private async sendCard(card: BoardCard): Promise<void> {
    const client = this.client;
    const note = this.reviewNote.trim();
    if (client === undefined || note.length === 0 || this.busy) { return; }
    this.busy = true;
    try {
      const base = await this.saveCardDraft(card);
      this.beginEdit();
      let updated: BoardCard;
      try { updated = await client.sendCard(base.id, note); } finally { this.endEdit(); }
      this.replaceCard(updated);
      if (this.selected?.id === updated.id) this.selected = updated;
      this.reviewNote = '';
      this.error = '';
      this.reloadDetail();
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private async createIssue(card: BoardCard): Promise<void> {
    await this.cardAction(card, async (client: BoardsClient, id: string) => client.createIssue(id));
  }

  private async addToProject(card: BoardCard): Promise<void> {
    await this.cardAction(card, async (client: BoardsClient, id: string) => client.addToProject(id));
  }

  private async cardAction(card: BoardCard, action: (client: BoardsClient, id: string) => Promise<BoardCard>): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true;
    try {
      const base = await this.saveCardDraft(card);
      this.beginEdit();
      let updated: BoardCard;
      try { updated = await action(client, base.id); } finally { this.endEdit(); }
      this.replaceCard(updated);
      if (this.selected?.id === updated.id) this.selected = updated;
      this.error = '';
      this.reloadDetail();
    } catch (e) {
      this.error = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  private confirmDeleteCard(card: BoardCard): void {
    const hasChat = card.paneId.length > 0;
    const message = this.zh()
      ? `“${card.title}”会从看板中移除。${hasChat ? '聊天仍会保持开启。' : ''}`
      : `“${card.title}” is removed from the board.${hasChat ? ' Its chat stays open.' : ''}`;
    this.getUIContext().showAlertDialog({
      title: $r('app.string.boards_delete_confirm'),
      message: message,
      autoCancel: true,
      primaryButton: { value: $r('app.string.boards_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.boards_delete_card'), action: () => { this.deleteCard(card); } }
    });
  }

  private deleteCard(card: BoardCard): void {
    if (this.client === undefined) { return; }
    this.beginEdit();
    this.client.deleteCard(card.id).then(() => { this.endEdit(); this.selected = undefined; this.reloadDetail(); })
      .catch((e: Error) => { this.endEdit(); this.error = e.message; this.reloadDetail(); });
  }

  private openChat(card: BoardCard): void {
    if (!card.hasLiveChat() || this.onOpenChat === undefined) { return; }
    this.saveCardDraft(card).then(() => {
      this.selected = undefined;
      this.onOpenChat?.(card.paneId);
    }).catch((e: Error) => { this.error = e.message; });
  }

  private modelCatalogKey: string = '';

  private loadCardModels(): void {
    const client = this.client;
    const board = this.current?.board;
    if (client === undefined || board === undefined || (this.selected === undefined && !this.addingCard)) return;
    const agent = BoardModelRules.effectiveAgent(this.agentDraft, board.agent);
    const cwd = BoardModelRules.folder(this.workspaceDraft, this.folderDraft, board, this.workspaces);
    const key = `${agent}\n${cwd}`;
    if (key === this.modelCatalogKey && this.modelCatalog !== undefined) {
      this.reconcileCardEffort();
      return;
    }
    this.modelCatalogKey = key;
    this.modelCatalog = undefined;
    client.models(agent, cwd).then((catalog: BoardModelCatalog | undefined) => {
      if (this.modelCatalogKey !== key || (this.selected === undefined && !this.addingCard)) return;
      this.modelCatalog = catalog;
      this.reconcileCardEffort();
    });
  }

  private reconcileCardEffort(): void {
    const catalog = this.modelCatalog;
    const board = this.current?.board;
    if (catalog === undefined || board === undefined) return;
    const effectiveModel = this.modelDraft.length > 0 ? this.modelDraft : BoardModelRules.inheritedModel(this.agentDraft, board);
    const levels = catalog.effortsFor(effectiveModel);
    if (this.effortDraft.length > 0 && (!catalog.canPickEffort(effectiveModel) || levels.indexOf(this.effortDraft) < 0)) {
      this.effortDraft = '';
    }
  }

  private setBoardAgent(next: string): void {
    if (next === this.boardAgentDraft) return;
    this.boardModelDraft = '';
    this.boardAgentDraft = next;
    this.boardModelCatalogKey = '';
    this.loadBoardSettingsModels();
  }

  private setDraftAgent(next: string): void {
    const board = this.current?.board;
    const previous = board === undefined ? this.agentDraft : BoardModelRules.effectiveAgent(this.agentDraft, board.agent);
    const current = board === undefined ? next : BoardModelRules.effectiveAgent(next, board.agent);
    this.agentDraft = next;
    if (previous !== current) {
      this.modelDraft = '';
      this.effortDraft = '';
    }
    this.modelCatalogKey = '';
    this.loadCardModels();
  }

  private agentValues(): string[] { return ['', 'claude', 'codex', 'pi']; }

  private agentLabel(agent: string): string {
    if (agent === 'claude') return 'Claude';
    if (agent === 'codex') return 'Codex';
    if (agent === 'pi') return 'Pi';
    return this.stringValue('boards_default');
  }

  private effortLabel(effort: string): string {
    const labels: Map<string, string> = new Map<string, string>([
      ['none', this.zh() ? '关闭' : 'Off'], ['off', this.zh() ? '关闭' : 'Off'],
      ['minimal', this.zh() ? '最低' : 'Minimal'], ['low', this.zh() ? '低' : 'Low'],
      ['medium', this.zh() ? '中' : 'Medium'], ['high', this.zh() ? '高' : 'High'],
      ['xhigh', this.zh() ? '极高' : 'Extra high'], ['max', this.zh() ? '最高' : 'Max'],
      ['ultra', this.zh() ? '超高' : 'Ultra'], ['persistent', this.zh() ? '持续' : 'Persistent']
    ]);
    return effort.length === 0 ? this.stringValue('boards_default') : (labels.get(effort) ?? effort);
  }

  private boardPlaces(): string[] {
    const places: string[] = [''];
    for (const place of BoardModelRules.places(this.workspaces)) places.push(place);
    return places;
  }

  private boardPlaceLabels(places: string[]): string[] {
    return places.map((place: string): string => place.length === 0
      ? this.stringValue('boards_default') : BoardModelRules.placeLabel(place, this.workspaces));
  }

  private boardPlaceOptions(places: string[]): SelectOption[] {
    return this.boardPlaceLabels(places).map((value: string): SelectOption => {
      const option: SelectOption = { value: value };
      return option;
    });
  }

  private boardAgentOptions(): SelectOption[] {
    return this.agentValues().map((value: string): SelectOption => {
      const option: SelectOption = { value: this.agentLabel(value) };
      return option;
    });
  }

  private boardModelOptions(models: BoardModelOption[]): string[] {
    const options: string[] = [this.stringValue('boards_default')];
    for (const model of models) options.push(model.title());
    return options;
  }

  private boardModelSelectOptions(options: string[]): SelectOption[] {
    return options.map((value: string): SelectOption => {
      const option: SelectOption = { value: value };
      return option;
    });
  }

  private boardSelectedPlace(settings: boolean): string {
    return BoardModelRules.placeNow(settings ? this.boardWorkspaceDraft : this.workspaceDraft, this.workspaces);
  }

  private boardViewPlaces(settings: boolean): string[] {
    return this.boardPlaces();
  }

  private settingsModelTitle(): string {
    const catalog = this.boardModelCatalog;
    if (catalog === undefined) return this.stringValue('boards_default');
    if (this.boardModelDraft.length === 0) return this.stringValue('boards_default');
    const found = catalog.models.find((model: BoardModelOption) => model.id === this.boardModelDraft);
    return found === undefined ? this.boardModelDraft : found.title();
  }

  private cardInheritedModel(): string {
    const board = this.current?.board;
    return board === undefined ? '' : BoardModelRules.inheritedModel(this.agentDraft, board);
  }

  private cardEffectiveModel(): string {
    return this.modelDraft.length > 0 ? this.modelDraft : this.cardInheritedModel();
  }

  private cardModelOptions(models: BoardModelOption[]): string[] {
    const options: string[] = [this.stringValue('boards_default')];
    for (const model of models) options.push(model.title());
    return options;
  }

  private cardModelTitle(models: BoardModelOption[]): string {
    const selected = this.cardEffectiveModel();
    if (selected.length === 0) return this.stringValue('boards_default');
    const found = models.find((model: BoardModelOption) => model.id === selected);
    return found === undefined ? selected : found.title();
  }

  private cardEffortAt(index: number): string {
    if (index <= 0 || this.modelCatalog === undefined) return '';
    const efforts = this.modelCatalog.effortsFor(this.cardEffectiveModel());
    return efforts[index - 1] ?? '';
  }

  private cardEffortOptions(efforts: string[]): SelectOption[] {
    const options: string[] = [this.stringValue('boards_default')];
    for (const effort of efforts) options.push(effort);
    return options.map((value: string): SelectOption => {
      const option: SelectOption = { value: this.effortLabel(value) };
      return option;
    });
  }

  private stringValue(key: string): string {
    if (key === 'boards_back') return this.zh() ? '返回' : 'Back';
    if (key === 'boards_default') return this.zh() ? '默认' : 'Default';
    if (key === 'boards_advanced') return this.zh() ? '高级设置' : 'Advanced';
    if (key === 'boards_could_not_open') return this.zh() ? '无法打开附件。' : 'Could not open the attachment.';
    return this.zh() ? '默认' : 'Default';
  }

  private zh(): boolean {
    return (this.getUIContext().getHostContext()?.resourceManager.getConfigurationSync().locale ?? 'en').startsWith('zh');
  }

  private async openAttachment(card: BoardCard, attachment: BoardAttachment): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true;
    try {
      const bytes = await client.attachment(card.id, attachment.id);
      if (attachment.image) {
        const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
        const source = image.createImageSource(buffer);
        try {
          const info = await source.getImageInfo();
          const scale = Math.min(1, 2048 / Math.max(info.size.width, info.size.height));
          const picture = await source.createPixelMap({
            desiredSize: { width: Math.max(1, Math.round(info.size.width * scale)), height: Math.max(1, Math.round(info.size.height * scale)) }
          });
          const previous = this.previewImage;
          this.previewImage = picture;
          this.previewName = attachment.name;
          previous?.release().catch(() => {});
        } finally {
          await source.release().catch(() => {});
        }
      } else {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
        if (context === undefined) throw new Error(this.stringValue('boards_could_not_open'));
        const path = WorkspaceFileTransfer.cacheFile(context, attachment.name, bytes);
        await context.startAbility({ action: 'ohos.want.action.viewData', uri: fileUri.getUriFromPath(path), flags: 1 });
      }
    } catch (e) {
      this.error = (e as Error).message || this.stringValue('boards_could_not_open');
    } finally {
      this.busy = false;
    }
  }

  private openLink(url: string): void {
    if (url.length === 0) return;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    context?.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url })
      .catch((e: Error) => { this.error = e.message; });
  }

  private closePreview(): void {
    const picture = this.previewImage;
    this.previewImage = undefined;
    this.previewName = '';
    picture?.release().catch(() => {});
  }

  private byteLabel(bytes: number): string {
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private cardBg(): string { return this.dark() ? '#27272d' : '#f2f2f5'; }
  private dark(): boolean { return this.themeMode === 'dark'; }
}

/** The Android/iOS card attachment row: image thumbnails open a full viewer;
 *  other files are fetched from the same host attachment route and opened by Harmony. */
@Component
struct BoardAttachmentTile {
  client: BoardsClient | undefined = undefined;
  cardID: string = '';
  attachment: BoardAttachment = new BoardAttachment();
  dark: boolean = false;
  onOpen: (() => void) | undefined = undefined;

  @State private picture: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;
  private requestID: number = 0;

  aboutToAppear(): void {
    if (this.attachment.image) this.loadThumb();
  }

  aboutToDisappear(): void {
    this.requestID += 1;
    const old = this.picture;
    this.picture = undefined;
    old?.release().catch(() => {});
  }

  build() {
    if (this.attachment.image) {
      Column({ space: 4 }) {
        if (this.picture !== undefined) {
          Image(this.picture).width(104).height(104).objectFit(ImageFit.Cover).borderRadius(12)
        } else if (this.failed) {
          Column() {
            Text('▧').fontSize(22).fontColor(this.secondary())
          }.width(104).height(104).justifyContent(FlexAlign.Center).backgroundColor(this.surface()).borderRadius(12)
        } else {
          LoadingProgress().width(104).height(104).backgroundColor(this.surface()).borderRadius(12)
        }
        Text(this.attachment.name).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .width(104).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .onClick(() => this.onOpen?.())
    } else {
      Row({ space: Tokens.spaceSm }) {
        Text('▤').fontSize(Tokens.textTitle).fontColor(this.dark ? '#93a7ff' : '#526bd8')
        Column({ space: 2 }) {
          Text(this.attachment.name).fontSize(Tokens.textBody).fontColor(this.fg())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.byteLabel()).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .width('100%').padding(Tokens.spaceSm).backgroundColor(this.surface()).borderRadius(Tokens.radiusCard)
      .onClick(() => this.onOpen?.())
    }
  }

  private async loadThumb(): Promise<void> {
    const client = this.client;
    if (client === undefined) { this.failed = true; return; }
    const request = ++this.requestID;
    try {
      const bytes = await client.attachment(this.cardID, this.attachment.id, 512);
      if (request !== this.requestID) return;
      const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      const source = image.createImageSource(buffer);
      try {
        const picture = await source.createPixelMap();
        if (request === this.requestID) this.picture = picture;
        else await picture.release();
      } finally {
        await source.release().catch(() => {});
      }
    } catch (e) {
      if (request === this.requestID) this.failed = true;
    }
  }

  private byteLabel(): string {
    const bytes = this.attachment.bytes;
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  private fg(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? '#27272d' : '#f2f2f5'; }
}
