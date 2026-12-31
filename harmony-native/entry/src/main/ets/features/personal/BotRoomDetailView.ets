import { BotsClient } from '../../core/networking/BotsClient';
import { BotGoal, BotGoalTask, BotRoom, BotRoomMember, PersonalBot } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

@Component
export struct BotRoomDetailView {
  room: BotRoom = new BotRoom();
  bots: PersonalBot[] = [];
  client: BotsClient | undefined = undefined;
  dark: boolean = false;
  zh: boolean = false;
  @Link busy: boolean;
  onClose: () => void = () => {};
  onChanged: (room: BotRoom) => void = () => {};

  @State private current: BotRoom = new BotRoom();
  @State private addRole: string = 'member';
  @State private goalTitle: string = '';
  @State private objective: string = '';
  @State private criteria: string = '';
  @State private taskTitle: string = '';
  @State private taskDescription: string = '';
  @State private taskOwnerBotId: string = '';
  @State private addingTask: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';

  aboutToAppear(): void {
    this.current = this.room;
    this.resetFields(this.room);
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button(this.zh ? '完成' : 'Done').fontColor(this.ink()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.onClose(); })
        Text(this.zh ? '房间设置' : 'Room Settings').fontSize(Tokens.textBody)
          .fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1).textAlign(TextAlign.Center)
      }.width('100%').padding(Tokens.spaceSm)

      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          if (this.error.length > 0) {
            Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          }
          if (this.notice.length > 0) {
            Text(this.notice).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }

          Column({ space: Tokens.spaceSm }) {
            Text(this.current.title).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
            if (this.current.description.length > 0) {
              Text(this.current.description).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            }
            Button(this.current.paused ? (this.zh ? '继续' : 'Resume') : (this.zh ? '暂停' : 'Pause'))
              .width('100%').height(42).borderRadius(10).fontSize(Tokens.textBody)
              .fontColor(this.ink()).backgroundColor(this.surface()).enabled(!this.busy)
              .onClick(() => { this.setPaused(!this.current.paused); })
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)

          Column({ space: Tokens.spaceSm }) {
            Text(this.current.goal === undefined ? (this.zh ? '设置共享目标' : 'Set Shared Goal') : (this.zh ? '编辑共享目标' : 'Edit Shared Goal'))
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
            this.field(this.zh ? '标题' : 'Title', this.goalTitle, (value: string) => { this.goalTitle = value; })
            TextArea({ placeholder: this.zh ? '成员共同要达成什么' : 'What the bots should achieve together', text: this.objective })
              .width('100%').height(76).borderRadius(10).fontSize(Tokens.textBody).fontColor(this.ink())
              .backgroundColor(this.surface()).enabled(!this.busy).onChange((value: string) => { this.objective = value; })
            TextArea({ placeholder: this.zh ? '验收标准（每行一项）' : 'Acceptance Criteria (one per line)', text: this.criteria })
              .width('100%').height(92).borderRadius(10).fontSize(Tokens.textBody).fontColor(this.ink())
              .backgroundColor(this.surface()).enabled(!this.busy).onChange((value: string) => { this.criteria = value; })
            Button(this.zh ? '保存目标' : 'Save Goal').width('100%').height(42).borderRadius(10)
              .fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(this.surface())
              .enabled(!this.busy && this.goalTitle.trim().length > 0).onClick(() => { this.saveGoal(); })
            if (this.current.goal !== undefined) {
              this.goalDetails(this.current.goal)
            }
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)

          Column({ space: Tokens.spaceSm }) {
            Text(this.zh ? '成员' : 'Members').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
              .fontColor(this.ink()).width('100%')
            if (this.current.mode !== 'group') {
              Row({ space: Tokens.spaceXs }) {
                this.roleButton('member', this.zh ? '成员' : 'Member')
                this.roleButton('lead', this.zh ? '负责人' : 'Lead')
                this.roleButton('reviewer', this.zh ? '审阅者' : 'Reviewer')
              }.width('100%')
            }
            ForEach(this.current.members, (member: BotRoomMember) => {
              Row({ space: Tokens.spaceSm }) {
                Text(member.name).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1).maxLines(1)
                Button(this.zh ? '移除' : 'Remove').fontSize(Tokens.textCaption)
                  .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).backgroundColor(Color.Transparent)
                  .enabled(!this.busy).onClick(() => { this.removeMember(member); })
              }.width('100%').constraintSize({ minHeight: 42 })
            }, (member: BotRoomMember) => member.botId)
            ForEach(this.availableBots(), (bot: PersonalBot) => {
              Button(`${this.zh ? '添加' : 'Add'} · ${bot.name}`).width('100%').height(40)
                .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.surface())
                .enabled(!this.busy).onClick(() => { this.addMember(bot); })
            }, (bot: PersonalBot) => bot.id)
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        }.width('100%').alignItems(HorizontalAlign.Start)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private roleButton(role: string, label: string) {
    Button(label).layoutWeight(1).height(34).borderRadius(9).fontSize(Tokens.textCaption)
      .fontColor(this.addRole === role ? Palette.primaryForeground : this.ink())
      .backgroundColor(this.addRole === role ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy).onClick(() => { this.addRole = role; })
  }

  @Builder
  private goalDetails(goal: BotGoal) {
    Column({ space: Tokens.spaceSm }) {
      Text(`${this.zh ? '状态' : 'Status'} · ${this.goalStatus(goal.status)}`)
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      if (goal.objective.length > 0) {
        Text(goal.objective).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
      if (goal.decisions.length > 0) {
        Text(this.zh ? '最近决定' : 'Recent Decisions').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.secondary()).width('100%')
        ForEach(goal.decisions.slice(-3), (decision: string, index: number) => {
          Text(`• ${decision}`).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').maxLines(2)
        }, (_decision: string, index: number) => `${index}`)
      }
      if (goal.tasks.length > 0) {
        Text(`${this.zh ? '任务' : 'Tasks'} (${goal.tasks.filter((task: BotGoalTask) => task.status === 'done').length}/${goal.tasks.length})`)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary()).width('100%')
        ForEach(goal.tasks, (task: BotGoalTask) => {
          Row({ space: Tokens.spaceSm }) {
            Column({ space: 2 }) {
              Text(task.title).fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(2)
              Text(`${this.taskOwner(task)} · ${this.goalStatus(task.status)}${task.resultSummary.length > 0 ? ` · ${task.resultSummary}` : ''}`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (task.status !== 'done') {
              Button(this.zh ? '完成' : 'Done').fontSize(Tokens.textCaption).fontColor(this.ink())
                .backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => { this.completeTask(task); })
            }
          }.width('100%').constraintSize({ minHeight: 42 })
        }, (task: BotGoalTask) => task.id)
      }
      if (this.addingTask) {
        TextInput({ placeholder: this.zh ? '任务标题' : 'Task Title', text: this.taskTitle })
          .width('100%').height(40).borderRadius(10).fontColor(this.ink()).backgroundColor(this.surface())
          .enabled(!this.busy).onChange((value: string) => { this.taskTitle = value; })
        TextArea({ placeholder: this.zh ? '任务说明（可选）' : 'Details (optional)', text: this.taskDescription })
          .width('100%').height(72).borderRadius(10).fontSize(Tokens.textBody).fontColor(this.ink())
          .backgroundColor(this.surface()).enabled(!this.busy).onChange((value: string) => { this.taskDescription = value; })
        ForEach(this.current.members, (member: BotRoomMember) => {
          Button(`${this.taskOwnerBotId === member.botId ? '✓ ' : ''}${member.name}`)
            .height(34).borderRadius(9).fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(this.taskOwnerBotId === member.botId ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
            .enabled(!this.busy).onClick(() => { this.taskOwnerBotId = member.botId; })
        }, (member: BotRoomMember) => member.botId)
        Row({ space: Tokens.spaceSm }) {
          Button(this.zh ? '取消' : 'Cancel').fontSize(Tokens.textCaption).fontColor(this.secondary())
            .backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => { this.addingTask = false; })
          Button(this.zh ? '添加任务' : 'Add Task').fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(this.surface()).enabled(!this.busy && this.taskTitle.trim().length > 0 && this.taskOwnerBotId.length > 0)
            .onClick(() => { this.addGoalTask(); })
        }.width('100%')
      } else {
        Row({ space: Tokens.spaceSm }) {
          Button(this.zh ? '+ 任务' : '+ Task').fontSize(Tokens.textCaption).fontColor(this.ink())
            .backgroundColor(this.surface()).enabled(!this.busy && this.current.members.length > 0)
            .onClick(() => {
              this.taskOwnerBotId = this.current.members[0]?.botId ?? '';
              this.taskTitle = '';
              this.taskDescription = '';
              this.addingTask = true;
            })
          if (goal.status === 'planning' || goal.status === 'awaiting_plan_ok') {
            Button(this.zh ? '启动目标' : 'Start Goal').fontSize(Tokens.textCaption).fontColor(this.ink())
              .backgroundColor(this.surface()).enabled(!this.busy).onClick(() => { this.startGoal(); })
          } else if (goal.status !== 'done' && goal.status !== 'cancelled') {
            Button(this.zh ? '标记完成' : 'Mark Done').fontSize(Tokens.textCaption).fontColor(this.ink())
              .backgroundColor(this.surface()).enabled(!this.busy).onClick(() => { this.finishGoal(); })
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private resetFields(room: BotRoom): void {
    const goal: BotGoal | undefined = room.goal;
    this.goalTitle = goal?.title ?? '';
    this.objective = goal?.objective ?? '';
    this.criteria = goal?.acceptanceCriteria.join('\n') ?? '';
    if (this.taskOwnerBotId.length === 0 && room.members.length > 0) {
      this.taskOwnerBotId = room.members[0].botId;
    }
  }

  private availableBots(): PersonalBot[] {
    return this.bots.filter((bot: PersonalBot) => bot.enabled
      && !this.current.members.some((member: BotRoomMember) => member.botId === bot.id));
  }

  private saveGoal(): void {
    const client = this.client;
    if (client === undefined || this.busy || this.goalTitle.trim().length === 0) { return; }
    this.busy = true;
    this.error = '';
    const criteria = this.criteria.split('\n').map((line: string) => line.trim()).filter((line: string) => line.length > 0);
    client.setRoomGoal(this.current.threadId, this.goalTitle.trim(), this.objective.trim(), criteria)
      .then((goal: BotGoal) => {
        this.setGoal(goal);
        this.notice = this.zh ? '目标已保存' : 'Goal saved';
      }).catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private startGoal(): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    client.startRoomGoal(this.current.threadId).then((goal: BotGoal) => { this.setGoal(goal); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private finishGoal(): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    client.updateRoomGoalStatus(this.current.threadId, 'done').then((goal: BotGoal) => { this.setGoal(goal); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private addGoalTask(): void {
    const client = this.client;
    if (client === undefined || this.busy || this.taskTitle.trim().length === 0 || this.taskOwnerBotId.length === 0) { return; }
    this.busy = true;
    this.error = '';
    client.addRoomGoalTask(this.current.threadId, this.taskTitle.trim(), this.taskDescription.trim(), this.taskOwnerBotId)
      .then((task: BotGoalTask) => {
        const goal = this.current.goal;
        if (goal !== undefined) {
          const next = this.copyGoal(goal);
          next.tasks = next.tasks.concat([task]);
          this.setGoal(next);
        }
        this.taskTitle = '';
        this.taskDescription = '';
        this.addingTask = false;
      }).catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private completeTask(task: BotGoalTask): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    client.updateRoomGoalTask(this.current.threadId, task.id, 'done').then((updated: BotGoalTask) => {
      const goal = this.current.goal;
      if (goal !== undefined) {
        const next = this.copyGoal(goal);
        next.tasks = next.tasks.map((item: BotGoalTask) => item.id === updated.id ? updated : item);
        this.setGoal(next);
      }
    }).catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private copyGoal(goal: BotGoal): BotGoal {
    const copy = new BotGoal();
    copy.id = goal.id;
    copy.title = goal.title;
    copy.objective = goal.objective;
    copy.acceptanceCriteria = goal.acceptanceCriteria.slice();
    copy.decisions = goal.decisions.slice();
    copy.status = goal.status;
    copy.tasks = goal.tasks.slice();
    return copy;
  }

  private setGoal(goal: BotGoal): void {
    const room = new BotRoom();
    room.threadId = this.current.threadId;
    room.title = this.current.title;
    room.description = this.current.description;
    room.mode = this.current.mode;
    room.maxConsecutiveTurns = this.current.maxConsecutiveTurns;
    room.paused = this.current.paused;
    room.members = this.current.members;
    room.memberNames = this.current.memberNames;
    room.goal = goal;
    this.setCurrent(room);
  }

  private setPaused(paused: boolean): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    const request = paused ? client.pauseRoom(this.current.threadId) : client.resumeRoom(this.current.threadId);
    request.then((room: BotRoom) => { this.setCurrent(room); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private addMember(bot: PersonalBot): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    client.addRoomMember(this.current.threadId, bot.id, this.addRole).then((room: BotRoom) => { this.setCurrent(room); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private removeMember(member: BotRoomMember): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    client.removeRoomMember(this.current.threadId, member.botId).then((room: BotRoom) => { this.setCurrent(room); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private setCurrent(room: BotRoom): void {
    this.current = room;
    this.resetFields(room);
    this.onChanged(room);
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
  private card(): string { return this.dark ? '#242429' : '#f6f6f8'; }

  private goalStatus(status: string): string {
    const labels: Record<string, string> = {
      'planning': this.zh ? '规划中' : 'Planning',
      'awaiting_plan_ok': this.zh ? '等待确认' : 'Awaiting approval',
      'running': this.zh ? '进行中' : 'Running',
      'done': this.zh ? '完成' : 'Done',
      'cancelled': this.zh ? '已取消' : 'Cancelled',
      'todo': this.zh ? '待办' : 'To do',
      'failed': this.zh ? '失败' : 'Failed',
      'blocked': this.zh ? '受阻' : 'Blocked',
      'waiting_approval': this.zh ? '等待批准' : 'Waiting for approval'
    };
    return labels[status] ?? status;
  }

  private taskOwner(task: BotGoalTask): string {
    const member = this.current.members.find((item: BotRoomMember) => item.botId === task.ownerBotId);
    return member?.name ?? task.ownerBotId;
  }
}
