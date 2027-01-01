import { image } from '@kit.ImageKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { resourceText } from '../../design/SafeText';
import { util } from '@kit.ArkTS';
import { KeyCode } from '@kit.InputKit';
import { i18n } from '@kit.LocalizationKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { Haptics } from '../../platform/Haptics';
import { SpeechPrefs, SpeechRecognizeSession } from '../../platform/Speech';
import { Wire } from '../../core/herdr/HerdrModels';
import { HostTransport } from '../../core/networking/HostTransport';
import { LiveWorkspaceConnection } from '../../core/workspace/LiveWorkspaceConnection';
import { ScreenFreezeWatch, ScreenInputWatch } from '../../core/workspace/ScreenFreezeWatch';
import { WorkspaceFrame, WorkspacePoint } from '../../core/workspace/WorkspaceFrame';
import { WorkspacePreviewCallback, WorkspacePreviewUpdate } from '../../core/workspace/WorkspacePreview';
import { IconButton } from '../../design/Controls';
import { Palette, Tokens } from '../../design/Tokens';
import { WorkspaceFrameDecoder } from '../../platform/WorkspaceFrameDecoder';
import { WorkspaceRTCEvent, WorkspaceScreenRTC, WorkspaceScreenRTCWeb } from './WorkspaceScreenRTC';
import { WorkspaceScreenCursorShape, WorkspaceScreenRemotePointer } from './WorkspaceScreenCursor';
import { WorkspaceScreenGamepad } from './WorkspaceScreenGamepad';
import { WorkspaceScreenKeys } from './WorkspaceScreenKeys';
import { WorkspaceScreenDock, WorkspaceScreenDockApp, workspaceReduceMotion } from './WorkspaceScreenDock';
import { WorkspaceLaptopTrackpadAction, WorkspaceScreenLaptopDeck } from './WorkspaceScreenLaptopDeck';
import { WorkspaceScreenFold } from './WorkspaceScreenFold';
import { SecretStore } from '../pairing/SecretStore';
import {
  WorkspaceScreenGestureHint,
  WorkspaceScreenGestureHintRow,
  WorkspaceScreenPointerMode,
  WorkspaceScreenScrollAccumulator,
  WorkspaceScreenScrollMomentum,
  WorkspaceScreenTwoFingerGesture
} from './WorkspaceScreenGestureState';
import { WorkspaceScreenPoint, WorkspaceScreenRect, WorkspaceScreenScale, WorkspaceScreenScaleState, WorkspaceScreenSize } from './WorkspaceScreenScale';

class ScreenDisplay {
  id: number = 0;
  name: string = '';
  width: number = 0;
  height: number = 0;
  primary: boolean = false;
}

class ScreenSize {
  width: number = 0;
  height: number = 0;
}

class ScreenWindowChoice {
  id: number = 0;
  bundleId: string = '';
  app: string = '';
  title: string = '';
  width: number = 0;
  height: number = 0;
  focused: boolean = false;
  displayId: number = -1;
  icon: image.PixelMap | undefined = undefined;
  thumb: image.PixelMap | undefined = undefined;

  static from(raw: Record<string, Object>): ScreenWindowChoice | undefined {
    const id = Wire.num(raw, 'id');
    if (id === undefined || !Number.isInteger(id)) {
      return undefined;
    }
    const choice = new ScreenWindowChoice();
    choice.id = id;
    choice.bundleId = Wire.str(raw, 'bundleId') ?? '';
    choice.app = Wire.str(raw, 'app') || 'Window';
    choice.title = Wire.str(raw, 'title') || '';
    choice.width = Wire.num(raw, 'width') ?? 0;
    choice.height = Wire.num(raw, 'height') ?? 0;
    choice.focused = Wire.bool(raw, 'focused') === true;
    choice.displayId = Wire.num(raw, 'displayId') ?? -1;
    return choice;
  }

  static async decodeImage(encoded: string): Promise<image.PixelMap | undefined> {
    if (encoded.length === 0) return undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      const bytes = await new util.Base64Helper().decode(encoded);
      source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset,
        bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      return await source.createPixelMap();
    } catch (_) {
      return undefined;
    } finally {
      await source?.release().catch(() => {});
    }
  }

  async release(): Promise<void> {
    await this.icon?.release().catch(() => {});
    await this.thumb?.release().catch(() => {});
    this.icon = undefined;
    this.thumb = undefined;
  }

  displayName(): string {
    return this.title.length > 0 ? `${this.app} · ${this.title}` : this.app;
  }
}

class ScreenWorkspaceChoice {
  id: string = '';
  name: string = '';
  active: boolean = false;
  apps: string[] = [];
}

/** Full-workspace viewer for the paired computer's screen and input socket. */
@Component
export struct WorkspaceScreenView {
  @Prop dark: boolean = false;
  /** Keep the JPEG PixelMap stream available to a parent PIP subscriber. */
  @Prop @Watch('previewModeChanged') previewOnly: boolean = false;
  @StorageProp('alma.foreground') @Watch('foregroundChanged') foreground: boolean = true;
  transport: HostTransport | undefined = undefined;
  encrypted: boolean = false;
  pairingId: string = '';
  onClose: (() => void) | undefined = undefined;
  onPreviewUpdate: WorkspacePreviewCallback | undefined = undefined;

  @State private picture: image.PixelMap | undefined = undefined;
  /** Replaced frames stay alive until the parent has received the new preview. */
  private pendingPictureRelease: image.PixelMap[] = [];
  @State private connected: boolean = false;
  @State private rtcVideoReady: boolean = false;
  @State private rtcAudioAvailable: boolean = false;
  @State private rtcInfo: string = '';
  @State private rtcState: string = 'idle';
  @State private soundMuted: boolean = false;
  @State private ready: boolean = false;
  @State private frozen: boolean = false;
  @State private locked: boolean = false;
  @State private unlockAtComputer: boolean = false;
  @State private unlocking: boolean = false;
  @State private password: string = '';
  @State private rememberPassword: boolean = true;
  @State private unlockError: string = '';
  @State private displays: ScreenDisplay[] = [];
  @State private activeDisplay: number = -1;
  @State private windows: ScreenWindowChoice[] = [];
  @State private windowsSupported: boolean = false;
  @State private windowOrbSupported: boolean = false;
  @State private windowOrbTrailing: boolean = true;
  @State private windowOrbY: number = 0.42;
  @State private windowOrbDragX: number = 0;
  @State private windowOrbDragY: number = 0;
  @State private windowOrbDragging: boolean = false;
  @State private windowOrbScale: number = 1;
  @State private windowOrbAwake: boolean = true;
  @State private reduceMotion: boolean = false;
  private windowOrbDroppedAt: number = 0;
  @State private windowCloseKind: string = '';
  @State private windowFocusSupported: boolean = false;
  @State private windowsLoading: boolean = false;
  @State private windowsError: string = '';
  @State private windowTarget: number = -1;
  @State private currentWindow: string = '';
  @State private windowPickerShown: boolean = false;
  @State private windowWallShown: boolean = false;
  @State private dockAppsOpen: boolean = false;
  @State private windowFocusNotice: string = '';
  @State private workspaces: ScreenWorkspaceChoice[] = [];
  @State private selectedWorkspace: string = '';
  @State private phoneDisplayOffered: boolean = false;
  @State private phoneDisplayShown: boolean = false;
  @State private mediaKeysOffered: boolean = false;
  @State private phoneDisplayError: string = '';
  @State private keyboardHeight: number = 0;
  @State private rtcSurfaceEpoch: number = 0;
  @State private scaleMode: string = 'fit';
  @State private fitPhone: boolean = false;
  @State private fitSize: string = 'balanced';
  @State private macChromeOffered: boolean = false;
  @State private macMenuBar: boolean = false;
  @State private macDock: boolean = false;
  @State private privacyState: string = '';
  @State private privacyWanted: boolean = false;
  @State private mouseMode: boolean = false;
  @State private cursorX: number = 0.5;
  @State private cursorY: number = 0.5;
  @State private draggingPointer: boolean = false;
  @State private zoom: number = 1;
  @State private panX: number = 0;
  @State private panY: number = 0;
  @State private laptopTabletop: boolean = false;
  @State private laptopDeckDismissed: boolean = false;
  @State private deckMode: string = 'keys';
  @State private deckLook: string = '';
  @State private screenHeaderHeight: number = 0;
  @State private remoteCursorShape: WorkspaceScreenCursorShape | undefined = undefined;
  @State private phoneDrawsPointer: boolean = false;
  @State private hintMode: WorkspaceScreenPointerMode | undefined = undefined;
  @State private shortcutExpanded: boolean = false;
  @State private shortcutPreset: string = 'auto';
  @State private hostPlatform: string = '';
  @State private hostDesktop: string = '';
  @State private modifiers: Record<string, string> = {};
  @State private gameMode: string = 'off';
  @State private gameWasd: boolean = false;
  @State private gameSources: Record<string, string[]> = {};
  private screenHardwareModifiers: Map<string, boolean> = new Map<string, boolean>();
  private screenHardwareKeys: Map<string, string> = new Map<string, string>();
  private controllerAxisX: number = 0;
  private controllerAxisY: number = 0;
  private controllerHatX: number = 0;
  private controllerHatY: number = 0;
  @State private naturalScroll: boolean = true;
  @State private scrollInfoAvailable: boolean = false;
  @State private scrollValue: number = 0;
  @State private scrollVisible: number = 0.12;
  @State private scrollTouching: boolean = false;
  @State private scrollHeld: number | undefined = undefined;
  @State private scrollFlashed: boolean = false;
  @State private quality: string = 'smooth';
  @State private error: string = '';
  @State private typing: boolean = false;
  @State private typed: string = '';
  @State private clipboardHasText: boolean = false;
  @State private clipboardAvailabilityKnown: boolean = false;
  @State private clipboardNotice: boolean = false;
  @State private dictating: boolean = false;
  @State private dictationText: string = '';
  @State private dictationError: string = '';

  private zh: boolean = false;
  private settings: preferences.Preferences | undefined = undefined;
  private target: number | undefined = undefined;
  private connection: LiveWorkspaceConnection | undefined = undefined;
  private rtcBridge: WorkspaceScreenRTC = new WorkspaceScreenRTC();
  private readonly remotePointer: WorkspaceScreenRemotePointer = new WorkspaceScreenRemotePointer();
  private readonly screenFold: WorkspaceScreenFold = new WorkspaceScreenFold();
  private gestureHint: WorkspaceScreenGestureHint | undefined = undefined;
  private readonly twoFinger: WorkspaceScreenTwoFingerGesture = new WorkspaceScreenTwoFingerGesture();
  private readonly scrollAccumulator: WorkspaceScreenScrollAccumulator = new WorkspaceScreenScrollAccumulator();
  private readonly scrollMomentum: WorkspaceScreenScrollMomentum = new WorkspaceScreenScrollMomentum();
  private dictation: SpeechRecognizeSession | undefined = undefined;
  private readonly freezeWatch: ScreenFreezeWatch = new ScreenFreezeWatch();
  private readonly inputWatch: ScreenInputWatch = new ScreenInputWatch();
  private readonly frames: WorkspaceFrameDecoder = new WorkspaceFrameDecoder(
    (picture: image.PixelMap, frame: WorkspaceFrame) => { this.showFrame(picture, frame); },
    () => {
      this.error = this.label('Could not display this screen image.', '无法显示这张屏幕图像。');
      this.publishPreview();
    });
  private tick: number = -1;
  private rtcEpoch: number = 0;
  private rtcAttempts: number = 0;
  private rtcRequested: boolean = false;
  private rtcInputFailures: number = 0;
  private rtcRetry: number = -1;
  private rtcConnectWatchdog: number = -1;
  private rtcVideoWatchdog: number = -1;
  private rtcDisconnectWatchdog: number = -1;
  private rtcHealthyAt: number = -1;
  private rtcFrameCount: number = 0;
  /** Whether ArkUI reports the RTC layer as inside the visible area. */
  private rtcSurfaceVisible: boolean = true;
  private inputSequence: number = 0;
  private inputSendTail: Promise<void> = Promise.resolve();
  private buttonHeld: boolean = false;
  private reportedPictures: number = 0;
  private rebuiltAt: number = -1;
  private rebuiltFor: number = -1;
  private rebuildCount: number = 0;
  private lastForceReconnectAt: number = 0;
  private screenBound: boolean = false;
  private screenLog: string[] = [];
  private openedAt: number = 0;
  private waitingForStatus: boolean = false;
  private timeoutRetried: boolean = false;
  private lastStatsAt: number = 0;
  private lastUnlockAt: number = 0;
  private frameWidth: number = 0;
  private frameHeight: number = 0;
  private frameSequence: number = 0;
  private displayWidth: number = 0;
  private displayHeight: number = 0;
  private viewportWidth: number = 0;
  private viewportHeight: number = 0;
  /** The canvas last measured with the software keyboard down. */
  private fitCanvasWidth: number = 0;
  private fitCanvasHeight: number = 0;
  private mainWindow: window.Window | undefined = undefined;
  private keyboardListener: ((height: number) => void) | undefined = undefined;
  private lastPhoneSize: string = '';
  private trackpadX: number = 0;
  private trackpadY: number = 0;
  private trackpadLastAt: number = 0;
  private trackpadSpeed: number = 0;
  private twoFingerDistance: number = 1;
  private twoFingerLastAt: number = 0;
  private twoFingerVelocityX: number = 0;
  private twoFingerVelocityY: number = 0;
  private scrollDragMirrored: boolean = false;
  private scrollStripLastY: number = 0;
  private scrollFlashTimer: number = -1;
  private scrollReleaseTimer: number = -1;
  private scrollFlushTimer: number = -1;
  private scrollSentAt: number = 0;
  private scrollTarget: number | undefined = undefined;
  private scrollMomentumTimer: number = -1;
  private repeatStartTimer: number = -1;
  private repeatTimer: number = -1;
  private repeatFired: boolean = false;
  private repeatCombo: string = '';
  private shortcutTouchX: number = 0;
  private shortcutTouchY: number = 0;
  private shortcutCancelled: boolean = false;
  private scrollGrab: number = 0;
  private windowsTimeout: number = -1;
  private windowsLightTimeout: number = -1;
  private windowOrbFadeTimer: number = -1;
  private windowForwardRefreshTimer: number = -1;
  private windowCloseRefreshTimer: number = -1;
  private viewportReport: number = -1;
  private windowsLoaded: boolean = false;
  private windowsDecodeEpoch: number = 0;
  private windowsLightPending: boolean = false;
  private lastDockWindowsAt: number = 0;
  private dockFocusId: number = -1;
  private dockFocusApp: string = '';
  private dockFocusAttempt: number = 0;
  private dockFocusTimer: number = -1;
  private dockNoticeTimer: number = -1;
  private clipboardNoticeTimer: number = -1;
  private clipboardUpdateListener: (() => void) | undefined = undefined;
  private clipboardAvailabilityEpoch: number = 0;
  private privacyAsked: boolean = false;
  private macChromeAsked: boolean = false;
  private panPoint: WorkspacePoint | undefined = undefined;
  private panLastX: number = 0;
  private panLastY: number = 0;
  private twoFingerActive: boolean = false;
  private autoUnlockTried: boolean = false;
  private autoUnlockAttempt: boolean = false;
  private rememberPending: string | undefined = undefined;
  private dictationEpoch: number = 0;

  private readPreference(key: string, fallback: preferences.ValueType): preferences.ValueType {
    try {
      return this.settings?.getSync(key, fallback) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  private writePreference(key: string, value: preferences.ValueType): void {
    try {
      this.settings?.putSync(key, value);
      if (this.settings !== undefined) {
        this.settings.flush().catch(() => {});
      }
    } catch (_) {
    }
  }

  private listenForClipboard(): void {
    const systemPasteboard = pasteboard.getSystemPasteboard();
    const listener = (): void => { this.refreshClipboardAvailability(); };
    this.clipboardUpdateListener = listener;
    try {
      systemPasteboard.on('update', listener);
    } catch (_) {
      this.clipboardUpdateListener = undefined;
    }
    this.refreshClipboardAvailability();
  }

  private stopListeningForClipboard(): void {
    this.clipboardAvailabilityEpoch++;
    const listener = this.clipboardUpdateListener;
    if (listener !== undefined) {
      try {
        pasteboard.getSystemPasteboard().off('update', listener);
      } catch (_) {
      }
    }
    this.clipboardUpdateListener = undefined;
    this.clipboardHasText = false;
    this.clipboardAvailabilityKnown = false;
  }

  private refreshClipboardAvailability(): void {
    const epoch = ++this.clipboardAvailabilityEpoch;
    pasteboard.getSystemPasteboard().getMimeTypes().then((types: string[]) => {
      if (epoch !== this.clipboardAvailabilityEpoch) return;
      this.clipboardAvailabilityKnown = true;
      this.clipboardHasText = types.includes(pasteboard.MIMETYPE_TEXT_PLAIN);
    }).catch(() => {
      if (epoch !== this.clipboardAvailabilityEpoch) return;
      // The type list may be private until the user taps Paste and grants access.
      this.clipboardAvailabilityKnown = false;
    });
  }

  private listenForKeyboard(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    window.getLastWindow(context).then((main: window.Window) => {
      this.mainWindow = main;
      this.keyboardListener = (height: number): void => {
        this.keyboardHeight = Math.max(0, this.getUIContext().px2vp(height));
        if (this.keyboardHeight === 0) this.reportViewport();
      };
      try {
        main.on('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
        this.keyboardListener = undefined;
      }
    }).catch(() => {
      this.keyboardListener = undefined;
    });
  }

  aboutToAppear(): void {
    this.publishPreview();
    this.listenForKeyboard();
    this.listenForClipboard();
    this.reduceMotion = workspaceReduceMotion();
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    const context = this.getUIContext().getHostContext();
    if (context !== undefined) {
      try {
        this.settings = preferences.getPreferencesSync(context, { name: 'alma.screen' });
        this.fitPhone = this.readPreference('screen.fitPhone', true) === true;
        this.fitSize = String(this.readPreference('screen.fitPhoneSize', 'balanced'));
        this.privacyWanted = this.readPreference('screen.privacyScreen', false) === true;
        this.quality = String(this.readPreference('screen.quality', 'smooth'));
        this.mouseMode = this.readPreference('screen.mouseMode', false) === true;
        this.shortcutPreset = String(this.readPreference('screen.shortcutPreset', 'auto'));
        const savedDeckMode = String(this.readPreference('screen.deckMode', 'keys'));
        this.deckMode = savedDeckMode === 'trackpad' || savedDeckMode === 'zoom' ? savedDeckMode : 'keys';
        const savedDeckLook = String(this.readPreference('screen.deckLook', ''));
        this.deckLook = savedDeckLook === 'light' || savedDeckLook === 'dark' ? savedDeckLook : '';
        const savedGameMode = this.readPreference('screen.gameMode', 'off');
        this.gameMode = savedGameMode === 'keys' || savedGameMode === 'controller' ? savedGameMode : 'off';
        this.gameWasd = this.readPreference('screen.gameArrows', 'arrows') === 'wasd';
        this.naturalScroll = this.readPreference('screen.naturalScroll', true) !== false;
        this.soundMuted = this.readPreference('screen.soundMuted', false) === true;
        this.scaleMode = WorkspaceScreenScale.restore(this.settings);
        this.windowOrbTrailing = this.readPreference('screen.windowOrb.trailing', true) === true;
        const savedOrbY = Number(this.readPreference('screen.windowOrb.y', 0.42));
        if (Number.isFinite(savedOrbY)) this.windowOrbY = Math.min(Math.max(savedOrbY, 0), 1);
      } catch (_) {
      }
    }
    this.screenFold.start(() => { this.refreshLaptopPosture(); });
    this.refreshLaptopPosture();
    this.wakeWindowOrb();
    this.gestureHint = new WorkspaceScreenGestureHint((mode: WorkspaceScreenPointerMode | undefined): void => {
      this.hintMode = mode;
    });
    this.rtcBridge.setEventHandler((event: WorkspaceRTCEvent): void => { this.receiveRTC(event); });
    this.foregroundChanged();
  }

  aboutToDisappear(): void {
    if (this.mainWindow !== undefined && this.keyboardListener !== undefined) {
      try {
        this.mainWindow.off('keyboardHeightChange', this.keyboardListener);
      } catch (_) {
      }
    }
    this.keyboardListener = undefined;
    this.mainWindow = undefined;
    this.stopListeningForClipboard();
    this.clearScreenHardwareKeys();
    if (this.clipboardNoticeTimer !== -1) {
      clearTimeout(this.clipboardNoticeTimer);
      this.clipboardNoticeTimer = -1;
    }
    this.screenFold.stop();
    this.disconnect(true);
    this.publishPreview();
    this.gestureHint?.close();
    this.clearWindowFocusTimers();
    this.clearWindowOrbFadeTimer();
    this.releaseWindowImages();
  }

  foregroundChanged(): void {
    if (this.foreground) {
      this.refreshClipboardAvailability();
      this.reduceMotion = workspaceReduceMotion();
      this.connect();
    } else {
      this.disconnect(true);
    }
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceXs }) {
        IconButton({ icon: $r('sys.symbol.chevron_backward'), iconSize: 20,
          immersive: true, label: this.label('Close Screen', '关闭屏幕'), dark: this.dark,
          onTap: () => { this.onClose?.(); } })
        Text(this.currentWindow.length > 0 ? this.currentWindow : this.label('Screen', '屏幕'))
          .fontSize(Tokens.textBody).fontColor(this.ink())
          .fontWeight(FontWeight.Medium).layoutWeight(1)
        if (this.displays.length > 1) {
          IconButton({ icon: $r('sys.symbol.display'), iconSize: 18,
            immersive: true, label: this.label('Displays', '显示器'), dark: this.dark })
            .bindMenu(this.displayMenu)
        }
        IconButton({ text: this.scaleIcon(), iconSize: 18,
          tint: this.scaleMode === 'fit' ? this.secondary() : (this.dark ? Palette.primaryDark : Palette.primary),
          immersive: true, label: this.scaleLabel(), dark: this.dark, interactive: this.ready })
          .onClick(() => { this.setScaleMode(WorkspaceScreenScale.next(this.scaleMode)); })
        if (this.ready || this.windowsSupported || this.phoneDisplayOffered || this.macChromeOffered
          || this.privacyState.length > 0 || this.workspaces.length > 0) {
          IconButton({ icon: $r('sys.symbol.ellipsis_circle'), iconSize: 18,
            immersive: true, label: this.label('Screen controls', '屏幕控制'), dark: this.dark })
            .bindMenu(this.sessionMenu)
        }
        if (!this.locked && !this.unlockAtComputer) {
          IconButton({ icon: $r('sys.symbol.keyboard'), iconSize: 18,
            immersive: true,
            tint: this.typing
              ? (this.dark ? Palette.primaryDark : Palette.primary)
              : this.secondary(),
            label: this.label('Keyboard', '键盘'), dark: this.dark, interactive: this.ready,
            onTap: () => { this.typing = !this.typing; } })
          IconButton({ text: this.mouseMode ? '↖' : '☝', iconSize: 18,
            immersive: true,
            tint: this.mouseMode ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary(),
            label: this.mouseMode ? this.resourceText($r('app.string.screen_mouse_mode'), 'Mouse mode') : this.resourceText($r('app.string.screen_touch_mode'), 'Touch mode'),
            dark: this.dark, interactive: this.ready,
            onTap: () => { this.setMouseMode(!this.mouseMode); } })
          if (SpeechPrefs.dictationEnabled()) {
            IconButton({ icon: this.dictating ? $r('sys.symbol.stop_circle_fill') : $r('sys.symbol.mic'), iconSize: 18,
              immersive: true,
              tint: this.dictating ? (this.dark ? Palette.primaryDark : Palette.primary) : this.secondary(),
              label: this.dictating ? this.resourceText($r('app.string.screen_dictation_stop'), 'Stop dictation') : this.resourceText($r('app.string.screen_dictation_start'), 'Start dictation'),
              dark: this.dark, interactive: this.ready,
              onTap: () => { this.toggleRemoteDictation(); } })
          }
          IconButton({ text: this.gameMode === 'keys' ? '●' : this.gameMode === 'controller' ? '🎮' : '◎', iconSize: 18,
            immersive: true,
            tint: this.gameMode === 'off' ? this.secondary() : (this.dark ? Palette.primaryDark : Palette.primary),
            label: this.gameMode === 'keys' ? this.resourceText($r('app.string.screen_game_keys'), 'Game keys')
              : this.gameMode === 'controller' ? this.resourceText($r('app.string.screen_game_controller'), 'Game controller') : this.resourceText($r('app.string.screen_game_off'), 'Game controls off'),
            dark: this.dark, interactive: this.ready })
            .bindMenu(this.gameMenu)
        }
      }.width('100%').padding(Tokens.spaceSm)
        .onAreaChange((_before: Area, area: Area) => { this.screenHeaderHeight = Number(area.height); })
      this.screenBodyView()
      if ((!this.fitPhone || !this.phoneDisplayOffered) && (this.locked || this.unlockAtComputer)) {
        this.unlockBar()
      } else if ((!this.fitPhone || !this.phoneDisplayOffered) && this.typing && this.ready) {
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
  private scaleMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.screen_scale_fit') }).selectIcon(true).selected(this.scaleMode === 'fit')
        .onClick(() => { this.setScaleMode('fit'); })
      MenuItem({ content: $r('app.string.screen_scale_fill') }).selectIcon(true).selected(this.scaleMode === 'fill')
        .onClick(() => { this.setScaleMode('fill'); })
      MenuItem({ content: $r('app.string.screen_scale_original') }).selectIcon(true).selected(this.scaleMode === 'original')
        .onClick(() => { this.setScaleMode('original'); })
    }
  }

  @Builder
  private gameMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.screen_game_off') }).selectIcon(true).selected(this.gameMode === 'off')
        .onClick(() => { this.setGameMode('off'); })
      MenuItem({ content: $r('app.string.screen_game_keys') }).selectIcon(true).selected(this.gameMode === 'keys')
        .onClick(() => { this.setGameMode('keys'); })
      MenuItem({ content: $r('app.string.screen_game_controller') }).selectIcon(true).selected(this.gameMode === 'controller')
        .onClick(() => { this.setGameMode('controller'); })
    }
  }

  @Builder
  private sessionMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.screen_scale_fit') }).selectIcon(true).selected(this.scaleMode === 'fit')
        .onClick(() => { this.setScaleMode('fit'); })
      MenuItem({ content: $r('app.string.screen_scale_fill') }).selectIcon(true).selected(this.scaleMode === 'fill')
        .onClick(() => { this.setScaleMode('fill'); })
      MenuItem({ content: $r('app.string.screen_scale_original') }).selectIcon(true).selected(this.scaleMode === 'original')
        .onClick(() => { this.setScaleMode('original'); })
      if (this.windowsSupported) {
        MenuItem({ content: this.label('Desktop', '桌面') }).selectIcon(true).selected(this.windowTarget < 0)
          .onClick(() => { this.chooseDesktop(); })
        MenuItem({ content: this.label('Window previews…', '窗口预览…') })
          .onClick(() => { this.openWindowPicker(); })
        if (this.windows.length === 0) {
          MenuItem({ content: this.windowsLoading
            ? this.label('Loading windows…', '正在加载窗口…')
            : this.label('Refresh windows', '刷新窗口') })
            .onClick(() => { this.requestWindows(); })
        }
        if (this.windowsError.length > 0) {
          MenuItem({ content: this.windowsError }).onClick(() => { this.requestWindows(); })
        }
        ForEach(this.windows, (window: ScreenWindowChoice) => {
          MenuItem({ content: window.displayName() }).selectIcon(true)
            .selected(window.id === this.windowTarget)
            .onClick(() => { this.chooseWindow(window); })
        }, (window: ScreenWindowChoice) => String(window.id))
        if (this.windowOrbSupported && this.windowTarget < 0) {
          MenuItem({ content: this.label('Previous window', '上一个窗口') })
            .onClick(() => { this.focusPreviousWindow(); })
        }
        if (this.windowCloseKind.length > 0 && this.windowTarget >= 0) {
          MenuItem({ content: this.label('Close window', '关闭窗口') })
            .onClick(() => { this.closeCurrentWindow(); })
        }
      }
      if (this.phoneDisplayOffered) {
        MenuItem({ content: this.label('Fit to phone screen', '适配手机屏幕') })
          .selectIcon(true).selected(this.fitPhone)
          .onClick(() => { this.setFitPhone(!this.fitPhone); })
        MenuItem({ content: this.label('Larger text', '更大的文字') })
          .selectIcon(true).selected(this.fitSize === 'larger')
          .onClick(() => { this.setFitSize('larger'); })
        MenuItem({ content: this.label('Balanced display', '均衡显示') })
          .selectIcon(true).selected(this.fitSize === 'balanced')
          .onClick(() => { this.setFitSize('balanced'); })
        MenuItem({ content: this.label('More space', '更多空间') })
          .selectIcon(true).selected(this.fitSize === 'more')
          .onClick(() => { this.setFitSize('more'); })
        if (this.phoneDisplayError.length > 0) {
          MenuItem({ content: this.phoneDisplayError })
        }
      }
      if (this.macChromeOffered) {
        MenuItem({ content: this.label('Menu Bar', '菜单栏') }).selectIcon(true).selected(this.macMenuBar)
          .onClick(() => { this.setMacChrome('menuBar', !this.macMenuBar); })
        MenuItem({ content: this.label('Dock', '程序坞') }).selectIcon(true).selected(this.macDock)
          .onClick(() => { this.setMacChrome('dock', !this.macDock); })
      }
      if (this.privacyState.length > 0) {
        MenuItem({ content: this.label('Privacy screen', '隐私屏幕') })
          .selectIcon(true).selected(this.privacyWanted && this.privacyState !== 'dismissed')
          .onClick(() => { this.setPrivacyScreen(!(this.privacyWanted && this.privacyState !== 'dismissed')); })
        if (this.privacyState === 'dismissed') {
          MenuItem({ content: this.label('Turned off at the computer', '已在电脑上关闭') })
        }
        if (this.privacyState === 'unsupported' && this.privacyWanted) {
          MenuItem({ content: this.label('This computer cannot turn on the privacy screen.', '这台电脑无法开启隐私屏幕。') })
        }
      }
      if (this.workspaces.length > 0) {
        ForEach(this.workspaces, (workspace: ScreenWorkspaceChoice) => {
          MenuItem({ content: workspace.name }).selectIcon(true).selected(workspace.active)
            .onClick(() => { this.connection?.send('workspace', { 'id': workspace.id }); })
        }, (workspace: ScreenWorkspaceChoice) => workspace.id)
      }
      if (this.rtcAudioAvailable) {
        MenuItem({ content: $r('app.string.screen_mute_audio') }).selectIcon(true).selected(this.soundMuted)
          .onClick(() => { this.setSoundMuted(!this.soundMuted); })
      }
      MenuItem({ content: $r('app.string.screen_gesture_help') })
        .onClick(() => { this.showGestureHint(this.mouseMode ? 'mouse' : 'touch'); })
      if (this.rtcInfo.length > 0) {
        MenuItem({ content: this.rtcInfo })
      }
      if (!this.locked && !this.unlockAtComputer && this.ready) {
        MenuItem({ content: this.label('Lock computer', '锁定电脑') })
          .onClick(() => { this.connection?.send('lock'); })
      }
      if (this.ready) {
        MenuItem({ content: this.label('Data Saver', '省流量') }).selectIcon(true).selected(this.quality === 'saver')
          .onClick(() => { this.setQuality('saver'); })
        MenuItem({ content: this.label('Balanced quality', '均衡画质') }).selectIcon(true).selected(this.quality === 'balanced')
          .onClick(() => { this.setQuality('balanced'); })
        MenuItem({ content: this.label('Smooth', '流畅') }).selectIcon(true).selected(this.quality === 'smooth')
          .onClick(() => { this.setQuality('smooth'); })
        MenuItem({ content: this.label('HD', '高清') }).selectIcon(true).selected(this.quality === 'hd')
          .onClick(() => { this.setQuality('hd'); })
        MenuItem({ content: this.label('Native', '原生') }).selectIcon(true).selected(this.quality === 'native')
          .onClick(() => { this.setQuality('native'); })
      }
    }
  }

  private dockApps(): ScreenWindowChoice[] {
    const apps: ScreenWindowChoice[] = [];
    const seen: string[] = [];
    for (const window of this.windows) {
      const key = window.bundleId.length > 0 ? window.bundleId : window.app;
      if (seen.includes(key)) continue;
      seen.push(key);
      apps.push(window);
      if (apps.length >= 24) break;
    }
    return apps;
  }

  private laptopDockApps(): WorkspaceScreenDockApp[] {
    const apps: WorkspaceScreenDockApp[] = [];
    for (const window of this.dockApps()) {
      apps.push({ id: window.id, bundleId: window.bundleId, app: window.app, icon: window.icon });
      if (apps.length >= 5) break;
    }
    return apps;
  }

  @Builder
  private dockAppIcon(window: ScreenWindowChoice, side: number) {
    if (window.icon !== undefined) {
      Image(window.icon).width(side).height(side).objectFit(ImageFit.Contain)
        .borderRadius(Math.round(side * 0.22)).accessibilityText(window.app)
    } else {
      Text(window.app.length > 0 ? window.app.substring(0, 1) : '?')
        .fontSize(Math.round(side * 0.48)).fontWeight(FontWeight.Medium).fontColor(this.ink())
        .width(side).height(side).textAlign(TextAlign.Center).borderRadius(Math.round(side * 0.22))
        .backgroundColor(this.pill()).accessibilityText(window.app)
    }
  }

  @Builder
  private dockAppsStrip() {
    Column() {
      if (this.dockAppsOpen) {
        Row({ space: Tokens.spaceXs }) {
          WorkspaceScreenDock({
            apps: this.dockApps(), dark: this.dark,
            onChoose: (app: WorkspaceScreenDockApp, dragged: boolean) => {
              const window = this.windows.find((candidate: ScreenWindowChoice) => candidate.id === app.id);
              if (window !== undefined) this.focusDockApp(window, dragged);
            }
          }).layoutWeight(1)
          IconButton({ icon: $r('sys.symbol.xmark'), iconSize: 14,
            label: this.label('Close apps', '关闭应用列表'), dark: this.dark,
            onTap: () => { this.dockAppsOpen = false; } })
        }.width('100%').alignItems(VerticalAlign.Center)
      } else {
        Row({ space: Tokens.spaceSm }) {
          Row({ space: 0 }) {
            ForEach(this.dockApps().slice(0, 3), (window: ScreenWindowChoice) => {
              this.dockAppIcon(window, 25)
            }, (window: ScreenWindowChoice) => String(window.id))
          }
          Text(this.label('Apps', '应用')).fontSize(Tokens.textCaption).fontColor(this.ink())
          Text(this.label('Choose an app', '选择应用')).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: 6, bottom: 6 })
          .borderRadius(18).backgroundColor(this.dark ? '#d9222228' : '#e6ffffff')
          .onClick(() => {
            this.dockAppsOpen = true;
            this.requestWindows(true);
          })
          .accessibilityText(this.label('Apps, choose an app to bring forward', '应用，选择要切换到前台的应用'))
      }
      if (this.windowFocusNotice.length > 0) {
        Text(this.windowFocusNotice).fontSize(Tokens.textCaption).fontColor(this.ink())
          .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: 6, bottom: 6 })
          .borderRadius(10).backgroundColor(this.dark ? '#e6222228' : '#e6ffffff')
      }
    }.alignItems(HorizontalAlign.Center).align(Alignment.Bottom)
      .width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
      .hitTestBehavior(HitTestMode.Transparent)
  }

  private pickerCardSelected(window: ScreenWindowChoice): boolean {
    if (this.windowWallShown) {
      const front = this.frontWindow();
      return front !== undefined && front.id === window.id;
    }
    return window.id === this.windowTarget;
  }

  private pickerCloseLeading(): boolean {
    return this.windowCloseKind === 'mac';
  }

  @Builder
  private windowPickerCloseButton(window: ScreenWindowChoice) {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.xmark')).fontSize(this.pickerCloseLeading() ? 8 : 9)
        .fontWeight(FontWeight.Bold)
        .fontColor([this.pickerCloseLeading() ? '#cc730d0a' : (this.dark ? Palette.foregroundDark : Palette.foreground)])
        .width(20).height(20).borderRadius(10)
        .backgroundColor(this.pickerCloseLeading() ? '#ffff5f57' : (this.dark ? Palette.cardDark : Palette.card))
    }.width(44).height(44)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.label('Close Window', '关闭窗口'))
      .onClick(() => { this.closeWindow(window); })
  }

  @Builder
  private windowPickerCard(window: ScreenWindowChoice) {
    Stack() {
      Row({ space: Tokens.spaceSm }) {
        Stack({ alignContent: Alignment.Center }) {
          if (window.thumb !== undefined) {
            Image(window.thumb).width(112).height(70).objectFit(ImageFit.Contain)
          } else {
            SymbolGlyph($r('sys.symbol.display')).fontSize(24).fontColor([this.secondary()])
          }
        }.width(112).height(70).borderRadius(8)
          .backgroundColor(this.dark ? '#292a2d' : '#ececef')
        Column({ space: 4 }) {
          Row({ space: Tokens.spaceXs }) {
            if (window.icon !== undefined) {
              Image(window.icon).width(22).height(22).objectFit(ImageFit.Contain).borderRadius(5)
            } else {
              Text(window.app.length > 0 ? window.app.substring(0, 1) : '?')
                .fontSize(Tokens.textCaption).fontColor(this.ink()).width(22).height(22).textAlign(TextAlign.Center)
                .borderRadius(5).backgroundColor(this.pill())
            }
            Text(window.app).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.width('100%')
          Text(window.title.length > 0 ? window.title : `${window.width} × ${window.height}`)
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.pickerCardSelected(window)) {
            Text(this.label('Selected', '已选择')).fontSize(Tokens.textCaption)
              .fontColor(this.dark ? Palette.primaryDark : Palette.primary)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(Tokens.spaceSm).borderRadius(12)
        .backgroundColor(this.pickerCardSelected(window) ? this.pill() : (this.dark ? '#cc202126' : '#ccffffff'))
        .onClick(() => {
          if (this.windowWallShown) {
            Haptics.selection();
            this.bringWindowForward(window);
          } else {
            Haptics.selection();
            this.chooseWindow(window);
            this.windowPickerShown = false;
          }
        })
      if (this.windowCloseKind.length > 0) {
        this.windowPickerCloseButton(window)
      }
    }
    .alignContent(this.pickerCloseLeading() ? Alignment.TopStart : Alignment.TopEnd)
    .width('100%')
  }

  @Builder
  private windowPickerPanel() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => { this.closeWindowPanel(); })
      Column({ space: Tokens.spaceXs }) {
        Row() {
          Text(this.windowWallShown ? this.label('Windows', '窗口') : this.label('Choose a window', '选择窗口'))
            .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink()).layoutWeight(1)
          IconButton({ icon: $r('sys.symbol.arrow_clockwise'), iconSize: 16,
            label: this.label('Refresh windows', '刷新窗口'), dark: this.dark,
            onTap: () => { this.requestWindows(); } })
          IconButton({ icon: $r('sys.symbol.xmark'), iconSize: 16,
            label: this.label('Close', '关闭'), dark: this.dark,
            onTap: () => { this.closeWindowPanel(); } })
        }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })
        Scroll() {
          Column({ space: Tokens.spaceXs }) {
            if (!this.windowWallShown) {
              Row({ space: Tokens.spaceSm }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.display')).fontSize(24).fontColor([this.secondary()])
                }.width(112).height(70).borderRadius(8)
                  .backgroundColor(this.dark ? '#292a2d' : '#ececef')
                Column({ space: 4 }) {
                  Text(this.label('Entire screen', '整个屏幕')).fontSize(Tokens.textBody)
                    .fontWeight(FontWeight.Medium).fontColor(this.ink())
                  Text(this.label('Show the desktop', '显示桌面')).fontSize(Tokens.textCaption).fontColor(this.secondary())
                }.alignItems(HorizontalAlign.Start)
              }.width('100%').padding(Tokens.spaceSm).borderRadius(12)
                .backgroundColor(this.windowTarget < 0 ? this.pill() : (this.dark ? '#cc202126' : '#ccffffff'))
                .onClick(() => { Haptics.selection(); this.chooseDesktop(); this.windowPickerShown = false; })
            }
            ForEach(this.windows, (window: ScreenWindowChoice) => {
              this.windowPickerCard(window)
            }, (window: ScreenWindowChoice) => String(window.id))
            if (this.windows.length === 0) {
              Text(this.windowsLoading ? this.label('Loading windows…', '正在加载窗口…')
                : this.windowsError.length > 0 ? this.windowsError : this.label('No windows found.', '没有找到窗口。'))
                .fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%').textAlign(TextAlign.Center)
                .padding(Tokens.spaceMd)
            }
          }.width('100%').padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
        }.layoutWeight(1).scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)
      }.width('100%').height(this.pickerPanelHeight()).padding(Tokens.spaceXs)
        .borderRadius({ topLeft: 18, topRight: 18 })
        .backgroundColor(this.dark ? '#f01d1e22' : '#f0f7f7f9')
    }.width('100%').height('100%')
  }

  private pickerPanelHeight(): number {
    return Math.min(Math.max(this.viewportHeight * 0.62, 320), Math.max(0, this.viewportHeight - 24));
  }

  private closeWindowPanel(): void {
    this.windowPickerShown = false;
    this.windowWallShown = false;
  }

  @Builder
  private screenBodyView() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Stack({ alignContent: Alignment.Center }) {
          if (this.picture !== undefined && this.currentImageRect().width > 0 && this.currentImageRect().height > 0) {
            Image(this.picture).width(this.currentImageRect().width).height(this.currentImageRect().height).objectFit(ImageFit.Fill)
              .offset({ x: this.panX, y: this.panY })
              .accessibilityText(this.label('Computer screen', '电脑屏幕'))
          }
          WorkspaceScreenRTCWeb({ bridge: this.rtcBridge })
            .width(Math.max(0, this.currentImageRect().width)).height(Math.max(0, this.currentImageRect().height))
            .offset({ x: this.panX, y: this.panY }).opacity(this.rtcVideoReady ? 1 : 0)
            .hitTestBehavior(HitTestMode.None)
            .onAppear(() => { this.setRtcSurfaceVisible(true); })
            .onDisAppear(() => { this.setRtcSurfaceVisible(false); })
            .onVisibleAreaChange([0.0], (_isExpanding: boolean, currentRatio: number) => {
              this.setRtcSurfaceVisible(currentRatio > 0);
            })
            .id(`${this.rtcSurfaceEpoch}`)
          Stack().width('100%').height('100%')
            .gesture(GestureGroup(GestureMode.Exclusive,
              TapGesture({ fingers: 2 }).onAction(() => { this.twoFingerTap(); }),
              LongPressGesture({ duration: 350 }).onAction((event: GestureEvent) => { this.longPress(event); }),
              PanGesture({ fingers: 1, distance: 1 }).onActionStart((event: GestureEvent) => { this.panStart(event); })
                .onActionUpdate((event: GestureEvent) => { this.panUpdate(event); })
                .onActionEnd((event: GestureEvent) => { this.panEnd(event); })
                .onActionCancel(() => { this.pointerUp(); this.twoFingerEnd(); }),
              TapGesture({ count: 2 }).onAction((event: GestureEvent) => { this.screenTap(event, 'double'); }),
              TapGesture().onAction((event: GestureEvent) => { this.screenTap(event, 'click'); })
            ))
            .onTouch((event: TouchEvent) => { this.screenTouch(event); })
            .onKeyEvent((event: KeyEvent) => this.screenKeyEvent(event))
            .onFocusAxisEvent((event: FocusAxisEvent) => { this.screenFocusAxisEvent(event); })
            .onBlur(() => {
              this.resetControllerAxes();
              this.clearScreenHardwareKeys();
            })
            .focusable(true)
            .defaultFocus(true)
      if (this.mouseMode && this.phoneDrawsPointer && this.ready
        && !this.locked && !this.frozen && this.frameWidth > 0) {
        if (this.remoteCursorShape !== undefined && this.remotePointerRect() !== undefined) {
          Image(this.remoteCursorShape.bitmap).width(this.remotePointerRect()!.width)
            .height(this.remotePointerRect()!.height).objectFit(ImageFit.Fill)
            .position({ x: this.remotePointerRect()!.x, y: this.remotePointerRect()!.y }).hitTestBehavior(HitTestMode.None)
        } else {
          Text('↖').fontSize(22).fontColor('#ffffff').fontWeight(FontWeight.Medium)
            .position({ x: this.cursorSpotPoint().x, y: this.cursorSpotPoint().y })
            .shadow({ radius: 3, color: '#99000000', offsetX: 1, offsetY: 1 })
            .hitTestBehavior(HitTestMode.None)
        }
      }
      if (this.mouseMode && this.ready && !this.locked && !this.frozen && this.currentImageRect().height > 0) {
        if (this.scrollStripHeight() > 0) this.scrollStripView(this.scrollStripHeight(), this.scrollStripTop())
      }
      if (this.gameMode === 'keys' && this.ready && !this.locked && !this.frozen) {
        Column() {
          Row() {
            this.gameDirectionPad()
            Blank().layoutWeight(1)
            Column({ space: Tokens.spaceSm }) {
              Row({ space: Tokens.spaceSm }) {
                this.gameButton('Z', 'z')
                this.gameButton('X', 'x')
              }
              this.gameButton(this.label('Space', '空格'), 'space', true)
            }.alignItems(HorizontalAlign.End)
          }.width('100%').alignItems(VerticalAlign.Bottom)
        }.width('100%').height('100%').justifyContent(FlexAlign.End).padding({ left: 20, right: 20, bottom: 24 })
          .hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.gameMode === 'controller' && this.ready && !this.locked && !this.frozen) {
        Text($r('app.string.screen_game_controller_hint')).fontSize(Tokens.textCaption).fontColor('#f2ffffff')
          .textAlign(TextAlign.Center).padding(Tokens.spaceSm).borderRadius(10)
          .backgroundColor('#88000000').align(Alignment.Bottom)
          .margin({ left: Tokens.spaceMd, right: Tokens.spaceMd, bottom: Tokens.spaceSm })
          .hitTestBehavior(HitTestMode.None)
      }
      if (this.clipboardNotice) {
        Text($r('app.string.screen_clipboard_notice')).fontSize(Tokens.textCaption).fontColor(this.ink())
          .padding({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: 6, bottom: 6 })
          .borderRadius(10).backgroundColor(this.dark ? '#e6222228' : '#e6ffffff')
          .align(Alignment.Bottom).margin({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
          .hitTestBehavior(HitTestMode.None)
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
      if (this.hintMode !== undefined && this.ready && this.picture !== undefined) {
        this.gestureHintView()
      }
      if (this.dictating || this.dictationText.length > 0 || this.dictationError.length > 0) {
        this.remoteDictationBar()
      }
      if ((this.windowFocusSupported || this.windowOrbSupported) && this.windowTarget < 0 && this.windows.length > 0
        && !this.laptopTabletop) {
        this.dockAppsStrip()
      }
      if (this.windowOrbSupported && this.windowTarget < 0 && this.ready && !this.locked && !this.frozen
        && !this.laptopTabletop) {
        this.windowOrbView()
      }
      if (this.fitPhone && this.phoneDisplayOffered) {
        if (this.locked || this.unlockAtComputer) {
          Column() { this.unlockBar() }
            .width('100%').align(Alignment.Bottom).borderRadius(14)
            .backgroundColor(this.dark ? '#e61e1e22' : '#e6ffffff')
            .margin({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm }).zIndex(10)
        } else if (this.typing && this.ready) {
          Column() { this.typingBar() }
            .width('100%').align(Alignment.Bottom).borderRadius(14)
            .backgroundColor(this.dark ? '#e61e1e22' : '#e6ffffff')
            .margin({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm }).zIndex(10)
        }
      }
        }.width('100%').height(this.laptopTabletop ? this.laptopLidHeight() : '100%')
          .backgroundColor(Color.Black)
        if (this.laptopTabletop) {
          WorkspaceScreenLaptopDeck({
            viewportWidth: this.viewportWidth, viewportHeight: this.laptopDeckHeight(), dark: this.dark, zh: this.zh,
            mode: this.deckMode, look: this.deckLook, mediaKeysOffered: this.mediaKeysOffered,
            hostPlatform: this.hostPlatform, shortcutPreset: this.shortcutPreset,
            ready: this.ready && !this.locked && !this.unlockAtComputer && !this.frozen,
            zoom: this.zoom, dictating: this.dictating, dictationText: this.dictationText,
            quality: this.quality,
            canControl: this.windowsSupported || this.displays.length > 1,
            canClose: this.onClose !== undefined,
            modifiers: this.modifiers, dockApps: this.laptopDockApps(),
            scrollInfoAvailable: this.scrollInfoAvailable, scrollValue: this.scrollValue,
            scrollVisible: this.scrollVisible, scrollHeld: this.scrollHeld,
            scrollTouching: this.scrollTouching, scrollFlashed: this.scrollFlashed,
            onModeChange: (value: string) => {
              this.deckMode = value;
              this.writePreference('screen.deckMode', value);
            },
            onLookChange: (value: string) => {
              this.deckLook = value;
              this.writePreference('screen.deckLook', value);
            },
            onModifier: (name: string) => { this.tapModifier(name); },
            onKey: (name: string) => this.sendLaptopKey(name),
            onRawKey: (name: string) => { this.sendLaptopRawKey(name); },
            onQuality: (value: string) => { this.setQuality(value); },
            onControl: () => { this.openWindowPicker(); },
            onLeave: () => { this.leaveLaptopDeck(); },
            onClose: () => { this.onClose?.(); },
            onMic: () => { this.toggleRemoteDictation(); },
            onDockApp: (app: WorkspaceScreenDockApp) => {
              const window = this.windows.find((candidate: ScreenWindowChoice) => candidate.id === app.id);
              // The laptop deck already sends its one light impact on release,
              // as iOS ScreenDockApps / Android DeckApps do. Keep the shared
              // focus path from adding another selection haptic here.
              if (window !== undefined) this.focusDockApp(window, false, false);
            },
            onTrackpad: (action: WorkspaceLaptopTrackpadAction) => { this.handleLaptopTrackpad(action); },
            onScrollStripTouch: (event: TouchEvent, height: number) => { this.scrollStripTouch(event, height); }
          }).width('100%').height(this.laptopDeckHeight())
        }
      }.width('100%').height('100%')
      if (this.windowPickerShown) {
        this.windowPickerPanel()
      }
    }.width('100%').layoutWeight(1).backgroundColor(Color.Black)
      .onAreaChange((_before: Area, area: Area) => {
        this.viewportWidth = Number(area.width);
        this.viewportHeight = Number(area.height);
        if (this.keyboardHeight <= 0 && this.viewportWidth > 0 && this.viewportHeight > 0) {
          this.fitCanvasWidth = this.viewportWidth;
          this.fitCanvasHeight = this.viewportHeight;
        }
        this.refreshLaptopPosture();
        this.centerScaleIfReady();
        this.reportViewport();
      })
  }

  private orbWidth(): number { return 46; }
  private orbHeight(): number { return 96; }
  private orbMargin(): number { return 8; }
  private orbCenterX(): number {
    const half = this.orbWidth() / 2 + this.orbMargin();
    return this.windowOrbTrailing ? this.viewportWidth - half : half;
  }
  private orbCenterY(): number {
    const top = this.orbHeight() / 2 + this.orbMargin();
    const span = Math.max(0, this.viewportHeight - 2 * top);
    return top + span * Math.min(Math.max(this.windowOrbY, 0), 1);
  }
  private frontWindow(): ScreenWindowChoice | undefined {
    return this.windows.find((window: ScreenWindowChoice) => window.focused) ?? this.windows[0];
  }
  private previousWindow(): ScreenWindowChoice | undefined {
    const front = this.frontWindow();
    if (front === undefined) return undefined;
    const frontKey = front.bundleId.length > 0 ? front.bundleId : front.app;
    return this.windows.find((window: ScreenWindowChoice) => window.id !== front.id
      && (window.bundleId.length > 0 ? window.bundleId : window.app) !== frontKey);
  }
  private orbNextY(): number {
    const nextTop = this.orbHeight() / 2 + this.orbMargin();
    const nextSpan = Math.max(1, this.viewportHeight - 2 * nextTop);
    const releasedY = this.orbCenterY() + this.windowOrbDragY;
    return Math.min(Math.max((releasedY - nextTop) / nextSpan, 0), 1);
  }

  @Builder
  private windowOrbView() {
    Column() {
      Column() {
        if (this.frontWindow() !== undefined) {
          this.dockAppIcon(this.frontWindow()!, 28)
        } else {
          SymbolGlyph($r('sys.symbol.display')).fontSize(28).fontColor(['#d9ffffff'])
        }
      }.width(this.orbWidth()).height(this.orbHeight() / 2).justifyContent(FlexAlign.Center)
        .accessibilityText(this.label('Windows', '窗口'))
        .onClick(() => {
          if (!this.windowOrbClickAllowed()) return;
          Haptics.selection();
          this.wakeWindowOrb();
          this.openWindowWall();
        })
      Row().width(22).height(1).backgroundColor('#33ffffff').alignSelf(ItemAlign.Center)
      Stack({ alignContent: Alignment.Center }) {
        if (this.previousWindow() !== undefined) {
          this.dockAppIcon(this.previousWindow()!, 24)
          SymbolGlyph($r('sys.symbol.arrow_left')).fontSize(8).fontColor(['#ffffff'])
            .width(14).height(14).borderRadius(7).backgroundColor('#b3000000')
            .position({ x: 30, y: 29 }).hitTestBehavior(HitTestMode.None)
        } else {
          SymbolGlyph($r('sys.symbol.display')).fontSize(24).fontColor(['#d9ffffff'])
        }
      }.width(this.orbWidth()).height(this.orbHeight() / 2).opacity(this.previousWindow() === undefined ? 0.45 : 1)
        .accessibilityText(this.previousWindow() === undefined
          ? this.label('Previous window', '上一个窗口')
          : this.label(`Previous window: ${this.previousWindow()!.app}`, `上一个窗口：${this.previousWindow()!.app}`))
        .onClick(() => {
          if (!this.windowOrbClickAllowed()) return;
          this.wakeWindowOrb();
          if (this.previousWindow() !== undefined) {
            Haptics.selection();
            this.focusPreviousWindow();
          }
        })
    }
    .width(this.orbWidth()).height(this.orbHeight()).borderRadius(this.orbWidth() / 2)
    .backgroundColor('#e6131313')
    .border({ width: 0.5, color: '#44ffffff' })
    .shadow({ radius: 16, color: '#66000000', offsetX: 0, offsetY: 4 })
    .opacity(this.windowOrbAwake || this.windowOrbDragging ? 1 : 0.45)
    .scale({ x: this.windowOrbScale, y: this.windowOrbScale })
    .offset({ x: this.windowOrbDragX, y: this.windowOrbDragY })
    .position({ x: this.orbCenterX() - this.orbWidth() / 2, y: this.orbCenterY() - this.orbHeight() / 2 })
    .animation({ duration: this.reduceMotion || this.windowOrbDragging ? 0 : 250, curve: Curve.EaseOut })
    .hitTestBehavior(HitTestMode.Block)
    .gesture(PanGesture({ fingers: 1, distance: 10 })
      .onActionStart(() => {
        this.setWindowOrbDragging(true);
        this.wakeWindowOrb();
      })
      .onActionUpdate((event: GestureEvent) => {
        this.windowOrbDragX = Number(event.offsetX);
        this.windowOrbDragY = Number(event.offsetY);
      })
      .onActionEnd((event: GestureEvent) => {
        this.windowOrbDragX = Number(event.offsetX);
        this.windowOrbDragY = Number(event.offsetY);
        this.windowOrbTrailing = this.orbCenterX() + this.windowOrbDragX > this.viewportWidth / 2;
        this.windowOrbY = this.orbNextY();
        this.writePreference('screen.windowOrb.trailing', this.windowOrbTrailing);
        this.writePreference('screen.windowOrb.y', this.windowOrbY);
        this.windowOrbDragX = 0;
        this.windowOrbDragY = 0;
        this.setWindowOrbDragging(false);
        this.windowOrbDroppedAt = Date.now();
        this.wakeWindowOrb();
      })
      .onActionCancel(() => {
        this.windowOrbDragX = 0;
        this.windowOrbDragY = 0;
        this.setWindowOrbDragging(false);
      }))
  }

  private setWindowOrbDragging(dragging: boolean): void {
    this.windowOrbDragging = dragging;
    this.getUIContext().animateTo({ duration: this.reduceMotion ? 0 : 200, curve: Curve.EaseOut }, () => {
      this.windowOrbScale = dragging && !this.reduceMotion ? 1.06 : 1;
    });
  }

  private wakeWindowOrb(): void {
    this.windowOrbAwake = true;
    this.clearWindowOrbFadeTimer();
    this.windowOrbFadeTimer = setTimeout(() => {
      this.windowOrbFadeTimer = -1;
      this.windowOrbAwake = false;
    }, 3000);
  }

  private windowOrbClickAllowed(): boolean {
    return Date.now() - this.windowOrbDroppedAt > 300;
  }

  private clearWindowOrbFadeTimer(): void {
    if (this.windowOrbFadeTimer !== -1) {
      clearTimeout(this.windowOrbFadeTimer);
      this.windowOrbFadeTimer = -1;
    }
  }

  private focusPreviousWindow(): void {
    const front = this.frontWindow();
    if (front === undefined) return;
    const appKey = front.bundleId.length > 0 ? front.bundleId : front.app;
    const previous = this.windows.find((window: ScreenWindowChoice) => window.id !== front.id
      && (window.bundleId.length > 0 ? window.bundleId : window.app) !== appKey);
    if (previous === undefined) return;
    this.windows = WorkspaceScreenView.forwardWindowList(this.windows, previous);
    this.connection?.send('focus_previous');
  }

  private static forwardWindowList(windows: ScreenWindowChoice[], selected: ScreenWindowChoice): ScreenWindowChoice[] {
    const reordered: ScreenWindowChoice[] = [];
    for (const current of windows) {
      const copy = new ScreenWindowChoice();
      copy.id = current.id;
      copy.bundleId = current.bundleId;
      copy.app = current.app;
      copy.title = current.title;
      copy.width = current.width;
      copy.height = current.height;
      copy.focused = current.id === selected.id;
      copy.displayId = current.displayId;
      copy.icon = current.icon;
      copy.thumb = current.thumb;
      if (current.id === selected.id) reordered.unshift(copy);
      else reordered.push(copy);
    }
    return reordered;
  }

  private forwardWindows(selected: ScreenWindowChoice): void {
    this.windows = WorkspaceScreenView.forwardWindowList(this.windows, selected);
  }

  private scheduleWindowForwardRefresh(): void {
    if (this.windowForwardRefreshTimer !== -1) clearTimeout(this.windowForwardRefreshTimer);
    this.windowForwardRefreshTimer = setTimeout(() => {
      this.windowForwardRefreshTimer = -1;
      if (this.windowTarget < 0) this.requestWindows(true, true);
    }, 450);
  }

  private scheduleWindowCloseRefresh(): void {
    if (this.windowCloseRefreshTimer !== -1) clearTimeout(this.windowCloseRefreshTimer);
    this.windowCloseRefreshTimer = setTimeout(() => {
      this.windowCloseRefreshTimer = -1;
      if (this.windowWallShown || this.windowPickerShown) this.requestWindows();
      else if (this.windowTarget < 0) this.requestWindows(true, true);
    }, 700);
  }

  private bringWindowForward(window: ScreenWindowChoice): void {
    this.forwardWindows(window);
    this.connection?.send('focus_window', { 'id': window.id });
    this.scheduleWindowForwardRefresh();
  }

  @Builder
  private scrollStripView(height: number, top: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column().width(14).height(Math.max(height - 24, 0)).borderRadius(7)
        .backgroundColor(this.scrollTouching ? '#66000000' : '#38000000')
        .margin({ top: 12, right: 8 })
      if (this.scrollInfoAvailable && this.scrollStripShown()) {
        Column().width(8).height(this.scrollThumbHeight(height)).borderRadius(4)
          .backgroundColor(this.scrollTouching ? '#ccffffff' : '#8cffffff')
          .margin({ top: 15 + this.scrollThumbTop(height), right: 11 })
      } else if (!this.scrollInfoAvailable && this.scrollStripShown()) {
        Column().width(4).height(Math.max(height - 52, 0)).borderRadius(2)
          .backgroundColor('#b3ffffff').margin({ top: 26, right: 13 })
      }
    }
    .width(30).height(height)
    .opacity(this.scrollStripShown() ? 1 : 0)
    .position({ x: Math.max(0, this.viewportWidth - 30), y: top })
    .animation({ duration: 150, curve: Curve.EaseOut })
    .hitTestBehavior(HitTestMode.Block)
    .accessibilityText(this.label('Scroll', '滚动'))
    .onTouch((event: TouchEvent) => { this.scrollStripTouch(event, height); })
  }

  private scrollTrack(height: number): number { return Math.max(height - 30, 0); }
  private scrollThumbHeight(height: number): number {
    const track = this.scrollTrack(height);
    return Math.min(Math.max(track * this.scrollVisible, 28), track);
  }
  private scrollStripValue(): number {
    return this.scrollHeld === undefined ? this.scrollValue : this.scrollHeld;
  }
  private scrollThumbTop(height: number): number {
    const track = this.scrollTrack(height);
    const thumb = this.scrollThumbHeight(height);
    return Math.max(track - thumb, 0) * Math.max(0, Math.min(1, this.scrollStripValue()));
  }
  private scrollStripShown(): boolean {
    return this.scrollTouching || this.scrollHeld !== undefined || this.scrollFlashed;
  }

  private hintModeValue(): WorkspaceScreenPointerMode {
    return this.hintMode ?? 'touch';
  }

  @Builder
  private gestureHintView() {
    Column({ space: Tokens.spaceXs }) {
      Row() {
        Column({ space: 2 }) {
          Text(this.hintModeValue() === 'mouse' ? $r('app.string.screen_hint_mouse_title') : $r('app.string.screen_hint_touch_title'))
            .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
          Text(this.hintModeValue() === 'mouse' ? $r('app.string.screen_hint_mouse_summary') : $r('app.string.screen_hint_touch_summary'))
            .fontSize(Tokens.textCaption).fontColor(this.secondary())
        }.layoutWeight(1)
        IconButton({ icon: $r('sys.symbol.xmark'), iconSize: 16,
          label: this.resourceText($r('app.string.screen_hint_dismiss'), 'Dismiss hint'), dark: this.dark,
          onTap: () => { this.gestureHint?.dismiss(); } })
      }.width('100%')
      ForEach(WorkspaceScreenGestureHint.rows(this.hintModeValue()), (row: WorkspaceScreenGestureHintRow) => {
        Row() {
          Text(this.gestureResource(row.actionKey)).fontSize(Tokens.textCaption).fontColor(this.ink()).layoutWeight(1)
          Text(this.gestureResource(row.gestureKey)).fontSize(Tokens.textCaption).fontColor(this.secondary())
            .textAlign(TextAlign.End)
        }.width('100%')
      }, (row: WorkspaceScreenGestureHintRow) => row.actionKey)
    }.width('100%').padding(Tokens.spaceSm).borderRadius(12)
      .backgroundColor(this.dark ? '#e61e1e22' : '#e6ffffff')
      .align(Alignment.Top).margin({ left: Tokens.spaceSm, right: Tokens.spaceSm, top: Tokens.spaceSm })
  }

  @Builder
  private remoteDictationBar() {
    Column({ space: Tokens.spaceXs }) {
      if (this.dictationError.length > 0) {
        Text(this.dictationError).fontSize(Tokens.textCaption).fontColor(this.ink())
      }
      Row({ space: Tokens.spaceXs }) {
        TextInput({ text: this.dictationText, placeholder: this.dictating
          ? $r('app.string.screen_dictation_listening') : $r('app.string.screen_dictation_start') })
          .layoutWeight(1).height(38).fontColor(this.ink()).backgroundColor(this.pill())
          .onChange((value: string) => { this.dictationText = value; })
        if (this.dictating) {
          Button($r('app.string.screen_dictation_stop')).height(34).fontSize(Tokens.textCaption)
            .onClick(() => { this.finishRemoteDictation(); })
        }
        IconButton({ icon: $r('sys.symbol.xmark'), iconSize: 16,
          label: this.resourceText($r('app.string.screen_dictation_cancel'), 'Cancel dictation'), dark: this.dark,
          onTap: () => { this.cancelRemoteDictation(); } })
        Button($r('app.string.screen_dictation_send')).height(34).fontSize(Tokens.textCaption)
          .enabled(this.dictationText.trim().length > 0 && this.ready)
          .onClick(() => { this.sendRemoteDictation(); })
      }.width('100%')
    }.width('100%').padding(Tokens.spaceSm).borderRadius(12)
      .backgroundColor(this.dark ? '#e61e1e22' : '#e6ffffff')
      .align(Alignment.Bottom).margin({ left: Tokens.spaceSm, right: Tokens.spaceSm, bottom: Tokens.spaceSm })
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
        Row({ space: Tokens.spaceSm }) {
          Text($r('app.string.screen_remember_password'))
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.rememberPassword })
            .selectedColor(this.dark ? Palette.primaryDark : Palette.primary)
            .onChange((enabled: boolean) => { this.rememberPassword = enabled; })
        }.width('100%')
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
    Column({ space: Tokens.spaceXs }) {
      Row({ space: Tokens.spaceXs }) {
        TextInput({ text: this.typed, placeholder: this.label('Type on the computer', '在电脑上输入') })
          .layoutWeight(1).height(38).fontColor(this.ink()).backgroundColor(this.pill())
          .enterKeyType(EnterKeyType.Send).onChange((value: string) => { this.typed = value; })
          .onDidInsert((value: InsertValue) => { this.typeInsertedText(value.insertValue); })
          .onWillDelete((): boolean => {
            if (this.typed.length === 0) {
              this.sendKey('Backspace');
              return false;
            }
            return true;
          })
          .onSubmit(() => { this.submitTypingInput(); })
          .onKeyEvent((event: KeyEvent) => this.screenKeyEvent(event))
          .onPaste((value: string, event: PasteEvent) => {
            event.preventDefault?.();
            this.sendClipboardToComputer(value);
          })
        IconButton({ text: this.typed.length > 0 ? '↑' : '↵', label: this.label('Send to computer', '发送到电脑'),
          dark: this.dark, onTap: () => { this.sendTyped(); } })
      }
      Scroll() {
        Row({ space: Tokens.spaceXs }) {
          Button($r('app.string.screen_paste'))
            .height(30).fontSize(Tokens.textCaption)
            .fontColor(this.clipboardHasText ? this.ink() : this.secondary())
            .backgroundColor(this.pill())
            .enabled(this.ready && (!this.clipboardAvailabilityKnown || this.clipboardHasText))
            .opacity(this.clipboardHasText ? 1 : 0.45)
            .onClick(() => { Haptics.light(); this.pastePhoneClipboard(); })
            .accessibilityText(this.resourceText($r('app.string.screen_paste_accessibility'),
              "Paste this device's clipboard on the computer"));
          ForEach(this.modifiersForPlatform(), (modifier: string) => {
            this.modifierControl(modifier);
          }, (modifier: string) => modifier)
          this.shortcutButton('⇥', 'Tab')
          this.shortcutButton('⌫', 'Backspace')
          this.shortcutButton('⏎', 'Enter')
          this.shortcutButton('Esc', 'Escape')
          this.shortcutButton('↑', 'up')
          this.shortcutButton('↓', 'down')
          this.shortcutButton('←', 'left')
          this.shortcutButton('→', 'right')
          Button(this.shortcutExpanded ? '×' : $r('app.string.screen_more_keys'))
            .height(30).fontSize(Tokens.textCaption).backgroundColor(this.pill())
            .onClick(() => { this.shortcutExpanded = !this.shortcutExpanded; })
        }
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      if (this.shortcutExpanded) {
        Column({ space: Tokens.spaceXs }) {
          Scroll() {
            Row({ space: Tokens.spaceXs }) {
              ForEach(['auto', 'mac', 'windows', 'linux'], (preset: string) => {
                Button(this.presetTitle(preset))
                  .height(28).fontSize(Tokens.textCaption)
                  .backgroundColor(this.shortcutPreset === preset ? Palette.primary : this.pill())
                  .fontColor(this.shortcutPreset === preset ? (this.dark ? Palette.backgroundDark : Palette.background) : this.ink())
                  .onClick(() => { this.setShortcutPreset(preset); })
              }, (preset: string) => preset)
            }
          }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          Scroll() {
            Column({ space: Tokens.spaceXs }) {
              ForEach(this.shortcutGroups(), (group: Array<Array<string>>) => {
                Scroll() {
                  Row({ space: Tokens.spaceXs }) {
                    ForEach(group, (choice: Array<string>) => {
                      this.shortcutButton(choice[0], choice[1]);
                    }, (choice: Array<string>) => choice[1])
                  }
                }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
              }, (group: Array<Array<string>>) => group[0][1])
            }
          }.width('100%').height(128).scrollable(ScrollDirection.Vertical).scrollBar(BarState.Off)
        }.width('100%')
      }
    }.width('100%').padding(Tokens.spaceSm)
  }

  private modifierText(modifier: string): string {
    return this.modifierGlyph(modifier);
  }

  private modifierColor(modifier: string): ResourceColor {
    return (this.modifiers[modifier] ?? '').length > 0
      ? (this.dark ? Palette.primaryDark : Palette.primary) : this.ink();
  }

  private modifierBackground(modifier: string): ResourceColor {
    return this.modifiers[modifier] === 'locked' ? Palette.primary : this.pill();
  }

  @Builder
  private modifierControl(modifier: string) {
    Text(this.modifierText(modifier))
      .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium)
      .fontColor(this.modifierColor(modifier))
      .width(34).height(30).textAlign(TextAlign.Center).borderRadius(8)
      .backgroundColor(this.modifierBackground(modifier))
      .accessibilityText(this.modifierName(modifier) + (this.modifiers[modifier] === 'locked' ? ', locked' : this.modifiers[modifier] === 'once' ? ', held for next key' : ', off'))
      .onClick(() => { this.tapModifier(modifier); })
  }

  @Builder
  private shortcutButton(label: string, key: string) {
    Text(label)
      .fontSize(Tokens.textCaption).fontColor(this.ink())
      .height(30).padding({ left: Tokens.spaceSm, right: Tokens.spaceSm })
      .borderRadius(8).backgroundColor(this.pill())
      .accessibilityText(label)
      .onTouch((event: TouchEvent) => { this.shortcutTouch(event, key); })
  }

  private resolvedShortcutPlatform(): string {
    if (this.shortcutPreset === 'mac' || this.shortcutPreset === 'windows' || this.shortcutPreset === 'linux') {
      return this.shortcutPreset;
    }
    const platform = this.hostPlatform.toLowerCase();
    if (platform === 'linux') {
      return 'linux';
    }
    if (platform === 'windows' || platform === 'win32') {
      return 'windows';
    }
    if (platform === 'darwin' || platform === 'macos') {
      return 'mac';
    }
    if (this.hostDesktop.length > 0 || this.workspaces.length > 0 || this.unlockAtComputer) {
      return 'linux';
    }
    if (this.windowCloseKind === 'windows') {
      return 'windows';
    }
    return 'mac';
  }

  private modifiersForPlatform(): string[] {
    return this.resolvedShortcutPlatform() === 'linux'
      ? ['super', 'ctrl', 'opt', 'shift']
      : ['cmd', 'ctrl', 'opt', 'shift'];
  }

  private modifierGlyph(modifier: string): string {
    if (modifier === 'super') return 'Super';
    if (modifier === 'cmd') return '⌘';
    if (modifier === 'ctrl') return '⌃';
    if (modifier === 'opt') return '⌥';
    return '⇧';
  }

  private modifierName(modifier: string): string {
    if (modifier === 'super') return this.label('Super', 'Super');
    if (modifier === 'cmd') return this.label('Command', 'Command');
    if (modifier === 'ctrl') return this.label('Control', 'Control');
    if (modifier === 'opt') return this.label('Option', 'Option');
    return this.label('Shift', 'Shift');
  }

  private tapModifier(modifier: string): void {
    const next: Record<string, string> = {};
    for (const key of Object.keys(this.modifiers)) {
      if (key !== modifier) next[key] = this.modifiers[key];
    }
    const state = this.modifiers[modifier] ?? '';
    if (state.length === 0) {
      next[modifier] = 'once';
    } else if (state === 'once') {
      next[modifier] = 'locked';
    }
    this.modifiers = next;
  }

  private consumeModifiers(): void {
    const next: Record<string, string> = {};
    for (const modifier of Object.keys(this.modifiers)) {
      if (this.modifiers[modifier] === 'locked') {
        next[modifier] = 'locked';
      }
    }
    this.modifiers = next;
  }

  private joinKey(key: string): string {
    const parts = key.split('+');
    const keyName = parts[parts.length - 1];
    const wanted: string[] = parts.slice(0, parts.length - 1);
    for (const modifier of Object.keys(this.modifiers)) {
      if (this.modifiers[modifier].length > 0 && !wanted.includes(modifier)) {
        wanted.push(modifier);
      }
    }
    const order = ['super', 'cmd', 'ctrl', 'opt', 'shift'];
    const joined: string[] = [];
    for (const modifier of order) {
      if (wanted.includes(modifier)) joined.push(modifier);
    }
    joined.push(keyName);
    return joined.join('+');
  }

  private setShortcutPreset(preset: string): void {
    const before = this.modifiersForPlatform()[0];
    this.shortcutPreset = preset;
    this.writePreference('screen.shortcutPreset', preset);
    const after = preset === 'linux' ? 'super' : preset === 'auto' ? this.modifiersForPlatform()[0] : 'cmd';
    if (before !== after) {
      this.modifiers = {};
    }
  }

  private presetTitle(preset: string): string {
    const title = preset === 'auto' ? this.label('Auto', '自动') : preset === 'mac' ? 'macOS'
      : preset === 'windows' ? 'Windows' : 'Linux · Omarchy';
    if (preset !== 'auto') return title;
    const platform = this.resolvedShortcutPlatform();
    const detected = platform === 'mac' ? 'macOS' : platform === 'windows' ? 'Windows' : 'Linux · Omarchy';
    return `${title} · ${detected}`;
  }

  private shortcutGroups(): Array<Array<Array<string>>> {
    const mac: Array<Array<string>> = [
      ['⌘ space', 'cmd+space'], ['⌘ tab', 'cmd+tab'], ['⌃ ↑', 'ctrl+up'],
      ['⌘ A', 'cmd+a'], ['⌘ C', 'cmd+c'], ['⌘ X', 'cmd+x'], ['⌘ V', 'cmd+v'],
      ['⌘ Z', 'cmd+z'], ['⇧⌘ Z', 'cmd+shift+z'], ['⌘ S', 'cmd+s'], ['⌘ F', 'cmd+f'],
      ['⌘ T', 'cmd+t'], ['⌘ N', 'cmd+n'], ['⌘ W', 'cmd+w'], ['⌘ Q', 'cmd+q'],
      ['⌘ ,', 'cmd+,'], ['⌃ C', 'ctrl+c'], ['⌃ D', 'ctrl+d'], ['⌥ ←', 'opt+left'],
      ['⌥ →', 'opt+right'], ['⌘ ←', 'cmd+left'], ['⌘ →', 'cmd+right'],
      ['⇧⌘ 4', 'cmd+shift+4'], ['⌃⌘ Q', 'cmd+ctrl+q']
    ];
    const windows: Array<Array<string>> = [
      ['Win S', 'cmd+space'], ['Alt ⇥', 'alt+tab'], ['Win ⇥', 'super+tab'],
      ['Ctrl A', 'ctrl+a'], ['Ctrl C', 'ctrl+c'], ['Ctrl X', 'ctrl+x'], ['Ctrl V', 'ctrl+v'],
      ['Ctrl Z', 'ctrl+z'], ['Ctrl Y', 'ctrl+y'], ['Ctrl S', 'ctrl+s'], ['Ctrl F', 'ctrl+f'],
      ['Ctrl T', 'ctrl+t'], ['Ctrl N', 'ctrl+n'], ['Ctrl W', 'ctrl+w'], ['Alt F4', 'alt+f4'],
      ['Ctrl L', 'ctrl+l'], ['Ctrl R', 'ctrl+r'], ['⌃⇧ C', 'ctrl+shift+c'],
      ['⌃⇧ V', 'ctrl+shift+v'], ['Ctrl ←', 'ctrl+left'], ['Ctrl →', 'ctrl+right'], ['Win L', 'super+l']
    ];
    const linux: Array<Array<string>> = [
      ['Super ␣', 'super+space'], ['Super ↵', 'super+return'], ['Super W', 'super+w'],
      ['Super F', 'super+f'], ['Super T', 'super+t'], ['Super ⇥', 'super+tab'],
      ['Super 1', 'super+1'], ['Super 2', 'super+2'], ['Super 3', 'super+3'], ['Super 4', 'super+4'],
      ['⌃⌥ ←', 'ctrl+alt+left'], ['⌃⌥ →', 'ctrl+alt+right'], ['Alt ⇥', 'alt+tab'],
      ['Super Esc', 'super+escape'], ['⌃ C', 'ctrl+c'], ['⌃⇧ C', 'ctrl+shift+c'],
      ['⌃⇧ V', 'ctrl+shift+v'], ['⌃ V', 'ctrl+v'], ['⌃ X', 'ctrl+x'], ['⌃ A', 'ctrl+a'],
      ['⌃ Z', 'ctrl+z'], ['⌃⇧ Z', 'ctrl+shift+z'], ['⌃ S', 'ctrl+s'], ['⌃ F', 'ctrl+f'],
      ['⌃ T', 'ctrl+t'], ['⌃ W', 'ctrl+w'], ['⌃ L', 'ctrl+l'], ['⌃ R', 'ctrl+r'],
      ['Alt ←', 'alt+left'], ['Alt →', 'alt+right'], ['⌃ D', 'ctrl+d'], ['⌃⌥ L', 'ctrl+alt+l']
    ];
    const navigation: Array<Array<string>> = [
      ['Home', 'home'], ['End', 'end'], ['Pg up', 'pageup'], ['Pg dn', 'pagedown'],
      ['⌦', 'forwarddelete'], ['Space', 'space']
    ];
    const functions: Array<Array<string>> = [];
    for (let number = 1; number <= 12; number++) {
      functions.push([`F${number}`, `f${number}`]);
    }
    const platform = this.resolvedShortcutPlatform();
    return [platform === 'linux' ? linux : platform === 'windows' ? windows : mac, navigation, functions];
  }

  private repeatableKey(key: string): boolean {
    return ['up', 'down', 'left', 'right', 'Tab', 'Backspace', 'forwarddelete', 'Enter', 'space', 'pageup', 'pagedown',
      'sounddown', 'soundup'].includes(key);
  }

  private shortcutTouch(event: TouchEvent, key: string): void {
    if (event.type === TouchType.Down) {
      this.stopShortcutRepeat();
      this.repeatFired = false;
      this.shortcutCancelled = false;
      if (event.touches.length > 0) {
        this.shortcutTouchX = event.touches[0].x;
        this.shortcutTouchY = event.touches[0].y;
      }
      if (this.repeatableKey(key)) {
        this.repeatStartTimer = setTimeout(() => {
          this.repeatFired = true;
          this.repeatCombo = this.joinKey(key);
          this.sendScreenInput('key', { 'key': this.repeatCombo });
          this.consumeModifiers();
          this.repeatTimer = setInterval(() => {
            this.sendScreenInput('key', { 'key': this.repeatCombo });
          }, 50);
          this.repeatStartTimer = -1;
        }, 450);
      }
    } else if (event.type === TouchType.Move && event.touches.length > 0) {
      const finger = event.touches[0];
      if (Math.hypot(finger.x - this.shortcutTouchX, finger.y - this.shortcutTouchY) > 8) {
        this.shortcutCancelled = true;
        this.stopShortcutRepeat();
      }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const shouldSend = event.type === TouchType.Up && !this.repeatFired && !this.shortcutCancelled;
      this.stopShortcutRepeat();
      if (shouldSend) this.sendKey(key);
      this.repeatFired = false;
      this.shortcutCancelled = false;
    }
  }

  private stopShortcutRepeat(): void {
    if (this.repeatStartTimer !== -1) {
      clearTimeout(this.repeatStartTimer);
      this.repeatStartTimer = -1;
    }
    if (this.repeatTimer !== -1) {
      clearInterval(this.repeatTimer);
      this.repeatTimer = -1;
    }
  }

  private connect(): void {
    if (this.connection !== undefined || !this.foreground) {
      return;
    }
    if (this.transport === undefined) {
      this.error = this.label('The computer is not connected.', '电脑尚未连接。');
      this.publishPreview();
      return;
    }
    const query: string[] = ['ack=1', 'bin=1'];
    if (this.target !== undefined) {
      query.push('display=' + String(this.target));
    }
    if (this.windowTarget >= 0) {
      query.push('window=' + String(this.windowTarget));
    } else if (this.fitPhone && this.viewportWidth >= 1 && this.viewportHeight >= 1) {
      const size = this.fitDimensions();
      query.push('fit=' + String(size.width) + 'x' + String(size.height));
    }
    const path = '/ws/screen?' + query.join('&');
    this.connection = new LiveWorkspaceConnection(this.transport, path, () => {
      this.connected = true;
      this.screenBound = false;
      this.connection?.send('mouse_mode', { 'on': this.mouseMode });
      this.error = '';
      this.openedAt = Date.now();
      this.lastStatsAt = this.openedAt;
      this.waitingForStatus = true;
      this.reportedPictures = this.freezeWatch.pictures;
      this.rtcAttempts = 0;
      this.inputSequence = 0;
      this.inputSendTail = Promise.resolve();
      this.buttonHeld = false;
      this.inputWatch.resetForSocket();
      this.freezeWatch.reset(this.openedAt);
      this.windowsLoaded = false;
      this.windowsLoading = false;
      this.privacyAsked = false;
      this.macChromeAsked = false;
      this.lastPhoneSize = '';
      this.publishPreview();
    }, () => {
      this.resetSocket();
      this.error = this.label('Reconnecting to the computer…', '正在重新连接电脑…');
      this.publishPreview();
    }, (packet: string | ArrayBuffer) => { this.receive(packet); });
    this.connection.start();
    this.tick = setInterval(() => { this.checkScreen(); }, 500);
  }

  private disconnect(leaving: boolean): void {
    this.stopShortcutRepeat();
    this.cancelRemoteDictation();
    this.pointerUp();
    this.releaseGameKeys();
    this.stopRTC('closed');
    if (leaving) {
      this.connection?.send('leave');
      this.replacePicture(undefined);
      this.typed = '';
    }
    this.connection?.stop();
    this.connection = undefined;
    this.resetScrollStrip();
    if (this.tick !== -1) {
      clearInterval(this.tick);
      this.tick = -1;
    }
    if (this.windowsTimeout !== -1) {
      clearTimeout(this.windowsTimeout);
      this.windowsTimeout = -1;
    }
    this.clearWindowFocusTimers();
    if (this.viewportReport !== -1) {
      clearTimeout(this.viewportReport);
      this.viewportReport = -1;
    }
    this.resetSocket();
  }

  private resetSocket(): void {
    this.clearWindowFocusTimers();
    this.stopRTC('closed');
    this.resetScrollStrip();
    this.frames.reset();
    this.freezeWatch.reset(Date.now());
    this.inputWatch.resetForSocket();
    this.remotePointer.reset();
    this.phoneDrawsPointer = false;
    this.remoteCursorShape = undefined;
    this.connected = false;
    this.screenBound = false;
    this.rtcVideoReady = false;
    this.rtcAudioAvailable = false;
    this.ready = false;
    this.frozen = false;
    this.locked = false;
    this.unlockAtComputer = false;
    this.unlocking = false;
    this.password = '';
    this.unlockError = '';
    this.rememberPending = undefined;
    this.autoUnlockAttempt = false;
    this.panPoint = undefined;
    this.displayWidth = 0;
    this.displayHeight = 0;
    this.windowsSupported = false;
    this.windowOrbSupported = false;
    this.windowCloseKind = '';
    this.windowFocusSupported = false;
    this.windowPickerShown = false;
    this.windowWallShown = false;
    this.windowsLoaded = false;
    this.windowsLoading = false;
    this.phoneDisplayOffered = false;
    this.phoneDisplayShown = false;
    this.phoneDisplayError = '';
    this.macChromeOffered = false;
    this.privacyState = '';
    this.privacyAsked = false;
    this.macChromeAsked = false;
    this.lastPhoneSize = '';
    this.publishPreview();
  }

  private reconnect(keepPicture: boolean): void {
    this.disconnect(false);
    if (!keepPicture) {
      this.replacePicture(undefined);
    }
    this.error = '';
    this.publishPreview();
    this.connect();
  }

  private chooseDisplay(id: number): void {
    if (id !== this.activeDisplay || this.windowTarget >= 0) {
      this.windowTarget = -1;
      this.currentWindow = '';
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
        if (!this.screenBound) {
          this.screenBound = true;
          this.requestRTC();
          this.publishPreview();
        }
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
          if (!this.screenBound) {
            this.screenBound = true;
            this.requestRTC();
            this.publishPreview();
          }
          this.frames.enqueue(frame);
        }
        break;
      }
      case 'pulse':
        this.receivePulse(message);
        break;
      case 'input_ack': {
        const sequence = Wire.num(message, 'seq');
        if (sequence !== undefined) this.handleInputAck(sequence);
        break;
      }
      case 'rtc_offer':
        if (this.rtcRequested) {
          const sdp = Wire.str(message, 'sdp') ?? '';
          if (sdp.length > 0) {
            this.rtcBridge.accept(sdp, JSON.stringify(message['iceServers'] ?? []), false,
              Wire.bool(message, 'motion') === true);
          }
        }
        break;
      case 'rtc_ice':
        if (this.rtcRequested) this.rtcBridge.addIce(JSON.stringify(message['candidate'] ?? {}));
        break;
      case 'rtc':
        this.receiveRTCServerState(message);
        break;
      case 'rtc_stats':
        this.receiveRTCStats(message);
        break;
      case 'scroll_info': {
        const value = Wire.num(message, 'value');
        const visible = Wire.num(message, 'visible');
        const previousValue = this.scrollValue;
        const wasAvailable = this.scrollInfoAvailable;
        this.scrollInfoAvailable = value !== undefined && !(visible !== undefined && visible >= 0.999);
        if (this.scrollInfoAvailable && value !== undefined) {
          this.scrollValue = Math.max(0, Math.min(1, value));
          this.scrollVisible = visible !== undefined && visible > 0 ? Math.max(0, Math.min(1, visible)) : 0.12;
          if (wasAvailable && previousValue !== this.scrollValue && this.scrollHeld === undefined) {
            this.flashScrollStrip();
          }
        }
        break;
      }
      case 'pointer': {
        const phone = Wire.bool(message, 'phone');
        if (phone !== undefined) {
          this.remotePointer.setPhoneDrawsPointer(phone);
          this.phoneDrawsPointer = phone;
        }
        break;
      }
      case 'cursor':
        this.remotePointer.receiveCursor(message).then(() => {
          this.remoteCursorShape = this.remotePointer.shape;
        });
        break;
      case 'unlock_result':
        this.finishUnlock(message);
        break;
      case 'clipboard': {
        const text = Wire.str(message, 'text') ?? '';
        if (text.length > 0) {
          const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
          pasteboard.getSystemPasteboard().setData(data).then(() => {
            this.showClipboardNotice();
            this.refreshClipboardAvailability();
          }).catch(() => {});
        }
        break;
      }
      case 'windows':
        this.receiveWindows(message);
        break;
      case 'workspaces':
        this.receiveWorkspaces(message);
        break;
      case 'error':
        this.captureError(Wire.str(message, 'code') ?? '', Wire.str(message, 'message') ?? '');
        break;
    }
  }

  private applyStatus(message: Record<string, Object>): void {
    this.waitingForStatus = false;
    this.hostPlatform = Wire.str(message, 'platform') ?? '';
    this.hostDesktop = Wire.str(message, 'desktop') ?? '';
    this.mediaKeysOffered = Wire.bool(message, 'mediaKeys') === true;
    const locked = Wire.bool(message, 'locked') === true || Wire.bool(message, 'typeUnlock') === true;
    const display = Wire.num(message, 'displayId') ?? this.activeDisplay;
    const bound = Wire.bool(message, 'bound') === true;
    this.screenBound = bound;
    if (bound) {
      this.requestRTC();
      this.flushScreenLog();
    } else {
      this.stopRTC('closed');
      this.freezeWatch.reset(Date.now());
      this.frozen = false;
    }
    if (!bound) this.resetScrollStrip();
    if (locked !== this.locked || display !== this.activeDisplay || !bound) {
      this.frames.reset();
      this.replacePicture(undefined);
      this.ready = false;
    }
    const wasLocked = this.locked;
    this.locked = locked;
    this.unlockAtComputer = Wire.bool(message, 'unlockAtComputer') === true && Wire.bool(message, 'typeUnlock') !== true;
    if (!locked) {
      this.unlocking = false;
      this.password = '';
      this.unlockError = '';
      this.rememberPending = undefined;
      this.autoUnlockAttempt = false;
      this.autoUnlockTried = false;
    } else if (!wasLocked) {
      this.autoUnlockTried = false;
      this.tryRememberedPassword();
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
          display.width = Wire.num(value, 'width') ?? 0;
          display.height = Wire.num(value, 'height') ?? 0;
          display.primary = Wire.bool(value, 'primary') === true;
          rows.push(display);
        }
      }
      this.displays = rows;
    }
    this.applyWindowStatus(message);
    this.applyPhoneDisplayStatus(message);
    this.applyMacChromeStatus(message);
    this.applyPrivacyStatus(message);
    const error = Wire.str(message, 'error');
    if (error !== undefined) {
      this.error = error;
    } else if (Wire.bool(message, 'bound') === true) {
      this.error = '';
    } else {
      this.error = this.label('Allow screen sharing on the computer.', '请在电脑上允许屏幕共享。');
    }
    this.publishPreview();
  }

  private receivePulse(message: Record<string, Object>): void {
    const now = Date.now();
    this.freezeWatch.pulse(Wire.str(message, 'mode') ?? 'jpeg', Wire.num(message, 'seq') ?? 0,
      Wire.num(message, 'frames'), now);
    const acknowledged = Wire.num(message, 'inputSeq');
    if (acknowledged !== undefined) {
      this.inputWatch.noteServerSupported();
      this.handleInputAck(acknowledged);
    }
  }

  private handleInputAck(sequence: number): void {
    const wasRTC = this.inputWatch.pending?.viaRTC === true
      && sequence >= (this.inputWatch.pending?.seq ?? Number.MAX_SAFE_INTEGER);
    this.inputWatch.noteAck(sequence);
    if (wasRTC) this.rtcInputFailures = 0;
  }

  private receiveRTCServerState(message: Record<string, Object>): void {
    const state = Wire.str(message, 'state') ?? '';
    if (state === 'failed' || state === 'closed' || state === 'unavailable') {
      this.stopRTC(state);
      this.scheduleRTCRetry();
    }
    if (Wire.bool(message, 'retry') === true) {
      this.tellScreen('The computer dropped a stopped video; starting a new video.');
      this.rtcAttempts = 0;
      this.scheduleRTCRetry();
    }
  }

  private receiveRTCStats(message: Record<string, Object>): void {
    const path = Wire.str(message, 'path') ?? '';
    const rtt = Wire.num(message, 'rttMs') ?? 0;
    const fps = Wire.num(message, 'fps') ?? 0;
    const kbps = Wire.num(message, 'kbps') ?? 0;
    const width = Wire.num(message, 'width') ?? 0;
    const height = Wire.num(message, 'height') ?? 0;
    const codec = Wire.str(message, 'codec') || 'video';
    const profile = Wire.str(message, 'profile') ?? '';
    const codecName = codec.toLowerCase() === 'h264' && profile.length === 6
      ? (profile.substring(0, 2) === '64' ? 'H.264 High' : profile.substring(0, 2) === '4d' ? 'H.264 Main' : 'H.264 Baseline')
      : codec;
    const route = path.includes('relay') ? this.label('Relay', '中继')
      : path.includes('srflx') || path.includes('prflx') ? this.label('Internet', '互联网')
      : path.length > 0 && !path.includes('?') ? this.label('Local Network', '本地网络') : '';
    const pathName = path.includes('relay') ? 'relay'
      : path.includes('srflx') || path.includes('prflx') ? 'direct'
      : path.length > 0 && !path.includes('?') ? 'local' : '';
    const parts: string[] = [codecName];
    if (width > 0) parts.push(`${width}×${height}`);
    parts.push(`${Math.round(fps)} fps`);
    parts.push(kbps >= 1000 ? `${(kbps / 1000).toFixed(1)} Mbit/s` : `${Math.round(kbps)} kbit/s`);
    const qp = Wire.num(message, 'qp') ?? 0;
    if (qp > 0) parts.push(`QP ${Math.round(qp)}`);
    if (pathName.length > 0) parts.push(pathName);
    if (rtt > 0) parts.push(`${Math.round(rtt)} ms`);
    const limit = Wire.str(message, 'limit') ?? '';
    if (limit === 'bandwidth' || limit === 'cpu') parts.push(`${limit}-limited`);
    this.rtcInfo = route.length > 0 ? `${route} · ${parts.join(' · ')}` : parts.join(' · ');
  }

  private receiveRTC(event: WorkspaceRTCEvent): void {
    const generation = Wire.num(event, 'generation');
    if (generation !== undefined && generation !== this.rtcBridge.currentGeneration) return;
    const type = Wire.str(event, 'type') ?? '';
    if (type === 'answer') {
      const sdp = Wire.str(event, 'sdp');
      if (sdp !== undefined) this.connection?.send('rtc_answer', { 'sdp': sdp });
    } else if (type === 'ice') {
      const candidate = event['candidate'];
      if (candidate !== undefined) this.connection?.send('rtc_ice', { 'candidate': candidate });
    } else if (type === 'input') {
      if (Wire.bool(event, 'open') === true && this.screenBound && this.inputWatch.supported
        && !this.inputWatch.rtcInputBypassed) {
        this.probeInput(true);
      }
    } else if (type === 'audio') {
      this.rtcAudioAvailable = Wire.bool(event, 'available') === true;
      this.rtcBridge.setMuted(this.soundMuted);
    } else if (type === 'state') {
      this.rtcState = Wire.str(event, 'state') ?? 'unknown';
      if (this.rtcState === 'connected') {
        this.cancelRTCTimer('connect');
        this.watchForVideo(this.rtcEpoch);
      } else if (this.rtcState === 'disconnected') {
        this.rtcHealthyAt = -1;
        this.watchDisconnected(this.rtcEpoch);
      } else if (this.rtcState === 'failed' || this.rtcState === 'closed') {
        this.stopRTC(this.rtcState);
        this.scheduleRTCRetry();
      }
    } else if (type === 'video' && Wire.bool(event, 'ready') === true) {
      this.cancelRTCTimer('video');
      const wasReady = this.ready;
      this.rtcVideoReady = true;
      this.frameWidth = Wire.num(event, 'width') ?? this.frameWidth;
      this.frameHeight = Wire.num(event, 'height') ?? this.frameHeight;
      this.ready = true;
      if (!wasReady) {
        this.centerScaleIfReady(true);
        this.gestureHint?.offerFirstUse(this.mouseMode ? 'mouse' : 'touch', this.settings);
      }
      this.error = '';
      this.timeoutRetried = false;
      this.freezeWatch.drew(undefined, Date.now());
      this.rtcBridge.setSurfaceShown(this.rtcSurfaceVisible);
    } else if (type === 'video_progress') {
      const frames = Wire.num(event, 'frames') ?? 0;
      if (frames < this.rtcFrameCount) this.rtcFrameCount = frames;
      const delta = frames - this.rtcFrameCount;
      if (delta > 0 && this.rtcSurfaceVisible && this.rtcVideoReady) {
        this.freezeWatch.drewVideoFrames(delta, Date.now());
      }
      this.rtcFrameCount = frames;
    }
    this.publishPreview();
  }

  private requestRTC(): void {
    if (this.previewOnly || !this.connected || !this.screenBound || this.rtcRequested || this.rtcRetry !== -1
      || this.rtcAttempts >= 3) {
      return;
    }
    this.rtcAttempts += 1;
    this.rtcRequested = true;
    this.rtcEpoch += 1;
    this.rtcVideoReady = false;
    this.rtcAudioAvailable = false;
    this.rtcInfo = '';
    this.rtcFrameCount = 0;
    this.rtcHealthyAt = -1;
    this.rtcState = 'connecting';
    this.inputWatch.resetForRTC();
    this.rtcBridge.beginSession();
    this.rtcBridge.setMuted(this.soundMuted);
    this.armRTCConnectWatchdog(this.rtcEpoch);
    const command: Record<string, Object> = {
      'relayOnly': false,
      'audio': true,
      'quality': this.qualityOptions(this.quality),
    };
    if (this.viewportWidth > 0 && this.viewportHeight > 0) {
      const view: Record<string, Object> = {};
      view['w'] = Math.round(this.viewportWidth);
      view['h'] = Math.round(this.viewportHeight);
      command['view'] = view;
    }
    this.connection?.send('rtc_start', command);
  }

  previewModeChanged(): void {
    if (this.previewOnly) this.stopRTC('closed');
    else this.requestRTC();
    this.publishPreview();
  }

  private armRTCConnectWatchdog(epoch: number): void {
    this.cancelRTCTimer('connect');
    this.rtcConnectWatchdog = setTimeout(() => {
      this.rtcConnectWatchdog = -1;
      if (epoch !== this.rtcEpoch || this.rtcState === 'connected' || !this.rtcRequested) return;
      this.tellScreen(`RTC stayed ${this.rtcState} for 12s; retrying video.`);
      this.stopRTC('failed');
      this.scheduleRTCRetry();
    }, 12000);
  }

  private watchForVideo(epoch: number): void {
    this.cancelRTCTimer('video');
    this.rtcVideoWatchdog = setTimeout(() => {
      this.rtcVideoWatchdog = -1;
      if (epoch !== this.rtcEpoch || this.rtcState !== 'connected' || this.rtcVideoReady) return;
      this.tellScreen(`No video frame 5s after connecting; retrying video (attempt ${this.rtcAttempts}).`);
      this.stopRTC('failed');
      this.scheduleRTCRetry();
    }, 5000);
  }

  private watchDisconnected(epoch: number): void {
    this.cancelRTCTimer('disconnect');
    this.rtcDisconnectWatchdog = setTimeout(() => {
      this.rtcDisconnectWatchdog = -1;
      if (epoch !== this.rtcEpoch || this.rtcState !== 'disconnected') return;
      this.tellScreen('Video stayed disconnected for 4s; rebuilding video.');
      this.stopRTC('failed');
      this.rtcAttempts = 0;
      this.scheduleRTCRetry();
    }, 4000);
  }

  private scheduleRTCRetry(): void {
    if (this.rtcRetry !== -1 || this.rtcAttempts >= 3 || !this.connected || !this.screenBound) return;
    const delay = Math.max(1000, 6000 * this.rtcAttempts);
    this.rtcRetry = setTimeout(() => {
      this.rtcRetry = -1;
      if (this.connected && this.screenBound) this.requestRTC();
    }, delay);
  }

  private stopRTC(state: string): void {
    const had = this.rtcRequested;
    this.rtcRequested = false;
    this.rtcEpoch += 1;
    this.cancelRTCTimer('retry');
    this.cancelRTCTimer('connect');
    this.cancelRTCTimer('video');
    this.cancelRTCTimer('disconnect');
    if (had) this.rtcBridge.stop();
    this.rtcVideoReady = false;
    this.rtcBridge.setSurfaceShown(false);
    this.rtcAudioAvailable = false;
    this.rtcInfo = '';
    this.rtcFrameCount = 0;
    this.rtcHealthyAt = -1;
    this.inputWatch.resetForRTC();
    this.rtcState = had ? state : 'idle';
    if (had && this.connected) this.connection?.send('rtc_stop');
  }

  /** Recreate ArkWeb's video display surface after a freeze rebuild. The
   *  native clients advance surfaceEpoch for the same reason: reconnecting
   *  a peer alone can leave a stale surface showing the last still frame. */
  private recreateRtcSurface(): void {
    const previous = this.rtcBridge;
    this.rtcBridge = new WorkspaceScreenRTC();
    this.rtcBridge.setEventHandler((event: WorkspaceRTCEvent): void => { this.receiveRTC(event); });
    this.rtcBridge.setSurfaceVisible(this.rtcSurfaceVisible);
    this.rtcBridge.setSurfaceShown(false);
    this.rtcSurfaceEpoch += 1;
    previous.close();
  }

  private setRtcSurfaceVisible(visible: boolean): void {
    this.rtcSurfaceVisible = visible;
    // Visibility and reveal are separate: the first frame must be observable
    // while the RTC layer is still transparent over the last JPEG.
    this.rtcBridge.setSurfaceVisible(visible);
    this.rtcBridge.setSurfaceShown(visible && this.rtcVideoReady);
    if (!visible && this.rtcActive()) this.freezeWatch.drew(undefined, Date.now());
  }

  private cancelRTCTimer(which: string): void {
    let timer = -1;
    if (which === 'retry') {
      timer = this.rtcRetry;
      this.rtcRetry = -1;
    } else if (which === 'connect') {
      timer = this.rtcConnectWatchdog;
      this.rtcConnectWatchdog = -1;
    } else if (which === 'video') {
      timer = this.rtcVideoWatchdog;
      this.rtcVideoWatchdog = -1;
    } else if (which === 'disconnect') {
      timer = this.rtcDisconnectWatchdog;
      this.rtcDisconnectWatchdog = -1;
    }
    if (timer !== -1) clearTimeout(timer);
  }

  private rtcActive(): boolean {
    return this.rtcState === 'connected' && this.rtcVideoReady;
  }

  private setSoundMuted(muted: boolean): void {
    this.soundMuted = muted;
    this.writePreference('screen.soundMuted', muted);
    this.rtcBridge.setMuted(muted);
  }

  private shouldTrackInputAck(type: string, command: Record<string, Object>): boolean {
    if (type === 'scroll' || type === 'scroll_to' || type === 'text' || type === 'key' || type === 'input_ping') {
      return true;
    }
    return type === 'pointer' && Wire.str(command, 'action') !== 'move';
  }

  private probeInput(viaRTC: boolean): void {
    this.sendScreenInput('input_ping', {}, false, viaRTC);
  }

  /** Gives RTC input the same sequenced WebSocket fallback as both phone clients. */
  private sendScreenInput(type: string, command: Record<string, Object> = {}, motion: boolean = false,
    preferRTC: boolean = true): void {
    const payload: Record<string, Object> = {};
    for (const key of Object.keys(command)) payload[key] = command[key];
    this.inputSequence += 1;
    const sequence = this.inputSequence;
    payload['seq'] = sequence;
    if (type === 'pointer' && Wire.str(payload, 'action') !== undefined
      && Wire.str(payload, 'action') !== 'move') {
      this.buttonHeld = Wire.str(payload, 'action') === 'down';
    }
    const trackAck = this.shouldTrackInputAck(type, payload);
    const rtc = preferRTC && this.rtcState === 'connected' && !this.inputWatch.rtcInputBypassed;
    const message: Record<string, Object> = {};
    for (const key of Object.keys(payload)) message[key] = payload[key];
    message['type'] = type;
    const raw = JSON.stringify(message);
    const moveOverMotion = motion && !this.buttonHeld;
    const operation = async (): Promise<void> => {
      if (rtc) {
        let sent = false;
        if (moveOverMotion) sent = await this.rtcBridge.sendInput(raw, true);
        if (!sent) sent = await this.rtcBridge.sendInput(raw, false);
        if (sent) {
          if (trackAck) this.inputWatch.noteSent(sequence, true, Date.now());
          return;
        }
      }
      if (trackAck) this.inputWatch.noteSent(sequence, false, Date.now());
      this.connection?.send(type, payload);
    };
    if (moveOverMotion) {
      void operation();
      return;
    }
    const next = this.inputSendTail.then(operation).catch(() => {});
    this.inputSendTail = next;
  }

  private tellScreen(line: string): void {
    this.screenLog.push(line.slice(0, 240));
    if (this.screenLog.length > 12) this.screenLog.shift();
    this.flushScreenLog();
  }

  private flushScreenLog(): void {
    if (!this.connected || !this.screenBound || this.screenLog.length === 0) return;
    for (const line of this.screenLog) this.connection?.send('viewer_log', { 'line': line });
    this.screenLog = [];
  }

  private applyWindowStatus(message: Record<string, Object>): void {
    this.windowsSupported = Wire.bool(message, 'windows') === true;
    this.windowOrbSupported = Wire.bool(message, 'windowOrb') === true;
    this.windowCloseKind = Wire.str(message, 'windowClose') ?? '';
    this.windowFocusSupported = Wire.bool(message, 'windowFocus') === true;
    if (Wire.bool(message, 'windowClosed') === true) {
      this.windowTarget = -1;
      this.currentWindow = '';
      this.windowsError = this.label('The window was closed.', '窗口已关闭。');
      return;
    }
    const shown = Wire.obj(message, 'window');
    if (shown !== undefined) {
      const id = Wire.num(shown, 'id');
      if (id !== undefined && Number.isInteger(id)) {
        this.windowTarget = id;
        const app = Wire.str(shown, 'app') ?? '';
        const title = Wire.str(shown, 'title') ?? '';
        this.currentWindow = title.length > 0 ? `${app} · ${title}` : app;
      }
    } else if (!this.locked && Wire.bool(message, 'bound') === true && this.windowTarget < 0) {
      this.currentWindow = '';
    }
    if (this.windowsSupported && !this.windowsLoaded && this.connected) {
      this.requestWindows();
    }
  }

  private async receiveWindows(message: Record<string, Object>): Promise<void> {
    const light = Wire.bool(message, 'light') === true;
    if (light) {
      this.windowsLightPending = false;
      if (this.windowsLightTimeout !== -1) {
        clearTimeout(this.windowsLightTimeout);
        this.windowsLightTimeout = -1;
      }
      if (Wire.bool(message, 'unchanged') === true) {
        return;
      }
    } else {
      if (this.windowsTimeout !== -1) {
        clearTimeout(this.windowsTimeout);
        this.windowsTimeout = -1;
      }
      this.windowsLoading = false;
    }
    this.windowsLoaded = true;
    const error = Wire.str(message, 'error') ?? '';
    const rawRows = Wire.list(message, 'windows');
    if (light && error.length > 0) return;
    if (!light) this.windowsError = error;

    const epoch = ++this.windowsDecodeEpoch;
    const old = new Map<number, ScreenWindowChoice>();
    for (const window of this.windows) old.set(window.id, window);
    const rows: ScreenWindowChoice[] = [];
    for (const raw of rawRows) {
      const window = ScreenWindowChoice.from(raw);
      if (window === undefined) continue;
      const iconData = Wire.str(raw, 'icon') ?? '';
      const thumbData = Wire.str(raw, 'thumb') ?? '';
      const decoded = await Promise.all([
        ScreenWindowChoice.decodeImage(iconData),
        ScreenWindowChoice.decodeImage(thumbData)
      ]);
      window.icon = decoded[0];
      window.thumb = decoded[1];
      rows.push(window);
    }
    if (epoch !== this.windowsDecodeEpoch) {
      for (const window of rows) await window.release();
      return;
    }

    const merged = light ? rows.map((window: ScreenWindowChoice) => {
      const previous = old.get(window.id);
      if (previous !== undefined) {
        if (window.icon === undefined) window.icon = previous.icon;
        if (window.thumb === undefined) window.thumb = previous.thumb;
      }
      return window;
    }) : rows;
    const retained = new Set<image.PixelMap>();
    for (const window of merged) {
      if (window.icon !== undefined) retained.add(window.icon);
      if (window.thumb !== undefined) retained.add(window.thumb);
    }
    for (const previous of this.windows) {
      if (previous.icon !== undefined && !retained.has(previous.icon)) {
        await previous.icon.release().catch(() => {});
      }
      if (previous.thumb !== undefined && !retained.has(previous.thumb)) {
        await previous.thumb.release().catch(() => {});
      }
    }
    this.windows = merged;
    if (!light && merged.length === 0 && error.length > 0) this.windowsError = error;
    this.checkDockFocusResult(merged);
  }

  private receiveWorkspaces(message: Record<string, Object>): void {
    const rows: ScreenWorkspaceChoice[] = [];
    for (const raw of Wire.list(message, 'workspaces')) {
      const id = Wire.str(raw, 'id');
      if (id === undefined || id.length === 0) {
        continue;
      }
      const workspace = new ScreenWorkspaceChoice();
      workspace.id = id;
      workspace.name = Wire.str(raw, 'name') || id;
      workspace.active = Wire.bool(raw, 'active') === true;
      workspace.apps = Wire.strings(raw, 'apps') ?? [];
      if (workspace.active) {
        this.selectedWorkspace = workspace.id;
      }
      rows.push(workspace);
    }
    this.workspaces = rows;
  }

  private applyPhoneDisplayStatus(message: Record<string, Object>): void {
    const shown = Wire.bool(message, 'phoneDisplay');
    this.phoneDisplayOffered = shown !== undefined;
    this.phoneDisplayShown = shown === true;
    this.phoneDisplayError = Wire.str(message, 'phoneDisplayError') ?? '';
    if (this.phoneDisplayOffered && this.fitPhone && this.windowTarget < 0) {
      this.syncPhoneDisplay();
    }
  }

  private applyMacChromeStatus(message: Record<string, Object>): void {
    const chrome = Wire.obj(message, 'macChrome');
    this.macChromeOffered = chrome !== undefined;
    if (chrome === undefined) {
      return;
    }
    this.macMenuBar = Wire.bool(chrome, 'menuBar') === true;
    this.macDock = Wire.bool(chrome, 'dock') === true;
    if (!this.macChromeAsked) {
      this.macChromeAsked = true;
      const savedMenu = this.readPreference('screen.macMenuBar', 'unset');
      const savedDock = this.readPreference('screen.macDock', 'unset');
      const command: Record<string, Object> = {};
      if (typeof savedMenu === 'boolean' && savedMenu !== this.macMenuBar) {
        command['menuBar'] = savedMenu;
      }
      if (typeof savedDock === 'boolean' && savedDock !== this.macDock) {
        command['dock'] = savedDock;
      }
      if (Object.keys(command).length > 0) {
        this.connection?.send('mac_chrome', command);
      }
    }
  }

  private applyPrivacyStatus(message: Record<string, Object>): void {
    const status = Wire.str(message, 'privacyScreen');
    if (status === undefined) {
      this.privacyState = '';
      return;
    }
    this.privacyState = status;
    if (!this.privacyAsked) {
      this.privacyAsked = true;
      if (this.privacyWanted && status !== 'dismissed' && status !== 'unsupported') {
        this.connection?.send('privacy_screen', { 'on': true });
      }
    }
  }

  private requestWindows(light: boolean = false, fresh: boolean = false): void {
    if (!this.windowsSupported || !this.connected) return;
    if (light) {
      if (this.windowsLightPending) return;
      this.windowsLightPending = true;
      const icons = this.windows.length === 0 || this.windows.some((window: ScreenWindowChoice) => window.icon === undefined);
      const command: Record<string, Object> = { 'light': true, 'icons': icons };
      if (fresh) command['fresh'] = true;
      if (!this.connection?.send('windows', command)) {
        this.windowsLightPending = false;
        return;
      }
      if (this.windowsLightTimeout !== -1) clearTimeout(this.windowsLightTimeout);
      this.windowsLightTimeout = setTimeout(() => {
        this.windowsLightPending = false;
        this.windowsLightTimeout = -1;
      }, 5000);
      return;
    }
    if (this.windowsLoading) return;
    this.windowsLoading = true;
    this.windowsError = '';
    this.connection?.send('windows');
    if (this.windowsTimeout !== -1) clearTimeout(this.windowsTimeout);
    this.windowsTimeout = setTimeout(() => {
      this.windowsTimeout = -1;
      if (!this.windowsLoading) return;
      this.windowsLoading = false;
      this.windowsError = this.label('The computer did not answer.', '电脑没有响应。');
    }, 10000);
  }

  private openWindowPicker(): void {
    this.windowWallShown = false;
    this.windowPickerShown = true;
    if (this.windows.length === 0 || this.windows.some((window: ScreenWindowChoice) => window.thumb === undefined)) {
      this.requestWindows();
    }
  }

  private openWindowWall(): void {
    if (this.windowWallShown) return;
    this.windowWallShown = true;
    this.windowPickerShown = true;
    this.requestWindows();
  }

  private focusDockApp(window: ScreenWindowChoice, dragged: boolean = false, feedback: boolean = true): void {
    if (this.windowTarget >= 0) {
      this.chooseWindow(window);
      return;
    }
    if (feedback) {
      if (dragged) Haptics.light();
      else Haptics.selection();
    }
    this.windowFocusNotice = '';
    this.dockAppsOpen = false;
    this.dockFocusId = window.id;
    this.dockFocusApp = window.app;
    this.dockFocusAttempt = 0;
    this.windows = WorkspaceScreenView.forwardWindowList(this.windows, window);
    if (!this.connected) {
      this.showDockFocusNotice(this.label('The computer is not connected.', '电脑尚未连接。'));
      return;
    }
    if (!this.windowOrbSupported) {
      if (!this.windowFocusSupported) {
        this.showDockFocusNotice(this.label('Update Alma on the computer to open apps from here',
          '请更新电脑上的 Alma 以从这里打开应用'));
      }
      return;
    }
    const sent = this.connection?.send('focus_window', { 'id': window.id }) === true;
    if (!sent) {
      this.showDockFocusNotice(this.label('The computer is not connected.', '电脑尚未连接。'));
      return;
    }
    this.scheduleDockFocusCheck(600);
  }

  private scheduleDockFocusCheck(delay: number): void {
    if (this.dockFocusTimer !== -1) clearTimeout(this.dockFocusTimer);
    this.dockFocusTimer = setTimeout(() => {
      this.dockFocusTimer = -1;
      if (this.dockFocusId < 0 || this.windowTarget >= 0) return;
      if (this.dockFocusAttempt >= 3) {
        this.showDockFocusNotice(this.label(`Couldn't bring ${this.dockFocusApp} here`, `无法将 ${this.dockFocusApp} 切换到前台`));
        return;
      }
      this.dockFocusAttempt += 1;
      this.requestWindows(true, true);
      this.dockFocusTimer = setTimeout(() => {
        this.dockFocusTimer = -1;
        if (this.dockFocusId < 0 || this.windowTarget >= 0) return;
        if (this.dockFocusAttempt >= 3) {
          this.showDockFocusNotice(this.label(`Couldn't bring ${this.dockFocusApp} here`, `无法将 ${this.dockFocusApp} 切换到前台`));
          return;
        }
        this.scheduleDockFocusCheck(this.dockFocusAttempt === 1 ? 900 : 1500);
      }, 1000);
    }, delay);
  }

  private checkDockFocusResult(windows: ScreenWindowChoice[]): void {
    if (this.dockFocusId < 0) return;
    const window = windows.find((candidate: ScreenWindowChoice) => candidate.id === this.dockFocusId);
    if (window === undefined || !window.focused) return;
    if (this.phoneDisplayShown && this.activeDisplay >= 0
      && window.displayId >= 0 && window.displayId !== this.activeDisplay) return;
    this.dockFocusId = -1;
    this.dockFocusApp = '';
    this.dockFocusAttempt = 0;
    if (this.dockFocusTimer !== -1) {
      clearTimeout(this.dockFocusTimer);
      this.dockFocusTimer = -1;
    }
    if (this.dockNoticeTimer !== -1) {
      clearTimeout(this.dockNoticeTimer);
      this.dockNoticeTimer = -1;
    }
    this.windowFocusNotice = '';
  }

  private showDockFocusNotice(message: string): void {
    this.dockFocusId = -1;
    this.dockFocusApp = '';
    if (this.dockFocusTimer !== -1) {
      clearTimeout(this.dockFocusTimer);
      this.dockFocusTimer = -1;
    }
    this.windowFocusNotice = message;
    if (this.dockNoticeTimer !== -1) clearTimeout(this.dockNoticeTimer);
    this.dockNoticeTimer = setTimeout(() => {
      this.dockNoticeTimer = -1;
      this.windowFocusNotice = '';
    }, 3200);
  }

  private clearWindowFocusTimers(): void {
    for (const timer of [this.windowsTimeout, this.windowsLightTimeout, this.dockFocusTimer, this.dockNoticeTimer,
      this.windowForwardRefreshTimer, this.windowCloseRefreshTimer]) {
      if (timer !== -1) clearTimeout(timer);
    }
    this.windowsTimeout = -1;
    this.windowsLightTimeout = -1;
    this.dockFocusTimer = -1;
    this.dockNoticeTimer = -1;
    this.windowForwardRefreshTimer = -1;
    this.windowCloseRefreshTimer = -1;
    this.windowsLightPending = false;
    this.dockFocusId = -1;
  }

  private releaseWindowImages(): void {
    this.windowsDecodeEpoch++;
    const windows = this.windows;
    this.windows = [];
    for (const window of windows) void window.release();
  }

  private chooseWindow(window: ScreenWindowChoice): void {
    if (window.id === this.windowTarget) {
      return;
    }
    this.clearWindowFocusTimers();
    this.dockAppsOpen = false;
    this.windowTarget = window.id;
    this.currentWindow = window.displayName();
    // Keep the selected window's monitor in the socket query so screen-live
    // can return to it if the window closes. Older hosts may omit displayId;
    // in that case keep the user's current display choice.
    const display = window.displayId >= 0 ? window.displayId : this.target ?? this.activeDisplay;
    if (display >= 0) {
      this.target = display;
      this.activeDisplay = display;
    }
    this.lastPhoneSize = '';
    this.reconnect(false);
  }

  private chooseDesktop(): void {
    if (this.windowTarget < 0) {
      return;
    }
    this.clearWindowFocusTimers();
    this.dockAppsOpen = false;
    this.windowTarget = -1;
    this.currentWindow = '';
    this.lastPhoneSize = '';
    this.reconnect(false);
  }

  private closeCurrentWindow(): void {
    if (this.windowTarget >= 0) {
      this.connection?.send('close_window', { 'id': this.windowTarget });
    }
  }

  private closeWindow(window: ScreenWindowChoice): void {
    if (this.windowCloseKind.length === 0) return;
    Haptics.selection();
    const kept: ScreenWindowChoice[] = [];
    for (const current of this.windows) {
      if (current.id === window.id) void current.release();
      else kept.push(current);
    }
    this.windows = kept;
    this.connection?.send('close_window', { 'id': window.id });
    this.scheduleWindowCloseRefresh();
  }

  private setFitPhone(on: boolean): void {
    this.fitPhone = on;
    this.writePreference('screen.fitPhone', on);
    this.lastPhoneSize = '';
    this.syncPhoneDisplay();
  }

  private setFitSize(size: string): void {
    this.fitSize = size;
    this.writePreference('screen.fitPhoneSize', size);
    this.lastPhoneSize = '';
    this.syncPhoneDisplay();
  }

  private fitFactor(): number {
    if (this.fitSize === 'larger') return 1;
    if (this.fitSize === 'more') return 1.6;
    return 1.3;
  }

  /** Match the phone clients' 2000 point virtual display edge limit. */
  private fitDimensions(): ScreenSize {
    let width = this.viewportWidth;
    let height = this.viewportHeight;
    if (this.keyboardHeight > 0 && this.fitCanvasWidth > 0 && this.fitCanvasHeight > 0) {
      if (Math.abs(width - this.fitCanvasWidth) < 1) {
        // The keyboard takes the bottom of the phone's room. Keep the
        // display at the canvas sent with the keyboard down, as both phone
        // clients do; the keyboard bar floats over the picture in this mode.
        width = this.fitCanvasWidth;
        height = this.fitCanvasHeight;
      } else {
        // A rotation or fold can change the width while the keyboard is up.
        // Restore the IME-covered height so that the new posture is still
        // reported as the phone's full canvas.
        height += this.keyboardHeight;
      }
    }
    const edge = Math.max(width, height);
    const factor = edge > 0 ? Math.min(this.fitFactor(), 2000 / edge) : this.fitFactor();
    const size = new ScreenSize();
    size.width = Math.round(width * factor);
    size.height = Math.round(height * factor);
    return size;
  }

  private syncPhoneDisplay(): void {
    if (!this.connected || !this.phoneDisplayOffered || this.windowTarget >= 0) {
      return;
    }
    if (!this.fitPhone) {
      if (this.lastPhoneSize !== 'off' && this.connection?.send('phone_display')) {
        this.lastPhoneSize = 'off';
      }
      return;
    }
    if (this.viewportWidth < 1 || this.viewportHeight < 1) {
      return;
    }
    const size = this.fitDimensions();
    const key = `${size.width}x${size.height}`;
    if (key === this.lastPhoneSize) {
      return;
    }
    const sizeObject: Record<string, Object> = {};
    sizeObject['w'] = size.width;
    sizeObject['h'] = size.height;
    const payload: Record<string, Object> = {};
    payload['size'] = sizeObject;
    if (this.connection?.send('phone_display', payload)) {
      this.lastPhoneSize = key;
    }
  }

  private setMacChrome(key: string, value: boolean): void {
    const command: Record<string, Object> = {};
    command[key] = value;
    if (key === 'menuBar') {
      this.macMenuBar = value;
      this.writePreference('screen.macMenuBar', value);
    } else {
      this.macDock = value;
      this.writePreference('screen.macDock', value);
    }
    this.connection?.send('mac_chrome', command);
  }

  private setPrivacyScreen(on: boolean): void {
    this.privacyWanted = on;
    this.privacyAsked = true;
    this.writePreference('screen.privacyScreen', on);
    this.connection?.send('privacy_screen', { 'on': on });
  }

  private qualityOptions(value: string): Record<string, Object> {
    const quality: Record<string, Object> = {};
    if (value === 'saver') {
      quality['fps'] = 24; quality['kbps'] = 1200; quality['maxShort'] = 720;
    } else if (value === 'balanced') {
      quality['fps'] = 30; quality['kbps'] = 4000; quality['maxShort'] = 1080;
    } else if (value === 'hd') {
      quality['fps'] = 60; quality['kbps'] = 16000; quality['maxShort'] = 1440; quality['hold'] = true;
    } else if (value === 'native') {
      quality['fps'] = 60; quality['kbps'] = 30000; quality['maxShort'] = 0; quality['hold'] = true;
    } else {
      quality['fps'] = 60; quality['kbps'] = 8000; quality['maxShort'] = 1080;
    }
    return quality;
  }

  private setQuality(value: string): void {
    this.quality = value;
    this.writePreference('screen.quality', value);
    if (value !== 'saver') {
      this.writePreference('screen.qualityFull', value);
    }
    this.connection?.send('rtc_quality', { 'quality': this.qualityOptions(value) });
  }

  private reportViewport(): void {
    if (this.viewportWidth < 1 || this.viewportHeight < 1) {
      return;
    }
    if (this.viewportReport !== -1) {
      clearTimeout(this.viewportReport);
    }
    this.viewportReport = setTimeout(() => {
      this.viewportReport = -1;
      this.syncPhoneDisplay();
      const view: Record<string, Object> = {};
      view['w'] = Math.round(this.viewportWidth);
      view['h'] = Math.round(this.viewportHeight);
      const payload: Record<string, Object> = {};
      payload['view'] = view;
      payload['quality'] = this.qualityOptions(this.quality);
      this.connection?.send('rtc_quality', payload);
    }, 300);
  }

  private showFrame(picture: image.PixelMap, frame: WorkspaceFrame): void {
    this.waitingForStatus = false;
    const wasReady = this.ready;
    const changedSize = this.frameWidth !== frame.width || this.frameHeight !== frame.height;
    this.frameWidth = frame.width;
    this.frameHeight = frame.height;
    this.frameSequence = frame.sequence;
    this.replacePicture(picture);
    this.ready = true;
    if (!wasReady || changedSize) this.centerScaleIfReady(true);
    else this.centerScaleIfReady();
    this.error = '';
    this.timeoutRetried = false;
    this.freezeWatch.drew(frame.sequence > 0 ? frame.sequence : undefined, Date.now());
    if (!wasReady) this.gestureHint?.offerFirstUse(this.mouseMode ? 'mouse' : 'touch', this.settings);
    if (frame.sequence > 0) {
      const command: Record<string, Object> = {};
      command['frame'] = frame.sequence;
      this.connection?.send('frame_ack', command);
    }
    this.publishPreview();
  }

  private replacePicture(picture: image.PixelMap | undefined): void {
    const old = this.picture;
    this.picture = picture;
    if (picture === undefined) {
      this.frameWidth = 0;
      this.frameHeight = 0;
      this.frameSequence = 0;
    }
    if (old !== undefined && old !== picture) this.pendingPictureRelease.push(old);
  }

  private checkScreen(): void {
    if (!this.connected) {
      return;
    }
    const now = Date.now();
    if ((this.windowFocusSupported || this.windowOrbSupported) && this.windowTarget < 0
      && (this.windows.length > 0 || this.windowOrbSupported)
      && now - this.lastDockWindowsAt >= 2000) {
      this.lastDockWindowsAt = now;
      this.requestWindows(true);
    }
    if (this.unlocking && now - this.lastUnlockAt >= 30000) {
      this.unlocking = false;
      this.rememberPending = undefined;
      this.autoUnlockAttempt = false;
      this.unlockError = this.label('Could not unlock the computer.', '无法解锁电脑。');
    }
    if (this.waitingForStatus && now - this.openedAt >= 12000) {
      this.waitingForStatus = false;
      this.captureError('timeout', '');
      return;
    }
    if (this.rtcActive() && !this.rtcSurfaceVisible) this.freezeWatch.drew(undefined, now);
    const state = this.screenBound && !this.unlockAtComputer ? this.freezeWatch.check(now) : undefined;
    const wasFrozen = this.frozen;
    this.frozen = state !== undefined;
    if (state !== undefined && !wasFrozen) {
      this.tellScreen(`Picture frozen (${state.cause}, ${this.rtcActive() ? 'video' : 'stills'}).`);
      this.rebuildCount = 0;
      this.rebuiltFor = state.since;
    } else if (state === undefined && wasFrozen) {
      this.tellScreen('Picture moving again.');
      this.rebuildCount = 0;
      this.rebuiltFor = -1;
    }
    if (this.rtcActive()) {
      if (this.rtcHealthyAt < 0) this.rtcHealthyAt = now;
      else if (this.rtcAttempts > 0 && now - this.rtcHealthyAt >= 5000) this.rtcAttempts = 0;
    } else {
      this.rtcHealthyAt = -1;
    }
    if (this.screenBound) {
      const action = this.inputWatch.check(now);
      if (action === 'rtc') {
        this.rtcInputFailures += 1;
        this.tellScreen(`Input data channel unacked (#${this.rtcInputFailures}); falling back to socket.`);
        if (this.rtcInputFailures === 1 && this.rtcRequested) {
          this.stopRTC('failed');
          this.rtcAttempts = 0;
          this.scheduleRTCRetry();
        }
      } else if (action === 'socket') {
        this.forceReconnect('Input unacked on socket');
        return;
      }
    }
    if (state !== undefined && this.freezeWatch.frozenFor(now) >= ScreenFreezeWatch.REBUILD_AFTER
      && (this.rebuiltAt < 0 || now - this.rebuiltAt >= 10000)) {
      this.rebuiltAt = now;
      if (this.rebuiltFor !== state.since) {
        this.rebuiltFor = state.since;
        this.rebuildCount = 0;
      }
      this.rebuildCount += 1;
      const restartVideo = state.cause === 'video lost' && this.rtcRequested && this.rebuildCount === 1;
      this.stopRTC('failed');
      this.recreateRtcSurface();
      if (restartVideo) {
        this.tellScreen(`Picture frozen ${((now - state.since) / 1000).toFixed(1)}s with video sending; starting a new video.`);
        this.rtcAttempts = 0;
        this.scheduleRTCRetry();
      } else {
        this.forceReconnect(`Picture frozen ${((now - state.since) / 1000).toFixed(1)}s (${state.cause}${this.rebuildCount > 1 ? `, rebuild ${this.rebuildCount}` : ''})`);
      }
    }
    if (now - this.lastStatsAt >= 5000 && (this.ready || this.rtcVideoReady)) this.reportViewer(now);
  }

  private reportViewer(now: number): void {
    const span = now - this.lastStatsAt;
    const drawn = this.freezeWatch.pictures - this.reportedPictures;
    this.lastStatsAt = now;
    this.reportedPictures = this.freezeWatch.pictures;
    if (!this.connected || this.connection === undefined || span <= 0 || span >= 60000) return;
    const stats: Record<string, Object> = {};
    stats['mode'] = this.rtcActive() ? 'video' : 'jpeg';
    stats['frames'] = this.freezeWatch.pictures;
    stats['freezes'] = this.freezeWatch.freezes;
    stats['worstFreezeMs'] = Math.max(this.freezeWatch.worstFreeze, this.freezeWatch.frozenFor(now));
    stats['fps'] = Math.round(drawn * 10000 / span) / 10;
    if (this.freezeWatch.state !== undefined) stats['frozenMs'] = now - this.freezeWatch.state.since;
    this.connection.send('viewer_stats', stats);
  }

  private forceReconnect(reason: string): void {
    const now = Date.now();
    if (now - this.lastForceReconnectAt < 2000) return;
    this.lastForceReconnectAt = now;
    this.tellScreen(`${reason}; reconnecting.`);
    this.reconnect(true);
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
    this.publishPreview();
  }

  private publishPreview(): void {
    try {
      this.onPreviewUpdate?.(WorkspacePreviewUpdate.make('screen', this.picture, this.frameWidth, this.frameHeight,
        this.frameSequence, this.connected, this.screenBound, this.error.length > 0, this.error, this.rtcActive()));
    } finally {
      const replaced = this.pendingPictureRelease;
      this.pendingPictureRelease = [];
      for (const picture of replaced) picture.release().catch(() => {});
    }
  }

  private point(event: GestureEvent): WorkspacePoint | undefined {
    const finger = event.fingerList[0];
    if (finger === undefined) {
      return undefined;
    }
    return this.pointAt(finger.localX, finger.localY);
  }

  private currentImageRect(): WorkspaceScreenRect {
    const room: WorkspaceScreenSize = this.screenRoomSize();
    const frame: WorkspaceScreenSize = this.screenSize(this.frameWidth, this.frameHeight);
    const display: WorkspaceScreenSize = this.screenSize(this.displayWidth, this.displayHeight);
    const state: WorkspaceScreenScaleState = this.scaleState();
    return WorkspaceScreenScale.imageRect(this.scaleMode, room, frame, display, state);
  }

  private baseImageSize(): WorkspaceScreenSize {
    const room: WorkspaceScreenSize = this.screenRoomSize();
    const frame: WorkspaceScreenSize = this.screenSize(this.frameWidth, this.frameHeight);
    const display: WorkspaceScreenSize = this.screenSize(this.displayWidth, this.displayHeight);
    return WorkspaceScreenScale.contentSize(this.scaleMode, room, frame, display);
  }

  private centerScaleIfReady(force: boolean = false): void {
    if (this.viewportWidth < 1 || this.viewportHeight < 1 || this.frameWidth < 1 || this.frameHeight < 1) return;
    if (!force && (this.zoom !== 1 || this.panX !== 0 || this.panY !== 0)) {
      const room: WorkspaceScreenSize = this.screenRoomSize();
      const current: WorkspaceScreenScaleState = this.scaleState();
      const state = WorkspaceScreenScale.panBy(room, this.currentImageRect(), current, 0, 0);
      this.panX = state.panX;
      this.panY = state.panY;
      return;
    }
    const room: WorkspaceScreenSize = this.screenRoomSize();
    const frame: WorkspaceScreenSize = this.screenSize(this.frameWidth, this.frameHeight);
    const display: WorkspaceScreenSize = this.screenSize(this.displayWidth, this.displayHeight);
    const state = WorkspaceScreenScale.centered(this.scaleMode, room, frame, display);
    this.zoom = state.zoom;
    this.panX = state.panX;
    this.panY = state.panY;
  }

  private setScaleMode(mode: string): void {
    const next = WorkspaceScreenScale.persist(this.settings, mode);
    if (next === this.scaleMode) return;
    this.scaleMode = next;
    this.zoom = 1;
    this.panX = 0;
    this.panY = 0;
    this.centerScaleIfReady();
  }

  private laptopLidHeight(): number {
    return this.laptopTabletop ? Math.max(0, (this.viewportHeight - this.screenHeaderHeight) / 2) : this.viewportHeight;
  }

  private laptopDeckHeight(): number {
    return this.laptopTabletop ? this.viewportHeight - this.laptopLidHeight() : 0;
  }

  private screenRoomSize(): WorkspaceScreenSize {
    return this.screenSize(this.viewportWidth, this.laptopLidHeight());
  }

  private refreshLaptopPosture(): void {
    const posture = this.screenFold.isTabletop(this.viewportWidth, this.viewportHeight);
    if (!posture) this.laptopDeckDismissed = false;
    const tabletop = posture && !this.laptopDeckDismissed;
    if (tabletop === this.laptopTabletop) return;
    this.laptopTabletop = tabletop;
    this.centerScaleIfReady();
  }

  private leaveLaptopDeck(): void {
    this.laptopDeckDismissed = true;
    this.laptopTabletop = false;
    this.centerScaleIfReady();
  }

  private deckZoomBy(fingerDeltaY: number): void {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen || fingerDeltaY === 0) return;
    // Match ScreenDeckZoom.scaleBy: the pad's vp travel is converted into
    // display points at the current picture scale before the e-folding.
    const image = this.baseImageSize();
    const k = this.displayWidth > 0 && image.width > 0 ? image.width / this.displayWidth : 1;
    const finger = -fingerDeltaY * k * Math.max(this.zoom, 1);
    const factor = Math.exp(finger / 160);
    if (!Number.isFinite(factor) || factor <= 0) return;
    const room = this.screenRoomSize();
    this.zoomAt({ x: this.cursorX * room.width, y: this.cursorY * room.height }, factor);
  }

  private handleLaptopTrackpad(action: WorkspaceLaptopTrackpadAction): void {
    if (action.kind === 'up') {
      this.pointerUp();
      return;
    }
    if (action.kind === 'start') {
      this.stopScrollMomentum();
      this.trackpadLastAt = Date.now();
      this.trackpadSpeed = 0;
      return;
    }
    if (action.kind === 'scrollStart') {
      this.stopScrollMomentum();
      this.twoFingerLastAt = Date.now();
      this.twoFingerVelocityX = 0;
      this.twoFingerVelocityY = 0;
      return;
    }
    if (action.kind === 'scrollEnd') {
      this.startScrollMomentum(this.twoFingerVelocityX, this.twoFingerVelocityY, Date.now());
      return;
    }
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    if (action.kind === 'move') {
      this.moveTrackpadDelta(action.dx, action.dy);
    } else if (action.kind === 'click') {
      Haptics.light();
      this.sendMousePointer('click');
    } else if (action.kind === 'right') {
      Haptics.medium();
      this.sendMousePointer('right');
    } else if (action.kind === 'down') {
      this.draggingPointer = true;
      this.sendMousePointer('down');
    } else if (action.kind === 'scroll') {
      const now = Date.now();
      const elapsed = Math.max(1, now - this.twoFingerLastAt);
      this.twoFingerLastAt = now;
      this.twoFingerVelocityX = action.dx * 1000 / elapsed;
      this.twoFingerVelocityY = action.dy * 1000 / elapsed;
      this.sendStageScrollAt(action.dx, action.dy, this.cursorX, this.cursorY);
    } else if (action.kind === 'pinch') {
      const room = this.screenRoomSize();
      this.zoomAt({ x: this.cursorX * room.width, y: this.cursorY * room.height }, action.factor);
    } else if (action.kind === 'zoomScroll') {
      this.deckZoomBy(action.dy);
    } else if (action.kind === 'reset') {
      this.resetLaptopZoom();
    }
  }

  private sendLaptopKey(key: string): string {
    if (!this.ready || this.locked || this.unlockAtComputer) return '';
    const combo = this.joinKey(key);
    this.consumeModifiers();
    this.sendScreenInput('key', { 'key': combo });
    return combo;
  }

  private sendLaptopRawKey(key: string): void {
    if (this.ready && !this.locked && !this.unlockAtComputer) {
      this.sendScreenInput('key', { 'key': key });
    }
  }

  private resetLaptopZoom(): void {
    Haptics.selection();
    this.zoom = 1;
    this.panX = 0;
    this.panY = 0;
    this.centerScaleIfReady(true);
  }

  private scaleIcon(): string {
    if (this.scaleMode === 'original') return '1:1';
    return this.scaleMode === 'fill' ? '⛶' : '⤢';
  }

  private scaleLabel(): string {
    if (this.scaleMode === 'fill') return this.resourceText($r('app.string.screen_scale_fill'), 'Fill');
    if (this.scaleMode === 'original') return this.resourceText($r('app.string.screen_scale_original'), '1:1');
    return this.resourceText($r('app.string.screen_scale_fit'), 'Fit');
  }

  private showGestureHint(mode: WorkspaceScreenPointerMode): void {
    this.gestureHint?.show(mode, this.settings);
  }

  private gestureResource(key: string): Resource {
    switch (key) {
      case 'screen_hint_mouse_title': return $r('app.string.screen_hint_mouse_title');
      case 'screen_hint_mouse_summary': return $r('app.string.screen_hint_mouse_summary');
      case 'screen_hint_touch_title': return $r('app.string.screen_hint_touch_title');
      case 'screen_hint_touch_summary': return $r('app.string.screen_hint_touch_summary');
      case 'screen_hint_move': return $r('app.string.screen_hint_move');
      case 'screen_hint_click': return $r('app.string.screen_hint_click');
      case 'screen_hint_right_click': return $r('app.string.screen_hint_right_click');
      case 'screen_hint_drag': return $r('app.string.screen_hint_drag');
      case 'screen_hint_drag_select': return $r('app.string.screen_hint_drag_select');
      case 'screen_hint_scroll': return $r('app.string.screen_hint_scroll');
      case 'screen_hint_zoom': return $r('app.string.screen_hint_zoom');
      case 'screen_hint_slide_one_finger': return $r('app.string.screen_hint_slide_one_finger');
      case 'screen_hint_tap': return $r('app.string.screen_hint_tap');
      case 'screen_hint_two_finger_tap': return $r('app.string.screen_hint_two_finger_tap');
      case 'screen_hint_hold_then_slide': return $r('app.string.screen_hint_hold_then_slide');
      case 'screen_hint_two_finger_or_right_edge': return $r('app.string.screen_hint_two_finger_or_right_edge');
      case 'screen_hint_pinch': return $r('app.string.screen_hint_pinch');
      case 'screen_hint_tap_then_slide': return $r('app.string.screen_hint_tap_then_slide');
      case 'screen_hint_hold_then_lift': return $r('app.string.screen_hint_hold_then_lift');
      case 'screen_hint_one_finger_or_two_zoomed': return $r('app.string.screen_hint_one_finger_or_two_zoomed');
      case 'screen_hint_pinch_then_pan': return $r('app.string.screen_hint_pinch_then_pan');
      default: return $r('app.string.screen_hint_click');
    }
  }

  private toggleRemoteDictation(): void {
    if (this.dictating) {
      this.finishRemoteDictation();
      return;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      this.dictationError = this.resourceText($r('app.string.screen_dictation_unavailable'), 'Speech recognition is unavailable on this device.');
      return;
    }
    this.dictationError = '';
    const epoch = ++this.dictationEpoch;
    const session = new SpeechRecognizeSession(
      (partial: string): void => {
        if (epoch === this.dictationEpoch) this.dictationText = partial;
      },
      (finalText: string): void => {
        if (epoch !== this.dictationEpoch) return;
        this.dictationText = finalText;
        this.dictating = false;
        this.dictation = undefined;
      },
      (message: string): void => {
        if (epoch !== this.dictationEpoch) return;
        this.dictationError = message;
        this.dictating = false;
        this.dictation = undefined;
      });
    this.dictation = session;
    this.dictating = true;
    SpeechRecognizeSession.ensureMicrophone(context).then((allowed: boolean) => {
      if (epoch !== this.dictationEpoch) return;
      if (!allowed) {
        this.dictation = undefined;
        this.dictating = false;
        this.dictationError = this.resourceText($r('app.string.screen_dictation_microphone_off'),
          'Microphone access is off. Allow it in Settings to dictate.');
        return;
      }
      session.start(this.zh ? 'zh-CN' : 'en-US', context).then((ok: boolean) => {
        if (epoch !== this.dictationEpoch || ok) return;
        this.dictation = undefined;
        this.dictating = false;
        this.dictationError = this.resourceText($r('app.string.screen_dictation_unavailable'),
          'Speech recognition is unavailable on this device.');
      });
    });
  }

  private stopRemoteDictation(): void {
    this.dictationEpoch++;
    this.dictation?.cancel();
    this.dictation = undefined;
    this.dictating = false;
  }

  /** Ends the live session and keeps its last settled transcript in the field. */
  private finishRemoteDictation(): void {
    const session = this.dictation;
    if (session === undefined) {
      this.dictating = false;
      return;
    }
    const epoch = this.dictationEpoch;
    session.finish().then((text: string) => {
      if (epoch !== this.dictationEpoch || this.dictation !== session) return;
      if (text.length > 0) this.dictationText = text;
      this.dictating = false;
      this.dictation = undefined;
    }).catch(() => {
      if (epoch !== this.dictationEpoch || this.dictation !== session) return;
      this.dictating = false;
      this.dictation = undefined;
    });
  }

  private cancelRemoteDictation(): void {
    this.stopRemoteDictation();
    this.dictationText = '';
    this.dictationError = '';
  }

  private async sendRemoteDictation(): Promise<void> {
    if (!this.ready || this.locked || this.unlockAtComputer) return;
    const session = this.dictation;
    const epoch = this.dictationEpoch;
    let text = this.dictationText.trim();
    if (session !== undefined) {
      const finalText = await session.finish();
      if (epoch !== this.dictationEpoch) return;
      if (finalText.trim().length > 0) text = finalText.trim();
    }
    if (text.length === 0) return;
    this.dictationEpoch++;
    this.dictation = undefined;
    this.dictating = false;
    this.sendScreenInput('text', { 'text': text });
    this.dictationText = '';
    this.dictationError = '';
  }

  private pointAt(x: number, y: number): WorkspacePoint | undefined {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return undefined;
    const rect = this.currentImageRect();
    if (x < rect.x || y < rect.y || x >= rect.x + rect.width || y >= rect.y + rect.height) return undefined;
    const point = WorkspaceScreenScale.frameFraction({ x, y }, rect);
    if (point === undefined) return undefined;
    const result = new WorkspacePoint();
    result.x = point.x;
    result.y = point.y;
    return result;
  }

  private zoomAt(anchor: WorkspaceScreenPoint, factor: number): void {
    if (!this.ready || factor <= 0) return;
    const room: WorkspaceScreenSize = this.screenRoomSize();
    const frame: WorkspaceScreenSize = this.screenSize(this.frameWidth, this.frameHeight);
    const display: WorkspaceScreenSize = this.screenSize(this.displayWidth, this.displayHeight);
    const current: WorkspaceScreenScaleState = this.scaleState();
    const state = WorkspaceScreenScale.zoomAt(this.scaleMode, room, frame, display, current, anchor, factor);
    this.zoom = state.zoom;
    this.panX = state.panX;
    this.panY = state.panY;
  }

  private panImage(dx: number, dy: number): void {
    const room: WorkspaceScreenSize = this.screenRoomSize();
    const current: WorkspaceScreenScaleState = this.scaleState();
    const state = WorkspaceScreenScale.panBy(room, this.currentImageRect(), current, dx, dy);
    this.panX = state.panX;
    this.panY = state.panY;
  }

  private setMouseMode(on: boolean): void {
    if (this.mouseMode === on) return;
    this.pointerUp();
    this.mouseMode = on;
    this.writePreference('screen.mouseMode', on);
    if (on) {
      this.cursorX = 0.5;
      this.cursorY = 0.5;
    } else {
      this.resetScrollStrip();
    }
    this.gestureHint?.show(on ? 'mouse' : 'touch', this.settings);
    this.connection?.send('mouse_mode', { 'on': on });
  }

  private resetScrollStrip(): void {
    this.scrollInfoAvailable = false;
    this.scrollTouching = false;
    this.scrollHeld = undefined;
    this.scrollFlashed = false;
    this.scrollDragMirrored = false;
    this.scrollTarget = undefined;
    this.scrollAccumulator.reset();
    this.stopScrollMomentum();
    if (this.scrollFlashTimer !== -1) clearTimeout(this.scrollFlashTimer);
    if (this.scrollReleaseTimer !== -1) clearTimeout(this.scrollReleaseTimer);
    if (this.scrollFlushTimer !== -1) clearTimeout(this.scrollFlushTimer);
    this.scrollFlashTimer = -1;
    this.scrollReleaseTimer = -1;
    this.scrollFlushTimer = -1;
  }

  private flashScrollStrip(): void {
    this.scrollFlashed = true;
    if (this.scrollFlashTimer !== -1) clearTimeout(this.scrollFlashTimer);
    this.scrollFlashTimer = setTimeout(() => {
      this.scrollFlashed = false;
      this.scrollFlashTimer = -1;
    }, 1200);
  }

  private scrollStripTouch(event: TouchEvent, height: number): void {
    if (event.type === TouchType.Down) {
      const finger = event.touches[0];
      if (finger === undefined) return;
      this.scrollTouching = true;
      Haptics.selection();
      if (this.scrollReleaseTimer !== -1) clearTimeout(this.scrollReleaseTimer);
      this.scrollReleaseTimer = -1;
      this.scrollDragMirrored = this.scrollInfoAvailable;
      this.scrollStripLastY = finger.y - 15;
      if (this.scrollDragMirrored) {
        const track = Math.max(height - 30, 0);
        const thumb = Math.min(Math.max(track * this.scrollVisible, 28), track);
        const travel = Math.max(track - thumb, 0);
        const value = this.scrollHeld === undefined ? this.scrollValue : this.scrollHeld;
        const thumbTop = travel * Math.max(0, Math.min(1, value));
        const y = finger.y - 15;
        this.scrollGrab = y >= thumbTop - 6 && y <= thumbTop + thumb
          ? Math.max(0, Math.min(thumb, y - thumbTop)) : thumb / 2;
        this.followScrollThumb(y, height);
      }
      return;
    }
    if (event.type === TouchType.Move && this.scrollTouching) {
      const finger = event.touches[0];
      if (finger === undefined) return;
      this.followScrollStrip(finger.y, height);
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const mirrored = this.scrollDragMirrored;
      this.scrollTouching = false;
      this.scrollDragMirrored = false;
      if (mirrored) this.flashScrollStrip();
      if (this.scrollHeld !== undefined) {
        if (this.scrollReleaseTimer !== -1) clearTimeout(this.scrollReleaseTimer);
        this.scrollReleaseTimer = setTimeout(() => {
          this.scrollHeld = undefined;
          this.scrollReleaseTimer = -1;
        }, 400);
      }
    }
  }

  private followScrollStrip(y: number, height: number): void {
    const trackY = y - 15;
    if (this.scrollDragMirrored) {
      this.followScrollThumb(trackY, height);
      return;
    }
    const dy = trackY - this.scrollStripLastY;
    if (dy !== 0) {
      const rect = this.currentImageRect();
      if (rect.height > 0) this.sendTrackpadScroll(0, dy * (this.displayHeight || this.frameHeight) / rect.height * 2.5);
    }
    this.scrollStripLastY = trackY;
  }

  private followScrollThumb(y: number, height: number): void {
    const track = Math.max(height - 30, 0);
    const thumb = Math.min(Math.max(track * this.scrollVisible, 28), track);
    const travel = Math.max(track - thumb, 0);
    const top = Math.max(0, Math.min(travel, y - this.scrollGrab));
    const target = travel <= 0 ? 0 : top / travel;
    if (target !== this.scrollHeld) {
      this.scrollHeld = target;
      this.sendScrollTo(target);
    }
  }

  private sendScrollTo(value: number): void {
    this.scrollTarget = Math.max(0, Math.min(1, value));
    if (this.scrollFlushTimer !== -1) return;
    const wait = this.scrollSentAt + 16 - Date.now();
    if (wait <= 0) {
      this.flushScrollTo();
      return;
    }
    this.scrollFlushTimer = setTimeout(() => {
      this.scrollFlushTimer = -1;
      this.flushScrollTo();
    }, wait);
  }

  private flushScrollTo(): void {
    if (this.scrollTarget === undefined || !this.ready || this.frameWidth <= 0 || this.frameHeight <= 0) return;
    const target = this.scrollTarget;
    this.scrollTarget = undefined;
    this.scrollSentAt = Date.now();
    this.sendScreenInput('scroll_to', {
      'x': this.cursorX, 'y': this.cursorY, 'value': Math.round(target * 100000) / 100000
    });
  }

  private sendTrackpadScroll(dx: number, dy: number): void {
    const delta = this.scrollAccumulator.add(dx, dy, this.naturalScroll);
    if (delta.x === 0 && delta.y === 0) return;
    this.sendScreenInput('scroll', { 'x': this.cursorX, 'y': this.cursorY, 'dx': delta.x, 'dy': delta.y });
  }

  private screenTap(event: GestureEvent, action: string): void {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    if (this.mouseMode) {
      this.sendMousePointer(action);
    } else {
      this.pointer(event, action);
    }
  }

  private twoFingerTap(): void {
    if (this.mouseMode && this.ready && !this.locked && !this.unlockAtComputer && !this.frozen) {
      this.sendMousePointer('right');
    }
  }

  private longPress(event: GestureEvent): void {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    if (this.mouseMode) {
      this.draggingPointer = true;
      this.sendMousePointer('down');
    } else {
      this.pointer(event, 'right');
    }
  }

  private screenTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down && event.touches.length >= 2) {
      this.beginTwoFinger(event.touches[0].x, event.touches[0].y,
        event.touches[1].x, event.touches[1].y);
      return;
    }
    if (event.type === TouchType.Move && this.twoFingerActive && event.touches.length >= 2) {
      this.updateTwoFinger(event.touches[0].x, event.touches[0].y,
        event.touches[1].x, event.touches[1].y);
      return;
    }
    if (this.mouseMode && event.type === TouchType.Down && event.touches.length === 1) {
      this.trackpadX = event.touches[0].x;
      this.trackpadY = event.touches[0].y;
      this.trackpadLastAt = Date.now();
      this.trackpadSpeed = 0;
    } else if (this.mouseMode && event.type === TouchType.Move && event.touches.length === 1) {
      this.moveTrackpad(event.touches[0].x, event.touches[0].y);
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.twoFingerActive) this.twoFingerEnd();
      this.pointerUp();
    }
  }

  private beginTwoFinger(x1: number, y1: number, x2: number, y2: number): void {
    this.stopScrollMomentum();
    const distance = Math.max(1, Math.hypot(x2 - x1, y2 - y1));
    const midpoint: WorkspaceScreenPoint = { x: (x1 + x2) / 2, y: (y1 + y2) / 2 };
    this.twoFinger.begin(distance, midpoint);
    this.twoFingerActive = true;
    this.twoFingerDistance = distance;
    this.twoFingerLastAt = Date.now();
    this.twoFingerVelocityX = 0;
    this.twoFingerVelocityY = 0;
  }

  private updateTwoFinger(x1: number, y1: number, x2: number, y2: number): void {
    if (!this.twoFingerActive || !this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    const distance = Math.max(1, Math.hypot(x2 - x1, y2 - y1));
    const midpoint: WorkspaceScreenPoint = { x: (x1 + x2) / 2, y: (y1 + y2) / 2 };
    const phase = this.twoFinger.update(distance, midpoint);
    if (phase === 'pinching') {
      this.zoomAt(midpoint, distance / this.twoFingerDistance);
      this.twoFingerDistance = distance;
      this.twoFingerLastAt = Date.now();
      this.twoFingerVelocityX = 0;
      this.twoFingerVelocityY = 0;
      return;
    }
    if (phase !== 'scrolling') return;
    const delta = this.twoFinger.takeDelta();
    if (delta.x === 0 && delta.y === 0) return;
    const now = Date.now();
    const elapsed = Math.max(1, now - this.twoFingerLastAt);
    this.twoFingerLastAt = now;
    this.twoFingerVelocityX = delta.x * 1000 / elapsed;
    this.twoFingerVelocityY = delta.y * 1000 / elapsed;
    if (!this.mouseMode) {
      const point = this.pointAt(midpoint.x, midpoint.y);
      if (point !== undefined) {
        this.cursorX = point.x;
        this.cursorY = point.y;
      }
    }
    this.sendStageScroll(delta.x, delta.y);
  }

  private twoFingerEnd(): void {
    if (!this.twoFingerActive) return;
    const scrolling = this.twoFinger.current() === 'scrolling';
    this.twoFinger.end();
    this.twoFingerActive = false;
    if (scrolling) this.startScrollMomentum(this.twoFingerVelocityX, this.twoFingerVelocityY, Date.now());
  }

  private startScrollMomentum(vx: number, vy: number, now: number): void {
    this.stopScrollMomentum();
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen ||
      !this.scrollMomentum.start(vx, vy, now)) return;
    this.scrollMomentumTimer = setInterval(() => {
      const delta = this.scrollMomentum.step(Date.now());
      if (delta === undefined) {
        this.stopScrollMomentum();
        return;
      }
      this.sendStageScroll(delta.x, delta.y);
    }, 16);
  }

  private stopScrollMomentum(): void {
    this.scrollMomentum.stop();
    if (this.scrollMomentumTimer !== -1) clearInterval(this.scrollMomentumTimer);
    this.scrollMomentumTimer = -1;
  }

  private sendStageScroll(dx: number, dy: number): void {
    this.sendStageScrollAt(dx, dy, this.cursorX, this.cursorY);
  }

  private sendStageScrollAt(dx: number, dy: number, x: number, y: number): void {
    const rect = this.currentImageRect();
    if (rect.width <= 0 || rect.height <= 0) return;
    const scroll = this.scrollAccumulator.add(
      dx * (this.displayWidth || this.frameWidth) / rect.width,
      dy * (this.displayHeight || this.frameHeight) / rect.height,
      !this.mouseMode || this.naturalScroll);
    if (scroll.x !== 0 || scroll.y !== 0) {
      this.sendScreenInput('scroll', { 'x': x, 'y': y, 'dx': scroll.x, 'dy': scroll.y });
    }
  }

  private sendMousePointer(action: string): void {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    const command: Record<string, Object> = {};
    command['action'] = action;
    command['x'] = this.cursorX;
    command['y'] = this.cursorY;
    this.sendScreenInput('pointer', command, action === 'move');
  }

  private pointerUp(): void {
    if (this.draggingPointer) {
      this.draggingPointer = false;
      this.sendMousePointer('up');
    }
  }

  private panStart(event: GestureEvent): void {
    this.panLastX = event.offsetX;
    this.panLastY = event.offsetY;
    if (!this.mouseMode) {
      this.panPoint = this.point(event);
    }
  }

  private panUpdate(event: GestureEvent): void {
    if (this.mouseMode || this.zoom <= 1.03) return;
    this.panImage(event.offsetX - this.panLastX, event.offsetY - this.panLastY);
    this.panLastX = event.offsetX;
    this.panLastY = event.offsetY;
    this.panPoint = undefined;
  }

  private panEnd(event: GestureEvent): void {
    if (this.mouseMode) {
      this.pointerUp();
    } else if (this.zoom > 1.03) {
      this.panPoint = undefined;
    } else {
      this.scroll(event);
    }
  }

  private moveTrackpad(x: number, y: number): void {
    const dx = x - this.trackpadX;
    const dy = y - this.trackpadY;
    this.trackpadX = x;
    this.trackpadY = y;
    this.moveTrackpadDelta(dx, dy);
  }

  private moveTrackpadDelta(dx: number, dy: number): void {
    if (!this.ready || this.locked || this.unlockAtComputer || this.frozen) return;
    if (dx === 0 && dy === 0) return;
    const now = Date.now();
    const elapsed = Math.max(1, now - this.trackpadLastAt);
    this.trackpadLastAt = now;
    const speed = Math.hypot(dx, dy) * 1000 / elapsed;
    this.trackpadSpeed = this.trackpadSpeed * 0.5 + speed * 0.5;
    const linear = Math.max(0, Math.min(1, (this.trackpadSpeed - 300) / (1400 - 300)));
    const eased = linear * linear * (3 - 2 * linear);
    const gain = 1 + (2.5 - 1) * eased;
    const rect = this.currentImageRect();
    if (rect.width <= 0 || rect.height <= 0) return;
    this.cursorX = Math.max(0, Math.min(1, this.cursorX + dx * gain / rect.width));
    this.cursorY = Math.max(0, Math.min(1, this.cursorY + dy * gain / rect.height));
    this.sendMousePointer('move');
  }

  private setGameMode(mode: string): void {
    if (mode !== this.gameMode) {
      this.releaseGameKeys();
    }
    this.gameMode = mode;
    this.writePreference('screen.gameMode', mode);
  }

  private screenKeyEvent(event: KeyEvent): boolean {
    if (event.keySource === KeySource.Keyboard && WorkspaceScreenKeys.isPhysicalKeyboard(event.deviceId)) {
      return this.hardwareScreenKey(event);
    }
    if (this.gameMode !== 'controller' || !this.ready || this.locked || this.unlockAtComputer
      || !WorkspaceScreenGamepad.isJoystickSource(Number(event.keySource))) return false;
    const key = WorkspaceScreenGamepad.keyForCode(event.keyCode);
    if (key === undefined) return false;
    const source = WorkspaceScreenGamepad.source(Number(event.deviceId), event.keyCode);
    if (event.type === KeyType.Down) {
      this.setGameKeys(source, [key]);
      return true;
    }
    if (event.type === KeyType.Up) {
      this.setGameKeys(source, []);
      return true;
    }
    return false;
  }

  private hardwareScreenKey(event: KeyEvent): boolean {
    if (!this.ready || this.locked || this.unlockAtComputer) return false;
    const code = event.keyCode;
    const id = String(code);
    const modifier = WorkspaceScreenKeys.modifier(code);
    if (event.type === KeyType.Up) {
      if (modifier !== undefined) {
        this.screenHardwareModifiers.delete(modifier);
        return true;
      }
      if (this.screenHardwareKeys.has(id)) {
        this.screenHardwareKeys.delete(id);
        return true;
      }
      return false;
    }
    if (event.type !== KeyType.Down) return false;
    if (modifier !== undefined) {
      this.screenHardwareModifiers.set(modifier, true);
      return true;
    }

    const key = WorkspaceScreenKeys.keyName(code);
    if (key === undefined) return false;
    const held = this.screenHardwareKeys.get(id);
    if (held !== undefined) {
      if (held.length > 0) this.sendScreenInput('key', { 'key': held });
      return true;
    }

    const modifiers: string[] = [];
    if (this.screenHardwareModifiers.get('meta') === true) modifiers.push(this.modifiersForPlatform()[0]);
    if (this.modifierDown(event, 'ctrl') || this.screenHardwareModifiers.get('ctrl') === true) {
      modifiers.push('ctrl');
    }
    if (this.modifierDown(event, 'alt') || this.screenHardwareModifiers.get('opt') === true) {
      modifiers.push('opt');
    }
    const shifted = this.modifierDown(event, 'shift') || this.screenHardwareModifiers.get('shift') === true ||
      this.uppercaseKey(event, key);
    if (shifted) modifiers.push('shift');
    let combo = modifiers.length > 0 ? `${modifiers.join('+')}+${key}` : key;
    combo = WorkspaceScreenKeys.substitute(combo);

    if (combo === 'cmd+v' || combo === 'ctrl+v') {
      this.screenHardwareKeys.set(id, '');
      this.forwardHardwarePaste(combo, id);
      return true;
    }

    const remoteCombo = this.joinKey(combo);
    this.consumeModifiers();
    this.screenHardwareKeys.set(id, remoteCombo);
    this.sendScreenInput('key', { 'key': remoteCombo });
    return true;
  }

  private modifierDown(event: KeyEvent, modifier: string): boolean {
    try {
      return event.getModifierKeyState?.([modifier]) === true;
    } catch (_) {
      return false;
    }
  }

  private uppercaseKey(event: KeyEvent, key: string): boolean {
    if (key.length !== 1 || event.keyText.length !== 1) return false;
    return event.keyText === event.keyText.toUpperCase() && event.keyText !== event.keyText.toLowerCase();
  }

  private async forwardHardwarePaste(combo: string, id: string): Promise<void> {
    if (await this.pastePhoneClipboard()) return;
    const remoteCombo = this.joinKey(combo);
    this.consumeModifiers();
    if (this.screenHardwareKeys.has(id)) this.screenHardwareKeys.set(id, remoteCombo);
    this.sendScreenInput('key', { 'key': remoteCombo });
  }

  private clearScreenHardwareKeys(): void {
    this.screenHardwareModifiers.clear();
    this.screenHardwareKeys.clear();
  }

  private screenFocusAxisEvent(event: FocusAxisEvent): void {
    if (this.gameMode !== 'controller' || !this.ready || this.locked || this.unlockAtComputer || this.frozen) {
      this.resetControllerAxes();
      return;
    }
    const x = event.axisMap.get(AxisModel.ABS_X);
    const y = event.axisMap.get(AxisModel.ABS_Y);
    const hatX = event.axisMap.get(AxisModel.ABS_HAT0X);
    const hatY = event.axisMap.get(AxisModel.ABS_HAT0Y);
    if (x !== undefined) this.controllerAxisX = x;
    if (y !== undefined) this.controllerAxisY = y;
    if (hatX !== undefined) this.controllerHatX = hatX;
    if (hatY !== undefined) this.controllerHatY = hatY;
    this.setGameKeys('controller.axes', WorkspaceScreenGamepad.directionKeys(
      this.controllerAxisX, this.controllerAxisY, this.controllerHatX, this.controllerHatY));
    event.stopPropagation();
  }

  private resetControllerAxes(): void {
    this.controllerAxisX = 0;
    this.controllerAxisY = 0;
    this.controllerHatX = 0;
    this.controllerHatY = 0;
    this.setGameKeys('controller.axes', []);
  }


  private toggleGameArrows(): void {
    this.releaseGameKeys();
    this.gameWasd = !this.gameWasd;
    this.writePreference('screen.gameArrows', this.gameWasd ? 'wasd' : 'arrows');
  }

  private setGameKeys(source: string, keys: string[]): void {
    const before: string[] = [];
    for (const sourceKey of Object.keys(this.gameSources)) {
      const held = this.gameSources[sourceKey];
      for (const key of held) {
        if (!before.includes(key)) before.push(key);
      }
    }
    const next: Record<string, string[]> = {};
    for (const sourceKey of Object.keys(this.gameSources)) {
      if (sourceKey !== source) next[sourceKey] = this.gameSources[sourceKey];
    }
    if (keys.length > 0) next[source] = keys;
    const after: string[] = [];
    for (const sourceKey of Object.keys(next)) {
      const held = next[sourceKey];
      for (const key of held) {
        if (!after.includes(key)) after.push(key);
      }
    }
    for (const key of after) {
      if (!before.includes(key)) this.sendKeyPhase(key, true);
    }
    for (const key of before) {
      if (!after.includes(key)) this.sendKeyPhase(key, false);
    }
    this.gameSources = next;
  }

  private sendKeyPhase(key: string, down: boolean): void {
    if (this.ready && !this.locked && !this.unlockAtComputer) {
      this.sendScreenInput('key', { 'key': key, 'phase': down ? 'down' : 'up' });
    }
  }

  private releaseGameKeys(): void {
    const keys: string[] = [];
    for (const sourceKey of Object.keys(this.gameSources)) {
      const held = this.gameSources[sourceKey];
      for (const key of held) {
        if (!keys.includes(key)) keys.push(key);
      }
    }
    for (const key of keys) this.sendKeyPhase(key, false);
    this.gameSources = {};
    this.controllerAxisX = 0;
    this.controllerAxisY = 0;
    this.controllerHatX = 0;
    this.controllerHatY = 0;
  }

  @Builder
  private gameDirectionPad() {
    Column({ space: Tokens.spaceXs }) {
      Button(this.gameWasd ? $r('app.string.screen_wasd') : $r('app.string.screen_arrow_keys'))
        .height(26).fontSize(Tokens.textCaption).backgroundColor(this.pill())
        .onClick(() => { this.toggleGameArrows(); })
      Stack() {
        Text('↑').fontSize(Tokens.textCaption).position({ x: 66, y: 16 })
        Text('→').fontSize(Tokens.textCaption).position({ x: 116, y: 66 })
        Text('↓').fontSize(Tokens.textCaption).position({ x: 66, y: 116 })
        Text('←').fontSize(Tokens.textCaption).position({ x: 16, y: 66 })
        Circle().width(44).height(44).fill('#66ffffff').position({ x: 66, y: 66 })
      }.width(132).height(132).borderRadius(66).backgroundColor(this.pill())
        .gesture(PanGesture({ fingers: 1, distance: 0 })
          .onActionStart((event: GestureEvent) => { this.setDirectionKeys(event); })
          .onActionUpdate((event: GestureEvent) => { this.setDirectionKeys(event); })
          .onActionEnd(() => { this.setGameKeys('dpad', []); })
          .onActionCancel(() => { this.setGameKeys('dpad', []); }))
    }.alignItems(HorizontalAlign.Start)
  }

  private setDirectionKeys(event: GestureEvent): void {
    const finger = event.fingerList[0];
    if (finger === undefined) return;
    const x = finger.localX - 66;
    const y = finger.localY - 66;
    if (Math.hypot(x, y) <= 10) {
      this.setGameKeys('dpad', []);
      return;
    }
    const angle = Math.atan2(-y, x) * 180 / Math.PI;
    const keys: string[] = [];
    if (angle > 22.5 && angle < 157.5) keys.push(this.gameWasd ? 'w' : 'up');
    if (angle < -22.5 && angle > -157.5) keys.push(this.gameWasd ? 's' : 'down');
    if (Math.abs(angle) < 67.5) keys.push(this.gameWasd ? 'd' : 'right');
    if (Math.abs(angle) > 112.5) keys.push(this.gameWasd ? 'a' : 'left');
    this.setGameKeys('dpad', keys);
  }

  @Builder
  private gameButton(label: string, key: string, wide: boolean = false) {
    Text(label).width(wide ? 132 : 60).height(60)
      .fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.ink())
      .textAlign(TextAlign.Center).borderRadius(30).backgroundColor(this.pill())
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) this.setGameKeys('button.' + key, [key]);
        else if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.setGameKeys('button.' + key, []);
      })
  }

  private pointer(event: GestureEvent, action: string): void {
    const point = this.point(event);
    if (point !== undefined) {
      const command: Record<string, Object> = {};
      command['action'] = action;
      command['x'] = point.x;
      command['y'] = point.y;
      this.sendScreenInput('pointer', command);
    }
  }

  private scroll(event: GestureEvent): void {
    const point = this.panPoint;
    this.panPoint = undefined;
    const rect = this.currentImageRect();
    if (point !== undefined && this.ready && !this.locked && !this.unlockAtComputer && !this.frozen
      && rect.width > 0 && rect.height > 0) {
      this.sendStageScrollAt(event.offsetX, event.offsetY, point.x, point.y);
    }
  }

  private sendKey(key: string): void {
    if (this.ready && !this.locked && !this.unlockAtComputer) {
      const command: Record<string, Object> = {};
      command['key'] = this.joinKey(key);
      this.consumeModifiers();
      this.sendScreenInput('key', command);
    }
  }

  private typedKey(character: string): string | undefined {
    if (character === ' ') return 'space';
    if (character === '\n' || character === '\r') return 'Enter';
    if (character === '\t') return 'Tab';
    const plain = "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`";
    if (plain.includes(character)) return character;
    const shifted: Record<string, string> = {
      '!': '1', '@': '2', '#': '3', '$': '4', '%': '5', '^': '6', '&': '7', '*': '8',
      '(': '9', ')': '0', '_': '-', '+': '=', '{': '[', '}': ']', '|': '\\', ':': ';',
      '"': "'", '~': '`', '<': ',', '>': '.', '?': '/'
    };
    if (character.length === 1 && character >= 'A' && character <= 'Z') {
      const next: Record<string, string> = {};
      for (const key of Object.keys(this.modifiers)) next[key] = this.modifiers[key];
      next['shift'] = 'once';
      this.modifiers = next;
      return character.toLowerCase();
    }
    const base = shifted[character];
    if (base !== undefined) {
      const next: Record<string, string> = {};
      for (const key of Object.keys(this.modifiers)) next[key] = this.modifiers[key];
      next['shift'] = this.modifiers['shift'] ?? 'once';
      this.modifiers = next;
      return base;
    }
    return undefined;
  }

  private typeInsertedText(value: string): void {
    if (value.length === 0 || !this.ready || this.locked || this.unlockAtComputer) return;
    this.typed = value;
    this.sendTyped();
    setTimeout(() => {
      if (this.typed === value || this.typed.endsWith(value)) this.typed = '';
    }, 0);
  }

  private submitTypingInput(): void {
    if (!this.ready || this.locked || this.unlockAtComputer) return;
    if (this.typed.length > 0) this.sendTyped();
    this.sendKey('Enter');
  }

  private sendTyped(): void {
    if (!this.ready || this.locked || this.unlockAtComputer) {
      return;
    }
    if (this.typed.length === 0) {
      this.sendKey('Enter');
    } else if (Object.keys(this.modifiers).length > 0) {
      for (const character of Array.from(this.typed)) {
        const base = this.typedKey(character);
        if (base === undefined) {
          this.sendScreenInput('text', { 'text': character });
        } else {
          this.sendScreenInput('key', { 'key': this.joinKey(base) });
        }
      }
      this.consumeModifiers();
      this.typed = '';
    } else {
      const command: Record<string, Object> = {};
      command['text'] = this.typed;
      this.sendScreenInput('text', command);
      this.typed = '';
    }
  }

  private async pastePhoneClipboard(): Promise<boolean> {
    if (!this.ready || this.connection === undefined) return false;
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return false;
    try {
      const access = abilityAccessCtrl.createAtManager();
      const permission = await access.requestPermissionsFromUser(context,
        ['ohos.permission.READ_PASTEBOARD'] as Array<Permissions>);
      if (permission.authResults.length > 0 && permission.authResults[0] !== 0) return false;
      const contents = await pasteboard.getSystemPasteboard().getData();
      const text = contents.getPrimaryText();
      const sent = text !== undefined && this.sendClipboardToComputer(text);
      this.refreshClipboardAvailability();
      return sent;
    } catch (_) {
      return false;
    }
  }

  private sendClipboardToComputer(text: string): boolean {
    if (text.length === 0 || !this.ready || this.connection === undefined) return false;
    return this.connection.send('clipboard', { 'text': text, 'paste': true });
  }

  private showClipboardNotice(): void {
    this.clipboardNotice = true;
    if (this.clipboardNoticeTimer !== -1) clearTimeout(this.clipboardNoticeTimer);
    this.clipboardNoticeTimer = setTimeout(() => {
      this.clipboardNoticeTimer = -1;
      this.clipboardNotice = false;
    }, 2400);
  }

  private unlock(): void {
    if (this.encrypted && this.locked && !this.unlockAtComputer && !this.unlocking && this.password.length > 0) {
      const password = this.password;
      this.rememberPending = this.rememberPassword ? password : undefined;
      this.autoUnlockAttempt = false;
      if (!this.rememberPassword) this.forgetPassword();
      this.password = '';
      this.sendUnlock(password);
    }
  }

  private sendUnlock(password: string): void {
    if (!this.connected || password.length === 0) {
      this.rememberPending = undefined;
      this.autoUnlockAttempt = false;
      this.unlockError = this.label('Not connected to the computer.', '未连接到电脑。');
      return;
    }
    this.unlocking = true;
    this.unlockError = '';
    this.lastUnlockAt = Date.now();
    this.sendScreenInput('unlock', { 'password': password });
  }

  private tryRememberedPassword(): void {
    if (!this.encrypted || !this.locked || this.unlockAtComputer || this.autoUnlockTried || this.pairingId.length === 0) {
      return;
    }
    this.autoUnlockTried = true;
    this.rememberPending = undefined;
    SecretStore.screenUnlockPassword(this.pairingId).then((password: string | undefined) => {
      if (password === undefined || !this.locked || this.unlockAtComputer || !this.encrypted) return;
      this.autoUnlockAttempt = true;
      this.sendUnlock(password);
    }).catch(() => {});
  }

  private unlockFailureKey(): string {
    return this.pairingId.length > 0 ? `screen.unlockFailures.${this.pairingId}` : '';
  }

  private resetUnlockFailures(): void {
    const key = this.unlockFailureKey();
    if (key.length > 0) this.writePreference(key, 0);
  }

  private forgetPassword(): void {
    if (this.pairingId.length > 0) {
      SecretStore.removeScreenUnlockPassword(this.pairingId);
    }
    this.resetUnlockFailures();
  }

  private recordAutoUnlockFailure(): void {
    const key = this.unlockFailureKey();
    if (key.length === 0) return;
    const previous = Number(this.readPreference(key, 0));
    const failures = (Number.isFinite(previous) ? Math.max(0, Math.trunc(previous)) : 0) + 1;
    if (failures >= 3) {
      this.forgetPassword();
    } else {
      this.writePreference(key, failures);
    }
  }

  private finishUnlock(message: Record<string, Object>): void {
    this.unlocking = false;
    const outcome = Wire.str(message, 'outcome') ?? (Wire.bool(message, 'ok') === true ? 'unlocked' : 'error');
    const pending = this.rememberPending;
    const wasAutomatic = this.autoUnlockAttempt;
    this.rememberPending = undefined;
    this.autoUnlockAttempt = false;
    if (outcome === 'unlocked' || outcome === 'not_locked') {
      if (pending !== undefined && this.pairingId.length > 0) {
        SecretStore.putScreenUnlockPassword(this.pairingId, pending);
      }
      this.resetUnlockFailures();
      this.unlockError = '';
    } else if (outcome === 'still_locked') {
      if (wasAutomatic) this.recordAutoUnlockFailure();
      this.password = '';
      this.unlockError = this.label("That password didn't unlock the computer.", '密码无法解锁电脑。');
    } else {
      this.password = '';
      this.unlockError = Wire.str(message, 'error') ?? this.label("Couldn't unlock the computer.", '无法解锁电脑。');
    }
  }

  private pointFromFraction(x: number, y: number): WorkspaceScreenPoint {
    const point: WorkspaceScreenPoint = { x: x, y: y };
    return point;
  }

  private remotePointerRect(): WorkspaceScreenRect | undefined {
    const display: WorkspaceScreenSize = this.screenSize(this.displayWidth, this.displayHeight);
    return this.remotePointer.cursorRect(this.cursorFraction(), this.currentImageRect(),
      this.baseImageSize(), display, this.zoom);
  }

  private cursorFraction(): WorkspaceScreenPoint {
    return this.pointFromFraction(this.cursorX, this.cursorY);
  }

  private cursorSpotPointValue(): WorkspacePoint {
    const point = WorkspaceScreenScale.cursorSpot(this.cursorFraction(), this.currentImageRect());
    const result = new WorkspacePoint();
    result.x = point.x;
    result.y = point.y;
    return result;
  }

  private cursorSpotPoint(): WorkspacePoint {
    return this.cursorSpotPointValue();
  }

  private scrollStripHeight(): number {
    const rect = this.currentImageRect();
    const top = Math.max(0, rect.y);
    return Math.max(0, Math.min(this.viewportHeight, rect.y + rect.height) - top);
  }

  private scrollStripTop(): number {
    return Math.max(0, this.currentImageRect().y);
  }

  private screenSize(width: number, height: number): WorkspaceScreenSize {
    const size: WorkspaceScreenSize = { width: width, height: height };
    return size;
  }

  private scaleState(): WorkspaceScreenScaleState {
    const state: WorkspaceScreenScaleState = { zoom: this.zoom, panX: this.panX, panY: this.panY };
    return state;
  }

  private label(en: string, zh: string): string {
    return this.zh ? zh : en;
  }

  private resourceText(resource: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, resource, fallback);
  }

  private ink(): ResourceColor {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private pill(): ResourceColor {
    return this.dark ? Palette.pillDark : Palette.pill;
  }
}
