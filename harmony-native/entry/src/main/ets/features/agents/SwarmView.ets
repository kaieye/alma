import { SwarmChannel, SwarmMember, SwarmPlan, SwarmPost, SwarmSnapshot, SwarmThread, SwarmTreeRow } from '../../core/herdr/SwarmModels';
import { Palette, Tokens } from '../../design/Tokens';
import { SwarmGraph } from './SwarmGraph';

/** Compact entry point for the live swarm attached to this pane. */
@Component
export struct SwarmStrip {
  snapshot: SwarmSnapshot = new SwarmSnapshot();
  dark: boolean = false;
  zh: boolean = false;
  onActivate: (() => void) | undefined = undefined;

  build() {
    Row({ space: Tokens.spaceXs }) {
      Text(this.snapshot.needsYou() ? '●' : '◌').fontSize(10)
        .fontColor(this.snapshot.needsYou() ? (this.dark ? '#f6a35c' : '#d9822b') : this.secondary())
      Text(this.snapshot.title()).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
        .fontColor(this.ink()).maxLines(1).layoutWeight(1)
      if (this.snapshot.needsYou()) {
        Text(this.zh ? '需要你' : 'Needs you').fontSize(Tokens.textCaption)
          .fontColor(this.dark ? '#f6a35c' : '#d9822b').maxLines(1)
      } else {
        Text(`${this.snapshot.doneCount()}/${this.snapshot.workers().length}`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }
      Text('›').fontSize(Tokens.textBody).fontColor(this.secondary())
    }
    .height(38).padding({ left: 12, right: 12 }).borderRadius(19)
    .backgroundColor(this.dark ? Palette.cardDark : Palette.card)
    .onClick(() => { this.onActivate?.(); })
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
}

/** Overview, board, member controls and directed post graph for one swarm. */
@Component
export struct SwarmPanel {
  @Prop snapshot: SwarmSnapshot = new SwarmSnapshot();
  @Prop arrived: Map<number, number> = new Map<number, number>();
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  post: ((text: string, channel: string) => Promise<void>) | undefined = undefined;
  kill: ((name: string) => Promise<void>) | undefined = undefined;
  end: (() => Promise<void>) | undefined = undefined;
  onDismiss: (() => void) | undefined = undefined;
  onOpenPane: ((paneID: string) => void) | undefined = undefined;

  @State private tab: string = 'overview';
  @State private channel: string = '';
  @State private draft: string = '';
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private endArmed: boolean = false;

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button(this.label('Close', '关闭')).height(40).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .onClick(() => { this.onDismiss?.(); })
        Column({ space: 1 }) {
          Text(this.snapshot.title()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(this.snapshot.needsYou() ? this.label('Needs you', '需要你') : this.countSummary())
            .fontSize(Tokens.textCaption).fontColor(this.snapshot.needsYou() ? this.alert() : this.secondary()).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.endArmed ? this.label('End?', '结束？') : this.label('End', '结束'))
          .fontSize(Tokens.textCaption).height(34).fontColor(this.alert()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.confirmEnd(); })
      }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      Row({ space: 5 }) {
        this.nav('overview', this.label('Overview', '概览'))
        this.nav('board', this.label('Board', '看板'))
        this.nav('members', this.label('Members', '成员'))
        this.nav('graph', this.label('Graph', '关系'))
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.alert()).width('100%')
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceXs })
      }
      if (this.tab === 'overview') this.overview()
      else if (this.tab === 'board') this.board()
      else if (this.tab === 'members') this.memberList()
      else this.graph()
    }
    .width('100%').height('100%').backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private nav(id: string, title: string) {
    Button(title).layoutWeight(1).height(34).fontSize(Tokens.textCaption)
      .fontColor(this.tab === id ? this.ink() : this.secondary())
      .backgroundColor(this.tab === id ? (this.dark ? Palette.pillDark : Palette.pill) : Color.Transparent)
      .onClick(() => { this.tab = id; })
  }

  @Builder
  private overview() {
    Scroll() {
      Column({ space: Tokens.spaceMd }) {
        if (this.snapshot.plan !== undefined) this.plan(this.snapshot.plan)
        else {
          Text(this.label('No plan yet', '尚无计划')).fontSize(Tokens.textBody).fontColor(this.secondary()).width('100%')
        }
        Row({ space: Tokens.spaceSm }) {
          this.stat(`${this.count('working')}`, this.label('Working', '执行中'))
          this.stat(`${this.count('waiting')}`, this.label('Waiting', '等待中'))
          this.stat(`${this.snapshot.doneCount()}`, this.label('Done', '完成'))
        }.width('100%')
        Text(`${this.snapshot.info.stalls} ${this.label('stalls', '次停滞')}`)
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }.width('100%').padding(Tokens.spaceLg)
    }.layoutWeight(1).scrollBar(BarState.Off)
  }

  @Builder
  private plan(plan: SwarmPlan) {
    Column({ space: Tokens.spaceSm }) {
      Text(plan.goalTitle.length > 0 ? plan.goalTitle : this.label('Progress', '进度'))
        .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
      if (plan.goalLine.length > 0) Text(plan.goalLine).fontSize(Tokens.textBody).fontColor(this.secondary()).width('100%')
      Text(`${this.snapshot.doneCount()} ${this.label('of', '共')} ${this.snapshot.workers().length} ${this.label('workers done', '个 Worker 已完成')}`)
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      ForEach(plan.threads, (thread: SwarmThread) => {
        Column({ space: Tokens.spaceXs }) {
          Text(thread.title.length > 0 ? thread.title : thread.id).fontSize(Tokens.textBody)
            .fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
          if (thread.goal.length > 0) Text(thread.goal).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          ForEach(thread.tasks, (task: string) => {
            Text(`• ${task}`).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }, (task: string) => task)
        }.width('100%').padding(Tokens.spaceSm).borderRadius(10).backgroundColor(this.cell())
      }, (thread: SwarmThread) => thread.id)
      if (plan.tasks.size > 0) {
        Text(this.label('Worker tasks', 'Worker 任务')).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.secondary()).width('100%')
        ForEach(this.taskNames(plan), (name: string) => {
          Text(`${name}: ${plan.tasks.get(name) ?? ''}`).fontSize(Tokens.textCaption).fontColor(this.ink()).width('100%')
        }, (name: string) => name)
      }
    }.width('100%')
  }

  @Builder
  private stat(value: string, title: string) {
    Column({ space: 2 }) {
      Text(value).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink())
      Text(title).fontSize(Tokens.textCaption).fontColor(this.secondary())
    }.layoutWeight(1).padding(Tokens.spaceSm).borderRadius(10).backgroundColor(this.cell())
  }

  @Builder
  private board() {
    Column() {
      Scroll() {
        Column({ space: Tokens.spaceSm }) {
          if (this.snapshot.total > this.snapshot.posts.length) {
            Text(this.label('Earlier posts are on the computer: alma swarm read --since 0', '更早的帖子在电脑上：alma swarm read --since 0'))
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').padding(Tokens.spaceSm)
          }
          if (this.visiblePosts().length === 0) {
            Text(this.label('Nothing on the board yet', '看板上还没有帖子')).fontSize(Tokens.textBody)
              .fontColor(this.secondary()).width('100%').textAlign(TextAlign.Center).padding(Tokens.spaceLg)
          }
          ForEach(this.visiblePosts(), (item: SwarmPost) => { this.postRow(item); }, (item: SwarmPost) => `${item.seq}`)
        }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      }.layoutWeight(1).scrollBar(BarState.Off)
      Scroll() {
        Row({ space: Tokens.spaceXs }) {
          this.channelChoice('', this.label('All', '全部'))
          ForEach(this.snapshot.channels, (item: SwarmChannel) => { this.channelChoice(item.name, `#${item.name}`); }, (item: SwarmChannel) => item.name)
        }.padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).height(38)
      Row({ space: Tokens.spaceXs }) {
        TextInput({ placeholder: this.label('Post to the board — @name wakes them', '发到看板 — @名字会唤醒成员'), text: this.draft })
          .layoutWeight(1).height(42).fontColor(this.ink()).placeholderColor(this.secondary()).backgroundColor(this.cell())
          .onChange((value: string) => { this.draft = value; }).onSubmit(() => { this.sendPost(); })
        Button(this.label('Post', '发布')).height(42).fontColor(this.ink()).backgroundColor(this.cell())
          .enabled(!this.busy && this.draft.trim().length > 0).onClick(() => { this.sendPost(); })
      }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceXs, bottom: Tokens.spaceMd })
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private postRow(post: SwarmPost) {
    Column({ space: 3 }) {
      Row({ space: Tokens.spaceXs }) {
        Text(post.agent === 'you' ? this.label('You', '你') : post.agent)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.ink())
        if (post.channel.length > 0 && post.channel !== 'main') {
          Text(`#${post.channel}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
        if (post.kind.length > 0) Text(post.kind).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Blank().layoutWeight(1)
        Text(`#${post.seq}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
      }.width('100%')
      Text(post.text).fontSize(Tokens.textBody).fontColor(this.ink()).width('100%')
      if (post.to.length > 0) Text(`→ ${post.to.map((name: string) => `@${name}`).join(' ')}`)
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
    }.width('100%').padding(Tokens.spaceSm).borderRadius(10).backgroundColor(this.cell())
  }

  @Builder
  private channelChoice(name: string, title: string) {
    Button(title).height(30).fontSize(Tokens.textCaption)
      .fontColor(this.channel === name ? this.ink() : this.secondary())
      .backgroundColor(this.channel === name ? (this.dark ? Palette.pillDark : Palette.pill) : Color.Transparent)
      .onClick(() => { this.channel = name; })
  }

  @Builder
  private memberList() {
    Scroll() {
      Column({ space: Tokens.spaceXs }) {
        ForEach(this.snapshot.tree(), (row: SwarmTreeRow) => {
          this.memberRow(row.member, row.depth)
        }, (row: SwarmTreeRow) => row.member.name)
      }.width('100%').padding(Tokens.spaceMd)
    }.layoutWeight(1).scrollBar(BarState.Off)
  }

  @Builder
  private memberRow(member: SwarmMember, depth: number) {
    Column({ space: Tokens.spaceXs }) {
      Row({ space: Tokens.spaceXs }) {
        Text(member.isCoordinator() ? this.label('Coordinator', 'Coordinator') : member.name)
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
        Text(this.stateLabel(member.state)).fontSize(Tokens.textCaption).fontColor(member.state === 'blocked' ? this.alert() : this.secondary())
      }.width('100%')
      if (member.unread > 0 && !member.isKilled()) {
        Text(`${member.unread}`).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.ink())
          .padding({ left: 6, right: 6, top: 2, bottom: 2 }).borderRadius(10)
          .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
      }
      Text([member.agent, member.model].filter((part: string) => part.length > 0).join(' · '))
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      if (member.activity.length > 0) Text(member.activity).fontSize(Tokens.textCaption).fontColor(this.ink()).width('100%')
      else if (member.brief.length > 0) Text(member.brief).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      Row({ space: Tokens.spaceXs }) {
        Text(`${member.posts} ${this.label('posts', '条帖子')}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Blank().layoutWeight(1)
        if (member.pane.length > 0) {
          Button(this.label('Open chat', '打开聊天')).height(30).fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(Color.Transparent).onClick(() => { this.onOpenPane?.(member.pane); })
        }
        if (!member.isCoordinator() && !member.isKilled()) {
          Button(this.label('Kill', 'Kill')).height(30).fontSize(Tokens.textCaption).fontColor(this.alert())
            .backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => { this.killMember(member.name); })
        }
      }.width('100%')
    }.width('100%').padding({ left: Tokens.spaceSm + Math.min(depth, 3) * 34, right: Tokens.spaceSm, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      .borderRadius(10).backgroundColor(this.cell())
  }

  @Builder
  private graph() {
    SwarmGraph({
      snapshot: this.snapshot,
      arrived: this.arrived,
      dark: this.dark,
      zh: this.zh,
      onOpenPane: (paneID: string) => { this.onOpenPane?.(paneID); }
    }).layoutWeight(1)
  }

  private visiblePosts(): SwarmPost[] {
    return this.channel.length === 0 ? this.snapshot.posts : this.snapshot.posts.filter((item: SwarmPost) => item.channel === this.channel);
  }
  private taskNames(plan: SwarmPlan): string[] { return Array.from(plan.tasks.keys()); }
  private count(state: string): number { return state === 'working' ? this.snapshot.info.count('working') + this.snapshot.info.count('starting') : this.snapshot.info.count(state); }
  private countSummary(): string {
    return `${this.count('working')} ${this.label('working', '执行中')} · ${this.snapshot.info.count('waiting')} ${this.label('waiting', '等待中')} · ${this.snapshot.doneCount()} ${this.label('done', '完成')}`;
  }
  private stateLabel(state: string): string {
    switch (state) {
      case 'working': return this.label('Working', '执行中');
      case 'waiting': return this.label('Waiting', '等待中');
      case 'blocked': return this.label('Needs you', '需要你');
      case 'starting': return this.label('Starting', '正在启动');
      case 'stopped': return this.label('Stopped', '已停止');
      case 'killed': return this.label('Killed', '已 Kill');
      default: return state;
    }
  }
  private confirmEnd(): void {
    if (!this.endArmed) { this.endArmed = true; setTimeout(() => { this.endArmed = false; }, 3000); return; }
    this.endArmed = false;
    this.endSwarm();
  }
  private async endSwarm(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    try { await this.end?.(); this.onDismiss?.(); }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async killMember(name: string): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    try { await this.kill?.(name); }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async sendPost(): Promise<void> {
    const text = this.draft.trim();
    if (text.length === 0 || this.busy) return;
    this.busy = true;
    this.error = '';
    try { await this.post?.(text, this.channel); this.draft = ''; }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private label(en: string, zh: string): string { return this.zh ? zh : en; }
  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private alert(): string { return this.dark ? Palette.destructiveDark : Palette.destructive; }
  private cell(): string { return this.dark ? Palette.cardDark : Palette.card; }
}
