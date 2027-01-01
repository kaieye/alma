import {
  LegionAsk,
  LegionMember,
  LegionRound,
  LegionTask,
  LegionSummary,
  LegionStage,
  LegionView as LegionOpView,
  legionAsker,
  legionCallsign,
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
import { LegionBoardMap } from './LegionView';
import { RemotePushRoute } from '../../platform/DeepLink';

/** The operation strip and its battle sheet in an ordinary Alma chat. */
@Component
export struct LegionChatBar {
  @Prop @Watch('clientChanged') client: LegionClient | undefined = undefined;
  @Prop @Watch('referenceChanged') reference: string = '';
  @Prop @Watch('openRequestChanged') openRequest: RemotePushRoute | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  onOpenRef: ((open: LeadOpen) => void) | undefined = undefined;
  onOpenRequestConsumed: ((token: string) => void) | undefined = undefined;

  @State private view: LegionOpView | undefined = undefined;
  @State private shown: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private activeAsk: string = '';
  @State private selectedAskId: string = '';
  @State private answerText: string = '';
  private pollTimer: number = -1;
  private request: number = 0;
  private consumedRequestToken: string = '';

  aboutToAppear(): void { this.startPolling(); }

  aboutToDisappear(): void { this.stopPolling(); }

  build() {
    Column() {
      if (this.view !== undefined && this.view.active()) {
        this.strip(this.view as LegionOpView)
      }
    }
    .width('100%')
    .bindSheet(this.shown, this.sheet(), {
      detents: [SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.shown = false; }
    })
  }

  private referenceChanged(): void { this.startPolling(); }

  private clientChanged(): void { this.startPolling(); }

  private startPolling(): void {
    this.stopPolling();
    this.view = undefined;
    this.shown = false;
    this.busy = false;
    this.activeAsk = '';
    this.selectedAskId = '';
    this.answerText = '';
    this.error = '';
    if (this.client === undefined || this.reference.length === 0) {
      return;
    }
    const ref = this.reference;
    this.load(ref);
    this.pollTimer = setInterval(() => { this.load(ref); }, 8000);
  }

  private stopPolling(): void {
    this.request += 1;
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private load(ref: string): void {
    const client = this.client;
    if (client === undefined || ref.length === 0 || this.reference !== ref) {
      return;
    }
    const request = ++this.request;
    client.op(ref).then((view: LegionOpView | undefined) => {
      if (request !== this.request || this.reference !== ref) {
        return;
      }
      this.error = '';
      this.view = view !== undefined && view.active() ? view : undefined;
      if (this.view === undefined) {
        this.shown = false;
      }
      this.openRequestedAsk(this.view);
    }).catch((error: Error) => {
      if (request === this.request && this.reference === ref) {
        this.error = error.message;
        this.openRequestedAsk(undefined);
      }
    });
  }

  private openRequestChanged(): void {
    if (this.openRequestedAsk(this.view)) return;
    if (this.openRequest !== undefined) this.load(this.reference);
  }

  /** Mirrors the mobile chat Legion bar: wait for this lead's operation,
   *  then open its sheet while keeping the notification ask identifiable. */
  private openRequestedAsk(view: LegionOpView | undefined): boolean {
    const request = this.openRequest;
    if (request === undefined || request.kind !== 'legion' || request.legionOp.trim().length === 0 ||
      request.legionAsk.trim().length === 0 || request.token === this.consumedRequestToken) return false;
    if (Date.now() - request.receivedAt >= 60000) {
      this.consumeOpenRequest(request);
      return true;
    }
    if (view === undefined || view.op.id !== request.legionOp || !view.active()) return false;
    this.selectedAskId = request.legionAsk;
    this.activeAsk = '';
    this.answerText = '';
    this.shown = true;
    this.consumeOpenRequest(request);
    return true;
  }

  private consumeOpenRequest(request: RemotePushRoute): void {
    this.consumedRequestToken = request.token;
    this.onOpenRequestConsumed?.(request.token);
  }

  @Builder
  private strip(view: LegionOpView) {
    this.stripSummary(view, legionSummary(view))
  }

  @Builder
  private stripSummary(view: LegionOpView, summary: LegionSummary) {
    Row({ space: Tokens.spaceSm }) {
      Text('⬡').fontSize(Tokens.textBody).fontColor(this.secondary())
      Text(summary.name).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
        .fontColor(this.fg()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.stage(summary)).fontSize(Tokens.textCaption)
        .fontWeight(summary.stage === LegionStage.ToConfirm ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(summary.stage === LegionStage.ToConfirm ? this.fg() : this.secondary())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Blank()
      if (summary.needsYou > 0) {
        Text(`${summary.needsYou}`).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.primaryDark : Palette.primary)
          .accessibilityText(`${summary.needsYou} ${this.label('needs you', '需要你')}`)
      }
      if (summary.working > 0) {
        Text(`${summary.working}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
          .accessibilityText(`${summary.working} ${this.label('working', '工作中')}`)
      }
      Text(legionSpend(summary)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      Text('⌃').fontSize(Tokens.textCaption).fontColor(this.secondary())
    }
    .width('100%').height(40)
    .padding({ left: 13, right: 14 })
    .borderRadius(20)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .border({ width: 0.8, color: this.dark ? Palette.borderDark : Palette.border })
    .accessibilityText(`${summary.name}, ${this.stage(summary)}, ${legionSpend(summary)}`)
    .onClick(() => { this.shown = true; })
  }

  @Builder
  private sheet() {
    if (this.view === undefined) {
      Column() {
        Text(this.label('Loading Legion…', '正在加载 Legion…'))
          .fontSize(Tokens.textBody).fontColor(this.secondary())
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else {
      this.details(this.view as LegionOpView)
    }
  }

  @Builder
  private details(view: LegionOpView) {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 3 }) {
            Text(view.squad.name.trim().length > 0 ? view.squad.name : this.label('Squad', '小队'))
              .fontSize(Tokens.textHeadline).fontWeight(FontWeight.Medium).fontColor(this.fg())
            Text(`${this.stage(legionSummary(view))} · ${legionSpend(legionSummary(view))}`)
              .fontSize(Tokens.textCaption).fontColor(this.secondary())
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (view.op.active()) {
            Button(view.op.paused ? this.label('Resume', '继续') : this.label('Pause', '暂停'))
              .height(32).borderRadius(16).fontSize(Tokens.textCaption)
              .fontColor(this.fg()).backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
              .enabled(!this.busy).onClick(() => { this.togglePause(view); })
          }
        }.width('100%')
        if (view.op.task.trim().length > 0) {
          Text(view.op.task.trim()).fontSize(Tokens.textBody).fontColor(this.fg())
            .width('100%').maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(Palette.destructive).width('100%')
        }
        if (view.openAsks().length > 0) {
          Column({ space: Tokens.spaceSm }) {
            Text(this.label('Needs you', '需要你')).fontSize(Tokens.textCaption)
              .fontWeight(FontWeight.Medium).fontColor(this.fg())
            ForEach(view.openAsks(), (ask: LegionAsk) => { this.askCard(view, ask); },
              (ask: LegionAsk) => `legion-chat-ask-${ask.id}`)
          }.alignItems(HorizontalAlign.Start).width('100%')
        }
        if (view.op.regions.length > 0) {
          Column({ space: Tokens.spaceXs }) {
            Text(this.label('Board', '地图')).fontSize(Tokens.textCaption)
              .fontWeight(FontWeight.Medium).fontColor(this.secondary())
            LegionBoardMap({ regions: view.op.regions, members: view.op.members, dark: this.dark })
          }.alignItems(HorizontalAlign.Start).width('100%')
        }
        if (view.briefing()) {
          this.briefing(view)
        }
        Column({ space: Tokens.spaceXs }) {
          Text(`${this.label('Members', '成员')} · ${view.op.members.length}`)
            .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
          ForEach(view.op.members, (member: LegionMember) => { this.memberRow(view, member); },
            (member: LegionMember) => `legion-chat-member-${member.callsign}`)
        }.alignItems(HorizontalAlign.Start).width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd, bottom: Tokens.spaceLg })
    }
    .width('100%').height('100%')
    .scrollBar(BarState.Auto)
  }

  @Builder
  private askCard(view: LegionOpView, ask: LegionAsk) {
    Column({ space: Tokens.spaceSm }) {
      Text(this.asker(view, ask)).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
      Text(ask.text.length > 0 ? ask.text : this.label('Needs you', '需要你'))
        .fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
      if (ask.options.length > 0) {
        ForEach(ask.options, (option: string, index: number) => {
          Button(this.option(ask, option)).height(34).borderRadius(17).fontSize(Tokens.textCaption)
            .fontColor(this.fg()).backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
            .enabled(!this.busy).onClick(() => { this.answer(view, ask, option); })
        }, (option: string, index: number) => `${ask.id}-${index}`)
      } else if (!ask.inWords()) {
        if (this.canOpenAskedMember(view, ask)) {
          Button(this.label('Open conversation', '打开对话')).height(32).borderRadius(16)
            .fontSize(Tokens.textCaption).backgroundColor(Color.Transparent).fontColor(this.secondary())
            .onClick(() => { this.openAskedMember(view, ask); })
        }
      }
      if (ask.inWords()) {
        if (ask.options.length === 0 || this.activeAsk === ask.id) {
          Row({ space: Tokens.spaceXs }) {
            TextInput({ placeholder: this.label('Answer in your own words', '用自己的话回答'), text: this.answerText })
              .layoutWeight(1).fontSize(Tokens.textBody).fontColor(this.fg())
              .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
              .onChange((value: string) => { this.answerText = value; })
            Button(this.label('Send', '发送')).height(36).borderRadius(18).fontSize(Tokens.textCaption)
              .enabled(!this.busy && this.answerText.trim().length > 0)
              .onClick(() => { this.answer(view, ask, this.answerText.trim()); })
          }.width('100%')
        } else {
          Button(this.label('Other…', '其他…')).height(32).borderRadius(16).fontSize(Tokens.textCaption)
            .backgroundColor(Color.Transparent).fontColor(this.secondary())
            .enabled(!this.busy).onClick(() => { this.activeAsk = ask.id; this.answerText = ''; })
        }
        Button(this.label('Already answered in the chat', '已在聊天中回答'))
          .height(30).borderRadius(15).fontSize(Tokens.textCaption)
          .backgroundColor(Color.Transparent).fontColor(this.secondary())
          .enabled(!this.busy).onClick(() => { this.closeAsk(view, ask); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
      .borderRadius(Tokens.radiusCard)
      .backgroundColor(this.dark ? Palette.cardDark : '#f3f3f5')
      .border({
        width: this.selectedAskId === ask.id ? 1.5 : 0.8,
        color: this.selectedAskId === ask.id ? (this.dark ? Palette.primaryDark : Palette.primary) :
          (this.dark ? Palette.borderDark : Palette.border)
      })
  }

  private canOpenAskedMember(view: LegionOpView, ask: LegionAsk): boolean {
    const member = view.op.members.find((item: LegionMember) => item.callsign === ask.from);
    return member !== undefined && legionOpenOf(member.ref) !== undefined;
  }

  private openAskedMember(view: LegionOpView, ask: LegionAsk): void {
    const member = view.op.members.find((item: LegionMember) => item.callsign === ask.from);
    if (member !== undefined) this.openMember(member);
  }

  @Builder
  private briefing(view: LegionOpView) {
    Column({ space: Tokens.spaceSm }) {
      Text(this.label('Plan', '计划')).fontSize(Tokens.textCaption)
        .fontWeight(FontWeight.Medium).fontColor(this.secondary())
      if (view.op.rounds.length === 0) {
        Text(this.label('Scouting…', '正在侦察…')).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }
      ForEach(view.op.rounds, (round: LegionRound, index: number) => {
        Column({ space: Tokens.spaceXs }) {
          Text(this.zh
            ? `第 ${index + 1} 轮${round.title.trim().length > 0 ? ` · ${round.title}` : ''}`
            : (round.title.trim().length > 0 ? `Round ${index + 1} · ${round.title}` : `Round ${index + 1}`))
            .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.fg())
          ForEach(round.tasks, (task: LegionTask) => {
            Row({ space: Tokens.spaceSm }) {
              Text(legionCallsign(task.callsign)).fontSize(Tokens.textCaption).fontColor(this.fg())
              Text(task.area.length > 0 ? `${task.area} · ${task.what}` : task.what)
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
          }, (task: LegionTask) => `${task.callsign}-${task.what}-${task.area}`)
        }.alignItems(HorizontalAlign.Start).width('100%')
      }, (round: LegionRound, index: number) => `${index}-${round.title}`)
      if (view.op.rounds.length > 0) {
        Button(this.label('Confirm', '确认'))
          .width('100%').height(42).borderRadius(21).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy).onClick(() => { this.confirm(view); })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
  }

  @Builder
  private memberRow(view: LegionOpView, member: LegionMember) {
    Column({ space: Tokens.spaceXs }) {
      Row({ space: Tokens.spaceSm }) {
        Text(legionCallsign(member.callsign)).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
          .fontColor(this.fg()).layoutWeight(1)
        Text(this.role(member.role)).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Text(this.state(member.state)).fontSize(Tokens.textCaption)
          .fontColor(member.needsUser() ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary())
      }.width('100%')
      Row({ space: Tokens.spaceSm }) {
        Text(this.memberMeta(member)).fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
        Text(legionMoney(member.cost)).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.width('100%')
      Progress({ value: Math.round(view.progressOf(member.callsign) * 100), total: 100, type: ProgressType.Linear })
        .width('100%').height(3).color(this.fg())
    }.alignItems(HorizontalAlign.Start).width('100%')
      .padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      .opacity(member.state === 'withdrawn' || member.state === 'missing' || member.state === 'stopped' ? 0.55 : 1)
      .onClick(() => { this.openMember(member); })
  }

  private asker(view: LegionOpView, ask: LegionAsk): string {
    const value = legionAsker(view, ask);
    return this.zh && value === 'Commander' ? '指挥官' : value;
  }

  private option(ask: LegionAsk, option: string): string {
    if (!this.zh) {
      return legionOptionLabel(ask, option);
    }
    switch (option) {
      case 'raise': return '增加预算';
      case 'end': return '结束';
      case 'once_more': return '再试一次';
      case 'withdraw': return '退出';
      default: return legionOptionLabel(ask, option);
    }
  }

  private role(role: string): string {
    if (!this.zh) {
      return legionRoleLabel(role);
    }
    switch (role) {
      case 'cmd': return '指挥官';
      case 'rev': return '审查员';
      case 'sco': return '侦察员';
      case 'eng': return '工程师';
      default: return role;
    }
  }

  private state(state: string): string {
    if (!this.zh) {
      return legionStateLabel(state);
    }
    switch (state) {
      case 'needs_you': return '需要你';
      case 'starting': return '启动中';
      case 'working': return '工作中';
      case 'pending': return '等待中';
      case 'withdrawn': return '已退出';
      case 'missing': return '已离开';
      case 'stopped': return '已停止';
      case 'done': return '已完成';
      case 'idle': return '空闲';
      default: return state;
    }
  }

  private memberMeta(member: LegionMember): string {
    const parts: string[] = [legionMemberMeta(member)];
    if (member.area.length > 0) {
      parts.push(member.area);
    }
    return parts.filter((part: string) => part.length > 0).join(' · ');
  }

  private stage(summary: LegionSummary): string {
    if (!this.zh) {
      return legionStageLabel(summary);
    }
    switch (summary.stage) {
      case LegionStage.Paused: return '已暂停';
      case LegionStage.ToConfirm: return '待确认';
      case LegionStage.Briefing: return '简报';
      default: return `第 ${summary.round} 轮`;
    }
  }

  private label(english: string, chinese: string): string { return this.zh ? chinese : english; }

  private fg(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }

  private openMember(member: LegionMember): void {
    const open = legionOpenOf(member.ref);
    if (open !== undefined) {
      this.shown = false;
      this.onOpenRef?.(open);
    }
  }

  private answer(view: LegionOpView, ask: LegionAsk, answer: string): void {
    const client = this.client;
    if (client === undefined || answer.trim().length === 0 || this.busy) {
      return;
    }
    this.perform(client.answer(view.op.id, ask.id, answer), true);
  }

  private closeAsk(view: LegionOpView, ask: LegionAsk): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    this.perform(client.closeAsk(view.op.id, ask.id), true);
  }

  private togglePause(view: LegionOpView): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    this.perform(client.pause(view.op.id, !view.op.paused));
  }

  private confirm(view: LegionOpView): void {
    const client = this.client;
    if (client === undefined || this.busy || view.op.rounds.length === 0) {
      return;
    }
    this.perform(client.confirm(view.op.id));
  }

  private perform(action: Promise<LegionOpView | undefined>, clearAsk: boolean = false): void {
    const ref = this.reference;
    this.busy = true;
    this.error = '';
    action.then((view: LegionOpView | undefined) => {
      if (this.reference !== ref) {
        return;
      }
      this.busy = false;
      if (clearAsk) {
        this.activeAsk = '';
        this.answerText = '';
      }
      if (view !== undefined && view.active()) {
        this.view = view;
      } else {
        this.load(ref);
      }
    }).catch((error: Error) => {
      if (this.reference === ref) {
        this.busy = false;
        this.error = error.message;
      }
    });
  }
}
