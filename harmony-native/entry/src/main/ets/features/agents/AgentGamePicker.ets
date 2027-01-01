import { SymbolGlyphModifier } from '@kit.ArkUI';
import { AgentGames, AgentGameEntry } from '../../core/herdr/AgentGames';
import { Palette, Tokens } from '../../design/Tokens';
import { Haptics } from '../../platform/Haptics';

@Component
export struct AgentGamePicker {
  @Prop selected: string = '';
  @Prop dark: boolean = false;
  onPick: (key: string) => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        Text(this.selected.length > 0 ? AgentGames.fromKey(this.selected).title : $r('app.string.agent_games'))
          .fontSize(this.selected.length > 0 ? Tokens.textHeadline : Tokens.textCaption)
          .fontWeight(this.selected.length > 0 ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(12)
          .fontColor([this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground])
      }
    }
    .id(this.selected.length > 0 ? 'agentGameSwitcher' : 'agentGamesEntry')
    .height(this.selected.length > 0 ? 38 : 32)
    .borderRadius(16)
    .padding(this.selected.length > 0 ? 0 : { left: 12, right: 12 })
    .backgroundColor(this.selected.length > 0 ? Color.Transparent : (this.dark ? Palette.pillDark : Palette.pill))
    .bindMenu(this.menu())
  }

  @Builder
  private menu() {
    Menu() {
      MenuItemGroup() {
        ForEach(AgentGames.ALL, (game: AgentGameEntry) => {
          MenuItem({ content: game.title })
            .selectIcon(this.selected.length > 0)
            .selected(game.key === this.selected)
            .onClick(() => {
              if (game.key !== this.selected) Haptics.selection();
              this.onPick(game.key);
            })
        }, (game: AgentGameEntry) => game.key)
      }
      MenuItemGroup() {
        MenuItem({
          content: $r('app.string.agent_game_close_menu'),
          symbolEndIcon: new SymbolGlyphModifier($r('sys.symbol.xmark'))
        })
          .id('agentGamesCloseMenu')
          .selectIcon(this.selected.length > 0)
          .onClick(() => { Haptics.selection(); })
      }
    }
  }
}
