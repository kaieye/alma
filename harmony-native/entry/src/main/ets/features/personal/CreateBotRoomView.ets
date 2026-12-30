import { BotsClient } from '../../core/networking/BotsClient';
import { BotRoom, BotRoomSelection, PersonalBot } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';
import { BotAvatarView } from './BotAvatarView';

@Component
export struct CreateBotRoomView {
  client: BotsClient | undefined = undefined;
  bots: PersonalBot[] = [];
  preselected: string = '';
  dark: boolean = false;
  zh: boolean = false;
  onCancel: () => void = () => {};
  onCreated: (room: BotRoom) => void = () => {};

  @Link busy: boolean;
  @State private roomName: string = '';
  @State private selected: string[] = [];
  @State private error: string = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.selected = this.preselected.length > 0 ? [this.preselected] : [];
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        Button(this.zh ? '取消' : 'Cancel').fontColor(this.ink()).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(() => { this.onCancel(); })
        Text(this.zh ? '新建房间' : 'New Room')
          .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
          .layoutWeight(1).textAlign(TextAlign.Center)
        Button(this.zh ? '创建' : 'Create')
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .enabled(!this.busy && this.client !== undefined && this.members().length > 0)
          .onClick(() => { this.create(); })
      }.width('100%').padding(Tokens.spaceSm)
      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
          .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd })
      }
      Scroll() {
        Column({ space: Tokens.spaceMd }) {
          TextInput({ text: this.roomName, placeholder: this.suggestedTitle() || (this.zh ? '房间名称' : 'Room name') })
            .fontColor(this.ink()).backgroundColor(this.surface())
            .accessibilityText(this.zh ? '房间名称' : 'Room name')
            .onChange((value: string) => { this.roomName = value; })
          Text(this.zh ? '成员' : 'Members').fontSize(Tokens.textCaption).fontColor(this.secondary())
          ForEach(this.bots.filter((bot: PersonalBot) => bot.enabled), (bot: PersonalBot) => {
            this.memberRow(bot)
          }, (bot: PersonalBot) => bot.id)
        }.width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd).enabled(!this.busy)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%')
  }

  @Builder
  private memberRow(bot: PersonalBot) {
    Row({ space: Tokens.spaceSm }) {
      Row({ space: Tokens.spaceSm }) {
        BotAvatarView({ avatar: bot.avatar, name: bot.slug, color: bot.color, diameter: 32,
          dark: this.dark, client: this.client, fallbackBg: this.surface(), ink: this.ink() })
        Column({ space: 2 }) {
          Text(bot.name).fontSize(Tokens.textBody).fontColor(this.ink()).maxLines(1)
          Text('@' + bot.slug).fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 48 })
        .onClick(() => { this.setSelected(bot.id, !this.selected.includes(bot.id)); })
      Checkbox({ name: bot.id, group: 'room-members' })
        .select(this.selected.includes(bot.id)).selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
        .accessibilityText(bot.name)
        .onChange((selected: boolean) => { this.setSelected(bot.id, selected); })
    }.width('100%').constraintSize({ minHeight: 48 })
  }

  private setSelected(id: string, selected: boolean): void {
    if (this.busy || selected === this.selected.includes(id)) { return; }
    this.selected = selected ? this.selected.concat(id) : this.selected.filter((entry: string) => entry !== id);
  }

  private members(): PersonalBot[] {
    return BotRoomSelection.members(this.bots, this.selected);
  }

  private suggestedTitle(): string {
    return BotRoomSelection.title(this.members(), this.zh);
  }

  private async create(): Promise<void> {
    const client = this.client;
    const members = this.members();
    if (client === undefined || this.busy || members.length === 0) { return; }
    this.busy = true;
    this.error = '';
    try {
      const title = this.roomName.trim() || BotRoomSelection.title(members, this.zh);
      const room = await client.createRoom(title, members.map((bot: PersonalBot) => bot.id));
      if (this.visible) { this.onCreated(room); }
    } catch (error) {
      if (this.visible) { this.error = (error as Error).message; }
    } finally {
      this.busy = false;
    }
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
}
