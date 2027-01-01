/** Root destinations selected by PhoneUse and LaunchPage on iOS and Android. */
export class ThreadHome {
  static useChoices(): string[] {
    return ['computer', 'both', 'alma', 'herdr'];
  }

  static useTitle(value: string): string {
    switch (value) {
      case 'both': return 'Alma and herdr';
      case 'alma': return 'Alma only';
      case 'herdr': return 'herdr only';
      default: return 'Same as computer';
    }
  }

  static launchTitle(value: string): string {
    switch (value) {
      case 'chats': return 'Chats';
      case 'herdr': return 'herdr';
      default: return 'Alma';
    }
  }

  static shown(use: string, settingsKnown: boolean, alma: boolean, herdr: boolean,
    herdrAvailable: boolean | undefined): string | undefined {
    if (use === 'alma') {
      return 'alma';
    }
    if (use === 'both' || use === 'herdr') {
      alma = use === 'both';
      herdr = true;
    } else if (!settingsKnown) {
      return undefined;
    }
    if (!herdr || herdrAvailable === false) {
      return 'alma';
    }
    if (herdrAvailable === undefined) {
      return undefined;
    }
    return alma ? 'both' : 'herdr';
  }

  static landing(shown: string, launch: string, personal: boolean, wide: boolean, switchedHost: boolean): string {
    // iOS treats a herdr launch choice as the normal home when this phone is
    // set to Alma only; it must not fall through to the chat list.
    const effectiveLaunch = shown === 'alma' && launch === 'herdr' ? 'home' : launch;
    if (shown === 'herdr' || (shown === 'both' && effectiveLaunch === 'herdr' && !switchedHost)) {
      return 'herdr';
    }
    return switchedHost || effectiveLaunch === 'chats' || !personal || wide ? 'chats' : 'home';
  }
}

/** The ability forwards system Back to the same action as the active page. */
export class ThreadHomeBack {
  handle: (() => boolean) | undefined = undefined;
}
