import { Haptics } from '../../platform/Haptics';
import { resourceText } from '../../design/SafeText';
import { Tokens } from '../../design/Tokens';
import { WorkspaceScreenDockApp, WorkspaceScreenDockRules } from './WorkspaceScreenDock';
import { SettingsStore } from '../settings/SettingsStore';

/** One key in the laptop deck, with the same helper spelling as iOS/Android. */
class WorkspaceLaptopKey {
  id: string = '';
  label: string = '';
  kind: string = 'send';
  value: string = '';
  width: number = 1;
  shifted: string = '';
  symbol: string = '';
  fnKey: string = '';
  fnLabel: string = '';
  fnSymbol: string = '';
  repeats: boolean = false;
  word: boolean = false;
  top: boolean = false;

  constructor(id: string, label: string, kind: string, value: string, width: number = 1,
    shifted: string = '', symbol: string = '', fnKey: string = '', fnLabel: string = '',
    fnSymbol: string = '', repeats: boolean = false, word: boolean = false, top: boolean = false) {
    this.id = id; this.label = label; this.kind = kind; this.value = value; this.width = width;
    this.shifted = shifted; this.symbol = symbol; this.fnKey = fnKey; this.fnLabel = fnLabel;
    this.fnSymbol = fnSymbol; this.repeats = repeats; this.word = word; this.top = top;
  }

  name(fn: boolean): string {
    if (this.kind === 'raw') return this.value;
    if (this.kind !== 'send') return '';
    return fn && this.fnKey.length > 0 ? this.fnKey : this.value;
  }

  caption(fn: boolean, shift: boolean): string {
    if (fn && this.fnLabel.length > 0) return this.fnLabel;
    if (shift && this.shifted.length > 0) return this.shifted;
    return this.label;
  }

  glyph(fn: boolean): string {
    if (fn && this.fnKey.length > 0) return this.fnSymbol.length > 0 ? this.fnSymbol : this.symbol;
    return this.symbol;
  }
}

function laptopChar(value: string, shifted: string = '', fn: number = 0): WorkspaceLaptopKey {
  const index = fn > 0 ? String(fn) : '';
  return new WorkspaceLaptopKey(value, value.toUpperCase(), 'send', value, 1, shifted, '',
    index.length > 0 ? `f${index}` : '', index.length > 0 ? `F${index}` : '');
}

function laptopLetters(value: string): WorkspaceLaptopKey[] {
  const result: WorkspaceLaptopKey[] = [];
  for (let index = 0; index < value.length; index++) result.push(laptopChar(value[index]));
  return result;
}

function laptopModifier(id: string, name: string, width: number = 1): WorkspaceLaptopKey {
  const glyph: string = name === 'cmd' ? '⌘' : name === 'ctrl' ? '⌃' : name === 'opt' ? '⌥'
    : name === 'super' ? 'Super' : '⇧';
  return new WorkspaceLaptopKey(id, glyph, 'modifier', name, width, '', '', '', '', '', false, name === 'super');
}

/** Data ported from ScreenLaptopKeys in both mobile clients. */
class WorkspaceLaptopKeys {
  static readonly rowUnits: number = 14.5;
  static readonly arrowsWidth: number = 3;
  static readonly numbers: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeNumbers();
  static readonly top: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeTop();
  static readonly home: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeHome(false);
  static readonly homeCaps: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeHome(true);
  static readonly bottom: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeBottom();
  static readonly space: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeSpace(false);
  static readonly spaceLinux: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeSpace(true);
  static readonly functionMac: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeFunctionMac();
  static readonly functionPlain: WorkspaceLaptopKey[] = WorkspaceLaptopKeys.makeFunctionPlain();

  private static makeNumbers(): WorkspaceLaptopKey[] {
    const row: WorkspaceLaptopKey[] = [laptopChar('`', '~')];
    const digits: string = '1234567890';
    const shifted: string = '!@#$%^&*()';
    for (let index = 0; index < digits.length; index++) row.push(laptopChar(digits[index], shifted[index], index + 1));
    row.push(laptopChar('-', '_', 11));
    row.push(laptopChar('=', '+', 12));
    row.push(new WorkspaceLaptopKey('backspace', 'delete', 'send', 'Backspace', 1.5,
      '', '⌫', 'forwarddelete', '', '⌦', true));
    return row;
  }

  private static makeTop(): WorkspaceLaptopKey[] {
    return [new WorkspaceLaptopKey('tab', 'tab', 'send', 'Tab', 1.5, '', '', '', '', '', false, true)]
      .concat(laptopLetters('qwertyuiop'), [laptopChar('[', '{'), laptopChar(']', '}'), laptopChar('\\', '|')]);
  }

  private static makeHome(caps: boolean): WorkspaceLaptopKey[] {
    const row: WorkspaceLaptopKey[] = [new WorkspaceLaptopKey(caps ? 'caps' : 'esc', caps ? 'caps' : 'esc',
      'send', caps ? 'capslock' : 'Escape', 1.75, '', '', '', '', '', false, true)];
    return row.concat(laptopLetters('asdfghjkl'), [laptopChar(';', ':'), laptopChar("'", '"'),
      new WorkspaceLaptopKey('return', 'return', 'send', 'Enter', 1.75, '', '↵')]);
  }

  private static makeBottom(): WorkspaceLaptopKey[] {
    return [laptopModifier('shift', 'shift', 2.25)].concat(laptopLetters('zxcvbnm'),
      [laptopChar(',', '<'), laptopChar('.', '>'), laptopChar('/', '?'), laptopModifier('shift.r', 'shift', 2.25)]);
  }

  private static makeSpace(linux: boolean): WorkspaceLaptopKey[] {
    if (linux) return [new WorkspaceLaptopKey('fn', 'fn', 'fn', '', 1, '', '', '', '', '', false, true),
      laptopModifier('ctrl', 'ctrl'), laptopModifier('super', 'super', 1.25), laptopModifier('opt', 'opt'),
      new WorkspaceLaptopKey('space', '', 'send', 'space', 5, '', '', '', '', '', true),
      laptopModifier('opt.r', 'opt'), laptopModifier('super.r', 'super', 1.25)];
    return [new WorkspaceLaptopKey('fn', 'fn', 'fn', '', 1, '', '', '', '', '', false, true),
      laptopModifier('ctrl', 'ctrl'), laptopModifier('opt', 'opt'), laptopModifier('cmd', 'cmd', 1.25),
      new WorkspaceLaptopKey('space', '', 'send', 'space', 5, '', '', '', '', '', true),
      laptopModifier('cmd.r', 'cmd', 1.25), laptopModifier('opt.r', 'opt')];
  }

  private static system(id: string, symbol: string, send: string, label: string, repeats: boolean = false): WorkspaceLaptopKey {
    return new WorkspaceLaptopKey(id, label, 'raw', send, 1.3, '', symbol, '', '', '', repeats, false, true);
  }

  private static makeFunctionMac(): WorkspaceLaptopKey[] {
    return [new WorkspaceLaptopKey('esc', 'esc', 'send', 'Escape', 1.5, '', '', '', '', '', false, true, true),
      WorkspaceLaptopKeys.system('mission', '▦', 'missioncontrol', 'Mission Control'),
      WorkspaceLaptopKeys.system('apps', '▥', 'launchpad', 'Apps'),
      WorkspaceLaptopKeys.system('spotlight', '⌕', 'cmd+space', 'Spotlight'),
      WorkspaceLaptopKeys.system('screenshot', '▣', 'cmd+shift+5', 'Screenshot'),
      WorkspaceLaptopKeys.system('previous', '◀|', 'previous', 'Previous Track'),
      WorkspaceLaptopKeys.system('play', '▶Ⅱ', 'play', 'Play/Pause'),
      WorkspaceLaptopKeys.system('next', '|▶', 'next', 'Next Track'),
      WorkspaceLaptopKeys.system('mute', '◖', 'mute', 'Mute'),
      WorkspaceLaptopKeys.system('volumeDown', '−', 'sounddown', 'Volume Down', true),
      WorkspaceLaptopKeys.system('volumeUp', '+', 'soundup', 'Volume Up', true)];
  }

  private static makeFunctionPlain(): WorkspaceLaptopKey[] {
    const row: WorkspaceLaptopKey[] = [new WorkspaceLaptopKey('esc', 'esc', 'send', 'Escape', 1.5,
      '', '', '', '', '', false, true, true)];
    for (let index = 1; index <= 12; index++) row.push(new WorkspaceLaptopKey(`f${index}`, `F${index}`,
      'send', `f${index}`, 13 / 12, '', '', '', '', '', false, true, true));
    return row;
  }

  static arrow(id: string, glyph: string, fnKey: string, fnLabel: string): WorkspaceLaptopKey {
    return new WorkspaceLaptopKey(id, id, 'send', id, 1, '', glyph, fnKey, fnLabel, '', true);
  }

  static rows(functionRow: boolean, mac: boolean, linux: boolean): WorkspaceLaptopKey[][] {
    const last: WorkspaceLaptopKey[] = linux ? WorkspaceLaptopKeys.spaceLinux : WorkspaceLaptopKeys.space;
    if (functionRow) return [mac ? WorkspaceLaptopKeys.functionMac : WorkspaceLaptopKeys.functionPlain,
      WorkspaceLaptopKeys.numbers, WorkspaceLaptopKeys.top, WorkspaceLaptopKeys.homeCaps,
      WorkspaceLaptopKeys.bottom, last];
    return [WorkspaceLaptopKeys.numbers, WorkspaceLaptopKeys.top, WorkspaceLaptopKeys.home,
      WorkspaceLaptopKeys.bottom, last];
  }

  static units(row: WorkspaceLaptopKey[], includeArrows: boolean): number {
    let units: number = includeArrows ? WorkspaceLaptopKeys.arrowsWidth : 0;
    for (const key of row) units += key.width;
    return units;
  }
}

/** Exact row and key sizing rules from the iOS/Android laptop layout. */
class WorkspaceLaptopMetrics {
  keyHeight: number = 0;
  functionHeight: number = 0;
  spacing: number = 0;
  unit: number = 0;
  keyboardWidth: number = 0;
  top: number = 6;
  strip: number = 0;
  dock: number = 0;
  gap: number = 8;
  areaHeight: number = 0;
  functionRow: boolean = false;

  static of(width: number, height: number): WorkspaceLaptopMetrics {
    const result = new WorkspaceLaptopMetrics();
    const narrow: boolean = width < 500;
    result.spacing = narrow ? 5 : 6;
    const side: number = narrow ? 4 : 10;
    result.keyboardWidth = Math.max(0, Math.min(width - 2 * side, WorkspaceLaptopKeys.rowUnits * 72));
    result.unit = (result.keyboardWidth + result.spacing) / WorkspaceLaptopKeys.rowUnits;
    const roomy: boolean = height >= 300;
    result.strip = roomy ? Math.max(28, Math.min(34, Math.floor(height * 0.075 + 0.5))) : 0;
    result.dock = roomy ? Math.max(40, Math.min(52, Math.floor(height * 0.115 + 0.5))) : 0;
    const bottom: number = roomy ? 6 : 0;
    result.areaHeight = Math.max(0, height - result.top - (result.strip > 0 ? result.strip + result.gap : 0)
      - (result.dock > 0 ? result.gap + result.dock : 0) - bottom);
    const withFunction: number = (result.areaHeight - 5 * result.spacing) / (5 + 0.72);
    result.functionRow = roomy && withFunction >= 28;
    result.keyHeight = result.functionRow ? Math.min(withFunction, 54)
      : Math.max(16, Math.min(54, (result.areaHeight - 4 * result.spacing) / 5));
    result.functionHeight = result.functionRow ? Math.floor(result.keyHeight * 0.72) : 0;
    return result;
  }

  width(units: number): number { return units * this.unit - this.spacing; }

  static captionSize(caption: string, word: boolean, width: number, height: number): number {
    if (!word && caption.length <= 1) return Math.min(height * 0.44, 20);
    return Math.min(height * 0.3, 14, (width - 4) / (caption.length * 0.56));
  }
}

export interface WorkspaceLaptopTrackpadAction {
  kind: string;
  dx: number;
  dy: number;
  factor: number;
}

/** Harmony port of ScreenLaptopDeck and ScreenLaptopKeyboard. */
@Component
export struct WorkspaceScreenLaptopDeck {
  @Prop viewportWidth: number = 0;
  @Prop viewportHeight: number = 0;
  @Prop dark: boolean = false;
  @Prop zh: boolean = false;
  @Prop mode: string = 'keys';
  @Prop look: string = '';
  @Prop mediaKeysOffered: boolean = false;
  @Prop hostPlatform: string = '';
  @Prop shortcutPreset: string = 'auto';
  @Prop ready: boolean = false;
  @Prop zoom: number = 1;
  @Prop dictating: boolean = false;
  @Prop dictationText: string = '';
  @Prop quality: string = 'smooth';
  @Prop canControl: boolean = false;
  @Prop canClose: boolean = false;
  @Prop modifiers: Record<string, string> = {};
  @Prop @Watch('dockAppsChanged') dockApps: WorkspaceScreenDockApp[] = [];
  @Prop scrollInfoAvailable: boolean = false;
  @Prop scrollValue: number = 0;
  @Prop scrollVisible: number = 0.1;
  @Prop scrollHeld: number | undefined = undefined;
  @Prop scrollTouching: boolean = false;
  @Prop scrollFlashed: boolean = false;
  onModeChange: ((value: string) => void) | undefined = undefined;
  onLookChange: ((value: string) => void) | undefined = undefined;
  onModifier: ((name: string) => void) | undefined = undefined;
  onKey: ((name: string) => string) | undefined = undefined;
  onRawKey: ((name: string) => void) | undefined = undefined;
  onQuality: ((value: string) => void) | undefined = undefined;
  onControl: (() => void) | undefined = undefined;
  onLeave: (() => void) | undefined = undefined;
  onClose: (() => void) | undefined = undefined;
  onMic: (() => void) | undefined = undefined;
  onDockApp: ((app: WorkspaceScreenDockApp) => void) | undefined = undefined;
  onTrackpad: ((action: WorkspaceLaptopTrackpadAction) => void) | undefined = undefined;
  onScrollStripTouch: ((event: TouchEvent, height: number) => void) | undefined = undefined;

  @State private fnHold: string = '';
  @State private heldKeys: Record<string, boolean> = {};
  @State private stepper: string = '';
  @State private beforeZoom: string = 'keys';
  @State private dockOrder: string[] = [];
  @State private dockFinger: number | undefined = undefined;
  @State private dockMagnify: number = 0;
  @State private dockPicked: number = -1;
  @State private dockTouching: boolean = false;
  @State private dockReduceMotion: boolean = false;
  private repeatStart: Record<string, number> = {};
  private repeatTimer: Record<string, number> = {};
  private pending: Record<string, string> = {};
  private stepperIdleTimer: number = -1;
  private longPressTimer: number = -1;
  private touchStartAt: number = 0;
  private touchStartX: number = 0;
  private touchStartY: number = 0;
  private touchLastX: number = 0;
  private touchLastY: number = 0;
  private touchMoved: boolean = false;
  private touchDragging: boolean = false;
  private twoStartDistance: number = 0;
  private twoLastDistance: number = 0;
  private twoLastMidX: number = 0;
  private twoLastMidY: number = 0;
  private twoPhase: string = 'pending';
  private twoMoved: boolean = false;
  private dockDragApps: WorkspaceScreenDockApp[] = [];
  private dockDragY: number = 0;
  private dockFinishTimer: number = -1;
  private dockSettingsUnsubscribe: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.dockReduceMotion = SettingsStore.reduceMotionEnabled();
    this.dockSettingsUnsubscribe?.();
    this.dockSettingsUnsubscribe = SettingsStore.onChange(() => {
      const reduceMotion = SettingsStore.reduceMotionEnabled();
      if (this.dockReduceMotion !== reduceMotion) this.dockReduceMotion = reduceMotion;
    });
    this.syncDockOrder();
  }

  aboutToDisappear(): void {
    this.dockSettingsUnsubscribe?.();
    this.dockSettingsUnsubscribe = undefined;
    for (const id of Object.keys(this.repeatStart)) clearTimeout(this.repeatStart[id]);
    for (const id of Object.keys(this.repeatTimer)) clearInterval(this.repeatTimer[id]);
    if (this.stepperIdleTimer !== -1) clearTimeout(this.stepperIdleTimer);
    if (this.longPressTimer !== -1) clearTimeout(this.longPressTimer);
    if (this.dockFinishTimer !== -1) clearTimeout(this.dockFinishTimer);
    if (this.touchDragging) this.onTrackpad?.({ kind: 'up', dx: 0, dy: 0, factor: 1 });
  }

  private dockAppsChanged(): void {
    this.syncDockOrder();
  }

  private syncDockOrder(): void {
    const keys: string[] = [];
    for (const app of this.dockApps) {
      const key = WorkspaceScreenDockRules.key(app);
      if (!keys.includes(key)) keys.push(key);
    }
    const kept = this.dockOrder.filter((key: string) => keys.includes(key));
    this.dockOrder = kept.concat(keys.filter((key: string) => !kept.includes(key)));
    if (this.dockPicked >= Math.min(this.dockApps.length, 5)) this.dockPicked = -1;
  }

  private deckApps(count: number): WorkspaceScreenDockApp[] {
    if (this.dockTouching && this.dockDragApps.length > 0) return this.dockDragApps;
    return WorkspaceScreenDockRules.steady(this.dockApps, this.dockOrder).slice(0, count);
  }

  private beginDeckDrag(event: GestureEvent, count: number, icon: number): void {
    if (this.dockFinishTimer !== -1) clearTimeout(this.dockFinishTimer);
    this.dockFinishTimer = -1;
    this.dockDragApps = WorkspaceScreenDockRules.steady(this.dockApps, this.dockOrder).slice(0, count);
    this.dockTouching = true;
    // Only icon scaling is disabled for Reduce Motion; both mobile clients
    // still fade in the selected app's name capsule.
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => { this.dockMagnify = 1; });
    this.updateDeckDrag(event, icon, WorkspaceScreenDockRules.pad);
  }

  private updateDeckDrag(event: GestureEvent, icon: number, leading: number): void {
    const finger = event.fingerList[0];
    if (finger === undefined) return;
    this.dockFinger = finger.localX;
    this.dockDragY = finger.localY;
    const next = WorkspaceScreenDockRules.pick(this.dockDragApps.length, icon, this.dockFinger,
      icon + WorkspaceScreenDockRules.gap, leading);
    if (next !== this.dockPicked) {
      this.dockPicked = next;
      Haptics.selection();
    }
  }

  private endDeckDrag(event: GestureEvent, icon: number, side: number): void {
    this.updateDeckDrag(event, icon, WorkspaceScreenDockRules.pad);
    const app = this.dockDragApps[this.dockPicked];
    if (this.dockDragY < side + 28 && app !== undefined) this.chooseDeckApp(app);
    this.finishDeckDrag();
  }

  private finishDeckDrag(): void {
    this.dockTouching = false;
    const duration = 180;
    this.getUIContext().animateTo({ duration: duration, curve: Curve.EaseOut }, () => { this.dockMagnify = 0; });
    if (this.dockFinishTimer !== -1) clearTimeout(this.dockFinishTimer);
    this.dockFinishTimer = setTimeout(() => {
      this.dockFinishTimer = -1;
      if (!this.dockTouching) {
        this.dockFinger = undefined;
        this.dockPicked = -1;
        this.dockDragApps = [];
      }
    }, duration);
  }

  private cancelDeckDrag(): void {
    this.finishDeckDrag();
  }

  private chooseDeckApp(app: WorkspaceScreenDockApp): void {
    Haptics.light();
    this.onDockApp?.(app);
  }

  private isMac(): boolean { return this.mediaKeysOffered; }
  private isLinux(): boolean {
    return this.shortcutPreset === 'linux' || (this.shortcutPreset === 'auto' && this.hostPlatform.toLowerCase() === 'linux');
  }
  private isDark(): boolean { return this.look === 'dark' || (this.look.length === 0 && this.dark); }
  private deckBackground(): string { return this.isDark() ? '#202126' : '#e9e9ed'; }
  private keyFill(down: boolean): string { return down ? (this.isDark() ? '#52545c' : '#ffffff') : (this.isDark() ? '#33343a' : '#ffffff'); }
  private keyInk(): string { return this.isDark() ? '#f2f2f6' : '#393a40'; }
  private text(key: Resource, fallback: string): string {
    return resourceText(this.getUIContext().getHostContext()?.resourceManager, key, fallback);
  }

  @Builder
  private settingsMenu() {
    Menu() {
      if (this.canControl) {
        MenuItem({ content: this.text($r('app.string.laptop_control'), 'Control…') })
          .onClick(() => { this.onControl?.(); });
      }
      MenuItem({ content: this.text($r('app.string.laptop_quality_saver'), 'Data Saver') }).selectIcon(true)
        .selected(this.quality === 'saver').onClick(() => { this.onQuality?.('saver'); });
      MenuItem({ content: this.text($r('app.string.laptop_quality_balanced'), 'Balanced') }).selectIcon(true)
        .selected(this.quality === 'balanced').onClick(() => { this.onQuality?.('balanced'); });
      MenuItem({ content: this.text($r('app.string.laptop_quality_smooth'), 'Smooth') }).selectIcon(true)
        .selected(this.quality === 'smooth').onClick(() => { this.onQuality?.('smooth'); });
      MenuItem({ content: this.text($r('app.string.laptop_quality_hd'), 'HD') }).selectIcon(true)
        .selected(this.quality === 'hd').onClick(() => { this.onQuality?.('hd'); });
      MenuItem({ content: this.text($r('app.string.laptop_quality_native'), 'Native') }).selectIcon(true)
        .selected(this.quality === 'native').onClick(() => { this.onQuality?.('native'); });
      MenuItem({ content: this.text($r('app.string.laptop_leave'), 'Leave Laptop Layout') })
        .onClick(() => { this.onLeave?.(); });
      if (this.canClose) MenuItem({ content: this.text($r('app.string.laptop_close'), 'Close') })
        .onClick(() => { this.onClose?.(); });
    }
  }

  @Builder
  private roundControl(label: Resource, fallback: string, glyph: string, action: () => void) {
    Text(glyph).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.keyInk())
      .width(30).height(30).textAlign(TextAlign.Center).borderRadius(15)
      .backgroundColor(this.isDark() ? '#34353b' : '#ffffff')
      .accessibilityText(this.text(label, fallback)).onClick(() => { Haptics.selection(); action(); });
  }

  @Builder
  private strip(m: WorkspaceLaptopMetrics) {
    if (this.dictating) {
      Text(this.dictationText.length > 0 ? this.dictationText
        : this.text($r('app.string.laptop_dictation_listening'), 'Listening…'))
        .fontSize(Tokens.textCaption).fontColor(this.keyInk()).maxLines(1).width(m.keyboardWidth)
        .height(m.strip).textAlign(TextAlign.Center).padding({ left: 12, right: 12 })
        .borderRadius(m.strip / 2).backgroundColor(this.isDark() ? '#34353b' : '#ffffff');
    } else {
      Row({ space: 8 }) {
        Text('⚙').fontSize(15).fontColor(this.keyInk()).width(30).height(30).textAlign(TextAlign.Center)
          .borderRadius(15).backgroundColor(this.isDark() ? '#34353b' : '#ffffff')
          .accessibilityText(this.text($r('app.string.laptop_settings'), 'Settings')).bindMenu(this.settingsMenu());
        if (this.isMac()) {
          this.roundControl($r('app.string.laptop_input_source'), 'Input Source', '🌐', () => { this.onRawKey?.('ctrl+space'); });
          this.roundControl($r('app.string.laptop_emoji'), 'Emoji & Symbols', '☺', () => { this.onRawKey?.('ctrl+cmd+space'); });
        }
        Blank().layoutWeight(1);
        if (this.isMac()) {
          this.stepperControl('brightness', $r('app.string.laptop_brightness'), 'Brightness', '☼', 'brightnessdown', 'brightnessup');
          this.stepperControl('volume', $r('app.string.laptop_volume'), 'Volume', '◖', 'sounddown', 'soundup');
        }
        this.roundControl(this.isDark() ? $r('app.string.laptop_light_keyboard') : $r('app.string.laptop_dark_keyboard'),
          this.isDark() ? 'Light Keyboard' : 'Dark Keyboard', '◐', () => { this.onLookChange?.(this.isDark() ? 'light' : 'dark'); });
      }.width(m.keyboardWidth).height(m.strip).alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  private stepperControl(id: string, label: Resource, fallback: string, glyph: string, down: string, up: string) {
    Row({ space: 0 }) {
      if (this.stepper === id) this.stepButton(id + '.down', '−', down);
      Text(glyph).fontSize(13).fontColor(this.keyInk()).width(30).height(30).textAlign(TextAlign.Center)
        .accessibilityText(this.text(label, fallback)).onClick(() => {
          Haptics.selection();
          this.stepper = this.stepper === id ? '' : id;
          this.armStepperIdle();
        });
      if (this.stepper === id) this.stepButton(id + '.up', '+', up);
    }.height(30).borderRadius(15).backgroundColor(this.isDark() ? '#34353b' : '#ffffff')
  }

  @Builder
  private stepButton(id: string, glyph: string, key: string) {
    Text(glyph).fontSize(14).fontColor(this.keyInk()).width(27).height(30).textAlign(TextAlign.Center)
      .onTouch((event: TouchEvent) => { this.repeatRawTouch(event, id, key); });
  }

  private armStepperIdle(): void {
    if (this.stepperIdleTimer !== -1) clearTimeout(this.stepperIdleTimer);
    this.stepperIdleTimer = setTimeout(() => { this.stepper = ''; this.stepperIdleTimer = -1; }, 3000);
  }

  private repeatRawTouch(event: TouchEvent, id: string, key: string): void {
    if (event.type === TouchType.Down) {
      this.onRawKey?.(key);
      if (this.repeatStart[id] !== undefined) clearTimeout(this.repeatStart[id]);
      this.repeatStart[id] = setTimeout(() => {
        this.repeatTimer[id] = setInterval(() => { this.onRawKey?.(key); }, 50);
      }, 450);
      this.armStepperIdle();
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.repeatStart[id] !== undefined) clearTimeout(this.repeatStart[id]);
      if (this.repeatTimer[id] !== undefined) clearInterval(this.repeatTimer[id]);
      this.repeatStart[id] = -1;
      this.repeatTimer[id] = -1;
    }
  }

  private modeSet(next: string): void {
    Haptics.selection();
    if (next === 'zoom') this.beforeZoom = this.mode === 'zoom' ? 'keys' : this.mode;
    this.stepper = '';
    this.onModeChange?.(next);
  }

  private toggleZoom(): void { this.modeSet(this.mode === 'zoom' ? this.beforeZoom : 'zoom'); }

  private appCount(m: WorkspaceLaptopMetrics, side: number): number {
    const icon: number = side - 12;
    const room: number = m.keyboardWidth / 2 - 124 / 2 - side - 8 - 12 - 10;
    return Math.max(0, Math.min(5, Math.floor(room / (icon + 6))));
  }

  private dockSide(m: WorkspaceLaptopMetrics): number { return Math.min(m.dock - 8, 40); }
  private dockCount(m: WorkspaceLaptopMetrics): number { return this.appCount(m, this.dockSide(m)); }
  private dockIcon(m: WorkspaceLaptopMetrics): number { return this.dockSide(m) - 12; }
  private dockLeading(m: WorkspaceLaptopMetrics): number {
    return this.dockSide(m) + WorkspaceScreenDockRules.gap + WorkspaceScreenDockRules.pad;
  }
  private dockAppsFor(m: WorkspaceLaptopMetrics): WorkspaceScreenDockApp[] { return this.deckApps(this.dockCount(m)); }
  private dockScales(m: WorkspaceLaptopMetrics): number[] {
    const icon = this.dockIcon(m);
    return WorkspaceScreenDockRules.scales(this.dockAppsFor(m).length, icon, icon + WorkspaceScreenDockRules.gap,
      WorkspaceScreenDockRules.pad, this.dockReduceMotion ? undefined : this.dockFinger, this.dockMagnify);
  }
  private dockShifts(m: WorkspaceLaptopMetrics): number[] {
    return WorkspaceScreenDockRules.shifts(this.dockScales(m), this.dockIcon(m));
  }
  private dockAppWidth(m: WorkspaceLaptopMetrics): number {
    const apps = this.dockAppsFor(m);
    const icon = this.dockIcon(m);
    const scales = this.dockScales(m);
    const swell = scales.reduce((total: number, scale: number) => total + icon * (scale - 1), 0);
    return 2 * WorkspaceScreenDockRules.pad + apps.length * icon
      + Math.max(apps.length - 1, 0) * WorkspaceScreenDockRules.gap + swell;
  }
  private dockPickedScale(m: WorkspaceLaptopMetrics): number { return this.dockScales(m)[this.dockPicked] ?? 1; }
  private dockPickedShift(m: WorkspaceLaptopMetrics): number { return this.dockShifts(m)[this.dockPicked] ?? 0; }
  private dockPickedCenter(m: WorkspaceLaptopMetrics): number {
    const icon = this.dockIcon(m);
    return WorkspaceScreenDockRules.center(this.dockPicked, icon, icon + WorkspaceScreenDockRules.gap,
      this.dockLeading(m)) + this.dockPickedShift(m);
  }
  private dockPickedTop(m: WorkspaceLaptopMetrics): number {
    const side = this.dockSide(m);
    const icon = this.dockIcon(m);
    const scale = this.dockPickedScale(m);
    return side / 2 - icon * scale / 2 - (scale - 1) * WorkspaceScreenDockRules.lift;
  }

  private keyboardRows(m: WorkspaceLaptopMetrics): WorkspaceLaptopKey[][] {
    return WorkspaceLaptopKeys.rows(m.functionRow, this.isMac(), this.isLinux());
  }

  private keyWidth(key: WorkspaceLaptopKey, m: WorkspaceLaptopMetrics): number { return m.width(key.width); }
  private keyFnOn(): boolean { return this.fnHold.length > 0; }
  private keyModifier(key: WorkspaceLaptopKey): string {
    return key.kind === 'fn' ? this.fnHold : (this.modifiers[key.value] ?? '');
  }
  private keyShifted(): boolean { return (this.modifiers['shift'] ?? '').length > 0; }
  private keyCaption(key: WorkspaceLaptopKey): string { return key.caption(this.keyFnOn(), this.keyShifted()); }
  private keyGlyph(key: WorkspaceLaptopKey): string { return key.glyph(this.keyFnOn()); }
  private keyHeld(key: WorkspaceLaptopKey): boolean { return this.heldKeys[key.id] === true; }
  private keyFillFor(key: WorkspaceLaptopKey): string {
    const modifier = this.keyModifier(key);
    return modifier === 'locked' ? '#526bc5' : modifier === 'once' ? '#29697ed1' : this.keyFill(this.keyHeld(key));
  }

  @Builder
  private dock(m: WorkspaceLaptopMetrics) {
    Stack({ alignContent: Alignment.Center }) {
      Row({ space: 6 }) {
        Text('＋').fontSize(17).fontColor(this.keyInk()).width(this.dockSide(m)).height(this.dockSide(m)).textAlign(TextAlign.Center)
          .borderRadius(this.dockSide(m) / 2).backgroundColor(this.mode === 'zoom' ? '#5678d6' : (this.isDark() ? '#34353b' : '#ffffff'))
          .accessibilityText(this.text($r('app.string.laptop_zoom'), 'Zoom')).onClick(() => { this.toggleZoom(); });
        if (this.dockCount(m) > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Row({ space: WorkspaceScreenDockRules.gap }) {
              ForEach(this.dockAppsFor(m), (app: WorkspaceScreenDockApp, index: number) => {
                this.deckApp(app, index, this.dockIcon(m), this.dockScales(m)[index] ?? 1,
                  this.dockShifts(m)[index] ?? 0);
              }, (app: WorkspaceScreenDockApp) => `${app.id}`);
            }.width(this.dockAppWidth(m) - 2 * WorkspaceScreenDockRules.pad)
              .padding({ left: WorkspaceScreenDockRules.pad, right: WorkspaceScreenDockRules.pad })
          }.width(this.dockAppWidth(m)).height(this.dockSide(m)).borderRadius(this.dockSide(m) / 2)
            .backgroundColor(this.isDark() ? '#d9222228' : '#e6ffffff')
            .border({ width: 0.5, color: this.isDark() ? '#2c2c32' : '#d9d9df' })
            .gesture(PanGesture({ fingers: 1, distance: 0 })
              .onActionStart((event: GestureEvent) => { this.beginDeckDrag(event, this.dockCount(m), this.dockIcon(m)); })
              .onActionUpdate((event: GestureEvent) => {
                this.updateDeckDrag(event, this.dockIcon(m), WorkspaceScreenDockRules.pad);
              })
              .onActionEnd((event: GestureEvent) => { this.endDeckDrag(event, this.dockIcon(m), this.dockSide(m)); })
              .onActionCancel(() => { this.cancelDeckDrag(); }));
        }
        Blank().layoutWeight(1);
        Text('🎙').fontSize(15).fontColor(this.keyInk()).width(this.dockSide(m)).height(this.dockSide(m)).textAlign(TextAlign.Center)
          .borderRadius(this.dockSide(m) / 2).backgroundColor(this.isDark() ? '#34353b' : '#ffffff')
          .accessibilityText(this.text($r('app.string.laptop_dictate'), 'Dictate'))
          .enabled(this.ready).onClick(() => { Haptics.light(); this.onMic?.(); });
      }.width(m.keyboardWidth).height(this.dockSide(m)).alignItems(VerticalAlign.Center)

      if (this.dockPicked >= 0 && this.dockPicked < this.dockAppsFor(m).length) {
        Text(this.dockAppsFor(m)[this.dockPicked].app)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.keyInk())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8, top: 4, bottom: 4 }).borderRadius(999)
          .backgroundColor(this.isDark() ? '#26262b' : '#ffffff')
          .border({ width: 0.5, color: this.isDark() ? '#2c2c32' : '#d9d9df' })
          .opacity(this.dockMagnify)
          .offset({ x: this.dockPickedCenter(m) - m.keyboardWidth / 2,
            y: this.dockPickedTop(m) - 16 - this.dockSide(m) / 2 })
          .hitTestBehavior(HitTestMode.None).accessibilityLevel('no');
      }
    }.width(m.keyboardWidth).height(this.dockSide(m))
  }

  @Builder
  private deckApp(app: WorkspaceScreenDockApp, index: number, icon: number, scale: number, shift: number) {
    Stack({ alignContent: Alignment.Center }) {
      if (app.icon !== undefined) {
        Image(app.icon).width(icon).height(icon).objectFit(ImageFit.Contain).borderRadius(6);
      } else {
        Text(app.app.length > 0 ? app.app.substring(0, 1) : '?').fontSize(icon * 0.48).fontColor(this.keyInk())
          .width(icon).height(icon).textAlign(TextAlign.Center).borderRadius(6)
          .backgroundColor(this.isDark() ? '#34353b' : '#ffffff');
      }
    }
    .width(icon).height(icon).scale({ x: scale, y: scale })
    .translate({ x: shift, y: -(scale - 1) * WorkspaceScreenDockRules.lift })
    .opacity(this.dockReduceMotion && this.dockTouching && this.dockPicked !== index ? 0.45 : 1)
    .zIndex(scale).accessibilityText(app.app)
    .onClick(() => { this.chooseDeckApp(app); });
  }

  @Builder
  private middle(m: WorkspaceLaptopMetrics) {
    if (this.mode === 'keys') {
      this.keyboard(m);
    } else {
      this.trackpad(m);
    }
  }

  @Builder
  private keyboard(m: WorkspaceLaptopMetrics) {
    Column({ space: m.spacing }) {
      ForEach(this.keyboardRows(m), (row: WorkspaceLaptopKey[], index: number) => {
        Row({ space: m.spacing }) {
          ForEach(row, (key: WorkspaceLaptopKey) => {
            this.keyCap(key, m, key.top ? m.functionHeight : m.keyHeight);
          }, (key: WorkspaceLaptopKey) => key.id);
          if (index === this.keyboardRows(m).length - 1) this.arrows(m);
        }.width(m.keyboardWidth).height(index === 0 && m.functionRow ? m.functionHeight : m.keyHeight)
      }, (row: WorkspaceLaptopKey[], index: number) => String(index));
    }.width(m.keyboardWidth).alignItems(HorizontalAlign.Center).height(m.areaHeight)
      .justifyContent(FlexAlign.Start)
  }

  @Builder
  private arrows(m: WorkspaceLaptopMetrics) {
    Row({ space: m.spacing }) {
      this.keyCap(WorkspaceLaptopKeys.arrow('left', '◀', 'home', 'home'), m, m.keyHeight);
      Column({ space: 2 }) {
        this.keyCap(WorkspaceLaptopKeys.arrow('up', '▲', 'pageup', 'pg up'), m, (m.keyHeight - 2) / 2);
        this.keyCap(WorkspaceLaptopKeys.arrow('down', '▼', 'pagedown', 'pg dn'), m, (m.keyHeight - 2) / 2);
      }
      this.keyCap(WorkspaceLaptopKeys.arrow('right', '▶', 'end', 'end'), m, m.keyHeight);
    }
  }

  @Builder
  private keyCap(key: WorkspaceLaptopKey, m: WorkspaceLaptopMetrics, height: number) {
    Stack({ alignContent: Alignment.Center }) {
      Text('').width(this.keyWidth(key, m)).height(height).borderRadius(Math.min(7, height * 0.2))
        .backgroundColor(this.isDark() ? '#17181b' : '#c9c9d0')
        .position({ x: this.keyWidth(key, m) / 2, y: height / 2 + 1 })
        .hitTestBehavior(HitTestMode.None);
      Text('').width(this.keyWidth(key, m)).height(height).borderRadius(Math.min(7, height * 0.2)).backgroundColor(this.keyFillFor(key))
        .hitTestBehavior(HitTestMode.None);
      Text(this.keyGlyph(key).length > 0 ? this.keyGlyph(key) : this.keyCaption(key))
        .fontSize(this.keyGlyph(key).length > 0 ? Math.min(height * 0.42, key.top ? 14 : 16)
        : WorkspaceLaptopMetrics.captionSize(this.keyCaption(key), key.word, this.keyWidth(key, m), height))
        .fontWeight(key.word ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.keyModifier(key) === 'locked' ? '#ffffff' : this.keyModifier(key) === 'once' ? '#8fa2ff' : this.keyInk())
        .maxLines(1).textAlign(TextAlign.Center).width(this.keyWidth(key, m) - 4);
    }.width(this.keyWidth(key, m)).height(height)
      .accessibilityText(this.keyAccessibility(key, this.keyCaption(key), this.keyFnOn()))
      .onTouch((event: TouchEvent) => { this.keyTouch(event, key); });
  }

  private keyAccessibility(key: WorkspaceLaptopKey, caption: string, fn: boolean): string {
    if (key.kind === 'modifier') {
      if (key.value === 'cmd') return this.text($r('app.string.screen_modifier_command'), 'Command');
      if (key.value === 'ctrl') return this.text($r('app.string.screen_modifier_control'), 'Control');
      if (key.value === 'opt') return this.text($r('app.string.screen_modifier_option'), 'Option');
      if (key.value === 'super') return this.text($r('app.string.screen_modifier_super'), 'Super');
      return this.text($r('app.string.screen_modifier_shift'), 'Shift');
    }
    if (key.kind === 'fn') return 'fn';
    if (key.kind === 'raw') {
      if (key.id === 'mission') return this.text($r('app.string.laptop_mission_control'), 'Mission Control');
      if (key.id === 'apps') return this.text($r('app.string.laptop_apps'), 'Apps');
      if (key.id === 'spotlight') return this.text($r('app.string.laptop_spotlight'), 'Spotlight');
      if (key.id === 'screenshot') return this.text($r('app.string.laptop_screenshot'), 'Screenshot');
      if (key.id === 'previous') return this.text($r('app.string.laptop_previous_track'), 'Previous Track');
      if (key.id === 'play') return this.text($r('app.string.laptop_play_pause'), 'Play/Pause');
      if (key.id === 'next') return this.text($r('app.string.laptop_next_track'), 'Next Track');
      if (key.id === 'mute') return this.text($r('app.string.laptop_mute'), 'Mute');
      if (key.id === 'volumeDown') return this.text($r('app.string.laptop_volume_down'), 'Volume Down');
      if (key.id === 'volumeUp') return this.text($r('app.string.laptop_volume_up'), 'Volume Up');
      return key.label;
    }
    if (key.id === 'space') return this.text($r('app.string.laptop_space'), 'Space');
    if (key.id === 'backspace') return this.text(fn ? $r('app.string.laptop_forward_delete') : $r('app.string.laptop_delete'), fn ? 'Forward Delete' : 'Delete');
    if (key.id === 'return') return this.text($r('app.string.laptop_return'), 'Return');
    return caption;
  }

  private keyTouch(event: TouchEvent, key: WorkspaceLaptopKey): void {
    if (event.type === TouchType.Down) {
      if (this.heldKeys[key.id] === true) return;
      const next: Record<string, boolean> = {};
      for (const id of Object.keys(this.heldKeys)) next[id] = this.heldKeys[id];
      next[key.id] = true; this.heldKeys = next;
      this.press(key);
      if (key.repeats && key.name(this.fnHold.length > 0).length > 0) {
        this.repeatStart[key.id] = setTimeout(() => {
          this.repeatTimer[key.id] = setInterval(() => {
            const combo: string = this.pending[key.id] ?? '';
            if (combo.length > 0) this.onRawKey?.(combo);
          }, 50);
        }, 450);
      }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      const next: Record<string, boolean> = {};
      for (const id of Object.keys(this.heldKeys)) if (id !== key.id) next[id] = this.heldKeys[id];
      this.heldKeys = next;
      if (this.repeatStart[key.id] !== undefined) clearTimeout(this.repeatStart[key.id]);
      if (this.repeatTimer[key.id] !== undefined) clearInterval(this.repeatTimer[key.id]);
      this.repeatStart[key.id] = -1;
      this.repeatTimer[key.id] = -1;
    }
  }

  private press(key: WorkspaceLaptopKey): void {
    Haptics.light();
    if (!this.ready) return;
    if (key.kind === 'modifier') { this.onModifier?.(key.value); return; }
    if (key.kind === 'fn') {
      this.fnHold = this.fnHold === '' ? 'once' : this.fnHold === 'once' ? 'locked' : '';
      return;
    }
    const name: string = key.name(this.fnHold.length > 0);
    if (name.length === 0) return;
    if (key.kind === 'raw') {
      this.pending[key.id] = name;
      this.onRawKey?.(name);
    } else {
      this.pending[key.id] = this.onKey?.(name) ?? name;
      if (this.fnHold === 'once') this.fnHold = '';
    }
  }

  @Builder
  private trackpad(m: WorkspaceLaptopMetrics) {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        Text(this.text(this.mode === 'zoom' ? $r('app.string.screen_laptop_zoom_hint') : $r('app.string.laptop_trackpad_hint'),
          this.mode === 'zoom' ? 'Two fingers up to zoom in, down to zoom out' : 'Tap to click · Two fingers scroll · Pinch to zoom'))
          .fontSize(Tokens.textCaption).fontColor(this.isDark() ? '#aeb0b8' : '#767780')
          .textAlign(TextAlign.Center).padding({ left: 24, right: 24 }).hitTestBehavior(HitTestMode.None);
      }.width(m.keyboardWidth).height(m.areaHeight).borderRadius(14)
        .backgroundColor(this.isDark() ? '#18191d' : '#dedee4')
        .border({ width: 1, color: this.isDark() ? '#45464e' : '#c8c9d1' })
        .onTouch((event: TouchEvent) => { this.trackpadTouch(event); })
        .accessibilityText(this.text(this.mode === 'zoom' ? $r('app.string.laptop_zoom') : $r('app.string.laptop_trackpad'),
          this.mode === 'zoom' ? 'Zoom' : 'Trackpad'));
      if (this.mode === 'zoom' && this.zoomed()) {
        Text('1×').fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.keyInk())
          .padding({ left: 12, right: 12, top: 6, bottom: 6 }).borderRadius(18)
          .backgroundColor(this.isDark() ? '#34353b' : '#ffffff').align(Alignment.Bottom)
          .margin({ bottom: 10 }).accessibilityText(this.text($r('app.string.screen_laptop_zoom_reset'), 'Actual Size'))
          .onClick(() => { this.onTrackpad?.({ kind: 'reset', dx: 0, dy: 0, factor: 1 }); });
      }
      if (this.mode === 'trackpad' && this.viewportWidth > 0 && this.ready) this.deckScrollStrip(m);
    }.width(m.keyboardWidth).height(m.areaHeight)
  }

  @Builder
  private deckScrollStrip(m: WorkspaceLaptopMetrics) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column().width(14).height(Math.max(m.areaHeight - 24, 0)).borderRadius(7)
        .backgroundColor(this.scrollTouching ? '#66000000' : '#38000000')
        .margin({ top: 12, right: 8 });
      if (this.scrollInfoAvailable && this.deckScrollStripShown()) {
        Column().width(8).height(this.deckScrollThumbHeight(m.areaHeight)).borderRadius(4)
          .backgroundColor(this.scrollTouching ? '#ccffffff' : '#8cffffff')
          .margin({ top: 15 + this.deckScrollThumbTop(m.areaHeight), right: 11 });
      } else if (!this.scrollInfoAvailable && this.deckScrollStripShown()) {
        Column().width(4).height(Math.max(m.areaHeight - 52, 0)).borderRadius(2)
          .backgroundColor('#b3ffffff').margin({ top: 26, right: 13 });
      }
    }
    .width(30).height(m.areaHeight)
    .opacity(this.deckScrollStripShown() ? 1 : 0)
    .hitTestBehavior(HitTestMode.Block)
    .accessibilityText(this.text($r('app.string.screen_hint_scroll'), 'Scroll'))
    .onTouch((event: TouchEvent) => { this.onScrollStripTouch?.(event, m.areaHeight); });
  }

  private deckScrollStripShown(): boolean {
    return this.scrollTouching || this.scrollHeld !== undefined || this.scrollFlashed;
  }

  private deckScrollTrack(height: number): number { return Math.max(height - 30, 0); }

  private deckScrollThumbHeight(height: number): number {
    const track: number = this.deckScrollTrack(height);
    return Math.min(Math.max(track * this.scrollVisible, 28), track);
  }

  private deckScrollThumbTop(height: number): number {
    const track: number = this.deckScrollTrack(height);
    const thumb: number = this.deckScrollThumbHeight(height);
    const value: number = this.scrollHeld === undefined ? this.scrollValue : this.scrollHeld;
    return Math.max(track - thumb, 0) * Math.max(0, Math.min(1, value));
  }

  private zoomed(): boolean { return this.zoom > 1.03; }

  private trackpadTouch(event: TouchEvent): void {
    const fingers = event.touches;
    if (event.type === TouchType.Down) {
      if (fingers.length >= 2) {
        if (this.touchDragging) {
          this.onTrackpad?.({ kind: 'up', dx: 0, dy: 0, factor: 1 });
          this.touchDragging = false;
        }
        if (this.longPressTimer !== -1) clearTimeout(this.longPressTimer);
        this.longPressTimer = -1;
        const a = fingers[0]; const b = fingers[1];
        this.twoStartDistance = Math.max(1, Math.hypot(b.x - a.x, b.y - a.y));
        this.twoLastDistance = this.twoStartDistance;
        this.twoLastMidX = (a.x + b.x) / 2; this.twoLastMidY = (a.y + b.y) / 2;
        this.twoPhase = 'pending'; this.twoMoved = false;
        this.onTrackpad?.({ kind: 'scrollStart', dx: 0, dy: 0, factor: 1 });
      } else if (fingers.length > 0) {
        const finger = fingers[0];
        this.touchStartAt = Date.now(); this.touchStartX = finger.x; this.touchStartY = finger.y;
        this.touchLastX = finger.x; this.touchLastY = finger.y; this.touchMoved = false; this.touchDragging = false;
        this.onTrackpad?.({ kind: 'start', dx: 0, dy: 0, factor: 1 });
        this.longPressTimer = setTimeout(() => {
          if (!this.touchMoved) {
            this.touchDragging = true;
            this.onTrackpad?.({ kind: 'down', dx: 0, dy: 0, factor: 1 });
          }
          this.longPressTimer = -1;
        }, 350);
      }
      return;
    }
    if (event.type === TouchType.Move && fingers.length >= 2) {
      const a = fingers[0]; const b = fingers[1];
      const distance: number = Math.max(1, Math.hypot(b.x - a.x, b.y - a.y));
      const midX: number = (a.x + b.x) / 2; const midY: number = (a.y + b.y) / 2;
      const travel: number = Math.hypot(midX - this.twoLastMidX, midY - this.twoLastMidY);
      const spread: number = Math.abs(distance - this.twoStartDistance);
      this.twoMoved = this.twoMoved || travel > 5 || spread > 5;
      if (this.twoPhase === 'pending') {
        if (spread > this.twoStartDistance * 0.08 && spread > travel) this.twoPhase = 'pinching';
        else if (travel > 10) this.twoPhase = 'scrolling';
      }
      if (this.twoPhase === 'pinching') {
        this.onTrackpad?.({ kind: 'pinch', dx: 0, dy: 0, factor: distance / this.twoLastDistance });
      } else if (this.twoPhase === 'scrolling') {
        const dx: number = midX - this.twoLastMidX; const dy: number = midY - this.twoLastMidY;
        this.onTrackpad?.({ kind: this.mode === 'zoom' ? 'zoomScroll' : 'scroll', dx, dy, factor: 1 });
      }
      this.twoLastDistance = distance; this.twoLastMidX = midX; this.twoLastMidY = midY;
      return;
    }
    if (event.type === TouchType.Move && fingers.length > 0) {
      const finger = fingers[0];
      const dx: number = finger.x - this.touchLastX; const dy: number = finger.y - this.touchLastY;
      this.touchMoved = this.touchMoved || Math.hypot(finger.x - this.touchStartX, finger.y - this.touchStartY) > 7;
      if (this.touchMoved && this.longPressTimer !== -1) { clearTimeout(this.longPressTimer); this.longPressTimer = -1; }
      if (this.touchMoved) this.onTrackpad?.({ kind: 'move', dx, dy, factor: 1 });
      this.touchLastX = finger.x; this.touchLastY = finger.y;
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.longPressTimer !== -1) clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
      if (this.twoStartDistance > 0) {
        if (event.type === TouchType.Up && !this.twoMoved) this.onTrackpad?.({ kind: 'right', dx: 0, dy: 0, factor: 1 });
        this.onTrackpad?.({ kind: 'scrollEnd', dx: 0, dy: 0, factor: 1 });
        this.twoStartDistance = 0; this.twoPhase = 'pending'; this.twoMoved = false;
      } else if (this.touchDragging) {
        this.onTrackpad?.({ kind: 'up', dx: 0, dy: 0, factor: 1 }); this.touchDragging = false;
      } else if (event.type === TouchType.Up && !this.touchMoved && Date.now() - this.touchStartAt < 350) {
        this.onTrackpad?.({ kind: 'click', dx: 0, dy: 0, factor: 1 });
      }
      this.touchMoved = false;
    }
  }

  private modeSwitchLabel(): string {
    return this.text(this.mode === 'keys' ? $r('app.string.laptop_trackpad') : $r('app.string.laptop_keyboard'),
      this.mode === 'keys' ? 'Trackpad' : 'Keyboard');
  }

  private deckMetrics(): WorkspaceLaptopMetrics {
    return WorkspaceLaptopMetrics.of(this.viewportWidth, this.viewportHeight);
  }

  build() {
    Column({ space: 0 }) {
      if (this.deckMetrics().strip > 0) {
        Column() {
          this.strip(this.deckMetrics());
        }
        .width(this.deckMetrics().keyboardWidth)
        .padding({ top: this.deckMetrics().top })
        .height(this.deckMetrics().strip + this.deckMetrics().top);
      }
      Stack({ alignContent: Alignment.TopStart }) {
        this.middle(this.deckMetrics());
      }.width('100%').height(this.deckMetrics().areaHeight)
        .padding({ top: this.deckMetrics().strip > 0 ? this.deckMetrics().gap : this.deckMetrics().top });
      if (this.deckMetrics().dock > 0) {
        Stack({ alignContent: Alignment.Center }) {
          this.dock(this.deckMetrics());
          Button(this.modeSwitchLabel()).height(Math.min(this.deckMetrics().dock - 8, 40)).width(124)
            .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium).fontColor(this.keyInk())
            .backgroundColor(this.isDark() ? '#34353b' : '#ffffff')
            .onClick(() => { this.modeSet(this.mode === 'keys' ? 'trackpad' : 'keys'); });
        }.width(this.deckMetrics().keyboardWidth).height(this.deckMetrics().dock).align(Alignment.Center)
          .padding({ top: this.deckMetrics().gap });
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
      .backgroundColor(this.deckBackground()).borderRadius({ topLeft: 16, topRight: 16 });
  }
}
