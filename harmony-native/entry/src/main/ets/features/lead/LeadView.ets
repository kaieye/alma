import { common } from '@kit.AbilityKit';
import {
  LeadAgentOption,
  LeadAnswer,
  LeadAsk,
  LeadChild,
  LeadHandoffResult,
  LeadInfo,
  LeadLinks,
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
import { LeadClient } from '../../core/networking/LeadClient';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';
import { LeadHandoffSheet } from './LeadHandoffSheet';

@Component
export struct LeadView {
  client: LeadClient | undefined = undefined;
  themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;
  onOpenThread: ((id: string) => void) | undefined = undefined;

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
  @State private sort: LeadThreadSort = LeadThreadSort.Running;
  @State private showArchived: boolean = false;
  @State private handoffShown: boolean = false;

  aboutToAppear(): void {
    this.reload();
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹').width(36).height(36).borderRadius(18).backgroundColor(Color.Transparent)
          .fontColor(this.fg()).onClick(() => {
            if (this.detail !== undefined) {
              this.detail = undefined;
              this.notice = '';
              this.resetAnswer();
            } else {
              this.onBack?.();
            }
          })
        Text(this.detail?.lead?.title ?? 'Lead').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail !== undefined) {
          Button('Hand off…').height(30).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(() => { this.openHandoff(); })
          Button(this.detail?.lead?.active === true ? 'Stop' : 'Start')
            .height(30).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(() => { this.toggleLead(); })
        }
        Button('Refresh').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.reload(); })
      }
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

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
    .bindSheet($$this.handoffShown, this.handoffSheet(), {
      detents: [SheetSize.LARGE],
      showClose: false,
      backgroundColor: this.dark() ? Palette.backgroundDark : Palette.background
    })
  }

  @Builder
  private handoffSheet() {
    LeadHandoffSheet({
      client: this.client,
      fromRef: this.detail?.lead?.ref ?? this.detail?.ref ?? '',
      themeMode: this.themeMode,
      onCancel: () => { this.handoffShown = false; },
      onDone: (result: LeadHandoffResult) => {
        this.handoffShown = false;
        this.afterHandoff(result);
      }
    })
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
        if (child.open.threadId.length > 0 && child.open.computerId.length === 0 && this.onOpenThread !== undefined) {
          Button('Open the thread').height(30).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => { this.onOpenThread?.(child.open.threadId); })
        } else if (child.open.threadId.length > 0 && child.open.computerId.length > 0) {
          Text(`Thread on ${child.open.computer || child.open.computerId}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        Blank()
        Button(child.archived ? 'Unarchive' : 'Archive').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.toggleArchive(child); })
      }.width('100%')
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
      this.error = error.message;
    });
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
    if (this.client === undefined) {
      this.loading = false;
      this.error = 'Lead is not connected to a computer.';
      return;
    }
    this.error = '';
    this.client.all().then((leads: LeadInfo[]) => {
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
      this.error = error.message;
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
    this.handoffShown = true;
  }

  private toggleLead(): void {
    const client = this.client;
    const lead = this.detail?.lead;
    if (client === undefined || lead === undefined) {
      return;
    }
    this.busy = true;
    const action = lead.active ? client.stop(lead.ref) : client.start(lead.ref);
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
    if (open.threadId.length > 0 && open.computerId.length === 0 && this.onOpenThread !== undefined) {
      this.onOpenThread(open.threadId);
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
