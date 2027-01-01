import { BotsClient } from '../../core/networking/BotsClient';
import { BotChannelBinding, BotGroupMembership, GroupTarget, PersonalBot } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

/** Bind a bot to external chats and manage its group chat memberships. */
@Component
export struct BotMembershipSection {
  @Prop bot: PersonalBot = new PersonalBot();
  client: BotsClient | undefined = undefined;
  bots: PersonalBot[] = [];
  dark: boolean = false;
  zh: boolean = false;

  @State private channels: BotChannelBinding[] = [];
  @State private groups: BotGroupMembership[] = [];
  @State private targets: GroupTarget[] = [];
  @State private bindings: BotChannelBinding[] = [];
  @State private showBind: boolean = false;
  @State private showJoin: boolean = false;
  @State private showManual: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private mode: string = 'on_mention';
  @State private platform: string = 'telegram';
  @State private targetId: string = '';
  @State private targetName: string = '';
  @State private manualChannelName: string = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    Column({ space: Tokens.spaceMd }) {
      Column({ space: Tokens.spaceSm }) {
        Text(this.zh ? '频道' : 'Channels').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
        if (this.channels.length === 0) {
          Text(this.zh ? '还没有绑定聊天。' : 'No chats are bound yet.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        }
        ForEach(this.channels, (channel: BotChannelBinding) => {
          Row({ space: Tokens.spaceSm }) {
            Column({ space: 2 }) {
              Text(channel.displayName).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(1)
              Text(this.platformLabel(channel.platform)).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button(this.busy ? '…' : (this.zh ? '解绑' : 'Unbind'))
              .fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
              .backgroundColor(Color.Transparent).enabled(!this.busy)
              .onClick(() => { this.unbind(channel); })
          }.width('100%').padding({ top: 5, bottom: 5 })
        }, (channel: BotChannelBinding) => channel.id)
        Button(this.zh ? '绑定聊天' : 'Bind a Chat')
          .height(38).borderRadius(10).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.primaryDark : Palette.primary).backgroundColor(this.surface())
          .enabled(!this.busy && this.client !== undefined).onClick(() => { this.openBind(); })
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)

      Column({ space: Tokens.spaceSm }) {
        Text(this.zh ? '群聊成员' : 'Group Chat Memberships')
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
        Text(this.zh ? '将 Bot 加入 Alma Team 频道或外部群聊。' : 'Join this bot to Alma Team channels or external group chats.')
          .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        if (this.groups.length === 0) {
          Text(this.zh ? '尚未加入群聊。' : 'Not joined to any group chats.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        }
        ForEach(this.groups, (group: BotGroupMembership) => {
          Row({ space: Tokens.spaceSm }) {
            Column({ space: 2 }) {
              Text(group.targetName).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).maxLines(1)
              Text(`${this.platformLabel(group.platform)} · ${this.modeLabel(group.mode)}`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button(this.busy ? '…' : (this.zh ? '退出' : 'Leave'))
              .fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
              .backgroundColor(Color.Transparent).enabled(!this.busy)
              .onClick(() => { this.leave(group); })
          }.width('100%').padding({ top: 5, bottom: 5 })
        }, (group: BotGroupMembership) => group.id)
        Button(this.zh ? '加入群聊' : 'Join Group Chat')
          .height(38).borderRadius(10).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.primaryDark : Palette.primary).backgroundColor(this.surface())
          .enabled(!this.busy && this.client !== undefined).onClick(() => { this.openJoin(); })
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).width('100%')
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
    .bindSheet($$this.showBind, this.bindChatSheetContent(), {
      detents: [SheetSize.LARGE], showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) action.dismiss(); }
    })
    .bindSheet($$this.showJoin, this.joinSheet(), {
      detents: [SheetSize.LARGE], showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onWillDismiss: (action: DismissSheetAction) => { if (!this.busy) action.dismiss(); }
    })
  }

  @Builder
  private bindChatSheetContent() {
    Column({ space: Tokens.spaceSm }) {
      this.sheetHeader(this.zh ? '绑定聊天' : 'Bind a Chat', () => { this.showBind = false; })
      if (this.error.length > 0) this.errorLine()
      Scroll() {
        Column({ space: Tokens.spaceSm }) {
          if (this.bindableTargets().length === 0) {
            Text(this.zh ? '请先在 Telegram、Discord、Feishu 或 WeChat 联系 Bot。' : 'No chats yet — message the Telegram, Discord, Feishu or WeChat bot first.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').padding(Tokens.spaceSm)
          }
          ForEach(this.bindableTargets(), (target: GroupTarget) => {
            this.targetRow(target, this.bindingOwner(target), () => { this.bind(target.platform, target.targetId, target.targetName); })
          }, (target: GroupTarget) => target.id)
          Column({ space: Tokens.spaceSm }) {
            Button(this.zh ? '按聊天 ID 添加…' : 'Add by chat ID…')
              .height(38).fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.surface())
              .enabled(!this.busy).onClick(() => { this.showManual = !this.showManual; })
            if (this.showManual) {
              this.platformPicker()
              TextInput({ text: this.targetId, placeholder: this.zh ? '聊天 ID' : 'Chat ID' })
                .fontColor(this.ink()).backgroundColor(this.surface()).enabled(!this.busy)
                .onChange((value: string) => { this.targetId = value; })
              TextInput({ text: this.manualChannelName, placeholder: this.zh ? '显示名称（可选）' : 'Display name (optional)' })
                .fontColor(this.ink()).backgroundColor(this.surface()).enabled(!this.busy)
                .onChange((value: string) => { this.manualChannelName = value; })
              Button(this.zh ? '绑定' : 'Bind')
                .height(40).fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
                .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
                .enabled(!this.busy && this.targetId.trim().length > 0)
                .onClick(() => { this.bind(this.platform, this.targetId.trim(), this.manualChannelName.trim()); })
            }
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private joinSheet() {
    Column({ space: Tokens.spaceSm }) {
      this.sheetHeader(this.zh ? '加入群聊' : 'Join Group Chat', () => { this.showJoin = false; })
      if (this.error.length > 0) this.errorLine()
      Scroll() {
        Column({ space: Tokens.spaceSm }) {
          Column({ space: Tokens.spaceXs }) {
            Text(this.zh ? '参与方式' : 'Participation Mode').fontSize(Tokens.textCaption).fontColor(this.secondary())
            Row({ space: Tokens.spaceXs }) {
              this.modeButton('on_mention', this.zh ? '提及时' : 'On @mention')
              this.modeButton('active', this.zh ? '活跃' : 'Active')
              this.modeButton('silent', this.zh ? '静默' : 'Silent')
            }.width('100%')
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
          if (this.targets.length > 0) {
            Column({ space: Tokens.spaceSm }) {
              Text(this.zh ? '已知群聊和 Team 频道' : 'Known Groups & Team Channels')
                .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
              ForEach(this.targets, (target: GroupTarget) => {
                this.targetRow(target, `${this.platformLabel(target.platform)} · ${this.targetKindLabel(target.targetKind)}`,
                  () => { this.join(target.targetKind, target.platform, target.targetId, target.targetName); })
              }, (target: GroupTarget) => target.id)
            }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
          }
          Column({ space: Tokens.spaceSm }) {
            Text(this.zh ? '按 ID 加入外部群聊' : 'External Group by ID')
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
            this.platformPicker()
            TextInput({ text: this.targetId, placeholder: this.zh ? '聊天 / 频道 ID' : 'Chat / Channel ID' })
              .fontColor(this.ink()).backgroundColor(this.surface()).enabled(!this.busy)
              .onChange((value: string) => { this.targetId = value; })
            TextInput({ text: this.targetName, placeholder: this.zh ? '显示名称（可选）' : 'Display name (optional)' })
              .fontColor(this.ink()).backgroundColor(this.surface()).enabled(!this.busy)
              .onChange((value: string) => { this.targetName = value; })
            Button(this.zh ? '加入群聊' : 'Join Group')
              .height(40).fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
              .enabled(!this.busy && this.targetId.trim().length > 0)
              .onClick(() => { this.join('external_group', this.platform, this.targetId.trim(), this.targetName.trim()); })
          }.width('100%').padding(Tokens.spaceMd).backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
        }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private sheetHeader(title: string, close: () => void) {
    Row() {
      Text(title).fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
      Button(this.zh ? '关闭' : 'Close').fontSize(Tokens.textCaption).fontColor(this.secondary()).backgroundColor(Color.Transparent)
        .enabled(!this.busy).onClick(close)
    }.width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceSm, top: Tokens.spaceMd, bottom: Tokens.spaceSm })
  }

  @Builder
  private errorLine() {
    Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
      .width('100%').padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
  }

  @Builder
  private targetRow(target: GroupTarget, subtitle: string, action: () => void) {
    Row({ space: Tokens.spaceSm }) {
      Column({ space: 2 }) {
        Text(target.targetName).fontSize(Tokens.textBody).fontColor(this.ink()).maxLines(1)
        Text(subtitle).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('＋').fontSize(18).fontColor(this.dark ? Palette.primaryDark : Palette.primary)
    }.width('100%').padding({ top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      .enabled(!this.busy).onClick(action)
  }

  @Builder
  private modeButton(mode: string, label: string) {
    Button(label).layoutWeight(1).height(34).fontSize(Tokens.textCaption).borderRadius(10)
      .fontColor(this.mode === mode ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.ink())
      .backgroundColor(this.mode === mode ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy).onClick(() => { this.mode = mode; })
  }

  @Builder
  private platformPicker() {
    Row({ space: Tokens.spaceXs }) {
      this.platformButton('telegram', 'Telegram')
      this.platformButton('discord', 'Discord')
      this.platformButton('feishu', this.zh ? '飞书' : 'Feishu')
      this.platformButton('weixin', this.zh ? '微信' : 'WeChat')
    }.width('100%')
  }

  @Builder
  private platformButton(platform: string, label: string) {
    Button(label).layoutWeight(1).height(32).fontSize(10).borderRadius(9)
      .fontColor(this.platform === platform ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground) : this.ink())
      .backgroundColor(this.platform === platform ? (this.dark ? Palette.primaryDark : Palette.primary) : this.surface())
      .enabled(!this.busy).onClick(() => { this.platform = platform; })
  }

  private async load(): Promise<void> {
    const client = this.client;
    if (client === undefined) return;
    try {
      const results = await Promise.all([client.botDetail(this.bot.id), client.groupTargets()]);
      if (!this.visible) return;
      this.channels = results[0].bot.channels;
      this.groups = results[0].groups;
      this.targets = results[1].targets;
      this.bindings = results[1].bindings;
    } catch (error) {
      if (this.visible) this.error = (error as Error).message;
    }
  }

  private bindableTargets(): GroupTarget[] {
    return this.targets.filter((target: GroupTarget) => target.platform !== 'team' && target.targetKind !== 'team_channel' &&
      !this.channels.some((channel: BotChannelBinding) => channel.platform === target.platform && channel.chatId === target.targetId));
  }

  private bindingOwner(target: GroupTarget): string {
    const binding = this.bindings.find((row: BotChannelBinding) => row.platform === target.platform && row.chatId === target.targetId);
    if (binding === undefined || binding.botId.length === 0 || binding.botId === this.bot.id) return this.platformLabel(target.platform);
    const owner = this.bots.find((bot: PersonalBot) => bot.id === binding.botId);
    return `${this.platformLabel(target.platform)} · ${owner === undefined ? binding.botId : owner.name}`;
  }

  private async openBind(): Promise<void> {
    this.error = ''; this.targetId = ''; this.manualChannelName = ''; this.showManual = false;
    await this.load();
    this.showBind = true;
  }

  private async openJoin(): Promise<void> {
    this.error = ''; this.targetId = ''; this.targetName = ''; this.mode = 'on_mention'; this.platform = 'telegram';
    await this.load();
    this.showJoin = true;
  }

  private async bind(platform: string, chatId: string, name: string): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy || chatId.trim().length === 0) return;
    this.busy = true; this.error = '';
    try {
      await client.bindBotChannel(this.bot.id, platform, chatId.trim(), name.trim());
      await this.load();
      this.showBind = false;
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }

  private async unbind(channel: BotChannelBinding): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true; this.error = '';
    try {
      await client.unbindBotChannel(this.bot.id, channel.platform, channel.chatId);
      await this.load();
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }

  private async join(kind: string, platform: string, id: string, name: string): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy || id.trim().length === 0) return;
    this.busy = true; this.error = '';
    try {
      await client.joinBotGroup(this.bot.id, kind, platform, id.trim(), name.trim(), this.mode);
      this.targetId = ''; this.targetName = '';
      await this.load();
      this.showJoin = false;
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }

  private async leave(group: BotGroupMembership): Promise<void> {
    const client = this.client;
    if (client === undefined || this.busy) return;
    this.busy = true; this.error = '';
    try {
      await client.leaveBotGroup(this.bot.id, group.id);
      await this.load();
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }

  private platformLabel(platform: string): string {
    switch (platform) {
      case 'telegram': return 'Telegram';
      case 'discord': return 'Discord';
      case 'feishu': return this.zh ? '飞书' : 'Feishu';
      case 'lark': return 'Lark';
      case 'weixin': return this.zh ? '微信' : 'WeChat';
      case 'team': return 'Team';
      default: return platform;
    }
  }

  private targetKindLabel(kind: string): string {
    if (kind === 'team_channel') return this.zh ? 'Team 频道' : 'Team Channel';
    if (kind === 'external_group') return this.zh ? '外部群聊' : 'External Group';
    return kind;
  }

  private modeLabel(mode: string): string {
    if (mode === 'active') return this.zh ? '活跃' : 'Active';
    if (mode === 'silent') return this.zh ? '静默' : 'Silent';
    return this.zh ? '提及时' : 'On @mention';
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
  private card(): string { return this.dark ? '#242429' : '#f6f6f8'; }
}
