import { Want } from '@kit.AbilityKit';

/** Static launcher shortcuts declared in module.json5. */
export class Shortcuts {
  static readonly PARAMETER: string = 'almaShortcut';

  static action(want: Want): string | undefined {
    const value = want.parameters?.[Shortcuts.PARAMETER];
    if (typeof value !== 'string') {
      return undefined;
    }
    switch (value) {
      case 'newChat':
      case 'voiceChat':
      case 'personalChat':
      case 'agents':
        return value;
      default:
        return undefined;
    }
  }
}
