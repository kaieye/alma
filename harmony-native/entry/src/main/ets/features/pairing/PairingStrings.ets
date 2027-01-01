/**
 * Copy shown by the pairing screens, in the app's two languages.
 *
 * Every string is the one the iOS client shows (the English value *is* the
 * key there) with the `zh-Hans` value from
 * `ios-native/Alma/Resources/zh-Hans.lproj/Localizable.strings`. Keeping them
 * together here is the first cut: when the locale plumbing lands these move to
 * `resources/base/element/string.json` + `resources/zh_CN/…` and resource
 * qualifiers pick one, so add nothing to this file that the platform can
 * already resolve.
 */
export class PairingStrings {
  static switcherTitle(zh: boolean): string {
    return zh ? '选择设备' : 'Choose a Device';
  }

  /** Title: first launch vs opened from Settings to add another host. */
  static title(firstRun: boolean, zh: boolean): string {
    if (firstRun) {
      return 'Alma';
    }
    return zh ? '添加设备' : 'Add a Device';
  }

  static subtitle(firstRun: boolean, zh: boolean): string {
    if (firstRun) {
      return zh ? '把电脑上的 Agent 装进口袋。' : "Your computer's agent, in your pocket.";
    }
    // Harmony has the title switcher as well as the Settings device list, so
    // use iOS's wording for the entry point users can reach from this screen.
    return zh ? '在对话列表的标题处切换设备。' : 'Switch between your devices from the title of your chats.';
  }

  static scanButton(zh: boolean): string {
    return zh ? '扫描二维码' : 'Scan QR code';
  }

  static pasteButton(zh: boolean): string {
    return zh ? '粘贴配对链接' : 'Paste a pairing link';
  }

  static hint(zh: boolean): string {
    return zh ? '在电脑上打开 Alma → 设置 → 远程访问。' : 'On your computer, open Alma → Settings → Remote Access.';
  }

  static pasteTitle(zh: boolean): string {
    return zh ? '粘贴配对链接' : 'Paste pairing link';
  }

  static pastePlaceholder(): string {
    // Untranslated on both clients.
    return 'alma://connect?…';
  }

  static connect(zh: boolean): string {
    return zh ? '连接' : 'Connect';
  }

  static cancel(zh: boolean): string {
    return zh ? '取消' : 'Cancel';
  }

  static ok(zh: boolean): string {
    return zh ? '好' : 'OK';
  }

  static cannotPair(zh: boolean): string {
    return zh ? '无法配对' : "Couldn't pair";
  }

  static notAPairingLink(zh: boolean): string {
    return zh ? '这不是 Alma 配对链接。' : "That isn't an Alma pairing link.";
  }

  /** Scan Kit could not open, or the user backed out of it. */
  static scanUnavailable(zh: boolean): string {
    return zh ? '无法打开扫码，请改为粘贴配对链接。' : 'Scanning is unavailable. Paste the pairing link instead.';
  }

  static scanFailed(zh: boolean): string {
    return zh ? '扫码失败，请重试。' : 'Scanning failed. Try again.';
  }

  static confirmTitle(zh: boolean): string {
    return zh ? '要把 Alma 连接到这台电脑吗？' : 'Connect Alma to this computer?';
  }

  static endToEnd(zh: boolean): string {
    return zh ? '端到端加密。' : 'End-to-end encrypted.';
  }

  static notEndToEnd(zh: boolean): string {
    return zh ? '未进行端到端加密。' : 'Not end-to-end encrypted.';
  }
}
