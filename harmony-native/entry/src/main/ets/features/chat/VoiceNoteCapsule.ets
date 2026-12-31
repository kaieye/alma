import { common } from '@kit.AbilityKit';
import { VoiceNote } from '../../core/chat/VoiceNote';
import { VoiceNotePlayback, VoicePlaybackState } from '../../platform/VoiceNotePlayback';
import { Palette, Tokens } from '../../design/Tokens';

@Component
export struct VoiceNoteCapsule {
  note: VoiceNote = new VoiceNote('', 'audio/mp4', 0, []);
  dark: boolean = false;
  onLoad: ((url: string) => Promise<Uint8Array | undefined>) | undefined = undefined;
  @State private refresh: number = 0;
  @State private waveformWidth: number = 0;
  private unsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.unsubscribe = VoiceNotePlayback.subscribe(() => { this.refresh += 1; });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button(this.playbackState().playing ? 'Ⅱ' : '▶')
          .width(36).height(36).borderRadius(18).fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
          .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
          .onClick(() => {
            VoiceNotePlayback.toggle(this.note, this.onLoad,
              this.getUIContext().getHostContext() as common.UIAbilityContext | undefined);
          })
        Row({ space: 2 }) {
          ForEach(this.bars(), (level: number, index: number) => {
            Column()
              .width(2)
              .height(4 + level * 18)
              .borderRadius(2)
              .backgroundColor(index / Math.max(1, this.bars().length) <= this.playbackState().progress()
                ? (this.dark ? Palette.primaryDark : Palette.primary)
                : (this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground))
          }, (_level: number, index: number) => `${index}`)
        }
        .height(24)
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        .onAreaChange((_before: Area, after: Area) => { this.waveformWidth = Number(after.width); })
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture().onAction((event: GestureEvent) => { this.seek(event); }),
          PanGesture({ fingers: 1, distance: 1 })
            .onActionStart((event: GestureEvent) => { this.seek(event); })
            .onActionUpdate((event: GestureEvent) => { this.seek(event); })
            .onActionEnd((event: GestureEvent) => { this.seek(event); })
        ))
        Text(VoiceNote.clock(this.displayPositionMs()))
          .fontSize(Tokens.textCaption)
          .fontColor(this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground)
        if (this.playbackState().loading) {
          LoadingProgress().width(14).height(14)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 44 })
      .padding({ left: 6, right: 8, top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(this.dark ? '#27272d' : '#f1f1f4')
      .accessibilityDescription(this.playbackState().error)
    }.width('100%')
  }

  private bars(): number[] {
    this.refresh;
    if (this.note.waveform.length > 0) {
      return this.note.waveform;
    }
    return new Array<number>(32).fill(0.12);
  }

  private playbackState(): VoicePlaybackState {
    this.refresh;
    return VoiceNotePlayback.state(this.note.url, this.note.durationMs);
  }

  private displayPositionMs(): number {
    const state = this.playbackState();
    return state.playing || state.positionMs > 0 ? state.positionMs : state.durationMs;
  }

  private seek(event: GestureEvent): void {
    if (this.waveformWidth <= 0 || event.fingerList.length === 0) {
      return;
    }
    const fraction = event.fingerList[0].localX / this.waveformWidth;
    VoiceNotePlayback.seek(this.note, this.onLoad,
      this.getUIContext().getHostContext() as common.UIAbilityContext | undefined, fraction);
  }
}
