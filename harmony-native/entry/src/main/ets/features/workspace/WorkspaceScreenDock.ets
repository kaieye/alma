import { image } from '@kit.ImageKit';
import { accessibility } from '@kit.AccessibilityKit';
import { Haptics } from '../../platform/Haptics';
import { Palette, Tokens } from '../../design/Tokens';

/** Query the platform's Reduce Motion equivalent when the SDK exposes it. */
export function workspaceReduceMotion(): boolean {
  if (!canIUse('SystemCapability.BarrierFree.Accessibility.Core')) return false;
  try {
    return accessibility.isAnimationReduceEnabledSync();
  } catch (_) {
    return false;
  }
}

/** The part of a screen window choice the app dock displays and selects. */
export interface WorkspaceScreenDockApp {
  id: number;
  bundleId: string;
  app: string;
  icon: image.PixelMap | undefined;
}

/** Rules ported from iOS ScreenDockApps and Android ScreenDock. */
export class WorkspaceScreenDockRules {
  static readonly gap: number = 6;
  static readonly pad: number = 6;
  static readonly peak: number = 1.85;
  static readonly reach: number = 2.3;
  static readonly lift: number = 6;

  static key(app: WorkspaceScreenDockApp): string {
    return app.bundleId.length > 0 ? app.bundleId : app.app;
  }

  /** Keep apps in the order they first appeared; append newly seen apps. */
  static steady(apps: WorkspaceScreenDockApp[], order: string[]): WorkspaceScreenDockApp[] {
    const byKey = new Map<string, WorkspaceScreenDockApp>();
    for (const app of apps) {
      const key = WorkspaceScreenDockRules.key(app);
      if (!byKey.has(key)) byKey.set(key, app);
    }
    const kept: WorkspaceScreenDockApp[] = [];
    for (const key of order) {
      const app = byKey.get(key);
      if (app !== undefined) kept.push(app);
    }
    for (const app of apps) {
      if (!order.includes(WorkspaceScreenDockRules.key(app))) kept.push(app);
    }
    return kept;
  }

  /** Middle of icon `index`, from the row's leading edge. */
  static center(index: number, icon: number, stride: number = icon + WorkspaceScreenDockRules.gap,
    leading: number = WorkspaceScreenDockRules.pad): number {
    return leading + icon / 2 + index * stride;
  }

  /** Index of the nearest icon; positions beyond the ends pick an end icon. */
  static pick(count: number, icon: number, x: number, stride: number = icon + WorkspaceScreenDockRules.gap,
    leading: number = WorkspaceScreenDockRules.pad): number {
    if (count <= 0) return 0;
    const index = Math.round((x - WorkspaceScreenDockRules.center(0, icon, stride, leading)) / stride);
    return Math.min(Math.max(index, 0), count - 1);
  }

  /** The Dock's cosine swell, kept inside the icon row. */
  static scales(count: number, icon: number, stride: number, leading: number,
    finger: number | undefined, magnify: number): number[] {
    if (count <= 0 || finger === undefined || magnify <= 0) {
      const resting: number[] = [];
      for (let index = 0; index < count; index++) resting.push(1);
      return resting;
    }
    const at = Math.min(Math.max(finger, WorkspaceScreenDockRules.center(0, icon, stride, leading)),
      WorkspaceScreenDockRules.center(count - 1, icon, stride, leading));
    const scales: number[] = [];
    for (let index = 0; index < count; index++) {
      const distance = Math.abs(at - WorkspaceScreenDockRules.center(index, icon, stride, leading)) / stride;
      scales.push(distance >= WorkspaceScreenDockRules.reach ? 1
        : 1 + (WorkspaceScreenDockRules.peak - 1) * magnify
          * (1 + Math.cos(Math.PI * distance / WorkspaceScreenDockRules.reach)) / 2);
    }
    return scales;
  }

  /** Move grown icons apart while the leading end stays in place. */
  static shifts(scales: number[], icon: number): number[] {
    const shifts: number[] = [];
    let before = 0;
    for (const scale of scales) {
      const extra = icon * (scale - 1);
      shifts.push(before + extra / 2);
      before += extra;
    }
    return shifts;
  }
}

/** The open screen-app row: tap an app, or slide across its icons to choose. */
@Component
export struct WorkspaceScreenDock {
  @Prop @Watch('appsChanged') apps: WorkspaceScreenDockApp[] = [];
  @Prop dark: boolean = false;
  onChoose: ((app: WorkspaceScreenDockApp, dragged: boolean) => void) | undefined = undefined;

  @State private order: string[] = [];
  @State private finger: number | undefined = undefined;
  @State private magnify: number = 0;
  @State private picked: number = -1;
  @State private touching: boolean = false;
  @State private reduceMotion: boolean = false;
  @State private dockWidth: number = 0;
  private readonly dockScroller: Scroller = new Scroller();
  private dragApps: WorkspaceScreenDockApp[] = [];
  private dragY: number = 0;
  private finishTimer: number = -1;

  private static readonly iconSize: number = 28;
  private static readonly cellWidth: number = 60;
  private static readonly cellGap: number = Tokens.spaceXs;
  private static readonly dockHeight: number = 66;
  private static readonly stride: number = WorkspaceScreenDock.cellWidth + WorkspaceScreenDock.cellGap;
  private static readonly leading: number = (WorkspaceScreenDock.cellWidth - WorkspaceScreenDock.iconSize) / 2;

  aboutToAppear(): void {
    this.reduceMotion = workspaceReduceMotion();
    this.syncOrder();
  }

  aboutToDisappear(): void {
    if (this.finishTimer !== -1) clearTimeout(this.finishTimer);
    this.finishTimer = -1;
  }

  private appsChanged(): void {
    this.syncOrder();
  }

  private syncOrder(): void {
    const keys: string[] = [];
    for (const app of this.apps) {
      const key = WorkspaceScreenDockRules.key(app);
      if (!keys.includes(key)) keys.push(key);
    }
    const kept = this.order.filter((key: string) => keys.includes(key));
    this.order = kept.concat(keys.filter((key: string) => !kept.includes(key)));
    if (this.picked >= this.apps.length) this.picked = -1;
  }

  private shown(): WorkspaceScreenDockApp[] {
    return WorkspaceScreenDockRules.steady(this.apps, this.order);
  }

  private scaleAt(index: number): number {
    const list = this.shown();
    const scales = WorkspaceScreenDockRules.scales(list.length, WorkspaceScreenDock.iconSize,
      WorkspaceScreenDock.stride, WorkspaceScreenDock.leading,
      this.reduceMotion ? undefined : this.finger, this.magnify);
    return scales[index] ?? 1;
  }

  private shiftAt(index: number): number {
    const list = this.shown();
    const scales = WorkspaceScreenDockRules.scales(list.length, WorkspaceScreenDock.iconSize,
      WorkspaceScreenDock.stride, WorkspaceScreenDock.leading,
      this.reduceMotion ? undefined : this.finger, this.magnify);
    const shifts = WorkspaceScreenDockRules.shifts(scales, WorkspaceScreenDock.iconSize);
    return shifts[index] ?? 0;
  }

  /** The selected-name capsule follows the same lifted icon as the phone docks. */
  private nameOffsetX(index: number): number {
    return WorkspaceScreenDockRules.center(index, WorkspaceScreenDock.iconSize,
      WorkspaceScreenDock.stride, WorkspaceScreenDock.leading) + this.shiftAt(index)
      - this.dockScroller.currentOffset().xOffset - this.dockWidth / 2;
  }

  private nameOffsetY(index: number): number {
    const scale = this.scaleAt(index);
    // The Scroll row has 4 points of top padding and each icon cell has 5.
    // ArkUI scales around the icon's center, so place the capsule above that
    // transformed top edge rather than using the phones' bottom-anchored icon.
    const iconCenterY = 4 + 5 + WorkspaceScreenDock.iconSize / 2;
    const top = iconCenterY - WorkspaceScreenDock.iconSize * scale / 2
      - (scale - 1) * WorkspaceScreenDockRules.lift;
    return top - 16 - WorkspaceScreenDock.dockHeight / 2;
  }

  private beginDrag(index: number, event: GestureEvent): void {
    if (this.finishTimer !== -1) clearTimeout(this.finishTimer);
    this.finishTimer = -1;
    this.dragApps = this.shown();
    this.touching = true;
    if (this.reduceMotion) {
      this.magnify = 0;
    } else {
      this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => { this.magnify = 1; });
    }
    this.updateDrag(index, event);
  }

  private updateDrag(index: number, event: GestureEvent): void {
    const finger = event.fingerList[0];
    if (finger === undefined) return;
    // The gesture sits on a centred 28-point icon inside a 60-point list row.
    // localX continues beyond the icon as the finger slides across the row.
    this.finger = index * WorkspaceScreenDock.stride + WorkspaceScreenDock.leading + finger.localX;
    this.dragY = finger.localY + 9;
    const next = WorkspaceScreenDockRules.pick(this.dragApps.length, WorkspaceScreenDock.iconSize,
      this.finger, WorkspaceScreenDock.stride, WorkspaceScreenDock.leading);
    if (next !== this.picked) {
      this.picked = next;
      Haptics.selection();
    }
  }

  private endDrag(index: number, event: GestureEvent): void {
    this.updateDrag(index, event);
    const app = this.dragApps[this.picked];
    // A finger that slid well below the dock only dismisses the swell.
    if (this.dragY < 94 && app !== undefined) this.onChoose?.(app, true);
    this.finishDrag();
  }

  private finishDrag(): void {
    this.touching = false;
    const duration = this.reduceMotion ? 0 : 180;
    this.getUIContext().animateTo({ duration: duration, curve: Curve.EaseOut }, () => { this.magnify = 0; });
    if (this.finishTimer !== -1) clearTimeout(this.finishTimer);
    this.finishTimer = setTimeout(() => {
      this.finishTimer = -1;
      if (!this.touching) {
        this.finger = undefined;
        this.picked = -1;
      }
    }, duration);
  }

  private cancelDrag(): void {
    this.finishDrag();
  }

  @Builder
  private appIcon(app: WorkspaceScreenDockApp, index: number, scale: number, shift: number) {
    Stack({ alignContent: Alignment.Center }) {
      if (app.icon !== undefined) {
        Image(app.icon).width(WorkspaceScreenDock.iconSize).height(WorkspaceScreenDock.iconSize)
          .objectFit(ImageFit.Contain).borderRadius(6)
      } else {
        Text(app.app.length > 0 ? app.app.substring(0, 1) : '?')
          .fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .width(WorkspaceScreenDock.iconSize).height(WorkspaceScreenDock.iconSize)
          .textAlign(TextAlign.Center).borderRadius(6)
          .backgroundColor(this.dark ? Palette.pillDark : Palette.pill)
      }
    }
    .width(WorkspaceScreenDock.iconSize).height(WorkspaceScreenDock.iconSize)
    .scale({ x: scale, y: scale })
    .translate({ x: shift, y: -(scale - 1) * WorkspaceScreenDockRules.lift })
    .opacity(this.reduceMotion && this.touching && this.picked !== index ? 0.45 : 1)
    .zIndex(scale)
    .gesture(PanGesture({ fingers: 1, distance: 1 })
      .onActionStart((event: GestureEvent) => { this.beginDrag(index, event); })
      .onActionUpdate((event: GestureEvent) => { this.updateDrag(index, event); })
      .onActionEnd((event: GestureEvent) => { this.endDrag(index, event); })
      .onActionCancel(() => { this.cancelDrag(); }))
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll(this.dockScroller) {
        Row({ space: WorkspaceScreenDock.cellGap }) {
          ForEach(this.shown(), (app: WorkspaceScreenDockApp, index: number) => {
            Column() {
              this.appIcon(app, index, this.scaleAt(index), this.shiftAt(index))
            }
            .width(WorkspaceScreenDock.cellWidth).height(58)
            .padding({ top: 5, bottom: 4 }).borderRadius(10)
            .backgroundColor(this.dark ? '#d9222228' : '#e6ffffff')
            .accessibilityText(app.app)
            .onClick(() => { this.onChoose?.(app, false); })
          }, (app: WorkspaceScreenDockApp) => String(app.id))
        }.padding({ top: 4, bottom: 4 })
      }
      .width('100%').height(WorkspaceScreenDock.dockHeight).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .backgroundColor(this.dark ? '#d9222228' : '#e6ffffff').borderRadius(18)

      if (this.picked >= 0 && this.picked < this.dragApps.length) {
        Text(this.dragApps[this.picked].app)
          .fontSize(Tokens.textCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.dark ? Palette.foregroundDark : Palette.foreground)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(999)
          .backgroundColor(this.dark ? '#26262b' : '#ffffff')
          .border({ width: 0.5, color: this.dark ? '#2c2c32' : '#d9d9df' })
          .opacity(this.magnify)
          .offset({ x: this.nameOffsetX(this.picked), y: this.nameOffsetY(this.picked) })
          .hitTestBehavior(HitTestMode.None)
          .accessibilityHidden(true)
      }
    }
    .width('100%').height(WorkspaceScreenDock.dockHeight)
    .onAreaChange((_before: Area, area: Area) => {
      const width = Number(area.width);
      if (width !== this.dockWidth) this.dockWidth = width;
    })
  }
}
