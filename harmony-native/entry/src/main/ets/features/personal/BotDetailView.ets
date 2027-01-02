import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import { ModelInfo } from '../../core/networking/AlmaApi';
import { ImagePicker, PickedImage } from '../../platform/ImagePicker';
import {
  BotAvatarColors,
  BotAvatarExprs,
  BotAvatarShapes,
  BotAvatarSpec,
  BotPastChat,
  BotProfileDraft,
  BotRoomModels,
  PersonalBotRunContext,
  PersonalBot
} from '../../core/personal/PersonalModels';
import { LengthMetrics } from '@kit.ArkUI';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { BotAvatarView } from './BotAvatarView';
import { BotRoutinesSection } from './BotRoutinesSection';
import { BotMembershipSection } from './BotMembershipSection';
import { BotPromptFilesSection } from './BotPromptFilesSection';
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
  bots: PersonalBot[] = [];
  models: ModelInfo[] = [];
  runContext: PersonalBotRunContext = new PersonalBotRunContext();
  dark: boolean = false;
  onBack: (() => void) | undefined = undefined;
  onUpdated: ((bot: PersonalBot) => void) | undefined = undefined;
  onOpenThread: ((threadId: string, title?: string) => void) | undefined = undefined;
  onNewRoom: ((botId: string) => void) | undefined = undefined;

  @State private current: PersonalBot = new PersonalBot();
  @State private name: string = '';
  @State private title: string = '';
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
  private zh: boolean = false;
  private modeChosen: boolean = false;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.current = this.bot;
    this.resetFrom(this.bot);
  }

  private resetFrom(bot: PersonalBot): void {
    this.name = bot.name;
    this.title = bot.title;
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

  private effectiveRuns(): string | undefined {
    const threadModel = this.runContext.threadModels.get(this.current.threadId);
    const key = BotRoomModels.key(this.model, threadModel, this.runContext.defaultModel);
    return BotRoomModels.runs(this.current.name, key, this.models);
  }

  private activeColor(): string {
    return this.color.trim().length > 0 ? this.color.trim() : BotAvatarColors.DEFAULT;
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true, tint: this.color_(), dark: this.dark, label: 'Back', onTap: () => { this.onBack?.(); } })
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
          BotPromptFilesSection({ botId: this.current.id, client: this.client, dark: this.dark, zh: this.zh })
          BotMembershipSection({ bot: this.current, client: this.client, bots: this.bots, dark: this.dark, zh: this.zh })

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
      if (this.effectiveRuns() !== undefined) {
        Text(this.effectiveRuns() ?? '').fontSize(Tokens.textCaption).fontColor(this.color_()).width('100%')
      }
      this.field(this.zh ? '名字' : 'Name', this.name, false, (value: string) => { this.name = value; })
      this.field(this.zh ? '岗位' : 'Position', this.title, false, (value: string) => { this.title = value; })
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
    draft.title = this.title;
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
