import { common } from '@kit.AbilityKit';
import {
  LeadAgentOption,
  LeadAnswer,
  LeadAsk,
  LeadChild,
  LeadHandoffResult,
  LeadInfo,
  LeadLinkRef,
  LeadLinks,
  LeadIndex,
  LeadOpen,
  LeadOption,
  LeadQuestion,
  LeadThreadSort,
  leadMeta,
  leadSortChildren,
  leadSortModes,
  leadSortOf,
  leadSortTitle,
  leadStateLabel
} from '../../core/lead/LeadModels';
import { LeadClient, LeadRequestError } from '../../core/networking/LeadClient';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';
import { LeadHandoffSheet } from './LeadHandoffSheet';
import { IconButton } from '../../design/Controls';

@Component
export struct LeadView {
  client: LeadClient | undefined = undefined;
  themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;
  onOpenThread: ((id: string) => void) | undefined = undefined;
  /** The host shell may route remote herdr panes as well as local threads. */
  onOpenRef: ((open: LeadOpen) => void) | undefined = undefined;
  /** When opened from a chat, show that chat's links instead of the directory. */
  @Prop @Watch('onInitialRefChanged') initialRef: string = '';
  /** The chat's live poll result; updates the open panel while it is visible. */
  @Prop @Watch('onInitialLinksChanged') initialLinks: LeadLinks | undefined = undefined;

  @State private leads: LeadInfo[] = [];
  @State private detail: LeadLinks | undefined = undefined;
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private answerIndex: number = 0;
  @State private answerAskId: string = '';
  @State private answerRows: LeadAnswer[] = [];
  @State private selected: number[] = [];
  @State private answerText: string = '';
  @State private goalDraft: string = '';
  @State private goalFor: string = '';
  @State private sheetShown: boolean = false;
  @State private sheetMode: string = '';
  @State private spawnTitle: string = '';
  @State private spawnBrief: string = '';
  @State private followUpFor: string = '';
  @State private followUpDraft: string = '';
  @State private sort: LeadThreadSort = LeadThreadSort.Running;
  @State private showArchived: boolean = false;

  aboutToAppear(): void {
    if (this.initialRef.length > 0) {
      this.loadInitialRef();
    } else {
      this.reload();
    }
  }

  onInitialRefChanged(): void {
    if (this.initialRef.length > 0) {
      this.detail = undefined;
      this.loadInitialRef();
    }
  }

  onInitialLinksChanged(): void {
    const links = this.initialLinks;
    if (links !== undefined && links.ref === this.initialRef && this.initialRef.length > 0) {
      this.applyDetail(links);
      this.loading = false;
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true,
          dark: this.dark(), label: 'Back', onTap: () => {
            if (this.initialRef.length > 0) {
              this.onBack?.();
            } else if (this.detail !== undefined) {
              this.detail = undefined;
              this.notice = '';
              this.resetAnswer();
            } else {
              this.onBack?.();
            }
          }
        })
        Text(this.detail?.lead?.title ?? 'Lead').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        IconButton({
          icon: $r('sys.symbol.arrow_clockwise'), iconSize: 18, diameter: 36,
          immersive: true,
          tint: this.secondary(), dark: this.dark(), label: 'Refresh', interactive: !this.busy,
          onTap: () => { this.reload(); }
        })
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.detail !== undefined) {
        Scroll() {
          Row({ space: 8 }) {
            Button('New thread')
              .height(32).borderRadius(16).fontSize(Tokens.textCaption)
              .padding({ left: 12, right: 12 }).fontColor(this.fg())
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .enabled(!this.busy && this.detail?.lead !== undefined).onClick(() => { this.openSpawn(); })
            Button('Hand off…').height(32).borderRadius(16).fontSize(Tokens.textCaption)
              .padding({ left: 12, right: 12 }).fontColor(this.secondary())
              .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .enabled(!this.busy).onClick(() => { this.openHandoff(); })
            Button(this.detail?.lead?.active === true ? 'Stop Lead' : 'Start Lead')
              .height(32).borderRadius(16).fontSize(Tokens.textCaption)
              .padding({ left: 12, right: 12 }).fontColor(this.fg())
              .backgroundColor(Color.Transparent).enabled(!this.busy)
              .onClick(() => { this.toggleLead(); })
          }
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
        }
        .width('100%').height(38).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      }

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(Palette.destructive)
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
      if (this.notice.length > 0) {
        Text(this.notice).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
      if (this.detail === undefined) {
        this.leadList()
      } else {
        this.leadDetail()
      }
    }
    .width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
    .bindSheet($$this.sheetShown, this.actionSheet(), {
      detents: [SheetSize.LARGE],
      showClose: false,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background
    })
  }

  @Builder
  private actionSheet() {
    if (this.sheetMode === 'handoff') {
      LeadHandoffSheet({
        client: this.client,
        fromRef: this.detail?.lead?.ref ?? this.detail?.ref ?? '',
        themeMode: this.themeMode,
        onCancel: () => { this.sheetShown = false; },
        onDone: (result: LeadHandoffResult) => {
          this.sheetShown = false;
          this.afterHandoff(result);
        }
      })
    } else {
      this.spawnSheet()
    }
  }

  @Builder
  private spawnSheet() {
    Column({ space: 12 }) {
      Row() {
        Text('New Lead thread').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
        Blank()
        IconButton({
          icon: $r('sys.symbol.xmark'), iconSize: 16, diameter: 32,
          tint: this.secondary(), dark: this.dark(), label: 'Close',
          onTap: () => { this.sheetShown = false; }
        })
      }.width('100%')
      TextInput({ placeholder: 'Thread title', text: this.spawnTitle })
        .width('100%').fontSize(Tokens.textBody).fontColor(this.fg())
        .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
        .onChange((value: string) => { this.spawnTitle = value; })
      TextArea({ placeholder: 'What should this thread do?', text: this.spawnBrief })
        .width('100%').height(112).fontSize(Tokens.textBody).fontColor(this.fg())
        .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
        .onChange((value: string) => { this.spawnBrief = value; })
      Row({ space: 8 }) {
        Blank()
        Button('Cancel').height(36).borderRadius(18).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.sheetShown = false; })
        Button(this.busy ? 'Starting…' : 'Start thread').height(36).borderRadius(18).fontSize(Tokens.textCaption)
          .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy && this.spawnTitle.trim().length > 0 && this.spawnBrief.trim().length > 0)
          .onClick(() => { this.spawnChild(); })
      }.width('100%')
    }.width('100%').padding({ left: Tokens.spaceLg, right: Tokens.spaceLg, top: Tokens.spaceMd, bottom: Tokens.spaceLg })
  }

  @Builder
  private leadList() {
    if (this.loading && this.leads.length === 0) {
      Column() { LoadingProgress().width(28).height(28) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else if (this.leads.length === 0) {
      if (this.error.length > 0) {
        Column({ space: 6 }) {
          Text('Could not load leads').fontSize(Tokens.textBody).fontColor(this.fg())
          Button('Retry').height(34).borderRadius(8).onClick(() => { this.reload(); })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        Column({ space: 6 }) {
          Text('No leads yet').fontSize(Tokens.textBody).fontColor(this.fg())
          Text('Start Lead mode in an Alma or herdr conversation on your computer.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      }
    } else {
      List() {
        ForEach(this.leads, (lead: LeadInfo) => {
          ListItem() {
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Text(lead.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                Text(lead.active ? 'Active' : 'Stopped').fontSize(Tokens.textCaption).fontColor(this.secondary())
              }.width('100%')
              if (lead.goal.length > 0) {
                Text(lead.goal).fontSize(Tokens.textCaption).fontColor(this.secondary())
                  .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              Text(`${lead.total} threads · ${lead.working} working · ${lead.needsYou} needs you`)
                .fontSize(Tokens.textCaption).fontColor(lead.needsYou > 0 ? Palette.primary : this.secondary())
            }.alignItems(HorizontalAlign.Start).width('100%')
              .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 12, bottom: 12 })
              .onClick(() => { this.openLead(lead); })
          }
        }, (lead: LeadInfo) => lead.ref)
      }.width('100%').layoutWeight(1)
    }
  }

  @Builder
  private leadDetail() {
    List() {
      ListItem() {
        Column({ space: 6 }) {
          Text(this.detail?.lead?.active === true ? 'Lead mode · Active' : 'Lead mode · Stopped')
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
          LeadStrip({
            links: this.detail,
            themeMode: this.themeMode,
            onOpen: () => { this.refreshDetail(); }
          })
          LeadBanners({
            links: this.detail,
            themeMode: this.themeMode,
            onOpenThread: (id: string) => { this.onOpenThread?.(id); },
            onOpenRef: (open: LeadOpen) => { this.openTarget(open); }
          })
          if (this.detail?.lead !== undefined) {
            TextArea({ placeholder: 'What should the threads get done?', text: this.goalDraft })
              .width('100%').height(64).fontSize(Tokens.textBody)
              .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
              .enabled(!this.busy)
              .onChange((value: string) => { this.goalDraft = value; })
            if (this.goalDraft.trim() !== (this.detail.lead.goal).trim()) {
              Row() {
                Blank()
                Button('Save goal').height(30).borderRadius(8).fontSize(Tokens.textCaption)
                  .fontColor(this.fg()).backgroundColor(Color.Transparent)
                  .enabled(!this.busy).onClick(() => { this.saveGoal(); })
              }.width('100%')
            }
          }
        }.alignItems(HorizontalAlign.Start).width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceMd })
      }
      ListItem() {
        Row({ space: Tokens.spaceSm }) {
          Text('Threads').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
            .layoutWeight(1)
          Button(leadSortTitle(this.sort)).height(26).borderRadius(13).fontSize(Tokens.textCaption)
            .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .bindMenu(this.sortMenu())
        }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceXs })
      }
      ForEach(this.visibleChildren(), (child: LeadChild) => {
        ListItem() { this.childRow(child) }
      }, (child: LeadChild) => `${child.ref}-${this.sort}-${child.archived}`)
      if (this.visibleChildren().length === 0) {
        ListItem() {
          Text('No threads in this lead yet.').fontSize(Tokens.textCaption).fontColor(this.secondary())
            .padding({ left: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
        }
      }
      if (this.archivedChildren().length > 0) {
        ListItem() {
          Row({ space: 6 }) {
            Text(`${this.showArchived ? '▾' : '▸'} Archived (${this.archivedChildren().length})`)
              .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
          }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
            .onClick(() => { this.showArchived = !this.showArchived; })
        }
        if (this.showArchived) {
          ForEach(this.archivedChildren(), (child: LeadChild) => {
            ListItem() { this.childRow(child) }
          }, (child: LeadChild) => `${child.ref}-${this.sort}-archived`)
        }
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private sortMenu() {
    Menu() {
      ForEach(leadSortModes(), (mode: LeadThreadSort) => {
        MenuItem({ content: `${mode === this.sort ? '✓ ' : ''}${leadSortTitle(mode)}` })
          .onClick(() => { this.sort = mode; })
      }, (mode: LeadThreadSort) => `${mode}`)
    }
  }

  @Builder
  private childRow(child: LeadChild) {
    Column({ space: 5 }) {
      Row({ space: 8 }) {
        Text(child.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text(leadStateLabel(child.status())).fontSize(Tokens.textCaption)
          .fontColor(child.needsUser() ? Palette.primary : this.secondary())
      }.width('100%')
      Text(leadMeta(child)).fontSize(Tokens.textCaption).fontColor(this.secondary())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      if (child.lastReply.length > 0) {
        Text(child.lastReply).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
      if (child.ask !== undefined) {
        this.askCard(child, child.ask)
      }
      Row({ space: Tokens.spaceSm }) {
        if ((this.onOpenThread !== undefined || this.onOpenRef !== undefined) &&
          (child.open.threadId.length > 0 || child.open.pane.length > 0)) {
          Button('Open the thread').height(30).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => { this.openTarget(child.open); })
        } else if (child.open.threadId.length > 0 && child.open.computerId.length > 0) {
          Text(`Thread on ${child.open.computer || child.open.computerId}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        Blank()
        if (!child.archived) {
          Button(this.followUpFor === child.ref ? 'Cancel follow-up' : 'Follow up')
            .height(30).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .enabled(!this.busy)
            .onClick(() => {
              if (this.followUpFor === child.ref) {
                this.followUpFor = '';
                this.followUpDraft = '';
              } else {
                this.followUpFor = child.ref;
                this.followUpDraft = '';
              }
            })
        }
        Button(child.archived ? 'Unarchive' : 'Archive').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.toggleArchive(child); })
      }.width('100%')
      if (this.followUpFor === child.ref && !child.archived) {
        Column({ space: 8 }) {
          TextArea({ placeholder: 'Send a follow-up to this thread', text: this.followUpDraft })
            .width('100%').height(74).fontSize(Tokens.textBody).fontColor(this.fg())
            .backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .enabled(!this.busy)
            .onChange((value: string) => { this.followUpDraft = value; })
          Row({ space: 8 }) {
            Blank()
            Button('Send follow-up').height(32).borderRadius(16).fontSize(Tokens.textCaption)
              .fontColor(this.dark() ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark() ? Palette.primaryDark : Palette.primary)
              .enabled(!this.busy && this.followUpDraft.trim().length > 0)
              .onClick(() => { this.sendFollowUp(child); })
          }.width('100%')
        }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: 4, bottom: 4 })
          .borderRadius(10).backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
      .opacity(child.archived ? 0.6 : 1)
  }

  @Builder
  private askCard(child: LeadChild, ask: LeadAsk) {
    if (ask.questions.length > 0 && this.answerAskId !== ask.id) {
      Column({ space: 6 }) {
        Text(ask.title.length > 0 ? ask.title : ask.questions[0].text).fontSize(Tokens.textBody).fontColor(this.fg())
        Button('Answer').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .onClick(() => { this.beginAnswer(ask.id); })
      }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
        .borderRadius(10).backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
    } else if (ask.questions.length > 0) {
      Column({ space: 8 }) {
        Text(this.currentQuestion(ask).text.length > 0 ? this.currentQuestion(ask).text : ask.title).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
        if (this.currentQuestion(ask).header.length > 0) {
          Text(this.currentQuestion(ask).header).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        ForEach(this.currentQuestion(ask).options, (option: LeadOption, index: number) => {
          Button(`${this.selected.includes(index + 1) ? '✓ ' : ''}${option.label}`)
            .width('100%').height(38).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.fg()).backgroundColor(Color.Transparent)
            .onClick(() => { this.choose(index + 1, this.currentQuestion(ask).multi); })
        }, (option: LeadOption, index: number) => `${ask.id}-${this.answerIndex}-${index}`)
        if (this.currentQuestion(ask).custom) {
          TextInput({ placeholder: 'Your answer', text: this.answerText })
            .type(this.currentQuestion(ask).secret ? InputType.Password : InputType.Normal)
            .width('100%').onChange((value: string) => { this.answerText = value; })
        }
        Row({ space: 8 }) {
          if (this.answerIndex > 0) {
            Button('Back').height(34).borderRadius(8).fontSize(Tokens.textCaption)
              .onClick(() => { this.previousAnswer(); })
          }
          Button(this.answerIndex + 1 < ask.questions.length ? 'Next' : 'Send answer')
            .height(34).borderRadius(8).fontSize(Tokens.textCaption).enabled(this.canAdvance(this.currentQuestion(ask)) && !this.busy)
            .onClick(() => { this.advanceAnswer(child, ask.id, ask.questions.length, this.currentQuestion(ask)); })
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
        .borderRadius(10).backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
    }
  }

  private currentQuestion(ask: LeadAsk): LeadQuestion {
    const index = Math.min(this.answerIndex, ask.questions.length - 1);
    return ask.questions[index];
  }

  private visibleChildren(): LeadChild[] {
    return leadSortChildren((this.detail?.children ?? []).filter((child: LeadChild) => !child.archived), this.sort);
  }

  private archivedChildren(): LeadChild[] {
    return leadSortChildren((this.detail?.children ?? []).filter((child: LeadChild) => child.archived), this.sort);
  }

  private openLead(lead: LeadInfo): void {
    this.loading = true;
    this.error = '';
    this.notice = '';
    this.resetAnswer();
    this.client?.links(lead.ref).then((links: LeadLinks) => {
      this.applyDetail(links);
      this.loading = false;
    }).catch((error: Error) => {
      this.loading = false;
      if (this.isMissingLinks(error)) {
        this.detail = undefined;
        this.error = '';
      } else {
        this.error = error.message;
      }
    });
  }

  private loadInitialRef(force: boolean = false): void {
    const ref = this.initialRef;
    const links = this.initialLinks;
    this.error = '';
    this.notice = '';
    this.resetAnswer();
    if (!force && links !== undefined && links.ref === ref) {
      this.applyDetail(links);
      this.loading = false;
      return;
    }
    const client = this.client;
    if (client === undefined || ref.length === 0) {
      this.loading = false;
      this.error = 'Lead is not connected to a computer.';
      return;
    }
    this.loading = true;
    client.links(ref).then((fresh: LeadLinks) => {
      if (this.initialRef !== ref) {
        return;
      }
      this.applyDetail(fresh);
      this.loading = false;
    }).catch((error: Error) => {
      if (this.initialRef === ref) {
        this.loading = false;
        if (this.isMissingLinks(error)) {
          this.detail = undefined;
          this.error = '';
        } else {
          this.error = error.message;
        }
      }
    });
  }

  private isMissingLinks(error: Error): boolean {
    return error instanceof LeadRequestError && error.status === 404;
  }

  private applyDetail(links: LeadLinks): void {
    this.detail = links;
    const lead = links.lead;
    if (lead !== undefined && (this.goalFor !== lead.ref || this.goalDraft.trim() === lead.goal.trim())) {
      this.goalFor = lead.ref;
      this.goalDraft = lead.goal;
    }
  }

  private reload(): void {
    if (this.initialRef.length > 0) {
      this.loadInitialRef(true);
      return;
    }
    if (this.client === undefined) {
      this.loading = false;
      this.error = 'Lead is not connected to a computer.';
      return;
    }
    this.error = '';
    this.client.all().then((index: LeadIndex) => {
      const leads = index.leads;
      this.leads = leads;
      this.loading = false;
      if (this.detail !== undefined) {
        const current = leads.find((lead: LeadInfo) => lead.ref === this.detail?.lead?.ref);
        if (current !== undefined) {
          this.openLead(current);
        } else {
          this.detail = undefined;
        }
      }
    }).catch((error: Error) => {
      this.loading = false;
      this.error = error.message;
    });
  }

  /** Reloads the open lead's links by its ref. */
  private refreshDetail(): void {
    const leadRef = this.detail?.lead?.ref ?? this.detail?.ref ?? '';
    if (leadRef.length === 0) {
      return;
    }
    this.client?.links(leadRef).then((links: LeadLinks) => {
      this.applyDetail(links);
    }).catch((error: Error) => {
      if (this.isMissingLinks(error)) {
        this.detail = undefined;
        this.error = '';
      } else {
        this.error = error.message;
      }
    });
    this.loading = false;
  }

  private saveGoal(): void {
    const client = this.client;
    const leadRef = this.detail?.lead?.ref ?? this.detail?.ref ?? '';
    if (client === undefined || leadRef.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.setGoal(leadRef, this.goalDraft.trim()).then(() => {
      this.busy = false;
      this.refreshDetail();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private toggleArchive(child: LeadChild): void {
    const client = this.client;
    const leadRef = this.detail?.lead?.ref ?? this.detail?.ref ?? '';
    if (client === undefined || leadRef.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.archive(leadRef, child.ref, !child.archived).then(() => {
      this.busy = false;
      this.refreshDetail();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private openHandoff(): void {
    const fromRef = this.detail?.lead?.ref ?? this.detail?.ref ?? '';
    if (fromRef.length === 0) {
      return;
    }
    this.sheetMode = 'handoff';
    this.sheetShown = true;
  }

  private openSpawn(): void {
    const lead = this.detail?.lead;
    if (lead === undefined) {
      return;
    }
    this.sheetMode = 'spawn';
    this.spawnTitle = '';
    this.spawnBrief = '';
    this.sheetShown = true;
  }

  private spawnChild(): void {
    const client = this.client;
    const leadRef = this.detail?.lead?.ref ?? '';
    const title = this.spawnTitle.trim();
    const brief = this.spawnBrief.trim();
    if (client === undefined || leadRef.length === 0 || !title || !brief || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.spawn(leadRef, title, brief).then((child: LeadChild) => {
      this.busy = false;
      this.sheetShown = false;
      this.followUpFor = '';
      this.notice = `Started “${child.title || title}”.`;
      this.refreshDetail();
      this.openTarget(child.open);
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private sendFollowUp(child: LeadChild): void {
    const client = this.client;
    const leadRef = this.detail?.lead?.ref ?? this.detail?.ref ?? '';
    const text = this.followUpDraft.trim();
    if (client === undefined || leadRef.length === 0 || !text || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.send(child.ref, text, leadRef).then((steered: boolean) => {
      this.busy = false;
      this.followUpFor = '';
      this.followUpDraft = '';
      this.notice = steered ? 'Follow-up sent to the active turn.' : 'Follow-up sent.';
      this.refreshDetail();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private openTarget(open: LeadOpen): boolean {
    if (this.onOpenRef !== undefined && (open.threadId.length > 0 || open.pane.length > 0)) {
      this.onOpenRef(open);
      return true;
    }
    if (open.threadId.length > 0 && open.computerId.length === 0 && this.onOpenThread !== undefined) {
      this.onOpenThread(open.threadId);
      return true;
    }
    if (open.computerId.length > 0 || open.pane.length > 0) {
      this.notice = `This conversation is on ${open.computer || open.computerId || 'a paired computer'}.`;
    }
    return false;
  }

  private toggleLead(): void {
    const client = this.client;
    const lead = this.detail?.lead;
    const ref = lead?.ref ?? this.detail?.ref ?? this.initialRef;
    if (client === undefined || ref.length === 0) {
      return;
    }
    this.busy = true;
    const action = lead?.active === true ? client.stop(ref) : client.start(ref);
    action.then(() => {
      this.busy = false;
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private afterHandoff(result: LeadHandoffResult): void {
    const open = result.target.open;
    const title = result.target.title.length > 0 ? result.target.title : result.target.ref;
    this.notice = `Continued in ${title} · ${result.target.agent || 'agent'}`;
    if (this.openTarget(open)) {
      return;
    }
    this.refreshDetail();
  }

  private choose(index: number, multi: boolean): void {
    if (this.selected.includes(index)) {
      this.selected = this.selected.filter((value: number) => value !== index);
    } else if (multi) {
      this.selected = this.selected.concat([index]);
    } else {
      this.selected = [index];
    }
  }

  private canAdvance(question: LeadQuestion): boolean {
    return this.selected.length > 0 || (question.custom && this.answerText.trim().length > 0);
  }

  private advanceAnswer(child: LeadChild, askId: string, count: number, question: LeadQuestion): void {
    const client = this.client;
    const lead = this.detail?.lead;
    if (client === undefined || lead === undefined) {
      return;
    }
    const row = new LeadAnswer();
    row.selected = this.selected.slice();
    row.text = question.custom ? this.answerText.trim() : '';
    const next = this.answerRows.concat([row]);
    if (this.answerIndex + 1 < count) {
      this.answerRows = next;
      this.answerIndex += 1;
      this.selected = [];
      this.answerText = '';
      return;
    }
    this.busy = true;
    client.answer(lead.ref, child.ref, askId, next).then(() => {
      this.busy = false;
      this.resetAnswer();
      this.openLead(lead);
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private previousAnswer(): void {
    if (this.answerIndex === 0) {
      return;
    }
    const previous = this.answerRows[this.answerRows.length - 1];
    this.answerRows = this.answerRows.slice(0, this.answerRows.length - 1);
    this.answerIndex -= 1;
    this.selected = previous?.selected.slice() ?? [];
    this.answerText = previous?.text ?? '';
  }

  private beginAnswer(askId: string): void {
    this.resetAnswer();
    this.answerAskId = askId;
  }

  private resetAnswer(): void {
    this.answerIndex = 0;
    this.answerAskId = '';
    this.answerRows = [];
    this.selected = [];
    this.answerText = '';
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    if (this.themeMode === 'dark') {
      return true;
    }
    if (this.themeMode === 'light') {
      return false;
    }
    return systemDark(context);
  }
}

/** The compact composer-row summary used by a chat whose conversation leads threads. */
@Component
export struct LeadStrip {
  @Prop links: LeadLinks | undefined = undefined;
  themeMode: string = 'system';
  onOpen: (() => void) | undefined = undefined;

  build() {
    if (this.links !== undefined) {
      Row({ space: 8 }) {
        Text(this.links.shown().length === 0 ? 'Lead mode' : `${this.links.shown().length} threads`)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.fg())
        if (this.links.needsYou() > 0) {
          Text(`· ${this.links.needsYou()} needs you`).fontSize(Tokens.textCaption)
            .fontColor(this.dark() ? Palette.primaryDark : Palette.primary)
        }
        if (this.links.working() > 0) {
          Text(`· ${this.links.working()} working`).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        Blank()
        Text('›').fontSize(Tokens.textBody).fontColor(this.secondary())
      }
      .width('100%').height(38).padding({ left: 14, right: 12 })
      .borderRadius(19).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
      .onClick(() => { this.onOpen?.(); })
    }
  }

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context));
  }
}

/** `Led by`, `Continued from`, and `Continued in` links shown above a chat. */
@Component
export struct LeadBanners {
  @Prop links: LeadLinks | undefined = undefined;
  themeMode: string = 'system';
  onOpenThread: ((id: string) => void) | undefined = undefined;
  onOpenRef: ((open: LeadOpen) => void) | undefined = undefined;

  build() {
    Column() {
      if (this.links !== undefined && this.hasBanners()) {
        Column({ space: 6 }) {
          if (this.links.ledBy !== undefined) {
            this.banner(`Led by ${this.linkTitle(this.links.ledBy)}`, this.links.ledBy.open)
          }
          if (this.links.handoffFrom !== undefined) {
            this.banner(`Continued from ${this.linkTitle(this.links.handoffFrom)}`, this.links.handoffFrom.open)
          }
          if (this.links.latestHandoff() !== undefined) {
            this.banner(this.latestHandoffText(), this.latestHandoffOpen())
          }
        }
        .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceXs })
      }
    }
    .width('100%')
  }

  @Builder
  private banner(title: string, open: LeadOpen) {
    Button() {
      Row({ space: 7 }) {
        Text('↶').fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(title).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text('›').fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.width('100%')
    }
    .width('100%').height(30).borderRadius(15).padding({ left: 12, right: 12 })
    .backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
    .onClick(() => {
      if (this.onOpenRef !== undefined) {
        this.onOpenRef(open);
      } else if (open.threadId.length > 0 && open.computerId.length === 0) {
        this.onOpenThread?.(open.threadId);
      }
    })
  }

  private hasBanners(): boolean {
    return this.links !== undefined && (this.links.ledBy !== undefined || this.links.handoffFrom !== undefined ||
      this.links.handoffTo.length > 0);
  }

  private linkTitle(link: LeadInfo | LeadLinkRef): string {
    return link.title.trim() || link.ref;
  }

  private latestHandoffText(): string {
    const latest = this.links?.latestHandoff();
    return latest === undefined ? '' : `Continued in ${this.linkTitle(latest)}`;
  }

  private latestHandoffOpen(): LeadOpen {
    return this.links?.latestHandoff()?.open ?? new LeadOpen();
  }

  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private dark(): boolean {
    const context = this.getUIContext().getHostContext() as common.Context | undefined;
    return this.themeMode === 'dark' || (this.themeMode !== 'light' && systemDark(context));
  }
}
