import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { ImagePicker, PickedImage } from '../../platform/ImagePicker';
import {
  BotAvatarColors,
  BotAvatarExprs,
  BotAvatarShapes,
  BotAvatarSpec,
  BotChannelBinding,
  BotGroupMembership,
  GroupTarget,
  BotPastChat,
  BotGoal,
  BotGoalTask,
  BotRoom,
  BotRoomMember,
  BotProfileDraft,
  PersonalBot
} from '../../core/personal/PersonalModels';
import { LengthMetrics } from '@kit.ArkUI';
import { Palette, Tokens } from '../../design/Tokens';
import { BotAvatarView } from './BotAvatarView';
import { BotRoutinesSection } from './BotRoutinesSection';
import { PastChatsView } from './PastChatsView';

/**
 * One bot's page: avatar (geometric face, custom emoji, or picture),
 * profile fields and save — the port of iOS `BotDetailView`'s profile +
 * avatar sections and Android `BotDetailPage`. Every write goes through
 * `PUT /api/bots/:id`; a picked picture is squared by the host
 * (`POST /api/bots/pictures`) and its id appended to the face token.
 */
@Component
export struct BotDetailView {
  bot: PersonalBot = new PersonalBot();
  client: BotsClient | undefined = undefined;
  models: ModelInfo[] = [];
  dark: boolean = false;
  onBack: (() => void) | undefined = undefined;
  onUpdated: ((bot: PersonalBot) => void) | undefined = undefined;
  onOpenThread: ((threadId: string, title?: string) => void) | undefined = undefined;
  onNewRoom: ((botId: string) => void) | undefined = undefined;

  @State private current: PersonalBot = new PersonalBot();
  @State private name: string = '';
  @State private description: string = '';
  @State private model: string = '';
  @State private budgetText: string = '';
  @State private enabledDraft: boolean = true;
  @State private avatar: string = '';
  @State private color: string = '';
  @State private mode: string = 'face';
  @State private busy: boolean = false;
  @State private picking: boolean = false;
  @State private error: string = '';
  @State private message: string = '';
  @State private showPastChats: boolean = false;
  @State private detailLoaded: boolean = false;
  @State private soul: string = '';
  @State private userText: string = '';
  @State private hasUser: boolean = false;
  @State private showUser: boolean = false;
  @State private channels: BotChannelBinding[] = [];
  @State private groups: BotGroupMembership[] = [];
  @State private targets: GroupTarget[] = [];
  @State private groupMode: string = 'on_mention';
  @State private channelPlatform: string = 'feishu';
  @State private channelId: string = '';
  @State private channelName: string = '';
  @State private groupPlatform: string = 'telegram';
  @State private groupId: string = '';
  @State private groupName: string = '';
  private zh: boolean = false;
  private modeChosen: boolean = false;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.current = this.bot;
    this.resetFrom(this.bot);
    this.loadDetail();
  }

  private resetFrom(bot: PersonalBot): void {
    this.name = bot.name;
    this.description = bot.description;
    this.model = bot.model;
    this.budgetText = bot.dailyBudgetUsd === undefined ? '' : `${bot.dailyBudgetUsd}`;
    this.enabledDraft = bot.enabled;
    this.avatar = bot.avatar;
    this.color = bot.color.length > 0 ? bot.color : BotAvatarColors.DEFAULT;
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    if (!this.modeChosen) {
      this.mode = !spec.isFace ? 'emoji' : (spec.picture.length > 0 ? 'picture' : 'face');
    }
  }

  private seed(): string {
    return this.current.slug.length > 0 ? this.current.slug : this.current.id;
  }

  private activeColor(): string {
    return this.color.trim().length > 0 ? this.color.trim() : BotAvatarColors.DEFAULT;
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        Button('‹')
          .fontSize(22).width(36).height(36).borderRadius(18)
          .fontColor(this.color_()).backgroundColor(Color.Transparent)
          .onClick(() => { this.onBack?.(); })
        Text(this.current.name)
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.color_())
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          if (this.error.length > 0) {
            Text(this.error).fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          }
          if (this.message.length > 0) {
            Text(this.message).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }

          // Open 1:1 chat / new chat — iOS `Open 1:1 Chat with …` + `New Chat`.
          Row({ space: Tokens.spaceSm }) {
            Button(this.enabledDraft ? (this.zh ? `和 ${this.name} 聊天` : `Open 1:1 Chat with ${this.name}`) : (this.zh ? '已停用' : 'Disabled'))
              .layoutWeight(1).height(42).borderRadius(12)
              .fontSize(Tokens.textBody)
              .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
              .enabled(!this.busy && this.enabledDraft)
              .onClick(() => { this.openChat(false); })
            Button(this.zh ? '新对话' : 'New chat')
              .height(42).borderRadius(12).fontSize(Tokens.textCaption)
              .fontColor(this.color_()).backgroundColor(this.surface())
              .enabled(!this.busy && this.enabledDraft)
              .onClick(() => { this.openChat(true); })
          }.width('100%')

          Row({ space: Tokens.spaceSm }) {
            Button(this.zh ? '过往对话' : 'Past Chats')
              .height(38).fontSize(Tokens.textCaption).fontColor(this.color_()).backgroundColor(this.surface())
              .enabled(!this.busy && this.client !== undefined).onClick(() => { this.showPastChats = true; })
            if (this.onNewRoom !== undefined && this.current.enabled) {
              Button(this.zh ? '新建房间' : 'New Room')
                .height(38).fontSize(Tokens.textCaption).fontColor(this.color_()).backgroundColor(this.surface())
                .enabled(!this.busy && this.client !== undefined).onClick(() => { this.onNewRoom?.(this.current.id); })
            }
          }.width('100%')
          BotRoutinesSection({ bot: this.current, client: this.client, models: this.models, dark: this.dark, zh: this.zh })
          this.avatarSection()
          this.profileSection()
          this.soulSection()
          if (this.detailLoaded && this.hasUser) {
            this.userSection()
          }
          this.channelsSection()
          this.groupsSection()

          if (!this.current.isDefault) {
            Button(this.zh ? '删除 Bot' : 'Delete Bot')
              .height(44).width('100%').borderRadius(12)
              .fontSize(Tokens.textBody)
              .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
              .backgroundColor(this.surface())
              .enabled(!this.busy)
              .onClick(() => { this.confirmDelete(); })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    .bindSheet($$this.showPastChats, this.pastChats(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background
    })
  }

  @Builder
  private pastChats() {
    PastChatsView({
      bot: this.current,
      client: this.client,
      dark: this.dark,
      zh: this.zh,
      onOpen: (chat: BotPastChat) => {
        this.showPastChats = false;
        this.onOpenThread?.(chat.id, chat.title);
      }
    })
  }

  @Builder
  private avatarSection() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '头像' : 'Avatar')
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.color_()).width('100%')
      Row({ space: Tokens.spaceMd }) {
        BotAvatarView({
          avatar: this.avatar,
          name: this.seed(),
          color: this.activeColor(),
          diameter: 48,
          dark: this.dark,
          client: this.client,
          fallbackBg: this.dark ? '#393940' : '#e8e8ec',
          ink: this.color_()
        })
        Row({ space: Tokens.spaceXs }) {
          this.modeButton('face', this.zh ? '几何' : 'Geometric')
          this.modeButton('emoji', this.zh ? 'Emoji' : 'Emoji')
          this.modeButton('picture', this.zh ? '照片' : 'Photo')
        }.layoutWeight(1)
      }.width('100%')

      if (this.mode === 'face') {
        Text(this.zh ? '形状' : 'Shape')
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
          ForEach(BotAvatarShapes.ALL, (shape: string) => {
            this.shapeChip(shape)
          }, (shape: string) => shape)
        }.width('100%')
        Text(this.zh ? '表情' : 'Expression')
          .fontSize(Tokens.textCaption).fontColor(this.secondary())
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
          ForEach(BotAvatarExprs.ALL, (expr: string) => {
            this.exprChip(expr)
          }, (expr: string) => expr)
        }.width('100%')
        Button(this.zh ? '随机' : 'Randomize')
          .height(36).borderRadius(10).fontSize(Tokens.textCaption)
          .fontColor(this.color_()).backgroundColor(this.surface())
          .enabled(!this.busy)
          .onClick(() => { this.randomize(); })
      } else if (this.mode === 'emoji') {
        TextInput({ placeholder: this.zh ? '自定义 emoji' : 'Custom emoji (optional)', text: this.avatar })
          .width('100%').height(40).borderRadius(10)
          .fontColor(this.color_()).backgroundColor(this.surface())
          .onChange((value: string) => {
            this.avatar = value;
            this.modeChosen = true;
          })
      } else {
        Row({ space: Tokens.spaceSm }) {
          Button(this.picking ? (this.zh ? '保存中…' : 'Choosing…') : (this.zh ? '选择照片' : 'Choose Photo'))
            .height(36).borderRadius(10).fontSize(Tokens.textCaption)
            .fontColor(this.color_()).backgroundColor(this.surface())
            .enabled(!this.busy && !this.picking)
            .onClick(() => { this.choosePhoto(); })
          if (this.picking) {
            LoadingProgress().width(18).height(18)
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }

      Text(this.zh ? '颜色' : 'Color')
        .fontSize(Tokens.textCaption).fontColor(this.secondary())
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(BotAvatarColors.ALL, (swatch: string) => {
          Text('')
            .width(24).height(24).borderRadius(12)
            .backgroundColor(swatch)
            .border({
              width: this.activeColor().toLowerCase() === swatch ? 2 : 1,
              color: this.activeColor().toLowerCase() === swatch ? this.color_() : (this.dark ? Palette.borderDark : Palette.border)
            })
            .margin({ right: 8, bottom: 8 })
            .onClick(() => { this.color = swatch; })
        }, (swatch: string) => swatch)
      }.width('100%')
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private modeButton(mode: string, label: string) {
    Button(label)
      .fontSize(Tokens.textCaption).height(34).borderRadius(9).layoutWeight(1)
      .fontColor(this.mode === mode ? Palette.primaryForeground : this.secondary())
      .backgroundColor(this.mode === mode ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy)
      .onClick(() => { this.setMode(mode); })
  }

  @Builder
  private shapeChip(shape: string) {
    Button(shape)
      .fontSize(Tokens.textCaption).height(34).borderRadius(9)
      .fontColor(this.shapeSelected(shape) ? Palette.primaryForeground : this.color_())
      .backgroundColor(this.shapeSelected(shape) ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .border({ width: 1, color: this.dark ? Palette.borderDark : Palette.border })
      .enabled(!this.busy)
      .onClick(() => { this.setShape(shape); })
  }

  @Builder
  private exprChip(expr: string) {
    Button(expr)
      .fontSize(Tokens.textCaption).height(34).borderRadius(9)
      .fontColor(this.exprSelected(expr) ? Palette.primaryForeground : this.color_())
      .backgroundColor(this.exprSelected(expr) ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .border({ width: 1, color: this.dark ? Palette.borderDark : Palette.border })
      .enabled(!this.busy)
      .onClick(() => { this.setExpr(expr); })
  }

  @Builder
  private profileSection() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '资料' : 'Profile')
        .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.color_()).width('100%')
      this.field(this.zh ? '名字' : 'Name', this.name, false, (value: string) => { this.name = value; })
      TextArea({ placeholder: this.zh ? '描述' : 'Description', text: this.description })
        .width('100%').height(72).borderRadius(10)
        .fontSize(Tokens.textBody).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy)
        .onChange((value: string) => { this.description = value; })
      this.field(this.zh ? '模型覆盖（可选）' : 'Model override (optional)', this.model, false, (value: string) => { this.model = value; })
      this.field(this.zh ? '每日预算 USD（留空继承）' : 'Daily budget USD (empty = inherit)', this.budgetText, true, (value: string) => { this.budgetText = value; })
      if (!this.current.isDefault) {
        Row({ space: Tokens.spaceSm }) {
          Text(this.zh ? '启用' : 'Enabled')
            .fontSize(Tokens.textBody).fontColor(this.color_()).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.enabledDraft })
            .selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
            .enabled(!this.busy)
            .onChange((on: boolean) => { this.enabledDraft = on; })
        }.width('100%')
      }
      Button(this.busy ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存资料' : 'Save Profile'))
        .width('100%').height(44).borderRadius(12)
        .fontSize(Tokens.textBody)
        .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
        .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
        .enabled(!this.busy)
        .onClick(() => { this.saveProfile(); })
    }
    .width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private soulSection() {
    Column({ space: Tokens.spaceSm }) {
      Text('SOUL.md').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.color_()).width('100%')
      if (!this.detailLoaded) {
        LoadingProgress().width(20).height(20)
      } else {
        TextArea({ placeholder: this.zh ? 'Bot 身份与规则' : 'Bot Identity & Rules', text: this.soul })
          .width('100%').height(150).borderRadius(10).fontSize(Tokens.textBody)
          .fontColor(this.color_()).backgroundColor(this.surface()).enabled(!this.busy)
          .onChange((value: string) => { this.soul = value; })
        Button(this.busy ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存 SOUL' : 'Save SOUL'))
          .width('100%').height(42).borderRadius(10).fontSize(Tokens.textBody)
          .fontColor(this.color_()).backgroundColor(this.surface()).enabled(!this.busy)
          .onClick(() => { this.saveSoul(); })
      }
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private userSection() {
    Column({ space: Tokens.spaceSm }) {
      Row() {
        Text('Who it talks with (USER.md)').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
          .fontColor(this.color_()).layoutWeight(1)
        Button(this.showUser ? '⌃' : '⌄').width(32).height(32).backgroundColor(Color.Transparent)
          .fontColor(this.secondary()).onClick(() => { this.showUser = !this.showUser; })
      }.width('100%')
      if (this.showUser) {
        TextArea({ placeholder: 'Their name, how to address them… Empty: your own profile.', text: this.userText })
          .width('100%').height(92).borderRadius(10).fontSize(Tokens.textBody)
          .fontColor(this.color_()).backgroundColor(this.surface()).enabled(!this.busy)
          .onChange((value: string) => { this.userText = value; })
        Button(this.busy ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存' : 'Save'))
          .width('100%').height(42).borderRadius(10).fontSize(Tokens.textBody)
          .fontColor(this.color_()).backgroundColor(this.surface()).enabled(!this.busy)
          .onClick(() => { this.saveUser(); })
      }
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private channelsSection() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '频道' : 'Channels').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
        .fontColor(this.color_()).width('100%')
      Text(this.zh ? '这里的聊天会继续使用此 Bot 在 Alma 中的对话。' : "Chats here continue this bot's conversation in Alma — one context everywhere.")
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      ForEach(this.channels, (channel: BotChannelBinding) => {
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 2 }) {
            Text(channel.name.length > 0 ? channel.name : channel.chatId).fontSize(Tokens.textBody)
              .fontColor(this.color_()).maxLines(1).layoutWeight(1)
            Text(channel.platform).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.zh ? '解绑' : 'Unbind').fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
            .backgroundColor(Color.Transparent).enabled(!this.busy)
            .onClick(() => { this.unbindChannel(channel); })
        }.width('100%').constraintSize({ minHeight: 44 })
      }, (channel: BotChannelBinding) => channel.id)
      if (this.bindableTargets().length === 0) {
        Text(this.zh ? '没有可绑定的已知聊天。' : 'No known chats to bind.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      } else {
        ForEach(this.bindableTargets(), (target: GroupTarget) => {
          Button(`${this.zh ? '绑定' : 'Bind'} · ${target.targetName} · ${target.platform}`)
            .width('100%').height(40).fontSize(Tokens.textCaption).fontColor(this.color_())
            .backgroundColor(this.surface()).enabled(!this.busy)
            .onClick(() => { this.bindChannel(target); })
        }, (target: GroupTarget) => target.id)
      }
      Text(this.zh ? '按聊天 ID 添加' : 'Add by chat ID…').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      this.platformChoices(['telegram', 'discord', 'feishu', 'lark', 'weixin'], this.channelPlatform, (platform: string) => {
        this.channelPlatform = platform;
      })
      TextInput({ placeholder: this.zh ? '聊天 ID' : 'Chat ID', text: this.channelId })
        .width('100%').height(40).borderRadius(10).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy).onChange((value: string) => { this.channelId = value; })
      TextInput({ placeholder: this.zh ? '显示名称（可选）' : 'Display name (optional)', text: this.channelName })
        .width('100%').height(40).borderRadius(10).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy).onChange((value: string) => { this.channelName = value; })
      Button(this.zh ? '绑定聊天' : 'Bind a Chat').width('100%').height(40).fontSize(Tokens.textCaption)
        .fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy && this.channelId.trim().length > 0).onClick(() => { this.bindManualChannel(); })
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private groupsSection() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '群聊成员关系' : 'Group Chat Memberships').fontSize(Tokens.textBody)
        .fontWeight(FontWeight.Medium).fontColor(this.color_()).width('100%')
      Text(this.zh ? '加入 Alma Team 频道或外部群聊。' : 'Join Alma Team channels or external group chats.')
        .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      Row({ space: Tokens.spaceXs }) {
        this.groupModeButton('on_mention', this.zh ? '@提及时' : 'On @mention')
        this.groupModeButton('active', this.zh ? '主动' : 'Active')
        this.groupModeButton('silent', this.zh ? '静默' : 'Silent')
      }.width('100%')
      if (this.groups.length === 0) {
        Text(this.zh ? '尚未加入群聊。' : 'Not joined to any group chats.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
      ForEach(this.groups, (membership: BotGroupMembership) => {
        Row({ space: Tokens.spaceSm }) {
          Column({ space: 2 }) {
            Text(membership.targetName).fontSize(Tokens.textBody).fontColor(this.color_()).maxLines(1)
            Text(`${membership.platform} · ${membership.mode}`).fontSize(Tokens.textCaption).fontColor(this.secondary())
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.zh ? '退出' : 'Leave').fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(() => { this.leaveGroup(membership); })
        }.width('100%').constraintSize({ minHeight: 44 })
      }, (membership: BotGroupMembership) => membership.id)
      ForEach(this.joinableTargets(), (target: GroupTarget) => {
        Button(`${this.zh ? '加入' : 'Join'} · ${target.targetName} · ${target.platform}`)
          .width('100%').height(40).fontSize(Tokens.textCaption).fontColor(this.color_())
          .backgroundColor(this.surface()).enabled(!this.busy)
          .onClick(() => { this.joinGroup(target); })
      }, (target: GroupTarget) => target.id)
      Text(this.zh ? '按 ID 加入外部群聊' : 'External Group by ID').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      this.platformChoices(['telegram', 'discord', 'feishu', 'weixin'], this.groupPlatform, (platform: string) => {
        this.groupPlatform = platform;
      })
      TextInput({ placeholder: this.zh ? '聊天或频道 ID' : 'Chat / Channel ID', text: this.groupId })
        .width('100%').height(40).borderRadius(10).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy).onChange((value: string) => { this.groupId = value; })
      TextInput({ placeholder: this.zh ? '显示名称（可选）' : 'Display name (optional)', text: this.groupName })
        .width('100%').height(40).borderRadius(10).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy).onChange((value: string) => { this.groupName = value; })
      Button(this.zh ? '加入群聊' : 'Join Group').width('100%').height(40).fontSize(Tokens.textCaption)
        .fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy && this.groupId.trim().length > 0).onClick(() => { this.joinManualGroup(); })
    }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private groupModeButton(mode: string, label: string) {
    Button(label).layoutWeight(1).height(34).borderRadius(9).fontSize(Tokens.textCaption)
      .fontColor(this.groupMode === mode ? Palette.primaryForeground : this.color_())
      .backgroundColor(this.groupMode === mode ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy).onClick(() => { this.groupMode = mode; })
  }

  @Builder
  private platformChoices(platforms: string[], selected: string, choose: (platform: string) => void) {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
      ForEach(platforms, (platform: string) => {
        Button(platform).height(32).borderRadius(9).fontSize(Tokens.textCaption)
          .fontColor(selected === platform ? Palette.primaryForeground : this.color_())
          .backgroundColor(selected === platform ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
          .enabled(!this.busy).onClick(() => { choose(platform); })
      }, (platform: string) => platform)
    }.width('100%')
  }

  private loadDetail(): void {
    const client = this.client;
    if (client === undefined) { return; }
    client.botDetail(this.current.id).then((detail) => {
      this.current = detail.bot;
      this.soul = detail.soul;
      this.userText = detail.user ?? '';
      this.hasUser = detail.user !== undefined && detail.user.length > 0;
      this.groups = detail.groups;
      this.channels = detail.bot.channels;
      this.detailLoaded = true;
    }).catch((error: Error) => {
      this.error = error.message;
      this.detailLoaded = true;
    });
    client.groupTargets().then((targets) => { this.targets = targets.targets; }).catch(() => { this.targets = []; });
  }

  private bindableTargets(): GroupTarget[] {
    return this.targets.filter((target: GroupTarget) => target.platform !== 'team' && target.targetKind !== 'team_channel'
      && !this.channels.some((channel: BotChannelBinding) => channel.platform === target.platform && channel.chatId === target.targetId));
  }

  private joinableTargets(): GroupTarget[] {
    return this.targets.filter((target: GroupTarget) => !this.groups.some((group: BotGroupMembership) =>
      group.platform === target.platform && group.targetId === target.targetId));
  }

  private saveSoul(): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.updateBotSoul(this.current.id, this.soul).then(() => {
      this.message = this.zh ? 'SOUL 已保存' : 'SOUL saved';
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private saveUser(): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.updateBotUser(this.current.id, this.userText).then(() => {
      this.hasUser = true;
      this.message = this.zh ? '已保存' : 'Saved';
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private bindManualChannel(): void {
    const client = this.client;
    const id = this.channelId.trim();
    if (client === undefined || this.busy || id.length === 0) { return; }
    this.busy = true;
    client.bindBotChannel(this.current.id, this.channelPlatform, id, this.channelName.trim()).then((bot: PersonalBot) => {
      this.current = bot;
      this.channels = bot.channels;
      this.channelId = '';
      this.channelName = '';
      this.onUpdated?.(bot);
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private unbindChannel(channel: BotChannelBinding): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.unbindBotChannel(this.current.id, channel.platform, channel.chatId).then(() => {
      this.channels = this.channels.filter((item: BotChannelBinding) => item.id !== channel.id);
      this.current.channels = this.channels;
      this.onUpdated?.(this.current);
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private bindChannel(target: GroupTarget): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.bindBotChannel(this.current.id, target.platform, target.targetId, target.targetName).then((bot: PersonalBot) => {
      this.current = bot;
      this.channels = bot.channels;
      this.onUpdated?.(bot);
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private joinGroup(target: GroupTarget): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.joinBotGroup(this.current.id, target, this.groupMode).then((membership: BotGroupMembership) => {
      this.groups = this.groups.filter((item: BotGroupMembership) => item.id !== membership.id).concat(membership);
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  private joinManualGroup(): void {
    const target = new GroupTarget();
    target.targetId = this.groupId.trim();
    target.targetName = this.groupName.trim() || target.targetId;
    target.targetKind = 'external_group';
    target.platform = this.groupPlatform;
    this.joinGroup(target);
    this.groupId = '';
    this.groupName = '';
  }

  private leaveGroup(membership: BotGroupMembership): void {
    const client = this.client;
    if (client === undefined || this.busy) { return; }
    this.busy = true;
    client.leaveBotGroup(this.current.id, membership.id).then(() => {
      this.groups = this.groups.filter((item: BotGroupMembership) => item.id !== membership.id);
      this.busy = false;
    }).catch((error: Error) => { this.error = error.message; this.busy = false; });
  }

  @Builder
  private field(label: string, value: string, decimal: boolean, onChange: (value: string) => void) {
    Column({ space: 4 }) {
      Text(label).fontSize(Tokens.textCaption).fontColor(this.secondary())
      TextInput({ placeholder: label, text: value })
        .width('100%').height(40).borderRadius(10)
        .type(decimal ? InputType.NUMBER_DECIMAL : InputType.Normal)
        .fontSize(Tokens.textBody).fontColor(this.color_()).backgroundColor(this.surface())
        .enabled(!this.busy)
        .onChange((next: string) => { onChange(next); })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private shapeSelected(shape: string): boolean {
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    return spec.isFace && spec.shape === shape;
  }

  private exprSelected(expr: string): boolean {
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    return spec.isFace && spec.expr === expr;
  }

  /** Switches the token between the three avatar modes (iOS `choose(_:)`). */
  private setMode(mode: string): void {
    if (mode === this.mode) {
      return;
    }
    this.mode = mode;
    this.modeChosen = true;
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    if (mode === 'face') {
      const next = new BotAvatarSpec();
      next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(this.seed());
      next.expr = spec.isFace ? spec.expr : 'calm';
      next.picture = spec.picture;
      this.avatar = next.token;
    } else if (mode === 'emoji') {
      // Keep the last custom glyph if there is one; otherwise clear to the field.
      this.avatar = spec.isFace ? '' : spec.custom;
    } else {
      const next = new BotAvatarSpec();
      next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(this.seed());
      next.expr = spec.isFace ? spec.expr : 'calm';
      next.picture = spec.picture;
      this.avatar = next.token;
    }
  }

  private setShape(shape: string): void {
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    const next = new BotAvatarSpec();
    next.shape = shape;
    next.expr = spec.isFace ? spec.expr : 'calm';
    next.picture = spec.picture;
    this.avatar = next.token;
    this.mode = 'face';
    this.modeChosen = true;
  }

  private setExpr(expr: string): void {
    const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
    const next = new BotAvatarSpec();
    next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(this.seed());
    next.expr = expr;
    next.picture = spec.picture;
    this.avatar = next.token;
    this.mode = 'face';
    this.modeChosen = true;
  }

  private randomize(): void {
    const shape = BotAvatarShapes.ALL[Math.floor(Math.random() * BotAvatarShapes.ALL.length)];
    const expr = BotAvatarExprs.ALL[Math.floor(Math.random() * BotAvatarExprs.ALL.length)];
    const tint = BotAvatarColors.ALL[Math.floor(Math.random() * BotAvatarColors.ALL.length)];
    const next = new BotAvatarSpec();
    next.shape = shape;
    next.expr = expr;
    this.avatar = next.token;
    this.color = tint;
    this.mode = 'face';
    this.modeChosen = true;
  }

  /** The system photo picker; the host squares and hashes the picture (iOS `use(_:)`). */
  private choosePhoto(): void {
    const client = this.client;
    if (client === undefined || this.picking || this.busy) {
      return;
    }
    this.picking = true;
    this.error = '';
    ImagePicker.pick().then((picked: PickedImage | undefined) => {
      if (picked === undefined) {
        this.picking = false;
        return;
      }
      client.saveBotPicture(picked.data).then((id: string) => {
        const spec = BotAvatarSpec.resolve(this.avatar, this.seed());
        const next = new BotAvatarSpec();
        next.shape = spec.isFace ? spec.shape : BotAvatarSpec.defaultShape(this.seed());
        next.expr = spec.isFace ? spec.expr : 'calm';
        next.picture = id;
        if (this.mode === 'picture') {
          this.avatar = next.token;
        }
        this.picking = false;
      }).catch((e: Error) => {
        this.picking = false;
        this.error = e.message;
      });
    }).catch((e: Error) => {
      this.picking = false;
      this.error = e.message;
    });
  }

  private openChat(fresh: boolean): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    if (!fresh && this.current.threadId.length > 0) {
      this.onOpenThread?.(this.current.threadId);
      return;
    }
    this.busy = true;
    this.error = '';
    const call = fresh ? client.newBotChat(this.current.id) : client.openBotChat(this.current.id);
    call.then((threadId: string) => {
      this.busy = false;
      this.onOpenThread?.(threadId);
    }).catch((e: Error) => {
      this.busy = false;
      this.error = e.message;
    });
  }

  private saveProfile(): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    const draft = new BotProfileDraft();
    draft.name = this.name;
    draft.avatar = this.avatar;
    draft.color = this.color;
    draft.description = this.description;
    draft.model = this.model;
    draft.budgetText = this.budgetText;
    draft.enabled = this.enabledDraft;
    if (draft.name.trim().length === 0) {
      this.error = this.zh ? '名字不能为空' : 'Bot name cannot be empty';
      return;
    }
    const trimmedBudget = draft.budgetText.trim();
    if (trimmedBudget.length > 0) {
      const value = Number(trimmedBudget);
      if (!Number.isFinite(value) || value < 0) {
        this.error = this.zh ? '预算必须是不小于 0 的数字' : 'Daily budget must be a number of 0 or more';
        return;
      }
    }
    this.busy = true;
    this.error = '';
    this.message = '';
    client.updateBot(this.current.id, draft).then((bot: PersonalBot) => {
      this.busy = false;
      this.current = bot;
      this.resetFrom(bot);
      this.message = this.zh ? '已保存' : 'Saved';
      this.onUpdated?.(bot);
    }).catch((e: Error) => {
      this.busy = false;
      this.error = e.message;
    });
  }

  private confirmDelete(): void {
    if (this.busy || this.current.isDefault) {
      return;
    }
    const name = this.current.name;
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: this.zh ? `删除「${name}」？` : `Delete “${name}”?`,
      message: this.zh ? '它会退出所在房间和群聊，1:1 会话保留在列表中。' : 'It leaves its rooms and group chats. Its 1:1 chat stays in your threads.',
      autoCancel: true,
      primaryButton: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      secondaryButton: {
        value: this.zh ? '删除' : 'Delete',
        fontColor: this.dark ? Palette.destructiveDark : Palette.destructive,
        action: () => {
          this.busy = true;
          this.error = '';
          client.deleteBot(this.current.id).then(() => {
            this.busy = false;
            this.onBack?.();
          }).catch((e: Error) => {
            this.busy = false;
            this.error = e.message;
          });
        }
      }
    });
  }

  private color_(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private card(): string {
    return this.dark ? '#242429' : '#f6f6f8';
  }

  private surface(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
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
                if (this.current.members.length > 1) {
                  Button(this.zh ? '移除' : 'Remove').fontSize(Tokens.textCaption)
                    .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).backgroundColor(Color.Transparent)
                    .enabled(!this.busy).onClick(() => { this.removeMember(member); })
                }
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
    if (client === undefined || this.busy || this.current.members.length <= 1) { return; }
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

  @Builder
  private field(label: string, value: string, onChange: (value: string) => void) {
    Column({ space: 4 }) {
      Text(label).fontSize(Tokens.textCaption).fontColor(this.secondary())
      TextInput({ placeholder: label, text: value })
        .width('100%').height(40).borderRadius(10)
        .type(InputType.Normal)
        .fontSize(Tokens.textBody).fontColor(this.ink()).backgroundColor(this.surface())
        .enabled(!this.busy)
        .onChange((next: string) => { onChange(next); })
    }.width('100%').alignItems(HorizontalAlign.Start)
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
