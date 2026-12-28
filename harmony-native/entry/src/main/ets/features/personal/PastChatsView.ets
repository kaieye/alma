import { BotsClient } from '../../core/networking/BotsClient';
import { BotPastChat, PersonalBot } from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';

/** Loads the host's conversation history only while the sheet is open. */
@Component
export struct PastChatsView {
  client: BotsClient | undefined = undefined;
  bot: PersonalBot = new PersonalBot();
  currentId: string = '';
  dark: boolean = false;
  zh: boolean = false;
  onOpen: (chat: BotPastChat) => void = () => {};

  @State private chats: BotPastChat[] = [];
  @State private loading: boolean = true;
  @State private error: string = '';
  private visible: boolean = false;

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '过往对话' : 'Past Chats')
        .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.ink())
      if (this.loading) {
        LoadingProgress().width(26).height(26)
      } else if (this.error.length > 0) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        Button(this.zh ? '重试' : 'Retry').onClick(() => { this.load(); })
      } else if (this.chats.length === 0) {
        Text(this.zh ? '还没有过往对话' : 'No past chats yet')
          .fontSize(Tokens.textBody).fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
      } else {
        List() {
          ForEach(this.chats, (chat: BotPastChat) => {
            ListItem() {
              Button(chat.displayTitle(this.bot, this.zh ? '新对话' : 'New Chat'))
                .width('100%').height(48).fontSize(Tokens.textBody).fontColor(this.ink())
                .backgroundColor(Color.Transparent).align(Alignment.Start)
                .onClick(() => { this.onOpen(chat); })
            }
          }, (chat: BotPastChat) => chat.id)
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      if (this.client === undefined) {
        this.error = this.zh ? '没有连接到主机。' : 'Your computer is offline.';
        return;
      }
      const chats = await this.client.pastChats(this.bot, this.currentId || this.bot.threadId);
      if (this.visible) { this.chats = chats; }
    } catch (error) {
      if (this.visible) { this.error = (error as Error).message; }
    } finally {
      if (this.visible) { this.loading = false; }
    }
  }

  private ink(): string { return this.dark ? Palette.foregroundDark : Palette.foreground; }
}
