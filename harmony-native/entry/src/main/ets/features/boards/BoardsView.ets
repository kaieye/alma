import { Board, BoardCard, BoardColumn, BoardDetail, BOARD_COLUMNS, boardColumn, movePatch, parallelPatch } from '../../core/boards/BoardModels';
import { BoardsClient } from '../../core/networking/BoardsClient';
import { Palette, Tokens } from '../../design/Tokens';

/** Boards entry point: one lane at a time keeps all four columns usable on a phone. */
@Component
export struct BoardsView {
  /** The Boards REST client (a plain property: @Prop would deep-copy the
   *  class instance and lose its methods). */
  client: BoardsClient | undefined = undefined;
  @Prop themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;

  @State private boards: Board[] = [];
  @State private current: BoardDetail | undefined = undefined;
  @State private selected: BoardCard | undefined = undefined;
  @State private columnIndex: number = 0;
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private creating: boolean = false;
  @State private newBoardName: string = '';
  @State private newCardTitle: string = '';
  @State private sendText: string = '';
  @State private parallelValue: number = 5;

  aboutToAppear(): void {
    this.reloadBoards();
  }

  build() {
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
    }
    .width('100%').height('100%')
    .backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private header() {
    Row({ space: Tokens.spaceSm }) {
      Button('‹').width(36).height(36).fontSize(22).backgroundColor(Color.Transparent)
        .fontColor(this.fg()).onClick(() => this.back())
      Text(this.selected?.title ?? this.current?.board.name ?? 'Boards')
        .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.current === undefined && this.selected === undefined) {
        Button('+ New').height(34).borderRadius(10).fontColor(this.fg()).backgroundColor(Color.Transparent)
          .onClick(() => { this.creating = true; this.newBoardName = ''; this.error = ''; });
      }
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private boardList() {
    if (this.creating) {
      Column({ space: Tokens.spaceSm }) {
        Text('New board').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
        TextInput({ placeholder: 'Board name', text: this.newBoardName })
          .width('100%').height(44).borderRadius(Tokens.radiusCard)
          .onChange((value: string) => { this.newBoardName = value; })
        Row({ space: Tokens.spaceSm }) {
          Button('Cancel').layoutWeight(1).onClick(() => { this.creating = false; })
          Button('Create').layoutWeight(1).onClick(() => this.createBoard())
        }
      }
      .padding(Tokens.spaceMd).margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd })
      .borderRadius(Tokens.radiusCard).backgroundColor(this.cardBg())
    }
    if (this.loading && this.boards.length === 0) {
      LoadingProgress().width(28).height(28).margin({ top: Tokens.spaceLg })
    } else if (this.boards.length === 0) {
      Text('No boards yet').fontSize(Tokens.textBody).fontColor(this.secondary())
        .width('100%').textAlign(TextAlign.Center).padding({ top: Tokens.spaceLg })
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
  private boardPage(detail: BoardDetail) {
    Row({ space: 6 }) {
      Text('Auto-run').fontSize(Tokens.textBody).fontColor(this.fg()).layoutWeight(1)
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
        Text('parallel').fontSize(Tokens.textCaption).fontColor(this.secondary())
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
          .onClick(() => {
            this.columnIndex = index;
          })
      }, (column: BoardColumn) => column.id)
    }
    .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
    Row({ space: Tokens.spaceSm }) {
      TextInput({ placeholder: `Add card to ${BOARD_COLUMNS[this.columnIndex].title}`, text: this.newCardTitle })
        .layoutWeight(1).height(40).borderRadius(Tokens.radiusCard)
        .onChange((value: string) => { this.newCardTitle = value; })
      Button('+ Add card')
        .fontSize(Tokens.textBody)
        .height(40)
        .borderRadius(10)
        .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
        .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
        .onClick(() => {
          this.createCard();
        })
    }
    .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
    List() {
      ForEach(detail.lane(BOARD_COLUMNS[this.columnIndex].id), (card: BoardCard) => {
        ListItem() {
          Column({ space: 5 }) {
            Text(card.title).fontSize(Tokens.textBody).fontColor(this.fg()).fontWeight(FontWeight.Medium)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(card.statusLabel())
              .fontSize(Tokens.textCaption).fontColor(card.needsYou ? '#bf6b18' : this.secondary())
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
            this.selected = card;
            this.sendText = '';
          })
        }
      }, (card: BoardCard) => card.id)
    }
    .width('100%').layoutWeight(1).padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
    Row({ space: Tokens.spaceSm }) {
      Button('Delete board').fontColor('#c0392b').backgroundColor(Color.Transparent).onClick(() => this.deleteBoard())
      Text('Cards move to Review when a chat stops.').fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
    }.width('100%').padding(Tokens.spaceMd)
  }

  @Builder
  private cardDetail(card: BoardCard) {
    Column({ space: Tokens.spaceSm }) {
      Text(card.title).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg()).width('100%')
      Text(card.statusLabel()).fontSize(Tokens.textCaption).fontColor(card.needsYou ? '#bf6b18' : this.secondary()).width('100%')
      if (card.body.length > 0) {
        Text(card.body).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%').padding(Tokens.spaceSm)
      }
      if (card.lastReply.length > 0) {
        Text(`Last reply: ${card.lastReply}`).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
      if (card.error.length > 0) {
        Text(card.error).fontSize(Tokens.textCaption).fontColor('#c0392b').width('100%')
      }
      Text('Move to').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      Row({ space: 5 }) {
        ForEach(BOARD_COLUMNS, (column: BoardColumn) => {
          Button(column.title).fontSize(Tokens.textCaption).layoutWeight(1).height(34)
            .onClick(() => this.moveCard(card, column.id))
        }, (column: BoardColumn) => column.id)
      }.width('100%')
      Row({ space: Tokens.spaceSm }) {
        Button('Run').layoutWeight(1).onClick(() => this.runCard(card))
        Button('Delete card').layoutWeight(1).fontColor('#c0392b').onClick(() => this.deleteCard(card))
      }.width('100%')
      Row({ space: Tokens.spaceSm }) {
        TextInput({ placeholder: 'Send a follow-up…', text: this.sendText })
          .layoutWeight(1).height(40).borderRadius(Tokens.radiusCard)
          .onChange((value: string) => { this.sendText = value; })
        Button('Send').height(40).onClick(() => this.sendCard(card))
      }.width('100%')
      if (this.busy) {
        LoadingProgress().width(24).height(24)
      }
    }
    .width('100%').layoutWeight(1).padding(Tokens.spaceMd)
  }

  private back(): void {
    if (this.selected !== undefined) {
      this.selected = undefined;
      this.reloadDetail();
    } else if (this.current !== undefined) {
      this.current = undefined;
      this.reloadBoards();
    } else {
      this.onBack?.();
    }
  }

  private reloadBoards(): void {
    if (this.client === undefined) { this.error = 'Boards are unavailable.'; return; }
    this.loading = true;
    this.client.boards().then((boards: Board[]) => { this.boards = boards; this.loading = false; })
      .catch((e: Error) => { this.error = e.message; this.loading = false; });
  }

  private openBoard(board: Board): void {
    if (this.client === undefined) { return; }
    this.loading = true;
    this.client.board(board.id).then((detail: BoardDetail) => {
      this.current = detail;
      this.parallelValue = detail.board.parallel > 0 ? detail.board.parallel : 5;
      this.columnIndex = 0;
      this.loading = false;
    }).catch((e: Error) => { this.error = e.message; this.loading = false; });
  }

  private reloadDetail(): void {
    const id = this.current?.board.id;
    if (this.client === undefined || id === undefined) { return; }
    this.client.board(id).then((detail: BoardDetail) => { this.current = detail; })
      .catch((e: Error) => { this.error = e.message; });
  }

  private setParallel(on: boolean): void {
    if (this.current === undefined || this.client === undefined) { return; }
    const value = on ? this.parallelValue : 0;
    this.client.updateBoard(this.current.board.id, parallelPatch(on, value === 0 ? this.parallelValue : value))
      .then((board: Board) => { this.applyBoard(board); this.parallelValue = board.parallel > 0 ? board.parallel : this.parallelValue; })
      .catch((e: Error) => { this.error = e.message; });
  }

  private setParallelCount(value: number): void {
    this.parallelValue = Math.max(1, Math.min(20, value));
    if (this.current === undefined || this.client === undefined || this.current.board.parallel === 0) { return; }
    this.client.updateBoard(this.current.board.id, parallelPatch(true, this.parallelValue))
      .then((board: Board) => { this.applyBoard(board); })
      .catch((e: Error) => { this.error = e.message; });
  }

  private applyBoard(board: Board): void {
    const existing = this.current;
    if (existing === undefined) { return; }
    const replacement = new BoardDetail(board);
    replacement.cards = existing.cards;
    this.current = replacement;
  }

  private createBoard(): void {
    if (this.client === undefined || this.newBoardName.trim().length === 0) { return; }
    this.client.createBoard(this.newBoardName.trim()).then((board: Board) => {
      this.creating = false;
      this.openBoard(board);
    }).catch((e: Error) => { this.error = e.message; });
  }

  private createCard(): void {
    if (this.client === undefined || this.current === undefined || this.newCardTitle.trim().length === 0) { return; }
    this.busy = true;
    this.client.createCard(this.current.board.id, this.newCardTitle.trim(), BOARD_COLUMNS[this.columnIndex].id)
      .then((card: BoardCard) => { this.newCardTitle = ''; this.busy = false; this.reloadDetail(); })
      .catch((e: Error) => { this.error = e.message; this.busy = false; });
  }

  private moveCard(card: BoardCard, column: string): void {
    if (this.client === undefined) { return; }
    const patch = movePatch(column);
    this.client.updateCard(card.id, patch).then((updated: BoardCard) => { this.selected = updated; this.reloadDetail(); })
      .catch((e: Error) => { this.error = e.message; });
  }

  private runCard(card: BoardCard): void {
    if (this.client === undefined) { return; }
    this.busy = true;
    this.client.runCard(card.id).then((updated: BoardCard) => { this.selected = updated; this.busy = false; this.reloadDetail(); })
      .catch((e: Error) => { this.error = e.message; this.busy = false; });
  }

  private sendCard(card: BoardCard): void {
    if (this.client === undefined || this.sendText.trim().length === 0) { return; }
    this.busy = true;
    this.client.sendCard(card.id, this.sendText.trim()).then((updated: BoardCard) => {
      this.selected = updated; this.sendText = ''; this.busy = false; this.reloadDetail();
    }).catch((e: Error) => { this.error = e.message; this.busy = false; });
  }

  private deleteCard(card: BoardCard): void {
    if (this.client === undefined) { return; }
    this.client.deleteCard(card.id).then(() => { this.selected = undefined; this.reloadDetail(); })
      .catch((e: Error) => { this.error = e.message; });
  }

  private deleteBoard(): void {
    if (this.client === undefined || this.current === undefined) { return; }
    this.client.deleteBoard(this.current.board.id).then(() => {
      this.current = undefined;
      this.reloadBoards();
    }).catch((e: Error) => { this.error = e.message; });
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private cardBg(): string { return this.dark() ? '#27272d' : '#f2f2f5'; }
  private dark(): boolean { return this.themeMode === 'dark'; }
}
