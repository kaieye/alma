import { KeyCode } from '@kit.InputKit';
import { PendingPrompt } from '../../core/herdr/AgentTerminalPromptModel';
import { Palette, Tokens } from '../../design/Tokens';

/** The terminal prompt's choices and their optional transcript descriptions. */
@Component
export struct AgentTerminalPromptBanner {
  @Prop prompt: PendingPrompt | undefined = undefined;
  @Prop failure: string = '';
  @Prop disabled: boolean = false;
  @Prop dark: boolean = false;
  onChoose: ((index: number) => void) | undefined = undefined;
  onSubmit: (() => void) | undefined = undefined;
  onType: ((text: string, index: number) => void) | undefined = undefined;
  onCancel: (() => void) | undefined = undefined;

  @State private editingIndex: number = -1;
  @State private draft: string = '';

  build() {
    const prompt = this.prompt;
    if (prompt !== undefined) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            if (prompt.header.length > 0) {
              Text(prompt.header)
                .fontSize(Tokens.textCaption)
                .fontColor(this.secondary())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis });
            }
            Text(prompt.question)
              .fontSize(Tokens.textBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.fg())
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis });
          }
          .layoutWeight(1);
          if (prompt.cancel) {
            Button('Esc')
              .height(30)
              .fontSize(Tokens.textCaption)
              .fontColor(this.secondary())
              .backgroundColor(Color.Transparent)
              .enabled(!this.disabled)
              .onClick(() => this.onCancel?.());
          }
        }
        if (this.failure.length > 0) {
          Text(this.failure)
            .fontSize(Tokens.textCaption)
            .fontColor(this.dark ? '#f28b82' : '#d64545')
            .width('100%');
        }
        Column({ space: 5 }) {
          ForEach(prompt.options, (option, index) => {
            if (this.editingIndex === index) {
              TextInput({ text: this.draft })
                .height(40)
                .onChange((value: string) => { this.draft = value; })
                .onSubmit(() => this.submitText(index));
            } else {
              Button() {
                Row({ space: 8 }) {
                  Text(`${option.number}.`)
                    .fontSize(Tokens.textCaption)
                    .fontColor(this.secondary());
                  Column({ space: 2 }) {
                    Text(option.checked === undefined ? option.label : `${option.checked ? '☒' : '☐'} ${option.label}`)
                      .fontSize(Tokens.textBody)
                      .fontColor(this.fg())
                      .textAlign(TextAlign.Start)
                      .width('100%');
                    if (option.detail.length > 0) {
                      Text(option.detail)
                        .fontSize(Tokens.textCaption)
                        .fontColor(this.secondary())
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .textAlign(TextAlign.Start)
                        .width('100%');
                    }
                  }
                  .layoutWeight(1);
                }
                .width('100%')
                .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: 6, bottom: 6 });
              }
              .width('100%')
              .borderRadius(8)
              .backgroundColor(option.selected ? (this.dark ? '#405e6ad8' : '#225e6ad8') : Color.Transparent)
              .enabled(!this.disabled)
              .onClick(() => this.choose(index));
            }
          }, (option, index) => `${index}:${option.number}:${option.label}`)
          if (prompt.submitRow >= 0) {
            Button(prompt.submitLabel)
              .width('100%')
              .height(36)
              .fontSize(Tokens.textBody)
              .enabled(!this.disabled)
              .onClick(() => this.onSubmit?.());
          }
        }
        .width('100%');
      }
      .width('100%')
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })
      .backgroundColor(this.background())
      .borderRadius(12)
      .focusable(true)
      .onKeyEvent((event: KeyEvent) => this.keyEvent(event));
    }
  }

  private choose(index: number): void {
    const prompt = this.prompt;
    if (this.disabled || prompt === undefined || index < 0 || index >= prompt.options.length) {
      return;
    }
    if (prompt.isFreeText(index)) {
      this.editingIndex = index;
      this.draft = '';
      return;
    }
    this.onChoose?.(index);
  }

  private submitText(index: number): void {
    const value = this.draft.trim();
    if (value.length === 0) {
      return;
    }
    this.onType?.(value, index);
    this.editingIndex = -1;
    this.draft = '';
  }

  private keyEvent(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down || this.disabled || this.editingIndex >= 0) {
      return false;
    }
    let number = '';
    if (event.keyCode === KeyCode.KEYCODE_1) number = '1';
    else if (event.keyCode === KeyCode.KEYCODE_2) number = '2';
    else if (event.keyCode === KeyCode.KEYCODE_3) number = '3';
    else if (event.keyCode === KeyCode.KEYCODE_4) number = '4';
    else if (event.keyCode === KeyCode.KEYCODE_5) number = '5';
    else if (event.keyCode === KeyCode.KEYCODE_6) number = '6';
    else if (event.keyCode === KeyCode.KEYCODE_7) number = '7';
    else if (event.keyCode === KeyCode.KEYCODE_8) number = '8';
    else if (event.keyCode === KeyCode.KEYCODE_9) number = '9';
    if (number.length === 0 || this.prompt === undefined) {
      return false;
    }
    const index = this.prompt.options.findIndex((option) => option.number === number);
    if (index < 0) {
      return false;
    }
    this.choose(index);
    return true;
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private background(): string {
    return this.dark ? Palette.backgroundDark : Palette.background;
  }
}
