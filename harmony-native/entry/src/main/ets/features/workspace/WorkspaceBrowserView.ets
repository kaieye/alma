import { image } from '@kit.ImageKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { Wire } from '../../core/herdr/HerdrModels';
import { HostTransport } from '../../core/networking/HostTransport';
import { BrowserHistory, BrowserTab, BrowserVisit, BrowserZoom } from '../../core/workspace/BrowserModels';
import { LiveWorkspaceConnection } from '../../core/workspace/LiveWorkspaceConnection';
import { WorkspaceFrame, WorkspacePoint, WorkspaceViewport } from '../../core/workspace/WorkspaceFrame';
import { WorkspacePreviewCallback, WorkspacePreviewUpdate } from '../../core/workspace/WorkspacePreview';
import { WorkspaceFrameDecoder } from '../../platform/WorkspaceFrameDecoder';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { Logger } from '../../platform/Logger';
import { WorkspaceBrowserRTC, WorkspaceBrowserRTCEvent, WorkspaceBrowserRTCWeb } from './WorkspaceBrowserRTC';

/** The computer's workspace browser over the `/ws/iab` screencast and input protocol. */
@Component
export struct WorkspaceBrowserView {
  @Prop @Watch('threadChanged') threadId: string = '';
  @Prop dark: boolean = false;
  /** Keep the JPEG PixelMap stream available to a parent PIP subscriber. */
  @Prop @Watch('previewModeChanged') previewOnly: boolean = false;
  onPreviewUpdate: WorkspacePreviewCallback | undefined = undefined;
  transport: HostTransport | undefined = undefined;
  initialAddress: string = '';

  @State private connected: boolean = false;
  @State private bound: boolean = false;
  @State private loading: boolean = false;
  @State private address: string = '';
  @State private typed: string = '';
  @State private error: string = '';
  @State private tabs: BrowserTab[] = [];
  @State private activeTabId: string = '';
  @State private picture: image.PixelMap | undefined = undefined;
  /** Replaced frames stay alive until the parent has received the new preview. */
  private pendingPictureRelease: image.PixelMap[] = [];
  @State private history: BrowserVisit[] = [];
  @State private editingAddress: boolean = false;
  @State private zoom: BrowserZoom = new BrowserZoom();
  @State private rtcVideoReady: boolean = false;
  @State private typingFocused: boolean = false;
  private readonly addressInput: TextInputController = new TextInputController();
  private historyPath: string = '';
  private hostAddress: string = '';
  private pendingAddress: string = '';
  private connectionGeneration: number = 0;
  private connection: LiveWorkspaceConnection | undefined = undefined;
  @State private rtcBridge: WorkspaceBrowserRTC = new WorkspaceBrowserRTC();
  private rtcState: string = 'idle';
  private rtcRequested: boolean = false;
  private rtcAttempts: number = 0;
  private rtcRetryTimer: number = -1;
  private rtcStillTimer: number = -1;
  private rtcVideoFrames: number = 0;
  private awaitingStill: boolean = false;
  private visible: boolean = false;
  private focusAddressAfterNewTab: boolean = false;
  private zh: boolean = false;
  private pictureTimer: number = -1;
  private readonly frames: WorkspaceFrameDecoder = new WorkspaceFrameDecoder(
    (picture: image.PixelMap, frame: WorkspaceFrame) => {
      this.frameWidth = frame.width;
      this.frameHeight = frame.height;
      this.frameSequence = frame.sequence;
      this.replacePicture(picture);
      this.stopPictureTimer();
      this.error = '';
      this.stillArrived();
      this.publishPreview();
    },
    () => {
      if (this.picture === undefined) {
        this.error = this.label('Could not display the browser page.', '无法显示浏览器页面。');
      }
      this.publishPreview();
    });
  private frameWidth: number = 0;
  private frameHeight: number = 0;
  private frameSequence: number = 0;
  private viewportWidth: number = 0;
  private viewportHeight: number = 0;
  private scrollPoint: WorkspacePoint | undefined = undefined;
  private panZoom: BrowserZoom | undefined = undefined;
  private pinchZoom: BrowserZoom = new BrowserZoom();
  private pinchStart: WorkspacePoint | undefined = undefined;
  private scrollId: number = 0;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.rtcBridge = new WorkspaceBrowserRTC();
    this.rtcBridge.setEventHandler((event: WorkspaceBrowserRTCEvent): void => { this.receiveRTC(event); });
    this.visible = true;
    this.publishPreview();
    this.loadHistory();
    this.pendingAddress = this.initialAddress;
    this.connect();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.focusAddressAfterNewTab = false;
    this.disconnect();
    this.rtcBridge.close();
    this.publishPreview();
  }

  threadChanged(): void {
    if (this.visible) {
      this.disconnect();
      this.hostAddress = '';
      this.address = '';
      this.typed = '';
      this.pendingAddress = '';
      this.editingAddress = false;
      this.connect();
    }
  }

  build() {
    Column() {
      this.addressBar()
      Divider().color(this.dark ? Palette.line2Dark : Palette.line2)
      if (this.tabs.length > 0 || this.bound) {
        this.tabStrip()
      }
      if (this.loading) {
        Progress({ value: 50, total: 100, type: ProgressType.Linear }).width('100%').height(2)
      }
      if (this.error.length > 0 && this.picture !== undefined) {
        Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary()).padding(Tokens.spaceSm)
      }
      if (this.editingAddress && this.suggestions().length > 0) {
        this.recentPages()
      } else {
        this.page()
      }
      if (this.bound && !this.editingAddress) {
        Divider().color(this.dark ? Palette.line2Dark : Palette.line2)
        this.typingBar()
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  private addressBar() {
    Row({ space: Tokens.spaceXs }) {
      IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 18,
        immersive: true, label: this.label('Back', '后退'), dark: this.dark, interactive: this.bound,
        onTap: () => { this.send('back'); } })
      IconButton({ icon: $r('sys.symbol.chevron_forward'), iconSize: 18,
        immersive: true, label: this.label('Forward', '前进'), dark: this.dark, interactive: this.bound,
        onTap: () => { this.send('forward'); } })
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.link'))
          .fontSize(14)
          .fontColor([this.secondary()])
        TextInput({ text: this.address, controller: this.addressInput,
          placeholder: this.label('Search or enter address', '搜索或输入网址') })
          .id('workspace-browser-address')
          .layoutWeight(1).height(36).fontSize(Tokens.textBody).fontColor(this.ink())
          .backgroundColor(Color.Transparent)
          .type(InputType.URL).enterKeyType(EnterKeyType.Go)
          .onFocus(() => { this.editingAddress = true; })
          .onBlur(() => {
            this.editingAddress = false;
            this.address = this.hostAddress;
          })
          .onChange((text: string) => { this.address = text; })
          .onSubmit(() => { this.openAddress(this.address); })
      }
      .layoutWeight(1)
      .height(38)
      .padding({ left: 12, right: 8 })
      .borderRadius(19)
      .backgroundColor(this.pill())
      IconButton({
        icon: this.loading ? $r('sys.symbol.xmark') : $r('sys.symbol.arrow_clockwise'),
        iconSize: 17,
        immersive: true,
        label: this.loading ? this.label('Stop', '停止') : this.label('Reload', '重新加载'),
        dark: this.dark,
        interactive: this.bound,
        onTap: () => { if (this.loading) { this.sendKey('Escape'); } else { this.send('reload'); } }
      })
    }.width('100%').padding(Tokens.spaceSm)
  }

  @Builder
  private recentPages() {
    List() {
      ForEach(this.suggestions(), (visit: BrowserVisit) => {
        ListItem() {
          Row({ space: Tokens.spaceSm }) {
            Column({ space: 2 }) {
              Text(visit.title || BrowserHistory.bare(visit.url)).fontSize(Tokens.textBody).fontColor(this.ink())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (visit.title.length > 0) {
                Text(BrowserHistory.bare(visit.url)).fontSize(Tokens.textCaption).fontColor(this.secondary())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.alignItems(HorizontalAlign.Start).layoutWeight(1).padding(Tokens.spaceSm)
              .onClick(() => { this.openAddress(visit.url); })
            Button('×').width(38).height(38).backgroundColor(Color.Transparent).fontColor(this.secondary())
              .focusOnTouch(false)
              .accessibilityText(this.label('Remove from history', '从历史记录中移除'))
              .onClick(() => {
                this.saveHistory(this.history.filter((item: BrowserVisit) => item.url !== visit.url));
              })
          }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
        }
      }, (visit: BrowserVisit) => visit.url + '/' + visit.title)
    }.width('100%').layoutWeight(1).divider({ strokeWidth: 1, color: this.dark ? Palette.line2Dark : Palette.line2 })
  }

  @Builder
  private tabStrip() {
    Scroll() {
      Row({ space: Tokens.spaceXs }) {
        ForEach(this.tabs, (tab: BrowserTab) => {
          Row() {
            Button(tab.label(this.label('New Tab', '新标签页')))
              .fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(Color.Transparent)
              .constraintSize({ maxWidth: 118 }).height(34)
              .accessibilityDescription(tab.agent ? this.label('Agent tab', 'Agent 标签页') : '')
              .onClick(() => { this.tabCommand('view', tab.id); })
            IconButton({ text: '×', immersive: true, label: this.label('Close tab', '关闭标签页'), dark: this.dark, interactive: this.connected,
              onTap: () => { this.tabCommand('close', tab.id); } })
          }
          .borderRadius(9)
          .backgroundColor(tab.id === this.activeTabId ? this.pill() : Color.Transparent)
          .border(tab.id === this.activeTabId
            ? { width: 0 }
            : { width: 0.5, color: this.dark ? Palette.borderDark : Palette.border })
        }, (tab: BrowserTab) => `${tab.id}/${tab.title}/${tab.url}/${tab.agent}`)
        IconButton({ text: '+', immersive: true, label: this.label('New tab', '新标签页'), dark: this.dark, interactive: this.connected,
          onTap: () => {
            this.focusAddressAfterNewTab = true;
            this.tabCommand('new', '');
          } })
      }.padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
  }

  @Builder
  private page() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.picture !== undefined) {
          Stack() {
            Image(this.picture)
              .width('100%').height('100%').objectFit(ImageFit.Contain)
              .scale({ x: this.zoom.scale, y: this.zoom.scale, centerX: 0, centerY: 0 })
              .translate({ x: this.zoom.x, y: this.zoom.y })
          }.width('100%').height('100%').clip(true)
            .accessibilityText(this.label('Browser on your computer', '电脑浏览器'))
            .gesture(GestureGroup(GestureMode.Exclusive,
              PinchGesture({ fingers: 2 })
                .onActionStart((event: GestureEvent) => { this.beginPinch(event); })
                .onActionUpdate((event: GestureEvent) => { this.pinch(event); }),
              TapGesture({ count: 2 }).onAction((event: GestureEvent) => { this.tap(event, true); }),
              TapGesture().onAction((event: GestureEvent) => { this.tap(event, false); }),
              PanGesture().onActionStart((event: GestureEvent) => {
                this.scrollPoint = this.eventPoint(event);
                this.panZoom = this.zoom;
              }).onActionUpdate((event: GestureEvent) => { this.pan(event); })
                .onActionEnd((event: GestureEvent) => { this.scroll(event); })
                .onActionCancel(() => { this.clearPan(); })
            ))
        } else if (this.error.length > 0) {
          Column({ space: Tokens.spaceSm }) {
            Text(this.error).textAlign(TextAlign.Center).fontSize(Tokens.textBody).fontColor(this.secondary())
            if (!this.connected || this.bound) {
              Button(this.label('Try Again', '重试')).fontSize(Tokens.textCaption)
                .backgroundColor(this.pill()).fontColor(this.ink()).onClick(() => { this.retryNow(); })
            }
          }.padding(Tokens.spaceLg)
        } else if (!this.connected || this.bound || this.loading) {
          LoadingProgress().width(28).height(28)
        } else {
          Text(this.label('Enter an address to open a page on your computer.', '输入网址，在电脑上打开网页。'))
            .fontSize(Tokens.textBody).fontColor(this.secondary()).textAlign(TextAlign.Center).padding(Tokens.spaceLg)
        }
      }
      .width('100%')
      .height(this.viewportHeight > 0 ? this.viewportHeight : '100%')
      .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
      WorkspaceBrowserRTCWeb({ bridge: this.rtcBridge })
        .width('100%').height(this.viewportHeight > 0 ? this.viewportHeight : '100%')
        .opacity(this.rtcVideoReady ? 1 : 0)
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%').layoutWeight(1).clip(true)
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    .onAreaChange((_before: Area, area: Area) => {
      const width = Number(area.width);
      const height = Number(area.height);
      const inputFocused = this.editingAddress || this.typingFocused;
      const keepSettledHeight = inputFocused && this.viewportWidth === width && this.viewportHeight > height;
      if (!keepSettledHeight && (this.viewportWidth !== width || this.viewportHeight !== height)) {
        this.zoom = this.zoom.pan(0, 0, width, height);
        this.viewportWidth = width;
        this.viewportHeight = height;
      }
    })
  }

  @Builder
  private typingBar() {
    Row({ space: Tokens.spaceXs }) {
      IconButton({ text: '⌫', label: this.label('Backspace', '退格'), dark: this.dark, interactive: this.connected,
        onTap: () => { this.sendKey('Backspace'); } })
      TextInput({ text: this.typed, placeholder: this.label('Type into the page', '向网页输入文字') })
        .layoutWeight(1).height(38).fontSize(Tokens.textCaption).fontColor(this.ink()).backgroundColor(this.pill())
        .onFocus(() => { this.typingFocused = true; })
        .onBlur(() => { this.typingFocused = false; })
        .enterKeyType(EnterKeyType.Send).onChange((value: string) => { this.typed = value; })
        .onSubmit(() => { this.sendTyped(); })
      IconButton({ text: this.typed.length > 0 ? '↑' : '↵', label: this.label('Send to page', '发送到网页'),
        dark: this.dark, interactive: this.connected, onTap: () => { this.sendTyped(); } })
    }.width('100%').padding(Tokens.spaceSm)
  }

  private connect(): void {
    if (this.connection !== undefined || !this.visible) {
      return;
    }
    if (this.transport === undefined || this.threadId.length === 0) {
      this.error = this.label('The computer is not connected.', '电脑尚未连接。');
      this.publishPreview();
      return;
    }
    this.connectionGeneration += 1;
    this.connection = new LiveWorkspaceConnection(this.transport, `/ws/iab/${encodeURIComponent(this.threadId)}`,
      () => {
        this.connected = true;
        this.rtcAttempts = 0;
        this.error = '';
        if (this.pendingAddress.length > 0) {
          const address = this.pendingAddress;
          this.pendingAddress = '';
          this.navigate(address);
        }
        this.publishPreview();
      },
      () => {
        this.stopRTC('closed');
        this.clearPage();
        this.error = this.label('Could not reach the computer.', '无法连接到电脑。');
        this.publishPreview();
      },
      (data: string | ArrayBuffer) => {
        if (typeof data === 'string') {
          this.receive(data);
        }
      });
    this.connection.start();
  }

  private disconnect(): void {
    this.connectionGeneration += 1;
    this.stopRTC('closed');
    this.connection?.stop();
    this.connection = undefined;
    this.clearPage();
  }

  private clearPage(): void {
    this.connected = false;
    this.bound = false;
    this.loading = false;
    this.tabs = [];
    this.activeTabId = '';
    this.resetFrame();
    this.publishPreview();
  }

  private retryNow(): void {
    this.disconnect();
    this.error = '';
    this.connect();
  }

  private receive(value: string): void {
    const message = Wire.parseObject(value);
    if (message === undefined) {
      return;
    }
    switch (Wire.str(message, 'type')) {
      case 'status':
        this.bound = Wire.bool(message, 'bound') ?? false;
        this.resetFrame();
        this.error = Wire.str(message, 'error') ?? '';
        if (!this.bound && Wire.str(message, 'url') === undefined) {
          this.updateAddress(this.tabs.find((tab: BrowserTab) => tab.id === this.activeTabId)?.url ?? '');
        }
        this.receivePage(message);
        if (this.bound) {
          this.waitForStill();
          this.waitForPicture();
          this.requestRTC();
        } else {
          this.stopRTC('closed');
        }
        break;
      case 'page':
        this.receivePage(message);
        break;
      case 'frame':
        const frame = WorkspaceFrame.fromJson(message);
        if (frame !== undefined) {
          const wasBound = this.bound;
          this.bound = true;
          this.frames.enqueue(frame);
          if (!wasBound) this.requestRTC();
        }
        break;
      case 'tabs':
        this.receiveTabs(message);
        break;
      case 'error':
        this.stopPictureTimer();
        this.loading = false;
        this.error = Wire.str(message, 'message') ?? this.label('The browser returned an error.', '浏览器返回了错误。');
        break;
      case 'rtc_offer':
        if (this.rtcRequested) {
          const sdp = Wire.str(message, 'sdp') ?? '';
          if (sdp.length > 0) {
            this.rtcBridge.accept(sdp, JSON.stringify(message['iceServers'] ?? []), false);
          }
        }
        break;
      case 'rtc_ice':
        if (this.rtcRequested) this.rtcBridge.addIce(JSON.stringify(message['candidate'] ?? {}));
        break;
      case 'rtc':
        this.receiveRTCServerState(message);
        break;
    }
    this.publishPreview();
  }

  private receiveRTC(event: WorkspaceBrowserRTCEvent): void {
    const type = Wire.str(event, 'type') ?? '';
    if (type === 'answer') {
      const sdp = Wire.str(event, 'sdp');
      if (sdp !== undefined) this.sendSocket('rtc_answer', { 'sdp': sdp });
    } else if (type === 'ice') {
      const candidate = event['candidate'];
      if (candidate !== undefined) this.sendSocket('rtc_ice', { 'candidate': candidate });
    } else if (type === 'state') {
      this.rtcState = Wire.str(event, 'state') ?? 'unknown';
      if (this.rtcState !== 'connected') this.rtcVideoReady = false;
      if ((this.rtcState === 'failed' || this.rtcState === 'closed') && this.rtcRequested) {
        this.stopRTC(this.rtcState);
        this.scheduleRTCRetry();
      }
    } else if (type === 'video' && Wire.bool(event, 'ready') === true) {
      this.frameWidth = Wire.num(event, 'width') ?? this.frameWidth;
      this.frameHeight = Wire.num(event, 'height') ?? this.frameHeight;
      if (!this.awaitingStill) this.rtcVideoReady = true;
    } else if (type === 'video_progress') {
      const frames = Wire.num(event, 'frames') ?? 0;
      if (frames > this.rtcVideoFrames && !this.awaitingStill) this.rtcVideoReady = true;
      this.rtcVideoFrames = frames;
    }
    this.publishPreview();
  }

  private receiveRTCServerState(message: Record<string, Object>): void {
    this.rtcState = Wire.str(message, 'state') ?? 'unknown';
    if (this.rtcState !== 'connected') this.rtcVideoReady = false;
    if ((this.rtcState === 'failed' || this.rtcState === 'closed' || this.rtcState === 'unavailable')
      && this.rtcRequested) {
      this.stopRTC(this.rtcState);
      this.scheduleRTCRetry();
    }
  }

  private requestRTC(): void {
    if (this.previewOnly || !this.connected || !this.bound || this.rtcRequested || this.rtcRetryTimer !== -1
      || this.rtcAttempts >= 3) {
      return;
    }
    this.rtcAttempts += 1;
    this.rtcRequested = true;
    this.rtcState = 'connecting';
    this.rtcVideoReady = false;
    this.rtcVideoFrames = 0;
    this.sendSocket('rtc_start', { 'relayOnly': false });
  }

  private scheduleRTCRetry(): void {
    if (this.rtcRetryTimer !== -1 || this.rtcAttempts >= 3 || !this.connected || !this.bound) return;
    this.rtcRetryTimer = setTimeout(() => {
      this.rtcRetryTimer = -1;
      if (this.connected && this.bound) this.requestRTC();
    }, 6000 * this.rtcAttempts);
  }

  private stopRTC(state: string): void {
    if (this.rtcRetryTimer !== -1) {
      clearTimeout(this.rtcRetryTimer);
      this.rtcRetryTimer = -1;
    }
    const had = this.rtcRequested;
    this.rtcRequested = false;
    if (had) this.rtcBridge.stop();
    this.rtcVideoReady = false;
    this.rtcState = had ? state : 'idle';
    if (had && this.connected) this.sendSocket('rtc_stop');
  }

  private waitForStill(): void {
    this.cancelStillWait();
    this.awaitingStill = true;
    this.rtcVideoReady = false;
    this.rtcStillTimer = setTimeout(() => { this.stillArrived(); }, 2000);
  }

  private stillArrived(): void {
    if (!this.awaitingStill) return;
    this.awaitingStill = false;
    this.cancelStillWait();
    this.rtcVideoReady = false;
  }

  private cancelStillWait(): void {
    if (this.rtcStillTimer !== -1) {
      clearTimeout(this.rtcStillTimer);
      this.rtcStillTimer = -1;
    }
  }

  private receivePage(message: Record<string, Object>): void {
    const address = Wire.str(message, 'url');
    if (address !== undefined) {
      this.updateAddress(address);
    }
    this.loading = Wire.bool(message, 'loading') ?? false;
    this.noteVisit(Wire.str(message, 'title') ?? '');
  }

  private receiveTabs(message: Record<string, Object>): void {
    const tabs: BrowserTab[] = [];
    for (const raw of Wire.list(message, 'tabs')) {
      const tab = BrowserTab.from(raw);
      if (tab !== undefined) {
        tabs.push(tab);
      }
    }
    const activeId = Wire.str(message, 'activeId') ?? '';
    const changedActiveTab = activeId !== this.activeTabId;
    if (changedActiveTab) {
      const active = tabs.find((tab: BrowserTab) => tab.id === activeId);
      if (active !== undefined) {
        this.updateAddress(active.url);
        this.address = active.url;
        this.loading = active.loading;
      }
    }
    this.activeTabId = activeId;
    this.tabs = tabs;
    this.noteVisit(tabs.find((tab: BrowserTab) => tab.id === activeId)?.title ?? '');
    if (changedActiveTab && this.focusAddressAfterNewTab) {
      this.focusAddressAfterNewTab = false;
      setTimeout(() => {
        if (this.visible) {
          this.getUIContext().getFocusController().requestFocus('workspace-browser-address');
        }
      }, 250);
    }
  }

  private updateAddress(address: string): void {
    this.hostAddress = address;
    if (!this.editingAddress) {
      this.address = address;
    }
  }

  private resetFrame(): void {
    this.stopPictureTimer();
    this.cancelStillWait();
    this.awaitingStill = false;
    this.zoom = new BrowserZoom();
    this.clearPan();
    this.pinchStart = undefined;
    this.frames.reset();
    this.frameWidth = 0;
    this.frameHeight = 0;
    this.frameSequence = 0;
    this.replacePicture(undefined);
  }

  private waitForPicture(): void {
    this.pictureTimer = setTimeout(() => {
      this.pictureTimer = -1;
      if (this.bound && this.picture === undefined && this.error.length === 0) {
        this.error = this.label('Timed out waiting for a picture from the computer.', '等待电脑发送画面超时。');
        this.publishPreview();
      }
    }, 8000);
  }

  private stopPictureTimer(): void {
    if (this.pictureTimer !== -1) {
      clearTimeout(this.pictureTimer);
      this.pictureTimer = -1;
    }
  }

  private loadHistory(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    try {
      this.historyPath = context.filesDir + '/browser-history.json';
      if (fileIo.accessSync(this.historyPath)) {
        this.history = BrowserHistory.decode(fileIo.readTextSync(this.historyPath));
      }
    } catch (_) {
      Logger.warn('Could not read browser history.');
    }
  }

  private saveHistory(visits: BrowserVisit[]): void {
    if (visits === this.history) {
      return;
    }
    this.history = visits;
    if (this.historyPath.length === 0) {
      return;
    }
    try {
      const bytes = new util.TextEncoder().encodeInto(JSON.stringify(visits));
      const next = this.historyPath + '.tmp';
      const file = fileIo.openSync(next, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) {
          throw new Error('Incomplete history write.');
        }
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(next, this.historyPath);
    } catch (_) {
      Logger.warn('Could not save browser history.');
    }
  }

  private noteVisit(title: string): void {
    const active = this.tabs.find((tab: BrowserTab) => tab.id === this.activeTabId);
    if (this.bound && (active === undefined || !active.agent)) {
      this.saveHistory(BrowserHistory.note(this.history, this.hostAddress, title));
    }
  }

  private suggestions(): BrowserVisit[] {
    return BrowserHistory.matches(this.history, this.address, this.hostAddress);
  }

  private openAddress(address: string): void {
    this.addressInput.stopEditing();
    this.editingAddress = false;
    this.address = address;
    this.navigate(address);
  }

  private replacePicture(picture: image.PixelMap | undefined): void {
    const old = this.picture;
    this.picture = picture;
    if (picture === undefined) this.frameSequence = 0;
    if (old !== undefined && old !== picture) this.pendingPictureRelease.push(old);
  }

  private publishPreview(): void {
    try {
      this.onPreviewUpdate?.(WorkspacePreviewUpdate.make('browser', this.picture, this.frameWidth, this.frameHeight,
        this.frameSequence, this.connected, this.bound, this.error.length > 0, this.error,
        this.rtcState === 'connected' && this.rtcVideoReady));
    } finally {
      const replaced = this.pendingPictureRelease;
      this.pendingPictureRelease = [];
      for (const picture of replaced) picture.release().catch(() => {});
    }
  }

  previewModeChanged(): void {
    if (this.previewOnly) this.stopRTC('closed');
    else this.requestRTC();
    this.publishPreview();
  }

  private navigate(value: string): void {
    const address = value.trim();
    if (address.length === 0) {
      return;
    }
    const command: Record<string, Object> = {};
    command['url'] = address;
    if (this.send('navigate', command)) {
      this.error = '';
      this.loading = true;
    } else {
      this.pendingAddress = address;
    }
  }

  private sendTyped(): void {
    if (this.typed.length === 0) {
      this.sendKey('Enter');
      return;
    }
    const command: Record<string, Object> = {};
    command['text'] = this.typed;
    if (this.send('text', command)) {
      this.typed = '';
    }
  }

  private sendKey(key: string): void {
    const command: Record<string, Object> = {};
    command['key'] = key;
    this.send('key', command);
  }

  private tabCommand(action: string, id: string): void {
    const command: Record<string, Object> = {};
    command['action'] = action;
    if (id.length > 0) {
      command['id'] = id;
    }
    this.send('tab', command);
  }

  private eventPoint(event: GestureEvent): WorkspacePoint | undefined {
    const finger = event.fingerList[0];
    if (finger === undefined) {
      return undefined;
    }
    const point = this.zoom.local(finger.localX, finger.localY);
    return WorkspaceViewport.point(point.x, point.y, this.viewportWidth, this.viewportHeight,
      this.frameWidth, this.frameHeight);
  }

  private tap(event: GestureEvent, double: boolean): void {
    const point = this.eventPoint(event);
    if (point !== undefined) {
      const command: Record<string, Object> = {};
      command['x'] = point.x;
      command['y'] = point.y;
      this.send(double ? 'double_tap' : 'tap', command);
    }
  }

  private scroll(event: GestureEvent): void {
    const point = this.scrollPoint;
    const start = this.panZoom;
    this.pan(event);
    this.clearPan();
    const scale = this.zoom.scale *
      WorkspaceViewport.scale(this.viewportWidth, this.viewportHeight, this.frameWidth, this.frameHeight);
    if (point !== undefined && start !== undefined && scale > 0) {
      const dx = Math.round((this.zoom.x - start.x - event.offsetX) / scale);
      const dy = Math.round((this.zoom.y - start.y - event.offsetY) / scale);
      if (dx === 0 && dy === 0) {
        return;
      }
      const command: Record<string, Object> = {};
      command['x'] = point.x;
      command['y'] = point.y;
      command['dx'] = dx;
      command['dy'] = dy;
      command['id'] = ++this.scrollId;
      this.send('scroll', command);
    }
  }

  private clearPan(): void {
    this.scrollPoint = undefined;
    this.panZoom = undefined;
  }

  private pan(event: GestureEvent): void {
    if (this.panZoom !== undefined && this.panZoom.scale > 1) {
      this.zoom = this.panZoom.pan(event.offsetX, event.offsetY, this.viewportWidth, this.viewportHeight);
    }
  }

  private beginPinch(event: GestureEvent): void {
    this.pinchZoom = this.zoom;
    this.pinchStart = this.pinchCentre(event);
  }

  private pinch(event: GestureEvent): void {
    const centre = this.pinchCentre(event);
    if (this.pinchStart !== undefined && centre !== undefined && Number.isFinite(event.scale)) {
      this.zoom = this.pinchZoom.pinch(this.pinchStart, centre, event.scale, this.viewportWidth, this.viewportHeight);
    }
  }

  private pinchCentre(event: GestureEvent): WorkspacePoint | undefined {
    const first = event.fingerList[0];
    const second = event.fingerList[1];
    if (first === undefined || second === undefined) {
      return undefined;
    }
    const centre = new WorkspacePoint();
    centre.x = (first.localX + second.localX) / 2;
    centre.y = (first.localY + second.localY) / 2;
    return centre;
  }

  private send(type: string, command: Record<string, Object> = {}): boolean {
    if (this.rtcRequested && this.rtcState === 'connected') {
      const generation = this.connectionGeneration;
      const bridge = this.rtcBridge;
      const message: Record<string, Object> = {};
      for (const key of Object.keys(command)) message[key] = command[key];
      message['type'] = type;
      void bridge.sendInput(JSON.stringify(message)).then((sent: boolean): void => {
        if (!sent && generation === this.connectionGeneration) this.sendSocket(type, command);
      });
      return true;
    }
    return this.sendSocket(type, command);
  }

  private sendSocket(type: string, command: Record<string, Object> = {}): boolean {
    const sent = this.connection?.send(type, command) ?? false;
    if (!sent && this.connected) {
      this.error = this.label('Could not send input to the computer.', '无法将输入发送到电脑。');
    }
    return sent;
  }

  private label(english: string, chinese: string): string {
    return this.zh ? chinese : english;
  }

  private ink(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.foreground2Dark : Palette.foreground2;
  }

  private pill(): string {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
