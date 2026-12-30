/** Home Screen card with the same quick destinations as both phone clients. */
@Entry
@Component
struct QuickChatCard {
  build() {
    Column({ space: 8 }) {
      Text('Alma')
        .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('sys.color.ohos_id_color_text_primary'))
        .width('100%').padding({ left: 4, right: 4, top: 2 })
      Row({ space: 8 }) {
        this.destination('newChat')
        this.destination('personalChat')
      }.width('100%').layoutWeight(1)
      Row({ space: 8 }) {
        this.destination('voiceChat')
        this.destination('agents')
      }.width('100%').layoutWeight(1)
    }
    .width('100%').height('100%').padding(12)
    .backgroundColor($r('sys.color.ohos_id_color_sub_background')).borderRadius(20)
  }

  @Builder
  private destination(actionName: string) {
    if (actionName === 'newChat') {
      this.button($r('app.string.shortcut_new_chat'), actionName, $r('sys.symbol.square_and_pencil'))
    } else if (actionName === 'personalChat') {
      this.button($r('app.string.shortcut_personal_chat'), actionName, $r('sys.symbol.envelope'))
    } else if (actionName === 'voiceChat') {
      this.button($r('app.string.shortcut_voice_chat'), actionName, $r('sys.symbol.waveform'))
    } else {
      this.button($r('app.string.shortcut_agents'), actionName, $r('sys.symbol.code'))
    }
  }

  @Builder
  private button(label: Resource, actionName: string, icon: Resource) {
    Button() {
      Column({ space: 5 }) {
        SymbolGlyph(icon).fontSize(19).fontColor([$r('sys.color.ohos_id_color_primary')])
        Text(label).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
      .layoutWeight(1).height('100%')
      .backgroundColor($r('sys.color.ohos_id_color_background')).borderRadius(14)
      .accessibilityText(label)
      .onClick(() => { this.open(actionName); })
  }

  private open(actionName: string): void {
    postCardAction(this, {
      action: 'router',
      bundleName: 'me.yetone.alma.harmony',
      moduleName: 'entry',
      abilityName: 'EntryAbility',
      params: { almaShortcut: actionName }
    });
  }
}
