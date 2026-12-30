import {
  AppSettings,
  CodingAgent,
  DesktopUpdate,
  PluginCommandInfo,
  PromptInfo
} from '../../core/settings/AppSettings';
import { ApiRawResponse, ProviderConfig, ProviderModelRow, SkillInfo, ProviderTestResult, UpdateCheckResult, TrashedThread } from '../../core/networking/AlmaApi';
import { Pairing } from '../pairing/Pairing';

/**
 * Everything the Settings pages ask the shell to do.
 *
 * The shell owns the API client and the connection; the Settings screens only
 * hold view state. One object is passed down instead of two dozen callbacks,
 * so adding a page does not churn the component's constructor.
 */
export class SettingsHandlers {
  // --- devices -----------------------------------------------------------
  /** Every pairing this phone holds. */
  loadPairings: (() => Promise<Pairing[]>) | undefined = undefined;
  /** Forgets one pairing; the shell closes Settings if it was the active one. */
  forgetPairing: ((id: string) => void) | undefined = undefined;
  /** Opens the pairing page to add another host. */
  addDevice: (() => void) | undefined = undefined;

  // --- providers ---------------------------------------------------------
  loadProviders: (() => Promise<ProviderConfig[]>) | undefined = undefined;
  createProvider: ((name: string, type: string, apiKey: string, baseURL: string) => Promise<boolean>) | undefined = undefined;
  deleteProvider: ((id: string) => Promise<boolean>) | undefined = undefined;
  updateProvider: ((id: string, patch: Record<string, Object>) => Promise<boolean>) | undefined = undefined;
  /** Replaces a provider's enabled model ids (and, when given, its full list). */
  setProviderModels: ((id: string, modelIds: string[], available?: Record<string, Object>[]) => Promise<boolean>) | undefined = undefined;
  /** Loads one provider's models, with `enabled` set for the provider's choices. */
  loadProviderModels: ((provider: ProviderConfig) => Promise<ProviderModelRow[]>) | undefined = undefined;
  fetchProviderModels: ((id: string) => Promise<string | undefined>) | undefined = undefined;
  testProvider: ((id: string, modelId?: string) => Promise<ProviderTestResult>) | undefined = undefined;

  // --- skills ------------------------------------------------------------
  loadSkills: (() => Promise<SkillInfo[]>) | undefined = undefined;
  setSkillEnabled: ((id: string, enabled: boolean) => Promise<boolean>) | undefined = undefined;

  // --- settings document -------------------------------------------------
  loadSettings: (() => Promise<AppSettings | undefined>) | undefined = undefined;
  saveSettings: ((patch: Record<string, Object>) => Promise<AppSettings | undefined>) | undefined = undefined;
  /** PUT /api/settings `skillExtraction.<key>`. */
  setSkillExtraction: ((key: string, on: boolean) => Promise<boolean>) | undefined = undefined;

  // --- coding agents -----------------------------------------------------
  loadCodingAgents: (() => Promise<CodingAgent[] | undefined>) | undefined = undefined;
  updateCodingAgents: ((kinds: string[]) => Promise<CodingAgent[]>) | undefined = undefined;

  // --- recently deleted --------------------------------------------------
  loadTrash: (() => Promise<TrashedThread[]>) | undefined = undefined;
  restoreThread: ((id: string) => Promise<boolean>) | undefined = undefined;
  purgeThread: ((id: string) => Promise<boolean>) | undefined = undefined;

  // --- composer prompt sources (GET /api/prompts, /api/plugins/commands) ---
  loadPrompts: (() => Promise<PromptInfo[]>) | undefined = undefined;
  loadPluginCommands: (() => Promise<PluginCommandInfo[]>) | undefined = undefined;

  // --- computer update ---------------------------------------------------
  loadDesktopUpdate: (() => Promise<DesktopUpdate | undefined>) | undefined = undefined;
  checkDesktopUpdate: (() => Promise<UpdateCheckResult>) | undefined = undefined;
  downloadDesktopUpdate: (() => Promise<boolean>) | undefined = undefined;
  installDesktopUpdate: (() => Promise<string>) | undefined = undefined;

  // --- optional reporting and shared pages ------------------------------
  /** A paired-host HTTP request that preserves 400/404 for old hosts. */
  requestApi: ((method: string, path: string, jsonBody: string | undefined) => Promise<ApiRawResponse>) | undefined = undefined;
}
