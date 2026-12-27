import { image } from '@kit.ImageKit';
import { i18n } from '@kit.LocalizationKit';
import { Wire } from '../../core/herdr/HerdrModels';
import { HostTransport } from '../../core/networking/HostTransport';
import { LiveWorkspaceConnection } from '../../core/workspace/LiveWorkspaceConnection';
import { ScreenHeartbeat } from '../../core/workspace/ScreenHeartbeat';
import { WorkspaceFrame, WorkspacePoint, WorkspaceViewport } from '../../core/workspace/WorkspaceFrame';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { WorkspaceFrameDecoder } from '../../platform/WorkspaceFrameDecoder';

class ScreenDisplay {
  id: number = 0;
  name: string = '';
}

/** Full-workspace viewer for the paired computer's screen and input socket. */
@Component
export struct WorkspaceScreenView {
  @Prop dark: boolean = false;
  @StorageProp('alma.foreground') @Watch('foregroundChanged') foreground: boolean = true;
  transport: HostTransport | undefined = undefined;
  encrypted: boolean = false;
  onClose: (() => void) | undefined = undefined;

  @State private picture: image.PixelMap | undefined = undefined;
  @State private connected: boolean = false;
  @State private ready: boolean = false;
  @State private frozen: boolean = false;
  @State private locked: boolean = false;
  @State private unlockAtComputer: boolean = false;
  @State private unlocking: boolean = false;
  @State private password: string = '';
  @State private unlockError: string = '';
  @State private displays: ScreenDisplay[] = [];
  @State private activeDisplay: number = -1;
  @State private error: string = '';
  @State private typing: boolean = false;
  @State private typed: string = '';

  private zh: boolean = false;
  private target: number | undefined = undefined;
  private connection: LiveWorkspaceConnection | undefined = undefined;
  private readonly heartbeat: ScreenHeartbeat = new ScreenHeartbeat();
  private readonly frames: WorkspaceFrameDecoder = new WorkspaceFrameDecoder(
    (picture: image.PixelMap, frame: WorkspaceFrame) => { this.showFrame(picture, frame); },
    () => { this.error = this.label('Could not display this screen image.', '无法显示这张屏幕图像。'); });
  private tick: number = -1;
  private openedAt: number = 0;
  private waitingForStatus: boolean = false;
  private timeoutRetried: boolean = false;
  private lastStatsAt: number = 0;
  private lastUnlockAt: number = 0;
  private drawn: number = 0;
  private reportedFrames: number = 0;
  private freezes: number = 0;
  private worstFreeze: number = 0;
  private frameWidth: number = 0;
  private frameHeight: number = 0;
  private displayWidth: number = 0;
  private displayHeight: number = 0;
  private viewportWidth: number = 0;
  private viewportHeight: number = 0;
  private panPoint: WorkspacePoint | undefined = undefined;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.foregroundChanged();
  }

  aboutToDisappear(): void {
    this.disconnect(true);
  }

  foregroundChanged(): void {
    if (this.foreground) {
      this.connect();
    } else {
      this.disconnect(true);
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        IconButton({ text: '‹', label: this.label('Close Screen', '关闭屏幕'), dark: this.dark,
          onTap: () => { this.onClose?.(); } })
        Text(this.label('Screen', '屏幕')).fontSize(Tokens.textBody).fontColor(this.ink())
          .fontWeight(FontWeight.Medium).layoutWeight(1)
        if (this.displays.length > 1) {
          Button(this.label('Displays', '显示器')).height(36).fontSize(Tokens.textCaption)
            .fontColor(this.ink()).backgroundColor(this.pill()).bindMenu(this.displayMenu)
        }
        if (!this.locked && !this.unlockAtComputer) {
          Button(this.label('Keyboard', '键盘')).height(36).fontSize(Tokens.textCaption)
            .fontColor(this.ink()).backgroundColor(this.pill()).enabled(this.ready)
            .onClick(() => { this.typing = !this.typing; })
        }
      }.width('100%').padding(Tokens.spaceSm)
      this.screen()
      if (this.locked || this.unlockAtComputer) {
        this.unlockBar()
      } else if (this.typing && this.ready) {
        this.typingBar()
      }
    }.width('100%').height('100%').backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
  }

  @Builder
  private displayMenu() {
    Menu() {
      ForEach(this.displays, (display: ScreenDisplay) => {
        MenuItem({ content: display.name }).selectIcon(true).selected(display.id === this.activeDisplay)
          .onClick(() => { this.chooseDisplay(display.id); })
      }, (display: ScreenDisplay) => String(display.id))
    }
  }

  @Builder
  private screen() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.picture !== undefined) {
        Image(this.picture).width('100%').height('100%').objectFit(ImageFit.Contain)
          .accessibilityText(this.label('Computer screen', '电脑屏幕'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 }).onAction((event: GestureEvent) => { this.pointer(event, 'double'); }),
            LongPressGesture().onAction((event: GestureEvent) => { this.pointer(event, 'right'); }),
            TapGesture().onAction((event: GestureEvent) => { this.pointer(event, 'click'); }),
            PanGesture().onActionStart((event: GestureEvent) => { this.panPoint = this.point(event); })
              .onActionEnd((event: GestureEvent) => { this.scroll(event); })
          ))
      }
      if (this.error.length > 0 || this.frozen || !this.connected || this.picture === undefined) {
        Column({ space: Tokens.spaceXs }) {
          if (this.error.length > 0) {
            Text(this.error).fontSize(Tokens.textCaption).fontColor(this.ink()).textAlign(TextAlign.Center)
            Button(this.label('Try Again', '重试')).height(34).fontSize(Tokens.textCaption)
              .fontColor(this.ink()).backgroundColor(this.pill())
              .onClick(() => { this.timeoutRetried = false; this.reconnect(false); })
          } else if (this.frozen) {
            Text(this.label('Screen is frozen', '屏幕画面卡住了')).fontSize(Tokens.textCaption).fontColor(this.ink())
          } else if (!this.locked && !this.unlockAtComputer) {
            LoadingProgress().width(28).height(28).accessibilityText(this.label('Connecting', '正在连接'))
          }
        }.padding(Tokens.spaceSm).borderRadius(12)
          .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
      }
    }.width('100%').layoutWeight(1).backgroundColor(Color.Black)
      .onAreaChange((_before: Area, area: Area) => {
        this.viewportWidth = Number(area.width);
        this.viewportHeight = Number(area.height);
      })
  }

  @Builder
  private unlockBar() {
    Column({ space: Tokens.spaceXs }) {
      Text(this.label('The computer is locked', '电脑已锁定')).fontSize(Tokens.textBody).fontColor(this.ink())
      if (this.encrypted && !this.unlockAtComputer) {
        Row({ space: Tokens.spaceXs }) {
          TextInput({ text: this.password, placeholder: this.label('Computer password', '电脑密码') })
            .type(InputType.Password).layoutWeight(1).fontColor(this.ink()).backgroundColor(this.pill())
            .enableAutoFill(false).onChange((value: string) => { this.password = value; })
            .onSubmit(() => { this.unlock(); })
          Button(this.unlocking ? this.label('Unlocking…', '正在解锁…') : this.label('Unlock', '解锁'))
            .height(38).enabled(this.connected && !this.unlocking && this.password.length > 0)
            .onClick(() => { this.unlock(); })
        }
      } else {
        Text(this.label('Unlock it at the computer.', '请在电脑上解锁。'))
          .fontSize(Tokens.textCaption).fontColor(this.ink())
      }
      if (this.unlockError.length > 0) {
        Text(this.unlockError).fontSize(Tokens.textCaption).fontColor(this.ink())
      }
    }.width('100%').padding(Tokens.spaceSm)
  }

  @Builder
  private typingBar() {
    Row({ space: Tokens.spaceXs }) {
      IconButton({ text: '⇥', label: 'Tab', dark: this.dark, onTap: () => { this.sendKey('Tab'); } })
      IconButton({ text: '⌫', label: this.label('Backspace', '退格'), dark: this.dark,
        onTap: () => { this.sendKey('Backspace'); } })
      TextInput({ text: this.typed, placeholder: this.label('Type on the computer', '在电脑上输入') })
        .layoutWeight(1).height(38).fontColor(this.ink()).backgroundColor(this.pill())
        .enterKeyType(EnterKeyType.Send).onChange((value: string) => { this.typed = value; })
        .onSubmit(() => { this.sendTyped(); })
      IconButton({ text: this.typed.length > 0 ? '↑' : '↵', label: this.label('Send to computer', '发送到电脑'),
        dark: this.dark, onTap: () => { this.sendTyped(); } })
    }.width('100%').padding(Tokens.spaceSm)
  }

  private connect(): void {
    if (this.connection !== undefined || !this.foreground) {
      return;
    }
    if (this.transport === undefined) {
      this.error = this.label('The computer is not connected.', '电脑尚未连接。');
      return;
    }
    const path = this.target === undefined ? '/ws/screen?ack=1&bin=1' : '/ws/screen?ack=1&bin=1&display=' + this.target;
    this.connection = new LiveWorkspaceConnection(this.transport, path, () => {
      this.connected = true;
      this.error = '';
      this.openedAt = Date.now();
      this.lastStatsAt = this.openedAt;
      this.waitingForStatus = true;
      this.drawn = 0;
      this.reportedFrames = 0;
      this.freezes = 0;
      this.worstFreeze = 0;
    }, () => {
      this.resetSocket();
      this.error = this.label('Reconnecting to the computer…', '正在重新连接电脑…');
    }, (packet: string | ArrayBuffer) => { this.receive(packet); });
    this.connection.start();
    this.tick = setInterval(() => { this.checkScreen(); }, 500);
  }

  private disconnect(leaving: boolean): void {
    if (leaving) {
      this.connection?.send('leave');
      this.replacePicture(undefined);
      this.typed = '';
    }
    this.connection?.stop();
    this.connection = undefined;
    if (this.tick !== -1) {
      clearInterval(this.tick);
      this.tick = -1;
    }
    this.resetSocket();
  }

  private resetSocket(): void {
    this.frames.reset();
    this.heartbeat.reset();
    this.connected = false;
    this.ready = false;
    this.frozen = false;
    this.locked = false;
    this.unlockAtComputer = false;
    this.unlocking = false;
    this.password = '';
    this.unlockError = '';
    this.panPoint = undefined;
    this.displayWidth = 0;
    this.displayHeight = 0;
  }

  private reconnect(keepPicture: boolean): void {
    this.disconnect(false);
    if (!keepPicture) {
      this.replacePicture(undefined);
    }
    this.error = '';
    this.connect();
  }

  private chooseDisplay(id: number): void {
    if (id !== this.activeDisplay) {
      this.target = id;
      this.activeDisplay = id;
      this.timeoutRetried = false;
      this.reconnect(false);
    }
  }

  private receive(packet: string | ArrayBuffer): void {
    if (typeof packet !== 'string') {
      const frame = WorkspaceFrame.fromBinary(packet);
      if (frame !== undefined) {
        this.frames.enqueue(frame);
      }
      return;
    }
    const message = Wire.parseObject(packet);
    if (message === undefined) {
      return;
    }
    switch (Wire.str(message, 'type')) {
      case 'status':
        this.applyStatus(message);
        break;
      case 'frame': {
        const frame = WorkspaceFrame.fromJson(message);
        if (frame !== undefined) {
          this.frames.enqueue(frame);
        }
        break;
      }
      case 'pulse':
        this.heartbeat.pulse(Wire.num(message, 'seq') ?? 0, Date.now());
        break;
      case 'unlock_result':
        this.unlocking = false;
        if (Wire.bool(message, 'ok') !== true) {
          this.unlockError = this.label('Could not unlock the computer.', '无法解锁电脑。');
        }
        break;
      case 'error':
        this.captureError(Wire.str(message, 'code') ?? '', Wire.str(message, 'message') ?? '');
        break;
    }
  }

  private applyStatus(message: Record<string, Object>): void {
    this.waitingForStatus = false;
    const locked = Wire.bool(message, 'locked') === true || Wire.bool(message, 'typeUnlock') === true;
    const display = Wire.num(message, 'displayId') ?? this.activeDisplay;
    if (locked !== this.locked || display !== this.activeDisplay || Wire.bool(message, 'bound') === false) {
      this.frames.reset();
      this.replacePicture(undefined);
      this.ready = false;
    }
    this.locked = locked;
    this.unlockAtComputer = Wire.bool(message, 'unlockAtComputer') === true && Wire.bool(message, 'typeUnlock') !== true;
    if (!locked) {
      this.unlocking = false;
      this.password = '';
      this.unlockError = '';
    }
    this.displayWidth = Wire.num(message, 'width') ?? 0;
    this.displayHeight = Wire.num(message, 'height') ?? 0;
    this.activeDisplay = display;
    if (Array.isArray(message['displays'])) {
      const rows: ScreenDisplay[] = [];
      for (const value of Wire.list(message, 'displays')) {
        const id = Wire.num(value, 'id');
        if (id !== undefined && Number.isInteger(id)) {
          const display = new ScreenDisplay();
          display.id = id;
          display.name = Wire.str(value, 'name') || (this.label('Display ', '显示器 ') + String(id));
          rows.push(display);
        }
      }
      this.displays = rows;
    }
    const error = Wire.str(message, 'error');
    if (error !== undefined) {
      this.error = error;
    } else if (Wire.bool(message, 'bound') === true) {
      this.error = '';
    } else {
      this.error = this.label('Allow screen sharing on the computer.', '请在电脑上允许屏幕共享。');
    }
  }

  private showFrame(picture: image.PixelMap, frame: WorkspaceFrame): void {
    this.waitingForStatus = false;
    this.frameWidth = frame.width;
    this.frameHeight = frame.height;
    this.replacePicture(picture);
    this.ready = true;
    this.error = '';
    this.timeoutRetried = false;
    this.drawn++;
    if (frame.sequence > 0) {
      this.heartbeat.drew(frame.sequence, Date.now());
      const command: Record<string, Object> = {};
      command['frame'] = frame.sequence;
      this.connection?.send('frame_ack', command);
    }
  }

  private replacePicture(picture: image.PixelMap | undefined): void {
    const old = this.picture;
    this.picture = picture;
    old?.release().catch(() => {});
  }

  private checkScreen(): void {
    if (!this.connected) {
      return;
    }
    const now = Date.now();
    if (this.unlocking && now - this.lastUnlockAt >= 15000) {
      this.unlocking = false;
      this.unlockError = this.label('Could not unlock the computer.', '无法解锁电脑。');
    }
    if (this.waitingForStatus && now - this.openedAt >= 12000) {
      this.waitingForStatus = false;
      this.captureError('timeout', '');
      return;
    }
    const duration = this.heartbeat.frozenFor(now);
    if (duration > 0 && !this.frozen) {
      this.freezes++;
    }
    this.frozen = duration > 0;
    this.worstFreeze = Math.max(this.worstFreeze, duration);
    if (duration >= 6000) {
      this.reconnect(true);
    } else if (now - this.lastStatsAt >= 5000 && this.ready) {
      const stats: Record<string, Object> = {};
      stats['mode'] = 'jpeg';
      stats['frames'] = this.drawn;
      stats['freezes'] = this.freezes;
      stats['worstFreezeMs'] = this.worstFreeze;
      stats['fps'] = (this.drawn - this.reportedFrames) * 1000 / (now - this.lastStatsAt);
      this.connection?.send('viewer_stats', stats);
      this.lastStatsAt = now;
      this.reportedFrames = this.drawn;
    }
  }

  private captureError(code: string, message: string): void {
    const lower = message.toLowerCase();
    if (code === 'timeout' || code === 'connection_reset' || (code.length === 0
      && (lower.includes('timed out') || lower.includes('connection was reset') || lower.includes('was interrupted')))) {
      if (!this.timeoutRetried) {
        this.timeoutRetried = true;
        this.reconnect(true);
      } else {
        this.error = this.label('The computer took too long to send its screen.', '电脑发送画面超时。');
      }
    } else if (code === 'helper_disconnected' || lower.includes('daemon disconnected')) {
      this.error = this.label('Alma’s screen helper stopped. Try again to restart it.', 'Alma 屏幕助手已停止。请重试。');
    } else if (code === 'locked') {
      this.unlockAtComputer = true;
    } else {
      this.error = message || this.label('Could not open the computer screen.', '无法打开电脑屏幕。');
    }
  }

  private point(event: GestureEvent): WorkspacePoint | undefined {
    const finger = event.fingerList[0];
    if (finger === undefined || !this.ready || this.locked || this.unlockAtComputer || this.frozen) {
      return undefined;
    }
    return WorkspaceViewport.fraction(finger.localX, finger.localY, this.viewportWidth, this.viewportHeight,
      this.frameWidth, this.frameHeight);
  }

  private pointer(event: GestureEvent, action: string): void {
    const point = this.point(event);
    if (point !== undefined) {
      const command: Record<string, Object> = {};
      command['action'] = action;
      command['x'] = point.x;
      command['y'] = point.y;
      this.connection?.send('pointer', command);
    }
  }

  private scroll(event: GestureEvent): void {
    const point = this.panPoint;
    this.panPoint = undefined;
    const scale = WorkspaceViewport.scale(this.viewportWidth, this.viewportHeight, this.frameWidth, this.frameHeight);
    if (point !== undefined && this.ready && !this.locked && !this.unlockAtComputer && !this.frozen && scale > 0) {
      const dx = event.offsetX / scale * (this.displayWidth || this.frameWidth) / this.frameWidth;
      const dy = event.offsetY / scale * (this.displayHeight || this.frameHeight) / this.frameHeight;
      const command: Record<string, Object> = {};
      command['x'] = point.x;
      command['y'] = point.y;
      command['dx'] = dx;
      command['dy'] = dy;
      this.connection?.send('scroll', command);
    }
  }

  private sendKey(key: string): void {
    if (this.ready && !this.locked && !this.unlockAtComputer) {
      const command: Record<string, Object> = {};
      command['key'] = key;
      this.connection?.send('key', command);
    }
  }

  private sendTyped(): void {
    if (!this.ready || this.locked || this.unlockAtComputer) {
      return;
    }
    if (this.typed.length === 0) {
      this.sendKey('Enter');
    } else {
      const command: Record<string, Object> = {};
      command['text'] = this.typed;
      if (this.connection?.send('text', command)) {
        this.typed = '';
      }
    }
  }

  private unlock(): void {
    if (this.encrypted && this.locked && !this.unlockAtComputer && !this.unlocking && this.password.length > 0) {
      const command: Record<string, Object> = {};
      command['password'] = this.password;
      this.unlocking = this.connection?.send('unlock', command) ?? false;
      this.lastUnlockAt = Date.now();
      this.password = '';
      this.unlockError = this.unlocking ? '' : this.label('Could not send the password.', '无法发送密码。');
    }
  }

  private label(en: string, zh: string): string {
    return this.zh ? zh : en;
  }

  private ink(): ResourceColor {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private pill(): ResourceColor {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
