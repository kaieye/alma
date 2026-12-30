/**
 * The light and veil from the two phones' SendRipple host. Harmony's Canvas
 * draws these parts, which Android also keeps on devices without RuntimeShader.
 * Text displacement and TouchRipple need a programmable layer shader over
 * already rendered UI; this component deliberately does not approximate that
 * shader with unrelated row motion.
 */
@Component
export struct SendRippleOverlay {
  @Prop @Watch('sendChanged') sendTick: number = 0;
  @Prop @Watch('inputsChanged') sentAt: number = 0;
  @Prop @Watch('inputsChanged') originX: number = 0;
  @Prop @Watch('inputsChanged') originY: number = 0;
  @Prop @Watch('inputsChanged') rippleEnabled: boolean = false;
  @Prop @Watch('inputsChanged') dark: boolean = false;
  @State @Watch('paint') private progress: number = 1;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private canvasGlobalX: number = 0;
  private canvasGlobalY: number = 0;

  aboutToAppear(): void {
    this.startRecentSend();
  }

  aboutToDisappear(): void {
    this.stop();
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.ready = true;
        this.canvasWidth = this.context.width;
        this.canvasHeight = this.context.height;
        this.paint();
      })
      .onAreaChange((_before: Area, after: Area) => {
        this.canvasWidth = Number(after.width);
        this.canvasHeight = Number(after.height);
        this.canvasGlobalX = Number(after.globalPosition.x);
        this.canvasGlobalY = Number(after.globalPosition.y);
        this.paint();
      })
  }

  private sendChanged(): void {
    this.startRecentSend();
  }

  private inputsChanged(): void {
    this.startRecentSend();
  }

  private startRecentSend(): void {
    if (!this.rippleEnabled || this.dark || this.sendTick <= 0 || this.sentAt <= 0) {
      this.stop();
      this.paint();
      return;
    }
    const elapsed = Date.now() - this.sentAt;
    if (elapsed < 0 || elapsed >= SendRippleOverlay.DURATION_MS) {
      this.stop();
      this.paint();
      return;
    }
    this.cancelProgress();
    this.progress = elapsed / SendRippleOverlay.DURATION_MS;
    this.paint();
    // Keep the same linear 1.4 s timeline as Android's Animatable and drive
    // Canvas redraws from ArkUI's property animation instead of a JS timer.
    this.getUIContext().animateTo({
      duration: SendRippleOverlay.DURATION_MS - elapsed,
      curve: Curve.Linear
    }, () => {
      this.progress = 1;
    });
  }

  private stop(): void {
    this.cancelProgress();
  }

  private cancelProgress(): void {
    this.getUIContext().animateTo({ duration: 0 }, () => {
      this.progress = 1;
    });
  }

  private paint(): void {
    if (!this.ready || this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }
    this.context.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
    if (!this.rippleEnabled || this.dark || this.progress >= 1) {
      return;
    }

    const t = this.progress * SendRippleOverlay.DURATION;
    if (t <= 0 || t >= SendRippleOverlay.DURATION) {
      this.progress = 1;
      this.context.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
      return;
    }

    const veil = t < 0.18 ? SendRippleOverlay.easeOut(t / 0.18)
      : t < 0.78 ? 1 : 1 - SendRippleOverlay.easeOut((t - 0.78) / 0.6);
    this.context.fillStyle = `rgba(0, 0, 0, ${veil * 0.09})`;
    this.context.fillRect(0, 0, this.canvasWidth, this.canvasHeight);

    if (t >= 0.65) {
      return;
    }
    const alpha = t < 0.1 ? SendRippleOverlay.easeOut(t / 0.1)
      : 1 - SendRippleOverlay.easeOut((t - 0.1) / 0.55);
    const grow = SendRippleOverlay.easeOut(t / 0.65);
    const scale = 0.55 + 0.6 * grow;
    const lightHeight = 420 * scale;
    const lightWidth = Math.max(this.canvasWidth, 320) * 1.3 * scale;
    // Match both phone hosts: the wave leaves from the composer's top centre,
    // then the flare rises from that same point as it grows.
    const centerX = this.originX - this.canvasGlobalX;
    const centerY = this.originY - this.canvasGlobalY - 90 * grow;
    const radius = lightHeight / 2;

    this.context.save();
    this.context.translate(centerX, centerY);
    this.context.scale(lightWidth / lightHeight, 1);
    const gradient = this.context.createRadialGradient(0, 0, 0, 0, 0, radius);
    gradient.addColorStop(0, `rgba(255, 255, 255, ${0.95 * alpha})`);
    gradient.addColorStop(0.5, `rgba(255, 255, 255, ${0.45 * alpha})`);
    gradient.addColorStop(1, 'rgba(255, 255, 255, 0)');
    this.context.fillStyle = gradient;
    this.context.beginPath();
    this.context.arc(0, 0, radius, 0, Math.PI * 2);
    this.context.fill();
    this.context.restore();
  }

  private static readonly DURATION: number = 1.4;
  private static readonly DURATION_MS: number = 1400;

  private static easeOut(value: number): number {
    const x = Math.max(0, Math.min(1, value));
    return 1 - Math.pow(1 - x, 4);
  }
}
