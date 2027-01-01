import { inputDevice, KeyCode } from '@kit.InputKit';

/** Hardware-key spelling used by the iOS and Android screen viewers. */
export class WorkspaceScreenKeys {
  static isPhysicalKeyboard(deviceId: number): boolean {
    try {
      return inputDevice.getDeviceInfoSync(deviceId).isVirtual === false;
    } catch (_) {
      return false;
    }
  }

  static modifier(code: number): string | undefined {
    switch (code) {
      case KeyCode.KEYCODE_META_LEFT:
      case KeyCode.KEYCODE_META_RIGHT:
        return 'meta';
      case KeyCode.KEYCODE_CTRL_LEFT:
      case KeyCode.KEYCODE_CTRL_RIGHT:
        return 'ctrl';
      case KeyCode.KEYCODE_ALT_LEFT:
      case KeyCode.KEYCODE_ALT_RIGHT:
        return 'opt';
      case KeyCode.KEYCODE_SHIFT_LEFT:
      case KeyCode.KEYCODE_SHIFT_RIGHT:
        return 'shift';
      default:
        return undefined;
    }
  }

  static keyName(code: number): string | undefined {
    if (code >= KeyCode.KEYCODE_A && code <= KeyCode.KEYCODE_Z) {
      return String.fromCharCode(97 + code - KeyCode.KEYCODE_A);
    }
    if (code >= KeyCode.KEYCODE_0 && code <= KeyCode.KEYCODE_9) {
      return String(code - KeyCode.KEYCODE_0);
    }
    if (code >= KeyCode.KEYCODE_NUMPAD_0 && code <= KeyCode.KEYCODE_NUMPAD_9) {
      return String(code - KeyCode.KEYCODE_NUMPAD_0);
    }
    if (code >= KeyCode.KEYCODE_F1 && code <= KeyCode.KEYCODE_F12) {
      return `f${code - KeyCode.KEYCODE_F1 + 1}`;
    }
    if (code >= KeyCode.KEYCODE_F13 && code <= KeyCode.KEYCODE_F15) {
      return `f${code - KeyCode.KEYCODE_F13 + 13}`;
    }
    switch (code) {
      case KeyCode.KEYCODE_ENTER:
      case KeyCode.KEYCODE_NUMPAD_ENTER:
        return 'Enter';
      case KeyCode.KEYCODE_ESCAPE:
        return 'Escape';
      case KeyCode.KEYCODE_DEL:
        return 'Backspace';
      case KeyCode.KEYCODE_FORWARD_DEL:
        return 'forwarddelete';
      case KeyCode.KEYCODE_TAB:
        return 'Tab';
      case KeyCode.KEYCODE_SPACE:
        return 'space';
      case KeyCode.KEYCODE_MINUS:
      case KeyCode.KEYCODE_NUMPAD_SUBTRACT:
        return '-';
      case KeyCode.KEYCODE_EQUALS:
      case KeyCode.KEYCODE_NUMPAD_EQUALS:
        return '=';
      case KeyCode.KEYCODE_LEFT_BRACKET:
        return '[';
      case KeyCode.KEYCODE_RIGHT_BRACKET:
        return ']';
      case KeyCode.KEYCODE_BACKSLASH:
        return '\\';
      case KeyCode.KEYCODE_SEMICOLON:
        return ';';
      case KeyCode.KEYCODE_APOSTROPHE:
        return "'";
      case KeyCode.KEYCODE_GRAVE:
        return '`';
      case KeyCode.KEYCODE_COMMA:
      case KeyCode.KEYCODE_NUMPAD_COMMA:
        return ',';
      case KeyCode.KEYCODE_PERIOD:
      case KeyCode.KEYCODE_NUMPAD_DOT:
        return '.';
      case KeyCode.KEYCODE_SLASH:
      case KeyCode.KEYCODE_NUMPAD_DIVIDE:
        return '/';
      case KeyCode.KEYCODE_NUMPAD_MULTIPLY:
        return 'shift+8';
      case KeyCode.KEYCODE_NUMPAD_ADD:
        return 'shift+=';
      case KeyCode.KEYCODE_MOVE_HOME:
        return 'home';
      case KeyCode.KEYCODE_MOVE_END:
        return 'end';
      case KeyCode.KEYCODE_PAGE_UP:
        return 'pageup';
      case KeyCode.KEYCODE_PAGE_DOWN:
        return 'pagedown';
      case KeyCode.KEYCODE_DPAD_UP:
        return 'up';
      case KeyCode.KEYCODE_DPAD_DOWN:
        return 'down';
      case KeyCode.KEYCODE_DPAD_LEFT:
        return 'left';
      case KeyCode.KEYCODE_DPAD_RIGHT:
        return 'right';
      default:
        return undefined;
    }
  }

  static substitute(combo: string): string {
    if (combo === 'opt+Tab') return 'cmd+Tab';
    if (combo === 'opt+shift+Tab') return 'cmd+shift+Tab';
    if (combo === 'cmd+ctrl+space') return 'cmd+space';
    return combo;
  }
}
