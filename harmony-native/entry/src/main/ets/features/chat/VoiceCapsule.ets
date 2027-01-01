import { VoiceNote, VoiceWaveform } from '../../core/chat/VoiceNote';
import { VoiceNoteHost, VoiceNotePlayback, VoicePlaybackSnapshot } from '../../platform/VoiceNoteMedia';
import { SettingsStore } from '../settings/SettingsStore';

/** One playable voice message: a round action, waveform, and elapsed time. */
@Component
export struct VoiceCapsule {
  @Prop note: VoiceNote = new VoiceNote('');
  @Prop host: VoiceNoteHost | undefined = undefined;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop tint: string = '';

  @State private phase: string = 'idle';
  @State private positionMs: number = 0;
  @State private durationMs: number = 0;
  private unsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.unsubscribe = VoiceNotePlayback.shared.subscribe((snapshot: VoicePlaybackSnapshot) => {
      if (snapshot.url === this.note.url) {
        this.phase = snapshot.phase;
        this.positionMs = snapshot.positionMs;
        this.durationMs = snapshot.durationMs;
      } else {
        this.phase = 'idle';
        this.positionMs = 0;
        this.durationMs = 0;
      }
    });
  }

  aboutToDisappear(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }

  build() {
    Row({ space: 10 }) {
      Button() {
        if (this.phase === 'loading') {
          VoiceCapsuleSpinner({ color: this.onTint() })
        } else {
          Text(this.phase === 'playing' ? 'Ⅱ' : '▶')
            .fontSize(this.phase === 'playing' ? 15 : 13)
            .fontColor(this.onTint())
        }
      }
      .width(36)
      .height(36)
      .borderRadius(18)
      .backgroundColor(this.color())
      .accessibilityText(this.phase === 'playing'
        ? (this.zh ? '暂停语音' : 'Pause voice message')
        : (this.zh ? '播放语音' : 'Play voice message'))
      .onClick(() => { this.toggle(); })

      Row({ space: 2 }) {
        ForEach(this.waveformBars(), (height: number, index: number) => {
          Rect()
            .width(2.5)
            .height(height)
            .borderRadius(2)
            .fill(this.color())
            .opacity(this.barPlayed(index, this.progress(), this.barCount(this.waveformWidth(this.totalDuration()))) ? 1 : 0.3)
        }, (_height: number, index: number) => `${index}`)
      }
      .height(24)
      .width(this.waveformWidth(this.totalDuration()))
      .alignItems(VerticalAlign.Center)
      .accessibilityText(this.zh ? '语音波形' : 'Voice waveform')
      .gesture(TapGesture().onAction((event: GestureEvent) => {
        const finger = event.fingerList[0];
        if (finger !== undefined) {
          this.seek(finger.localX / this.waveformWidth(this.totalDuration()));
        }
      }))

      Text(VoiceNote.clock(this.shownTime()))
        .fontSize(12)
        .fontColor(this.color())
        .fontFamily('monospace')
        .maxLines(1)
    }
    .height(40)
    .width(this.waveformWidth(this.totalDuration()) + 92)
  }

  private toggle(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    VoiceNotePlayback.shared.toggle(this.note, context, this.host).catch(() => {});
  }

  private seek(fraction: number): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    VoiceNotePlayback.shared.seek(this.note, fraction, context, this.host).catch(() => {});
  }

  private totalDuration(): number {
    return this.durationMs > 0 ? this.durationMs : this.note.durationMs;
  }

  private shownTime(): number {
    return this.phase === 'playing' || this.phase === 'paused' ? this.positionMs : this.totalDuration();
  }

  private progress(): number {
    return VoiceWaveform.progress(this.note, this.positionMs, this.totalDuration());
  }

  private barPlayed(index: number, fraction: number, count: number): boolean {
    return fraction > 0 && (index + 0.5) / count <= fraction;
  }

  private barCount(width: number): number {
    return Math.max(1, Math.floor((width + 2) / 4.5));
  }

  private waveformBars(): number[] {
    const width = this.waveformWidth(this.totalDuration());
    return VoiceWaveform.resample(this.note.waveform, this.barCount(width))
      .map((value: number) => Math.max(3, value * 22));
  }

  private waveformWidth(durationMs: number): number {
    const seconds = durationMs / 1000;
    return Math.min(168, Math.max(96, 64 + 5 * seconds));
  }

  private color(): string {
    if (this.tint.length > 0) return this.tint;
    return this.dark ? '#d4d4da' : '#3b3b42';
  }

  private onTint(): string {
    return this.dark ? '#19191d' : '#ffffff';
  }
}

/** The phone clients show a turning open ring while this recording loads. */
@Component
struct VoiceCapsuleSpinner {
  @Prop color: string = '#ffffff';

  @State private reduceMotion: boolean = false;
  private unsubscribeSettings: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.reduceMotion = SettingsStore.reduceMotionEnabled();
    this.unsubscribeSettings = SettingsStore.onChange(() => {
      const reduceMotion = SettingsStore.reduceMotionEnabled();
      if (reduceMotion !== this.reduceMotion) {
        this.reduceMotion = reduceMotion;
      }
    });
  }

  aboutToDisappear(): void {
    this.unsubscribeSettings?.();
    this.unsubscribeSettings = undefined;
  }

  build() {
    if (this.reduceMotion) {
      VoiceCapsuleBreathingSpinner({ color: this.color })
    } else {
      VoiceCapsuleRotatingSpinner({ color: this.color })
    }
  }
}

/** Uses a layer rotation so the 800 ms loop does not rebuild the capsule. */
@Component
struct VoiceCapsuleRotatingSpinner {
  @Prop color: string = '#ffffff';
  @State private rotation: number = 0;

  aboutToAppear(): void {
    this.getUIContext().animateTo({
      duration: 800,
      curve: Curve.Linear,
      iterations: -1
    }, () => {
      this.rotation = 360;
    });
  }

  build() {
    VoiceCapsuleSpinnerRing({ color: this.color })
      .rotate({ angle: this.rotation })
  }
}

/** Reduce Motion replaces rotation with the iOS 800 ms opacity breath. */
@Component
struct VoiceCapsuleBreathingSpinner {
  @Prop color: string = '#ffffff';
  @State private breathOpacity: number = 1;

  aboutToAppear(): void {
    this.getUIContext().animateTo({
      duration: 800,
      curve: Curve.EaseInOut,
      iterations: -1,
      playMode: PlayMode.Alternate
    }, () => {
      this.breathOpacity = 0.4;
    });
  }

  build() {
    VoiceCapsuleSpinnerRing({ color: this.color })
      .opacity(this.breathOpacity)
  }
}

/** A static 16 px, 2 px open ring; its parent animates only a render layer. */
@Component
struct VoiceCapsuleSpinnerRing {
  @Prop @Watch('onColorChanged') color: string = '#ffffff';
  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  private onColorChanged(): void {
    this.paint();
  }

  private paint(): void {
    if (!this.ready) return;
    this.context.clearRect(0, 0, 16, 16);
    this.context.beginPath();
    this.context.arc(8, 8, 7, -Math.PI / 2 + Math.PI * 0.24, -Math.PI / 2 + Math.PI * 1.76);
    this.context.lineWidth = 2;
    this.context.lineCap = 'round';
    this.context.strokeStyle = this.color;
    this.context.stroke();
  }

  build() {
    Canvas(this.context)
      .width(16)
      .height(16)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.paint();
      })
  }
}
