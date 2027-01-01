import { window } from '@kit.ArkUI';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import {
  BotAvatarColors,
  BotAvatarExprs,
  BotAvatarShapes,
  BotAvatarSpec,
  BotGoal,
  BotGoalDecision,
  BotGoalTask,
  BotRoom,
  BotRoomMember,
  BotRoomModels,
  PersonalBot
} from '../../core/personal/PersonalModels';
import { ImagePicker, PickedImage } from '../../platform/ImagePicker';
import { LengthMetrics } from '@kit.ArkUI';
import { resourceText } from '../../design/SafeText';
import { Palette, Tokens } from '../../design/Tokens';
import { BotAvatarView } from './BotAvatarView';

/** Room controls shown above a collaborative bot chat. */
@Component
export struct BotRoomBanner {
  @Prop @Watch('onRoomChanged') room: BotRoom | undefined = undefined;
  @Prop bots: PersonalBot[] = [];
  models: ModelInfo[] = [];
  roomModel: string = '';
  defaultModel: string = '';
  client: BotsClient | undefined = undefined;
  dark: boolean = false;
  zh: boolean = false;
  onRoomUpdated: ((room: BotRoom) => void) | undefined = undefined;

  @State private sheetMode: string = '';
  @State private goalOpen: boolean = false;
  @State private goalTitle: string = '';
  @State private goalObjective: string = '';
  @State private criteriaText: string = '';
  @State private taskTitle: string = '';
  @State private taskDescription: string = '';
  @State private taskOwnerBotId: string = '';
  @State private memberRole: string = 'member';
  @State private creatingBot: boolean = false;
  @State private createBotBusy: boolean = false;
  @State private createBotError: string = '';
  @State private createBotName: string = '';
  @State private createBotSlug: string = '';
  @State private createBotDescription: string = '';
  @State private createBotAvatar: string = 'f:orb:calm';
  @State private createBotColor: string = BotAvatarColors.DEFAULT;
  @State private createBotAvatarMode: string = 'face';
  @State private pickingBotPhoto: boolean = false;
  @State private keyboardHeight: number = 0;
  @State private windowHeight: number = 0;
  @State private busy: boolean = false;
  @State private error: string = '';
  private roomKey: string = '';
  private mainWindow: window.Window | undefined = undefined;
  private keyboardListener: ((height: number) => void) | undefined = undefined;
  private active: boolean = false;

  aboutToAppear(): void {
    this.roomKey = this.room?.threadId ?? '';
    this.active = true;
    this.listenForKeyboard();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.stopListeningForKeyboard();
  }

  private onRoomChanged(): void {
    const next = this.room?.threadId ?? '';
    if (next !== this.roomKey) {
      this.roomKey = next;
      this.sheetMode = '';
      this.creatingBot = false;
      this.goalOpen = false;
      this.error = '';
      this.busy = false;
    }
  }

  build() {
    if (this.room !== undefined) {
      this.banner(this.room)
    }
  }

  @Builder
  private banner(room: BotRoom) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(room.title)
            .fontSize(Tokens.textCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ink())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(room.members.length > 0 ? room.members.map((member: BotRoomMember) => member.name).join(' · ')
            : (this.zh ? '协作房间' : 'Collaborative room'))
            .fontSize(Tokens.textCaption - 1)
            .fontColor(this.secondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button(this.zh ? '成员' : 'Members')
          .fontSize(Tokens.textCaption)
          .height(34)
          .borderRadius(17)
          .fontColor(this.ink())
          .backgroundColor(this.surface())
          .enabled(!this.busy)
          .onClick(() => { this.sheetMode = 'members'; })

        Button(room.paused ? (this.zh ? '继续' : 'Resume') : (this.zh ? '暂停' : 'Pause'))
          .fontSize(Tokens.textCaption)
          .height(34)
          .borderRadius(17)
          .fontColor(room.paused ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.ink())
          .backgroundColor(room.paused ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
          .enabled(!this.busy && this.client !== undefined)
          .onClick(() => { this.togglePause(room); })
      }
      .width('100%')

      if (room.members.length > 0) {
        Scroll() {
          Row({ space: Tokens.spaceSm }) {
            ForEach(room.members, (member: BotRoomMember) => {
              Row({ space: 5 }) {
                BotAvatarView({
                  avatar: member.avatar,
                  name: member.name,
                  color: member.color,
                  diameter: 26,
                  dark: this.dark,
                  client: this.client,
                  fallbackBg: this.surface(),
                  ink: this.ink(),
                  secondaryInk: this.secondary()
                })
                Text(member.name).fontSize(Tokens.textCaption - 1).fontColor(this.secondary()).maxLines(1)
              }
              .height(32)
              .padding({ left: 4, right: 8 })
              .borderRadius(16)
              .backgroundColor(this.surface())
            }, (member: BotRoomMember) => `banner-member:${member.botId}`)
          }
        }
        .width('100%')
        .height(34)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }

      Row({ space: Tokens.spaceSm }) {
        Button(room.activeGoal === undefined
          ? (this.zh ? '目标板' : 'Goal Board')
          : `${this.zh ? '目标' : 'Goal'} · ${room.activeGoal.title}`)
          .fontSize(Tokens.textCaption)
          .height(32)
          .borderRadius(16)
          .fontColor(room.activeGoal === undefined ? this.secondary() : this.ink())
          .backgroundColor(this.surface())
          .layoutWeight(1)
          .enabled(true)
          .onClick(() => { this.goalOpen = !this.goalOpen; })
        if (room.activeGoal !== undefined && room.activeGoal.tasks.length > 0) {
          Text(`${this.doneTasks(room.activeGoal)}/${room.activeGoal.tasks.length}`)
            .fontSize(Tokens.textCaption)
            .fontColor(this.secondary())
        }
        if (room.budgetUsd !== undefined) {
          Text(`$${room.spentUsd.toFixed(2)} / $${room.budgetUsd.toFixed(2)}`)
            .fontSize(Tokens.textCaption - 1)
            .fontColor(room.spentUsd >= room.budgetUsd ? (this.dark ? Palette.destructiveDark : Palette.destructive) : this.secondary())
        }
      }
      .width('100%')

      if (this.goalOpen) {
        Scroll() {
          this.goalBoard(room)
        }
        .width('100%')
        .constraintSize({ maxHeight: this.goalTaskListHeight() })
        .scrollBar(BarState.Off)
      }

      if (room.paused) {
        Text(room.pauseReason.length > 0 ? room.pauseReason : (this.zh ? '房间已暂停' : 'Room is paused'))
          .fontSize(Tokens.textCaption)
          .fontColor(this.secondary())
          .width('100%')
      }
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
    .borderRadius(Tokens.radiusCard)
    .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
    .bindSheet(this.sheetMode.length > 0, this.sheetContent(room), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.sheetMode = ''; },
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.busy) { action.dismiss(); }
      }
    })
  }

  @Builder
  private goalBoard(room: BotRoom) {
    Column({ space: Tokens.spaceSm }) {
      if (room.activeGoal === undefined) {
        Text(this.zh ? '为房间设定一个共同目标。' : 'Set a shared objective for this room.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        Button(this.zh ? '设定目标' : 'Set Goal')
          .fontSize(Tokens.textCaption).height(34).borderRadius(17)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy)
          .onClick(() => { this.openGoalEditor(undefined); })
      } else {
        this.activeGoal(room, room.activeGoal)
      }
    }
    .width('100%')
    .padding(Tokens.spaceSm)
    .backgroundColor(this.dark ? Palette.backgroundDark : '#ffffff')
    .borderRadius(Tokens.radiusCard)
  }

  @Builder
  private activeGoal(room: BotRoom, goal: BotGoal) {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 3 }) {
        Text(goal.title.length > 0 ? goal.title : (this.zh ? '当前目标' : 'Active Goal'))
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(2)
        if (goal.objective.length > 0) {
          Text(goal.objective).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(3)
        }
        Text(this.goalStatus(goal.status)).fontSize(Tokens.textCaption - 1).fontColor(this.accent())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.zh ? '编辑' : 'Edit')
        .fontSize(Tokens.textCaption).height(32).borderRadius(16)
        .fontColor(this.ink()).backgroundColor(this.surface())
        .enabled(!this.busy).onClick(() => { this.openGoalEditor(goal); })
    }.width('100%')

    if (goal.acceptanceCriteria.length > 0) {
      Column({ space: 3 }) {
        ForEach(goal.acceptanceCriteria, (criterion: string, index: number) => {
          Text(`• ${criterion}`).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').maxLines(2)
        }, (criterion: string, index: number) => `criterion:${index}:${criterion}`)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    if (goal.decisions.length > 0) {
      Column({ space: 3 }) {
        Text(this.zh ? '已定事项' : 'Decisions').fontSize(Tokens.textCaption).fontColor(this.secondary())
        ForEach(goal.decisions.slice(-3), (decision: BotGoalDecision) => {
          Text(`• ${decision.text}`).fontSize(Tokens.textCaption - 1).fontColor(this.secondary()).maxLines(2)
        }, (decision: BotGoalDecision) => `decision:${decision.at}:${decision.text}`)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    if (goal.tasks.length > 0) {
      Column({ space: 4 }) {
        Text(`${this.zh ? '任务' : 'Tasks'} (${this.doneTasks(goal)}/${goal.tasks.length})`)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.secondary())
        ForEach(goal.tasks, (task: BotGoalTask) => {
          this.goalTask(room, task)
        }, (task: BotGoalTask) => task.id)
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    Row({ space: Tokens.spaceSm }) {
      Button(this.zh ? '添加任务' : '+ Task')
        .fontSize(Tokens.textCaption).height(34).borderRadius(17)
        .fontColor(this.ink()).backgroundColor(this.surface())
        .enabled(!this.busy).onClick(() => { this.openTaskEditor(room); })
      if (goal.status === 'planning' || goal.status === 'awaiting_plan_ok') {
        Button(this.zh ? '开始目标' : 'Start Goal')
          .fontSize(Tokens.textCaption).height(34).borderRadius(17)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy).onClick(() => { this.startGoal(room); })
      } else if (goal.status !== 'done' && goal.status !== 'cancelled') {
        Button(this.zh ? '标记完成' : 'Mark Done')
          .fontSize(Tokens.textCaption).height(34).borderRadius(17)
          .fontColor(this.ink()).backgroundColor(this.surface())
          .enabled(!this.busy).onClick(() => { this.setGoalStatus(room, 'done'); })
      }
    }.width('100%')
  }

  @Builder
  private goalTask(room: BotRoom, task: BotGoalTask) {
    Row({ space: Tokens.spaceSm }) {
      Button(task.status === 'done' ? '✓' : '○')
        .fontSize(Tokens.textCaption).width(28).height(28).padding(0).borderRadius(14)
        .fontColor(task.status === 'done' ? this.accent() : this.secondary())
        .backgroundColor(Color.Transparent)
        .enabled(!this.busy && task.status !== 'done')
        .onClick(() => { this.completeTask(room, task); })
      Column({ space: 2 }) {
        Text(task.title).fontSize(Tokens.textCaption).fontColor(this.ink()).maxLines(2)
        if (task.ownerBotId.length > 0) {
          Text(this.memberName(room, task.ownerBotId)).fontSize(Tokens.textCaption - 1).fontColor(this.secondary()).maxLines(1)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: 2, bottom: 2 })
  }

  @Builder
  private sheetContent(room: BotRoom) {
    if (this.sheetMode === 'members') {
      this.membersSheet(room)
    } else if (this.sheetMode === 'goal') {
      this.goalEditor(room)
    } else {
      this.taskEditor(room)
    }
  }

  @Builder
  private goalEditor(room: BotRoom) {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Text(room.activeGoal === undefined ? (this.zh ? '设定目标' : 'Set Goal') : (this.zh ? '编辑目标' : 'Edit Goal'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
        Button(this.zh ? '保存' : 'Save')
          .fontSize(Tokens.textCaption).height(36).borderRadius(18)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy && this.goalTitle.trim().length > 0)
          .onClick(() => { this.saveGoal(room); })
      }.width('100%')
      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
      }
      Scroll() {
        Column({ space: Tokens.spaceSm }) {
          TextInput({ text: this.goalTitle, placeholder: this.zh ? '目标名称' : 'Title' })
            .fontColor(this.ink()).backgroundColor(this.surface())
            .onChange((value: string) => { this.goalTitle = value; })
          TextArea({ text: this.goalObjective, placeholder: this.zh ? '希望共同达成什么' : 'What should the bots achieve together?' })
            .fontColor(this.ink()).backgroundColor(this.surface()).height(84)
            .onChange((value: string) => { this.goalObjective = value; })
          Text(this.zh ? '验收标准（每行一项）' : 'Acceptance criteria (one per line)')
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
          TextArea({ text: this.criteriaText, placeholder: this.zh ? '标准一\n标准二' : 'Criterion one\nCriterion two' })
            .fontColor(this.ink()).backgroundColor(this.surface()).height(100)
            .onChange((value: string) => { this.criteriaText = value; })
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: Tokens.spaceLg })
      }.width('100%').layoutWeight(1)
    }
    .width('100%').height('100%')
    .padding(Tokens.spaceMd)
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private taskEditor(room: BotRoom) {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Text(this.zh ? '添加目标任务' : 'Add Goal Task')
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
        Button(this.zh ? '添加' : 'Add')
          .fontSize(Tokens.textCaption).height(36).borderRadius(18)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.busy && this.taskTitle.trim().length > 0 && room.members.length > 0)
          .onClick(() => { this.saveTask(room); })
      }.width('100%')
      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
      }
      TextInput({ text: this.taskTitle, placeholder: this.zh ? '任务名称' : 'Title' })
        .fontColor(this.ink()).backgroundColor(this.surface())
        .onChange((value: string) => { this.taskTitle = value; })
      TextArea({ text: this.taskDescription, placeholder: this.zh ? '任务说明（可选）' : 'Details (optional)' })
        .fontColor(this.ink()).backgroundColor(this.surface()).height(90)
        .onChange((value: string) => { this.taskDescription = value; })
      Text(this.zh ? '负责人' : 'Owner Bot').fontSize(Tokens.textCaption).fontColor(this.secondary())
      Scroll() {
        Column({ space: Tokens.spaceXs }) {
          ForEach(room.members, (member: BotRoomMember) => {
            Row({ space: Tokens.spaceSm }) {
              Text(member.name).fontSize(Tokens.textBody).fontColor(this.ink()).layoutWeight(1)
              Text(member.botId === this.taskOwnerBotId ? '✓' : '')
                .fontSize(Tokens.textBody).fontColor(this.accent())
            }
            .width('100%').height(42)
            .onClick(() => { this.taskOwnerBotId = member.botId; })
          }, (member: BotRoomMember) => member.botId)
        }.width('100%')
      }.width('100%').layoutWeight(1)
    }
    .width('100%').height('100%')
    .padding(Tokens.spaceMd)
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private membersSheet(room: BotRoom) {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Text(this.zh ? '房间成员' : 'Room Members')
          .fontSize(Tokens.textTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .layoutWeight(1)
        if (this.busy) {
          LoadingProgress().width(20).height(20)
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd, bottom: Tokens.spaceSm })

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }

      Scroll() {
        Column({ space: Tokens.spaceSm }) {
          Text(this.zh ? '当前成员' : 'Current Members')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          ForEach(room.members, (member: BotRoomMember) => {
            this.currentMemberRow(room, member)
          }, (member: BotRoomMember) => `current:${member.botId}`)

          Text(this.zh ? '添加 Bot 到房间' : 'Add Bot to Room')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            .padding({ top: Tokens.spaceMd })
          if (room.mode !== 'group') {
            Row({ space: Tokens.spaceXs }) {
              Text($r('app.string.personal_room_role'))
                .fontSize(Tokens.textCaption).fontColor(this.secondary())
              Blank().layoutWeight(1)
              this.memberRoleButton('member', $r('app.string.personal_room_role_member'))
              this.memberRoleButton('lead', $r('app.string.personal_room_role_lead'))
              this.memberRoleButton('reviewer', $r('app.string.personal_room_role_reviewer'))
            }
            .width('100%')
            .padding({ top: Tokens.spaceXs, bottom: Tokens.spaceXs })
          }
          ForEach(this.availableBots(room), (bot: PersonalBot) => {
            this.availableBotRow(room, bot)
          }, (bot: PersonalBot) => `available:${bot.id}`)
          if (this.availableBots(room).length === 0) {
            Text(this.zh ? '没有可添加的 Bot。' : 'No enabled bots are available.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          }
          Button($r('app.string.personal_room_create_bot'))
            .fontSize(Tokens.textBody).height(44).width('100%').borderRadius(12)
            .fontColor(this.dark ? Palette.primaryDark : Palette.primary)
            .backgroundColor(this.surface())
            .enabled(!this.busy && !this.createBotBusy && this.client !== undefined)
            .onClick(() => { this.resetCreateBot(); this.creatingBot = true; })
            .bindSheet($$this.creatingBot, this.createBotSheet(room), {
              detents: [SheetSize.LARGE],
              showClose: false,
              backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
              onDisappear: () => { this.creatingBot = false; },
              onWillDismiss: (action: DismissSheetAction) => {
                if (!this.createBotBusy) { action.dismiss(); }
              }
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private currentMemberRow(room: BotRoom, member: BotRoomMember) {
    Row({ space: Tokens.spaceSm }) {
      BotAvatarView({
        avatar: member.avatar,
        name: member.name,
        color: member.color,
        diameter: 34,
        dark: this.dark,
        client: this.client,
        fallbackBg: this.surface(),
        ink: this.ink(),
        secondaryInk: this.secondary()
      })
      Column({ space: 2 }) {
        Text(member.name).fontSize(Tokens.textBody).fontColor(this.ink()).maxLines(1)
        Text(this.memberCaption(room, member))
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (room.members.length > 1) {
        Button(this.zh ? '移除' : 'Remove')
          .fontSize(Tokens.textCaption).height(34).borderRadius(17)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .backgroundColor(this.surface()).enabled(!this.busy)
          .onClick(() => { this.remove(room, member); })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
  }

  @Builder
  private availableBotRow(room: BotRoom, bot: PersonalBot) {
    Row({ space: Tokens.spaceSm }) {
      BotAvatarView({
        avatar: bot.avatar,
        name: bot.name,
        color: bot.color,
        diameter: 34,
        dark: this.dark,
        client: this.client,
        fallbackBg: this.surface(),
        ink: this.ink(),
        secondaryInk: this.secondary()
      })
      Column({ space: 2 }) {
        Text(bot.name).fontSize(Tokens.textBody).fontColor(this.ink()).maxLines(1)
        Text(this.botCaption(bot)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.zh ? '添加' : 'Add')
        .fontSize(Tokens.textCaption).height(34).borderRadius(17)
        .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
        .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
        .enabled(!this.busy && this.client !== undefined)
        .onClick(() => { this.add(room, bot); })
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
  }

  @Builder
  private memberRoleButton(role: string, label: ResourceStr) {
    Button(label)
      .fontSize(Tokens.textCaption - 1).height(30).borderRadius(15)
      .padding({ left: 9, right: 9 })
      .fontColor(this.memberRole === role ? Palette.primaryForeground : this.secondary())
      .backgroundColor(this.memberRole === role ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy)
      .onClick(() => { this.memberRole = role; })
  }

  @Builder
  private createBotSheet(room: BotRoom) {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Text($r('app.string.personal_bot_new'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
        Button($r('app.string.boards_cancel'))
          .fontSize(Tokens.textCaption).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
          .enabled(!this.createBotBusy).onClick(() => { this.creatingBot = false; })
        Button($r('app.string.personal_room_create_bot'))
          .fontSize(Tokens.textCaption).height(34).borderRadius(17)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .enabled(!this.createBotBusy && this.createBotName.trim().length > 0 && this.client !== undefined)
          .onClick(() => { this.createBotForRoom(room); })
      }
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceMd, bottom: Tokens.spaceSm })

      if (this.createBotError.length > 0) {
        Text(this.createBotError).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
      }

      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          this.createBotAvatarSection()
          Column({ space: Tokens.spaceSm }) {
            Text($r('app.string.personal_bot_custom'))
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
            TextInput({ text: this.createBotName, placeholder: $r('app.string.personal_bot_name') })
              .fontColor(this.ink()).backgroundColor(this.surface())
              .onChange((value: string) => { this.createBotName = value; })
            TextInput({ text: this.createBotSlug, placeholder: $r('app.string.personal_bot_slug') })
              .fontColor(this.ink()).backgroundColor(this.surface())
              .onChange((value: string) => { this.createBotSlug = value; })
            TextArea({ text: this.createBotDescription, placeholder: $r('app.string.personal_bot_role_description') })
              .fontColor(this.ink()).backgroundColor(this.surface()).height(76)
              .onChange((value: string) => { this.createBotDescription = value; })
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
          .backgroundColor(this.dark ? Palette.pillDark : Palette.pill).borderRadius(Tokens.radiusCard)
        }
        .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceLg })
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    }
    .width('100%').height('100%').backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private createBotAvatarSection() {
    Column({ space: Tokens.spaceSm }) {
      Text($r('app.string.personal_bot_avatar'))
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
      Row({ space: Tokens.spaceSm }) {
        BotAvatarView({
          avatar: this.createBotAvatar,
          name: this.createBotName.trim() || 'new',
          color: this.createBotColor,
          diameter: 46,
          dark: this.dark,
          client: this.client,
          fallbackBg: this.surface(),
          ink: this.ink(),
          secondaryInk: this.secondary()
        })
        this.createAvatarMode('face', $r('app.string.personal_bot_geometric'))
        this.createAvatarMode('emoji', $r('app.string.personal_bot_emoji'))
        this.createAvatarMode('picture', $r('app.string.personal_bot_photo'))
      }.width('100%')
      if (this.createBotAvatarMode === 'face') {
        Text($r('app.string.personal_bot_shape')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
          ForEach(BotAvatarShapes.ALL, (shape: string) => {
            this.createShapeChip(shape)
          }, (shape: string) => shape)
        }.width('100%')
        Text($r('app.string.personal_bot_expression')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
          ForEach(BotAvatarExprs.ALL, (expr: string) => {
            this.createExprChip(expr)
          }, (expr: string) => expr)
        }.width('100%')
        Button($r('app.string.personal_bot_randomize'))
          .fontSize(Tokens.textCaption).height(34).borderRadius(10)
          .fontColor(this.ink()).backgroundColor(this.surface())
          .enabled(!this.createBotBusy).onClick(() => { this.randomizeCreateBotAvatar(); })
      } else if (this.createBotAvatarMode === 'emoji') {
        TextInput({ placeholder: $r('app.string.personal_bot_emoji_placeholder'), text: this.createBotAvatar })
          .fontColor(this.ink()).backgroundColor(this.surface())
          .onChange((value: string) => { this.createBotAvatar = value; })
      } else {
        Button(this.pickingBotPhoto ? $r('app.string.personal_bot_choosing_photo') : $r('app.string.personal_bot_choose_photo'))
          .fontSize(Tokens.textCaption).height(36).borderRadius(10)
          .fontColor(this.ink()).backgroundColor(this.surface())
          .enabled(!this.createBotBusy && !this.pickingBotPhoto)
          .onClick(() => { this.chooseCreateBotPhoto(); })
        if (this.pickingBotPhoto) { LoadingProgress().width(18).height(18) }
      }
      Text($r('app.string.personal_bot_color')).fontSize(Tokens.textCaption).fontColor(this.secondary())
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(BotAvatarColors.ALL, (color: string) => {
          Text('').width(26).height(26).borderRadius(13).backgroundColor(color)
            .border({ width: this.createBotColor.toLowerCase() === color ? 2 : 1,
              color: this.createBotColor.toLowerCase() === color ? this.ink() : (this.dark ? Palette.borderDark : Palette.border) })
            .margin({ right: 8, bottom: 8 }).onClick(() => { this.createBotColor = color; })
        }, (color: string) => color)
      }.width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
    .backgroundColor(this.dark ? Palette.pillDark : Palette.pill).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private createAvatarMode(mode: string, label: ResourceStr) {
    Button(label)
      .fontSize(Tokens.textCaption - 1).height(32).borderRadius(9).layoutWeight(1)
      .fontColor(this.createBotAvatarMode === mode ? Palette.primaryForeground : this.secondary())
      .backgroundColor(this.createBotAvatarMode === mode ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.createBotBusy).onClick(() => { this.setCreateBotAvatarMode(mode); })
  }

  @Builder
  private createShapeChip(shape: string) {
    Button(shape).fontSize(Tokens.textCaption - 1).height(32).borderRadius(9)
      .fontColor(this.createAvatarIsShape(shape) ? Palette.primaryForeground : this.ink())
      .backgroundColor(this.createAvatarIsShape(shape) ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.createBotBusy).onClick(() => { this.setCreateBotShape(shape); })
  }

  @Builder
  private createExprChip(expr: string) {
    Button(expr).fontSize(Tokens.textCaption - 1).height(32).borderRadius(9)
      .fontColor(this.createAvatarIsExpr(expr) ? Palette.primaryForeground : this.ink())
      .backgroundColor(this.createAvatarIsExpr(expr) ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.createBotBusy).onClick(() => { this.setCreateBotExpr(expr); })
  }

  private availableBots(room: BotRoom): PersonalBot[] {
    return this.bots.filter((bot: PersonalBot) => bot.enabled && !room.members.some((member: BotRoomMember) => member.botId === bot.id));
  }

  private memberCaption(room: BotRoom, member: BotRoomMember): string {
    const bot = this.bots.find((row: PersonalBot) => row.id === member.botId);
    const key = BotRoomModels.key(bot?.model, this.roomModel, this.defaultModel);
    const role = room.mode === 'group' ? undefined : this.roomRoleLabel(member.role);
    return BotRoomModels.caption(member.slug, role, BotRoomModels.runs(member.name, key, this.models));
  }

  private botCaption(bot: PersonalBot): string {
    const key = BotRoomModels.key(bot.model, this.roomModel, this.defaultModel);
    return BotRoomModels.caption(bot.slug, undefined, BotRoomModels.runs(bot.name, key, this.models));
  }

  private roomRoleLabel(role: string): string | undefined {
    switch (role) {
      case 'member': return resourceText(this.getUIContext().getHostContext()?.resourceManager,
        $r('app.string.personal_room_role_member'), 'Member');
      case 'lead': return resourceText(this.getUIContext().getHostContext()?.resourceManager,
        $r('app.string.personal_room_role_lead'), 'Lead');
      case 'reviewer': return resourceText(this.getUIContext().getHostContext()?.resourceManager,
        $r('app.string.personal_room_role_reviewer'), 'Reviewer');
      default: return role.length > 0 ? role : undefined;
    }
  }

  private resetCreateBot(): void {
    this.createBotName = '';
    this.createBotSlug = '';
    this.createBotDescription = '';
    this.createBotAvatar = 'f:orb:calm';
    this.createBotColor = BotAvatarColors.DEFAULT;
    this.createBotAvatarMode = 'face';
    this.createBotError = '';
    this.pickingBotPhoto = false;
  }

  private createBotForRoom(room: BotRoom): void {
    const client = this.client;
    const name = this.createBotName.trim();
    if (client === undefined || this.createBotBusy || name.length === 0) return;
    this.createBotBusy = true;
    this.createBotError = '';
    client.createBot(name, this.createBotDescription, this.createBotSlug, this.createBotAvatar, this.createBotColor)
      .then((bot: PersonalBot) => {
        this.creatingBot = false;
        this.runRoomAction(() => client.addRoomMember(room.threadId, bot.id, this.memberRole));
      })
      .catch((error: Error) => { this.createBotError = error.message; })
      .finally(() => { this.createBotBusy = false; });
  }

  private createAvatarIsShape(shape: string): boolean {
    const spec = BotAvatarSpec.resolve(this.createBotAvatar, this.createBotName.trim() || 'new');
    return spec.isFace && spec.shape === shape;
  }

  private createAvatarIsExpr(expr: string): boolean {
    const spec = BotAvatarSpec.resolve(this.createBotAvatar, this.createBotName.trim() || 'new');
    return spec.isFace && spec.expr === expr;
  }

  private setCreateBotAvatarMode(mode: string): void {
    if (mode === this.createBotAvatarMode) return;
    const seed = this.createBotName.trim() || 'new';
    const spec = BotAvatarSpec.resolve(this.createBotAvatar, seed);
    this.createBotAvatarMode = mode;
    if (mode === 'face' || mode === 'picture') {
      const next = new BotAvatarSpec();
      next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(seed);
      next.expr = spec.isFace ? spec.expr : 'calm';
      next.picture = spec.picture;
      this.createBotAvatar = next.token;
    } else if (mode === 'emoji') {
      this.createBotAvatar = spec.isFace ? '' : spec.custom;
    }
  }

  private setCreateBotShape(shape: string): void {
    const seed = this.createBotName.trim() || 'new';
    const spec = BotAvatarSpec.resolve(this.createBotAvatar, seed);
    const next = new BotAvatarSpec();
    next.shape = shape;
    next.expr = spec.isFace ? spec.expr : 'calm';
    next.picture = spec.picture;
    this.createBotAvatar = next.token;
    this.createBotAvatarMode = 'face';
  }

  private setCreateBotExpr(expr: string): void {
    const seed = this.createBotName.trim() || 'new';
    const spec = BotAvatarSpec.resolve(this.createBotAvatar, seed);
    const next = new BotAvatarSpec();
    next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(seed);
    next.expr = expr;
    next.picture = spec.picture;
    this.createBotAvatar = next.token;
    this.createBotAvatarMode = 'face';
  }

  private randomizeCreateBotAvatar(): void {
    const next = new BotAvatarSpec();
    next.shape = BotAvatarShapes.ALL[Math.floor(Math.random() * BotAvatarShapes.ALL.length)];
    next.expr = BotAvatarExprs.ALL[Math.floor(Math.random() * BotAvatarExprs.ALL.length)];
    this.createBotAvatar = next.token;
    this.createBotColor = BotAvatarColors.ALL[Math.floor(Math.random() * BotAvatarColors.ALL.length)];
    this.createBotAvatarMode = 'face';
  }

  private chooseCreateBotPhoto(): void {
    const client = this.client;
    if (client === undefined || this.pickingBotPhoto || this.createBotBusy) return;
    this.pickingBotPhoto = true;
    this.createBotError = '';
    ImagePicker.pick().then((picked: PickedImage | undefined) => {
      if (picked === undefined) { this.pickingBotPhoto = false; return; }
      client.saveBotPicture(picked.data).then((id: string) => {
        const seed = this.createBotName.trim() || 'new';
        const spec = BotAvatarSpec.resolve(this.createBotAvatar, seed);
        const next = new BotAvatarSpec();
        next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(seed);
        next.expr = spec.isFace ? spec.expr : 'calm';
        next.picture = id;
        if (this.createBotAvatarMode === 'picture') this.createBotAvatar = next.token;
        this.pickingBotPhoto = false;
      }).catch((error: Error) => {
        this.pickingBotPhoto = false;
        this.createBotError = error.message;
      });
    }).catch((error: Error) => {
      this.pickingBotPhoto = false;
      this.createBotError = error.message;
    });
  }

  private goalTaskListHeight(): number {
    if (this.windowHeight <= 0) return 240;
    return Math.max(96, (this.windowHeight - this.keyboardHeight) * 0.4);
  }

  private listenForKeyboard(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    window.getLastWindow(context).then((main: window.Window) => {
      if (!this.active) return;
      this.mainWindow = main;
      try {
        this.windowHeight = Math.max(0, this.getUIContext().px2vp(main.getWindowProperties().windowRect.height));
      } catch (_) {
        this.windowHeight = 0;
      }
      this.keyboardListener = (height: number): void => {
        if (!this.active) return;
        this.keyboardHeight = Math.max(0, this.getUIContext().px2vp(height));
      };
      try {
        main.on('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
        this.keyboardListener = undefined;
      }
    }).catch(() => { this.keyboardListener = undefined; });
  }

  private stopListeningForKeyboard(): void {
    if (this.mainWindow !== undefined && this.keyboardListener !== undefined) {
      try { this.mainWindow.off('keyboardHeightChange', this.keyboardListener); } catch (_) {}
    }
    this.keyboardListener = undefined;
    this.mainWindow = undefined;
    this.keyboardHeight = 0;
  }

  private doneTasks(goal: BotGoal): number {
    return goal.tasks.filter((task: BotGoalTask) => task.status === 'done').length;
  }

  private goalStatus(status: string): string {
    switch (status) {
      case 'planning': return this.zh ? '规划中' : 'Planning';
      case 'awaiting_plan_ok': return this.zh ? '等待确认' : 'Awaiting approval';
      case 'executing': return this.zh ? '进行中' : 'In progress';
      case 'done': return this.zh ? '已完成' : 'Done';
      case 'cancelled': return this.zh ? '已取消' : 'Cancelled';
      default: return status;
    }
  }

  private memberName(room: BotRoom, botId: string): string {
    const member = room.members.find((row: BotRoomMember) => row.botId === botId);
    return member === undefined ? botId : member.name;
  }

  private openGoalEditor(goal: BotGoal | undefined): void {
    this.goalTitle = goal?.title ?? '';
    this.goalObjective = goal?.objective ?? '';
    this.criteriaText = goal?.acceptanceCriteria.join('\n') ?? '';
    this.error = '';
    this.sheetMode = 'goal';
  }

  private openTaskEditor(room: BotRoom): void {
    this.taskTitle = '';
    this.taskDescription = '';
    this.taskOwnerBotId = room.members[0]?.botId ?? '';
    this.error = '';
    this.sheetMode = 'task';
  }

  private saveGoal(room: BotRoom): void {
    const client = this.client;
    if (client === undefined || this.busy || this.goalTitle.trim().length === 0) { return; }
    const criteria = this.criteriaText.split('\n').map((line: string) => line.trim())
      .filter((line: string) => line.length > 0);
    this.busy = true;
    this.error = '';
    client.setRoomGoal(room.threadId, this.goalTitle.trim(), this.goalObjective.trim(), criteria)
      .then(() => this.refreshRoom(room.threadId))
      .then(() => { this.sheetMode = ''; })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private saveTask(room: BotRoom): void {
    const client = this.client;
    if (client === undefined || this.busy || this.taskTitle.trim().length === 0 || this.taskOwnerBotId.length === 0) { return; }
    this.busy = true;
    this.error = '';
    client.addRoomGoalTask(room.threadId, this.taskTitle.trim(), this.taskDescription.trim(), this.taskOwnerBotId)
      .then(() => this.refreshRoom(room.threadId))
      .then(() => { this.sheetMode = ''; })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private startGoal(room: BotRoom): void {
    const client = this.client;
    if (client === undefined) { return; }
    this.runGoalAction(room, () => client.startRoomGoal(room.threadId).then(() => {}));
  }

  private setGoalStatus(room: BotRoom, status: string): void {
    const client = this.client;
    if (client === undefined) { return; }
    this.runGoalAction(room, () => client.updateRoomGoalStatus(room.threadId, status).then(() => {}));
  }

  private completeTask(room: BotRoom, task: BotGoalTask): void {
    const client = this.client;
    if (client === undefined) { return; }
    this.runGoalAction(room, () => client.updateRoomGoalTask(room.threadId, task.id, 'done').then(() => {}));
  }

  private runGoalAction(room: BotRoom, action: () => Promise<void>): void {
    if (this.busy) { return; }
    this.busy = true;
    this.error = '';
    action().then(() => this.refreshRoom(room.threadId))
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private async refreshRoom(threadId: string): Promise<void> {
    const client = this.client;
    if (client === undefined) { return; }
    const rooms = await client.rooms();
    const room = rooms.find((row: BotRoom) => row.threadId === threadId);
    if (room !== undefined) { this.onRoomUpdated?.(room); }
  }

  private togglePause(room: BotRoom): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    this.error = '';
    const change = room.paused ? client.resumeRoom(room.threadId) : client.pauseRoom(room.threadId);
    change.then((updated: BotRoom) => { this.onRoomUpdated?.(updated); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private add(room: BotRoom, bot: PersonalBot): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.runRoomAction(() => client.addRoomMember(room.threadId, bot.id));
  }

  private remove(room: BotRoom, member: BotRoomMember): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.runRoomAction(() => client.removeRoomMember(room.threadId, member.botId));
  }

  private runRoomAction(action: () => Promise<BotRoom>): void {
    this.busy = true;
    this.error = '';
    action().then((updated: BotRoom) => { this.onRoomUpdated?.(updated); })
      .catch((error: Error) => { this.error = error.message; })
      .finally(() => { this.busy = false; });
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
  private accent(): string { return this.dark ? Palette.primaryDark : Palette.primary; }
}
