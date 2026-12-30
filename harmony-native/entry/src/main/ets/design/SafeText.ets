import { resourceManager } from '@kit.LocalizationKit';

/** Reads a localized resource without letting a bad id take down a screen. */
export function resourceText(manager: resourceManager.ResourceManager | undefined, resource: Resource, fallback: string): string {
  if (manager === undefined) return fallback;
  try {
    return manager.getStringSync(resource.id) ?? fallback;
  } catch (_) {
    return fallback;
  }
}

/** Reads a localized resource by id, matching the numeric API 11 signature. */
export function resourceIdText(manager: resourceManager.ResourceManager | undefined, id: number, fallback: string): string {
  if (manager === undefined) return fallback;
  try {
    return manager.getStringSync(id) ?? fallback;
  } catch (_) {
    return fallback;
  }
}
