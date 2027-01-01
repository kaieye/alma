import { BotsClient } from '../../core/networking/BotsClient';
import { Palette, Tokens } from '../../design/Tokens';

/** Editors for the bot's SOUL.md and optional, bot-owned USER.md. */
@Component
export struct BotPromptFilesSection {
  botId: string = '';
  client: BotsClient | undefined = undefined;
  dark: boolean = false;
  zh: boolean = false;

  @State private soul: string = '';
  @State private user: string | undefined = undefined;
  @State private userExpanded: boolean = false;
  @State private loaded: boolean = false;
  @State private saving: string = '';
  @State private error: string = '';
  @State private message: string = '';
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
        Text('SOUL.md').fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).width('100%')
        if (!this.loaded) {
          Row() { LoadingProgress().width(22).height(22); Text(this.zh ? '正在加载…' : 'Loading…').fontSize(Tokens.textCaption).fontColor(this.secondary()).margin({ left: 8 }) }
            .width('100%').padding({ top: 14, bottom: 14 })
        } else {
          Text(this.zh ? 'Bot 的身份与规则' : 'Bot Identity & Rules')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
          TextArea({ text: this.soul, placeholder: this.zh ? '写下这个 Bot 的身份与规则' : 'Describe this bot’s identity and rules' })
            .width('100%').height(190).borderRadius(10).fontSize(Tokens.textCaption)
            .fontColor(this.ink()).backgroundColor(this.surface()).enabled(this.saving.length === 0)
            .onChange((value: string) => { this.soul = value; })
          Button(this.saving === 'soul' ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存 SOUL' : 'Save SOUL'))
            .height(38).borderRadius(10).fontSize(Tokens.textCaption)
            .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
            .enabled(this.saving.length === 0 && this.client !== undefined)
            .onClick(() => { this.saveSoul(); })
        }
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
      .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)

      if (this.user !== undefined) {
        Column({ space: Tokens.spaceSm }) {
          Row() {
            Text(this.zh ? '沟通对象（USER.md）' : 'Who it talks with (USER.md)')
              .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
            Button(this.userExpanded ? '⌃' : '⌄').fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .enabled(this.saving.length === 0).onClick(() => { this.userExpanded = !this.userExpanded; })
          }.width('100%')
          if (this.userExpanded) {
            Text(this.zh ? '留空时使用你的个人资料。' : 'Leave it empty to use your own profile.')
              .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
            TextArea({ text: this.user ?? '', placeholder: this.zh ? '姓名、称呼和偏好…' : 'Their name, how to address them, and preferences…' })
              .width('100%').height(112).borderRadius(10).fontSize(Tokens.textCaption)
              .fontColor(this.ink()).backgroundColor(this.surface()).enabled(this.saving.length === 0)
              .onChange((value: string) => { this.user = value; })
            Button(this.saving === 'user' ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存' : 'Save'))
              .height(38).borderRadius(10).fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
              .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
              .enabled(this.saving.length === 0 && this.client !== undefined)
              .onClick(() => { this.saveUser(); })
          }
        }
        .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
        .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
      }

      if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.destructiveDark : Palette.destructive).width('100%')
      }
      if (this.message.length > 0) {
        Text(this.message).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private async load(): Promise<void> {
    const client = this.client;
    if (client === undefined) { this.loaded = true; return; }
    this.error = '';
    try {
      const detail = await client.botDetail(this.botId);
      if (!this.visible) return;
      this.soul = detail.soul;
      this.user = detail.user;
      this.userExpanded = detail.user !== undefined && detail.user.length > 0;
    } catch (error) {
      if (this.visible) this.error = (error as Error).message;
    } finally {
      if (this.visible) this.loaded = true;
    }
  }

  private async saveSoul(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.saving.length > 0) return;
    this.saving = 'soul'; this.error = ''; this.message = '';
    try {
      await client.updateBotSoul(this.botId, this.soul);
      if (this.visible) this.message = this.zh ? 'SOUL 已保存' : 'SOUL saved';
    } catch (error) {
      if (this.visible) this.error = (error as Error).message;
    } finally {
      if (this.visible) this.saving = '';
    }
  }

  private async saveUser(): Promise<void> {
    const client = this.client;
    if (client === undefined || this.user === undefined || this.saving.length > 0) return;
    this.saving = 'user'; this.error = ''; this.message = '';
    try {
      await client.updateBotUser(this.botId, this.user);
      if (this.visible) this.message = this.zh ? '已保存' : 'Saved';
    } catch (error) {
      if (this.visible) this.error = (error as Error).message;
    } finally {
      if (this.visible) this.saving = '';
    }
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
  private secondary(): string { return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground; }
  private surface(): string { return this.dark ? Palette.pillDark : Palette.pill; }
  private card(): string { return this.dark ? '#242429' : '#f6f6f8'; }
}
