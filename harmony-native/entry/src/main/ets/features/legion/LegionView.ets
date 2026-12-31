import { common } from '@kit.AbilityKit';
import {
  LegionAsk,
  LegionDeployResult,
  LegionMember,
  LegionOp,
  LegionRegion,
  LegionRound,
  LegionSquad,
  LegionSummary,
  LegionTask,
  LegionView as LegionOpView,
  legionAsker,
  legionCallsign,
  legionMembersLabel,
  legionMemberMeta,
  legionMoney,
  legionOpenOf,
  legionOptionLabel,
  legionRoleLabel,
  legionSpend,
  legionStageLabel,
  legionStateLabel,
  legionSummary
} from '../../core/legion/LegionModels';
import { LegionClient } from '../../core/networking/LegionClient';
import { LeadOpen } from '../../core/lead/LeadModels';
import { Palette, Tokens } from '../../design/Tokens';
import { systemDark } from '../settings/SettingsTheme';

@Component
export struct LegionView {
  client: LegionClient | undefined = undefined;
  themeMode: string = 'system';
  onBack: (() => void) | undefined = undefined;
  /** Opens a conversation (Alma thread, or a herdr pane via the shell). */
  onOpenThread: ((id: string) => void) | undefined = undefined;

  @State private squads: LegionSquad[] = [];
  @State private ops: LegionOpView[] = [];
  @State private selectedId: string = '';
  @State private selectedOp: LegionOpView | undefined = undefined;
  @State private selectedAskOp: string = '';
  @State private loading: boolean = true;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private askText: string = '';
  @State private activeAsk: string = '';
  @State private deployingId: string = '';
  @State private deployTask: string = '';
  @State private deployError: string = '';
  @State private deploying: boolean = false;

  aboutToAppear(): void { this.reload(); }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹').width(36).height(36).borderRadius(18).backgroundColor(Color.Transparent)
          .fontColor(this.fg()).onClick(() => {
            if (this.selectedOp !== undefined || this.selectedId.length > 0) {
              if (this.selectedOp !== undefined) {
                this.selectedOp = undefined;
                this.selectedAskOp = '';
                this.askText = '';
              } else {
                this.selectedId = '';
                this.activeAsk = '';
                this.askText = '';
              }
            } else if (this.deployingId.length > 0) {
              this.closeDeploy();
            } else {
              this.onBack?.();
            }
          })
        Text(this.headerTitle()).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('Refresh').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .fontColor(this.secondary()).backgroundColor(Color.Transparent).enabled(!this.busy)
          .onClick(() => { this.reload(); })
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(Palette.destructive)
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
      if (this.notice.length > 0) {
        Text(this.notice).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }
      if (this.selectedOp !== undefined) {
        this.opDetail(this.selectedOp)
      } else if (this.selectedId.length > 0) {
        this.squadDetail()
      } else {
        this.home()
      }
    }.width('100%').height('100%').backgroundColor(this.dark() ? Palette.backgroundDark : Palette.background)
  }

  private headerTitle(): string {
    if (this.selectedOp !== undefined) {
      return this.selectedOp.squad.name.trim() || 'Legion';
    }
    if (this.selectedId.length > 0) {
      return this.selected()?.name ?? 'Legion';
    }
    if (this.deployingId.length > 0) {
      return this.squadById(this.deployingId)?.name ?? 'Deploy';
    }
    return 'Legion';
  }

  @Builder
  private home() {
    if (this.loading && this.squads.length === 0 && this.ops.length === 0) {
      Column() { LoadingProgress().width(28).height(28) }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    } else if (this.squads.length === 0 && this.ops.length === 0) {
      if (this.error.length > 0) {
        Column({ space: 6 }) {
          Text('Could not load Legion').fontSize(Tokens.textBody).fontColor(this.fg())
          Button('Retry').height(34).borderRadius(8).onClick(() => { this.reload(); })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      } else {
        Column({ space: 6 }) {
          Text('No squads on this computer').fontSize(Tokens.textBody).fontColor(this.fg())
          Text('Set up a squad in Legion on your computer, then refresh to see its members here.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).textAlign(TextAlign.Center)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(Tokens.spaceLg)
      }
    } else if (this.deployingId.length > 0) {
      this.deployForm()
    } else {
      List() {
        if (this.ops.length > 0) {
          ListItem() {
            Text('In operation').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
              .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
          }
          ForEach(this.ops, (view: LegionOpView) => {
            ListItem() { this.opRow(view) }
          }, (view: LegionOpView) => `op-${view.op.id}`)
        }
        if (this.squads.length > 0) {
          ListItem() {
            Text('Squads').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
              .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd, bottom: 4 })
          }
          ForEach(this.squads, (squad: LegionSquad) => {
            ListItem() {
              Column({ space: 4 }) {
                Row({ space: 8 }) {
                  Text(squad.name).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
                  Text(squad.opId.length > 0 ? (squad.paused ? 'Paused' : 'In operation') : 'Ready')
                    .fontSize(Tokens.textCaption).fontColor(this.secondary())
                }.width('100%')
                Text(`${squad.folder() || squad.cwd || 'Project folder unavailable'} · ${legionMembersLabel(squad.members.length)} · ${squad.formation}`)
                  .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                if (squad.lastTask.length > 0 && squad.opId.length === 0) {
                  Text(`Last: ${squad.lastTask}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                }
              }.alignItems(HorizontalAlign.Start).width('100%')
                .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 12, bottom: 12 })
                .onClick(() => { this.pickSquad(squad); })
            }
          }, (squad: LegionSquad) => squad.id)
        }
      }.width('100%').layoutWeight(1)
    }
  }

  @Builder
  private opRow(view: LegionOpView) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(view.squad.name.trim().length > 0 ? view.squad.name : 'Squad')
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Text(this.opStatus(view)).fontSize(Tokens.textCaption)
          .fontColor(view.needsYou() > 0 ? Palette.primary : this.secondary())
      }.width('100%')
      if (view.op.task.trim().length > 0) {
        Text(view.op.task).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 10, bottom: 10 })
      .onClick(() => { this.selectedOp = view; this.selectedId = ''; this.activeAsk = ''; this.askText = ''; })
  }

  @Builder
  private deployForm() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.squadById(this.deployingId)?.name ?? '').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
        .fontColor(this.fg()).width('100%')
      TextArea({ placeholder: 'What should the squad do?', text: this.deployTask })
        .width('100%').height(110).fontSize(Tokens.textBody)
        .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
        .enabled(!this.deploying)
        .onChange((value: string) => { this.deployTask = value; })
      if (this.deployError.length > 0) {
        Text(this.deployError).fontSize(Tokens.textCaption).fontColor(Palette.destructive).width('100%')
      }
      Row({ space: Tokens.spaceSm }) {
        Button('Cancel').layoutWeight(1).height(40).borderRadius(10).fontSize(Tokens.textBody)
          .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
          .enabled(!this.deploying).onClick(() => { this.closeDeploy(); })
        if (this.deploying) {
          LoadingProgress().width(24).height(24)
        } else {
          Button('Go').layoutWeight(1).height(40).borderRadius(10).fontSize(Tokens.textBody)
            .fontColor(this.fg()).backgroundColor(this.dark() ? Palette.pillDark : Palette.pill)
            .enabled(this.deployTask.trim().length > 0).onClick(() => { this.deploy(); })
        }
      }.width('100%')
      Blank()
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm })
  }

  @Builder
  private squadDetail() {
    List() {
      ListItem() {
        Column({ space: Tokens.spaceSm }) {
          Row({ space: Tokens.spaceSm }) {
            Text(`${this.selected()?.formation ?? 'relay'} formation`).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
            if (this.selected()?.opId.length) {
              Button('Open operation').height(30).borderRadius(8).fontSize(Tokens.textCaption)
                .fontColor(this.fg()).backgroundColor(Color.Transparent)
                .onClick(() => { this.openSquadOp(); })
            } else {
              Button('Deploy').height(30).borderRadius(8).fontSize(Tokens.textCaption)
                .fontColor(this.fg()).backgroundColor(Color.Transparent)
                .enabled(!this.busy).onClick(() => { this.startDeploy(this.selected()?.id ?? ''); })
            }
          }.width('100%')
          if (!this.selected()?.cwd) {
            Text('Project folder unavailable').fontSize(Tokens.textCaption).fontColor(this.secondary())
          } else {
            Text(this.selected()?.cwd ?? '').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
          if (this.selected()?.opId.length) {
            Row({ space: Tokens.spaceSm }) {
              Button(this.selected()?.paused === true ? 'Resume' : 'Pause')
                .height(30).borderRadius(8).fontSize(Tokens.textCaption).enabled(!this.busy)
                .onClick(() => { this.togglePause(); })
            }.width('100%')
          }
        }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      }
      ListItem() {
        Text(`Members · ${this.selected()?.members.length ?? 0}`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
      }
      ForEach(this.selected()?.members ?? [], (member: LegionMember) => {
        ListItem() { this.memberRow(member) }
      }, (member: LegionMember) => member.id.length > 0 ? member.id : member.callsign)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private opDetail(view: LegionOpView) {
    List() {
      ListItem() {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(legionStageLabel(legionSummary(view))).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg())
              .layoutWeight(1)
            if (view.op.active()) {
              Button(view.op.paused ? 'Resume' : 'Pause').height(30).borderRadius(8).fontSize(Tokens.textCaption)
                .fontColor(this.secondary()).backgroundColor(Color.Transparent).enabled(!this.busy)
                .onClick(() => { this.pauseOp(view, !view.op.paused); })
            }
          }.width('100%')
          Text(legionSpend(legionSummary(view))).fontSize(Tokens.textCaption).fontColor(this.secondary())
          if (view.op.task.trim().length > 0) {
            Text(view.op.task.trim()).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
              .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (view.needsYou() > 0) {
            Text(`${view.needsYou()} needs you`).fontSize(Tokens.textCaption).fontColor(Palette.primary)
          }
          Row({ space: Tokens.spaceSm }) {
            if (this.canOpenRef(view.op.lead)) {
              Button('Open commander chat').height(30).borderRadius(8).fontSize(Tokens.textCaption)
                .fontColor(this.secondary()).backgroundColor(Color.Transparent)
                .onClick(() => { this.openRef(view.op.lead); })
            }
          }.width('100%')
          if (view.briefing()) {
            Row({ space: Tokens.spaceSm }) {
              Button(view.awaitsGo() ? 'Go' : 'Confirm').height(34).borderRadius(8).fontSize(Tokens.textCaption)
                .fontColor(Palette.primaryForeground).backgroundColor(Palette.primary)
                .enabled(!this.busy && view.op.active())
                .onClick(() => { this.confirmOp(view); })
            }.width('100%')
          }
        }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      }
      if (view.openAsks().length > 0) {
        ListItem() { this.asksSection(view) }
      }
      if (view.op.rounds.length > 0) {
        ListItem() {
          Column({ space: 6 }) {
            Text('Plan').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
            ForEach(view.op.rounds, (round: LegionRound, index: number) => {
              Column({ space: 2 }) {
                Text(round.title.trim().length > 0 ? `Round ${index + 1} · ${round.title}` : `Round ${index + 1}`)
                  .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.fg())
                ForEach(round.tasks, (task: LegionTask) => {
                  Row({ space: 8 }) {
                    Text(legionCallsign(task.callsign)).fontSize(Tokens.textCaption).fontColor(this.fg())
                    Text(task.area.length > 0 ? `${task.area} · ${task.what}` : task.what)
                      .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1).maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }.width('100%')
                }, (task: LegionTask) => `${task.callsign}-${task.what}-${task.area}`)
              }.alignItems(HorizontalAlign.Start).width('100%').padding({ top: 2, bottom: 2 })
            }, (round: LegionRound, index: number) => `${index}-${round.title}`)
          }.alignItems(HorizontalAlign.Start).width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
        }
      }
      if (view.op.regions.length > 0) {
        ListItem() {
          Column({ space: 4 }) {
            Text('Board').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
            LegionHexBoard({ regions: view.op.regions, members: view.op.members, dark: this.dark() })
            ForEach(view.op.regions, (region: LegionRegion) => {
              Row({ space: 8 }) {
                Text(region.dir.length > 0 ? region.dir : '/').fontSize(Tokens.textCaption).fontColor(this.fg()).layoutWeight(1)
                Text(region.state).fontSize(Tokens.textCaption).fontColor(this.secondary())
                Text(`${Math.round(region.progress * 100)}%`).fontSize(Tokens.textCaption).fontColor(this.secondary())
              }.width('100%')
            }, (region: LegionRegion) => `${region.dir}-${region.state}`)
          }.alignItems(HorizontalAlign.Start).width('100%')
            .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
        }
      }
      ListItem() {
        Text(`Members · ${view.op.members.length}`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: 4 })
      }
      ForEach(view.op.members, (member: LegionMember) => {
        ListItem() { this.memberRow(member, view.progressOf(member.callsign), view) }
      }, (member: LegionMember) => `op-member-${member.callsign}`)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private memberRow(member: LegionMember, progress: number = -1, view?: LegionOpView) {
    Column({ space: 3 }) {
      Row({ space: 8 }) {
        Text(legionCallsign(member.callsign)).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).layoutWeight(1)
        Text(legionRoleLabel(member.role)).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(legionStateLabel(member.state)).fontSize(Tokens.textCaption)
          .fontColor(member.needsUser() ? Palette.primary : this.secondary())
      }.width('100%')
      Text(this.memberMeta(member)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      if (view !== undefined && this.canOpenRef(member.ref)) {
        Row() {
          Button('Open conversation').height(28).borderRadius(8).fontSize(Tokens.textCaption)
            .fontColor(this.secondary()).backgroundColor(Color.Transparent)
            .onClick(() => { this.openRef(member.ref); })
        }.width('100%')
      }
      if (progress >= 0) {
        Progress({ value: Math.round(progress * 100), total: 100, type: ProgressType.Linear })
          .width('100%').height(3).color(this.fg())
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: 9, bottom: 9 })
  }

  @Builder
  private asksSection(view: LegionOpView) {
    Column({ space: Tokens.spaceSm }) {
      Text('Needs you').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.fg())
      ForEach(view.openAsks(), (ask: LegionAsk) => {
        this.askCard(view, ask)
      }, (ask: LegionAsk) => `open-${ask.id}`)
    }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private askCard(view: LegionOpView, ask: LegionAsk) {
    Column({ space: 6 }) {
      Text(legionAsker(view, ask)).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
      Text(ask.text.length > 0 ? ask.text : 'Needs you')
        .fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
      ForEach(ask.options, (option: string, index: number) => {
        Button(legionOptionLabel(ask, option)).height(34).borderRadius(8).fontSize(Tokens.textCaption).enabled(!this.busy)
          .onClick(() => { this.sendAnswer(view, ask, option); })
      }, (option: string, index: number) => `${ask.id}-${index}`)
      if (ask.options.length === 0 || this.activeAsk === ask.id) {
        TextInput({ placeholder: 'Answer in your own words', text: this.askText })
          .width('100%').onChange((value: string) => { this.askText = value; })
        Button('Send answer').height(34).borderRadius(8).fontSize(Tokens.textCaption)
          .enabled(!this.busy && this.askText.trim().length > 0)
          .onClick(() => { this.sendAnswer(view, ask, this.askText.trim()); })
      }
      if (ask.inWords()) {
        if (ask.options.length > 0 && this.activeAsk !== ask.id) {
          Button('Answer in your own words').height(32).borderRadius(8).fontSize(Tokens.textCaption)
            .backgroundColor(Color.Transparent).fontColor(this.secondary())
            .enabled(!this.busy)
            .onClick(() => { this.activeAsk = ask.id; this.askText = ''; })
        }
        Button('Already answered in the chat').height(30).borderRadius(8).fontSize(Tokens.textCaption)
          .backgroundColor(Color.Transparent).fontColor(this.secondary())
          .enabled(!this.busy)
          .onClick(() => { this.closeAsk(view, ask); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
      .borderRadius(10).backgroundColor(this.dark() ? '#26262c' : '#f3f3f5')
  }

  private opStatus(view: LegionOpView): string {
    if (view.op.paused) {
      return 'Paused';
    }
    if (view.op.briefing()) {
      return 'Briefing';
    }
    if (view.needsYou() > 0) {
      return `${view.needsYou()} needs you`;
    }
    return `${view.working()} working`;
  }

  private memberMeta(member: LegionMember): string {
    const parts: string[] = [legionRoleLabel(member.role)];
    const meta = legionMemberMeta(member);
    if (meta.length > 0) {
      parts.push(meta);
    }
    if (member.cost > 0) {
      parts.push(legionMoney(member.cost));
    }
    return parts.filter((part: string) => part.length > 0).join(' · ');
  }

  private selected(): LegionSquad | undefined {
    return this.squadById(this.selectedId);
  }

  private squadById(id: string): LegionSquad | undefined {
    return this.squads.find((squad: LegionSquad) => squad.id === id);
  }

  private pickSquad(squad: LegionSquad): void {
    if (squad.opId.length > 0) {
      this.openSquadOp(squad);
    } else {
      this.selectedId = squad.id;
    }
  }

  private openSquadOp(squad?: LegionSquad): void {
    const target = squad ?? this.selected();
    if (target === undefined || target.opId.length === 0) {
      return;
    }
    const existing = this.ops.find((view: LegionOpView) => view.op.id === target.opId);
    if (existing !== undefined) {
      this.selectedOp = existing;
      this.selectedId = '';
      return;
    }
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.busy = true;
    client.opById(target.opId).then((view: LegionOpView | undefined) => {
      this.busy = false;
      if (view !== undefined) {
        this.selectedOp = view;
        this.selectedId = '';
      }
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private startDeploy(squadId: string): void {
    this.deployingId = squadId;
    this.deployTask = '';
    this.deployError = '';
    this.notice = '';
  }

  private closeDeploy(): void {
    this.deployingId = '';
    this.deployTask = '';
    this.deployError = '';
  }

  private deploy(): void {
    const client = this.client;
    const squadId = this.deployingId;
    if (client === undefined || squadId.length === 0 || this.deploying) {
      return;
    }
    const task = this.deployTask.trim();
    if (task.length === 0) {
      return;
    }
    this.deploying = true;
    this.deployError = '';
    client.deploy(squadId, task).then((result: LegionDeployResult) => {
      this.deploying = false;
      this.closeDeploy();
      if (result.opId.length > 0) {
        this.selectedOp = undefined;
        this.selectedId = '';
      }
      if (result.lead.length > 0) {
        this.notice = `Deployed · ${result.lead}`;
      }
      this.reload();
    }).catch((error: Error) => {
      this.deploying = false;
      this.deployError = error.message;
    });
  }

  private reload(): void {
    const client = this.client;
    if (client === undefined) {
      this.loading = false;
      this.error = 'Legion is not connected to a computer.';
      return;
    }
    this.error = '';
    Promise.all([client.squads(), client.active()]).then((values: [LegionSquad[], LegionOpView[]]) => {
      this.squads = values[0];
      this.ops = values[1];
      this.loading = false;
      if (this.selectedOp !== undefined) {
        const fresh = this.ops.find((view: LegionOpView) => view.op.id === this.selectedOp?.op.id);
        if (fresh !== undefined) {
          this.selectedOp = fresh;
        }
      }
    }).catch((error: Error) => {
      this.loading = false;
      this.error = error.message;
    });
  }

  private sendAnswer(view: LegionOpView, ask: LegionAsk, answer: string): void {
    const client = this.client;
    if (client === undefined || !view.op.id) {
      return;
    }
    this.busy = true;
    client.answer(view.op.id, ask.id, answer).then((updated: LegionOpView | undefined) => {
      this.busy = false;
      this.activeAsk = '';
      this.askText = '';
      if (updated !== undefined) {
        this.selectedOp = updated;
      }
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private closeAsk(view: LegionOpView, ask: LegionAsk): void {
    const client = this.client;
    if (client === undefined || !view.op.id) {
      return;
    }
    this.busy = true;
    client.closeAsk(view.op.id, ask.id).then((updated: LegionOpView | undefined) => {
      this.busy = false;
      if (updated !== undefined) {
        this.selectedOp = updated;
      }
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private pauseOp(view: LegionOpView, paused: boolean): void {
    const client = this.client;
    if (client === undefined || !view.op.id) {
      return;
    }
    this.busy = true;
    client.pause(view.op.id, paused).then((updated: LegionOpView | undefined) => {
      this.busy = false;
      if (updated !== undefined) {
        this.selectedOp = updated;
      }
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private confirmOp(view: LegionOpView): void {
    const client = this.client;
    if (client === undefined || !view.op.id) {
      return;
    }
    this.busy = true;
    client.confirm(view.op.id).then((updated: LegionOpView | undefined) => {
      this.busy = false;
      if (updated !== undefined) {
        this.selectedOp = updated;
      }
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  private togglePause(): void {
    const client = this.client;
    const squad = this.selected();
    if (client === undefined || squad === undefined || !squad.opId) {
      return;
    }
    this.busy = true;
    client.pause(squad.opId, !squad.paused).then(() => {
      this.busy = false;
      this.reload();
    }).catch((error: Error) => {
      this.busy = false;
      this.error = error.message;
    });
  }

  /** Whether the shell's `onOpenThread` can open this ref: it takes an Alma
   * thread id, so a herdr pane or a remote computer is not opened from here. */
  private canOpenRef(ref: string): boolean {
    const open: LeadOpen | undefined = legionOpenOf(ref);
    return open !== undefined && open.threadId.length > 0 && open.computerId.length === 0 &&
      this.onOpenThread !== undefined;
  }

  /** Opens a local Alma thread through the shell. */
  private openRef(ref: string): void {
    const open: LeadOpen | undefined = legionOpenOf(ref);
    if (open === undefined || open.threadId.length === 0 || open.computerId.length > 0) {
      return;
    }
    this.onOpenThread?.(open.threadId);
  }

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

  private fg(): string { return this.dark() ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark() ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}
@Component
export struct LegionHexBoard {
  @Prop @Watch('onBoardChanged') regions: LegionRegion[] = [];
  @Prop @Watch('onBoardChanged') members: LegionMember[] = [];
  dark: boolean = false;

  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;

  build() {
    Canvas(this.context)
      .width('100%')
      .height(172)
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
  }

  private onBoardChanged(): void {
    if (this.ready) { this.draw(); }
  }

  private draw(): void {
    const context = this.context;
    const regions = this.regions;
    const cells = regions.flatMap((region: LegionRegion) => region.cells);
    const width = context.width;
    const height = context.height;
    context.clearRect(0, 0, width, height);
    if (cells.length === 0 || width <= 0 || height <= 0) { return; }

    let minX = Number.MAX_VALUE;
    let maxX = -Number.MAX_VALUE;
    let minY = Number.MAX_VALUE;
    let maxY = -Number.MAX_VALUE;
    cells.forEach((cell) => {
      const x = Math.sqrt(3) * (cell.q + cell.r / 2);
      const y = 1.5 * cell.r;
      minX = Math.min(minX, x - Math.sqrt(3) / 2);
      maxX = Math.max(maxX, x + Math.sqrt(3) / 2);
      minY = Math.min(minY, y - 1);
      maxY = Math.max(maxY, y + 1);
    });
    const spanX = Math.max(maxX - minX, 1);
    const spanY = Math.max(maxY - minY, 1);
    const unit = Math.min(width / spanX, height / spanY, 26);
    const ox = (width - spanX * unit) / 2 - minX * unit;
    const oy = (height - spanY * unit) / 2 - minY * unit;
    const ink = this.dark ? Palette.foregroundDark : Palette.foreground;
    const accent = this.dark ? Palette.primaryDark : Palette.primary;

    for (const region of regions) {
      const ownerIndex = this.members.findIndex((member: LegionMember) => member.callsign === region.owner);
      const shadeSteps: number[] = [0.62, 0.36, 0.5, 0.24, 0.44, 0.3];
      const alpha = ownerIndex < 0 ? 0.3 : shadeSteps[ownerIndex % shadeSteps.length];
      const owner = this.rgba(ink, alpha);
      const filled = region.state === 'taken' ? region.cells.length : Math.round(region.progress * region.cells.length);
      for (let index = 0; index < region.cells.length; index++) {
        const cell = region.cells[index];
        const centerX = Math.sqrt(3) * (cell.q + cell.r / 2) * unit + ox;
        const centerY = 1.5 * cell.r * unit + oy;
        const radius = unit * 0.9;
        this.hex(centerX, centerY, radius);
        if (!region.scouted) {
          context.fillStyle = this.rgba(ink, 0.05);
          context.fill();
          this.hatch(centerX, centerY, radius, ink);
        } else if (region.state === 'taken') {
          context.fillStyle = owner;
          context.fill();
        } else if (region.state === 'active' || region.state === 'conflict') {
          context.fillStyle = this.rgba(ink, index < filled ? alpha * 0.55 : alpha * 0.18);
          context.fill();
          this.hex(centerX, centerY, radius);
          context.strokeStyle = region.state === 'conflict' ? accent : this.rgba(ink, 0.6);
          context.lineWidth = region.state === 'conflict' ? 1.3 : 1.2;
          context.setLineDash(region.state === 'active' ? [2.5, 2] : []);
          context.stroke();
          context.setLineDash([]);
        } else {
          if (index < filled) {
            context.fillStyle = owner;
            context.fill();
          } else {
            context.fillStyle = this.rgba(ink, 0.05);
            context.fill();
          }
          this.hex(centerX, centerY, radius);
          context.strokeStyle = this.rgba(ink, 0.22);
          context.lineWidth = 0.8;
          context.stroke();
        }
      }
    }
  }

  private hex(centerX: number, centerY: number, radius: number): void {
    this.context.beginPath();
    for (let index = 0; index < 6; index++) {
      const angle = (index * 60 - 30) * Math.PI / 180;
      const x = centerX + radius * Math.cos(angle);
      const y = centerY + radius * Math.sin(angle);
      if (index === 0) { this.context.moveTo(x, y); }
      else { this.context.lineTo(x, y); }
    }
    this.context.closePath();
  }

  private hatch(centerX: number, centerY: number, radius: number, ink: string): void {
    const context = this.context;
    this.hex(centerX, centerY, radius);
    context.save();
    context.clip();
    context.strokeStyle = this.rgba(ink, 0.22);
    context.lineWidth = 0.5;
    for (let offset = -radius * 2; offset < radius * 2; offset += 3.5) {
      context.beginPath();
      context.moveTo(centerX - radius + offset, centerY + radius);
      context.lineTo(centerX + radius + offset, centerY - radius);
      context.stroke();
    }
    context.restore();
  }

  private rgba(color: string, alpha: number): string {
    const hex = color.startsWith('#') ? color.substring(1) : color;
    if (hex.length !== 6) { return `rgba(128,128,128,${alpha})`; }
    const red = parseInt(hex.substring(0, 2), 16);
    const green = parseInt(hex.substring(2, 4), 16);
    const blue = parseInt(hex.substring(4, 6), 16);
    return `rgba(${red},${green},${blue},${alpha})`;
  }
}
