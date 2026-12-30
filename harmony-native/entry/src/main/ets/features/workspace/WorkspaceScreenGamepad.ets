
/** Digital controller mapping shared by the iOS and Android screen viewers. */
export class WorkspaceScreenGamepad {
  /** Harmony ArkUI identifies a handle as KeySource.JOYSTICK. */
  static isJoystickSource(source: number): boolean {
    return source === 5;
  }

  /** Mirrors iOS `ScreenGameController.keys` and Android `ScreenGameController.keyFor`. */
  static keyForCode(code: number): string | undefined {
    switch (code) {
      case 2012: return 'up';
      case 2013: return 'down';
      case 2014: return 'left';
      case 2015: return 'right';
      case 2301: return 'space';
      case 2302: return 'x';
      case 2304: return 'z';
      case 2305: return 'c';
      case 2307: return 'q';
      case 2308: return 'e';
      case 2312: return 'escape';
      case 2311: return 'tab';
      default: return undefined;
    }
  }

  /** Distinct source per physical key lets the view preserve simultaneous holds. */
  static source(deviceId: number, keyCode: number): string {
    return `controller.${deviceId}.${keyCode}`;
  }

  /** Mirrors the Android hat + left-stick direction set and iOS d-pad/stick. */
  static directionKeys(x: number, y: number, hatX: number, hatY: number): string[] {
    const horizontal = Math.max(-1, Math.min(1, x + hatX));
    const vertical = Math.max(-1, Math.min(1, y + hatY));
    const keys: string[] = [];
    if (vertical < -0.4) keys.push('up');
    if (vertical > 0.4) keys.push('down');
    if (horizontal < -0.4) keys.push('left');
    if (horizontal > 0.4) keys.push('right');
    return keys;
  }
}
