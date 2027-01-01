import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Logger } from '../../platform/Logger';
import { ProjectOrder } from '../../core/threads/ProjectOrder';

/**
 * This phone's choices for the thread list: which layout it shows, how each
 * layout sorts, which cards are folded and which are shown in full.
 *
 * The keys are the ones both other clients keep (`threads.layout`,
 * `threads.sort.projects`, `threads.sort.gtd`, `threads.collapsedProjects`),
 * so a reader looking for a saved choice finds it under the same name.
 */
export class ListPrefs {
  private static readonly STORE: string = 'alma.threads';
  private static readonly LAYOUT_KEY: string = 'threads.layout';
  private static readonly PROJECTS_SORT_KEY: string = 'threads.sort.projects';
  private static readonly GTD_SORT_KEY: string = 'threads.sort.gtd';
  private static readonly COLLAPSED_KEY: string = 'threads.collapsedProjects';

  /** What the list was left holding, loaded once before the first frame. */
  layout: string = 'recents';
  projectsSort: string = '';
  gtdSort: string = '';
  collapsed: string[] = [];
  phoneUse: string = 'computer';
  launchPage: string = 'home';
  personalHome: boolean = true;
  /** This phone's own project order for the paired computer; empty follows it. */
  phoneProjectOrder: string[] = [];

  private store: preferences.Preferences | undefined = undefined;

  private async opened(context: common.Context): Promise<preferences.Preferences | undefined> {
    try {
      if (this.store === undefined) {
        this.store = await preferences.getPreferences(context, ListPrefs.STORE);
      }
      return this.store;
    } catch (e) {
      Logger.warn('list preferences unavailable');
      return undefined;
    }
  }

  async load(context: common.Context): Promise<void> {
    const store = await this.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      this.layout = String(store.getSync(ListPrefs.LAYOUT_KEY, 'recents'));
      this.projectsSort = String(store.getSync(ListPrefs.PROJECTS_SORT_KEY, ''));
      this.gtdSort = String(store.getSync(ListPrefs.GTD_SORT_KEY, ''));
      this.phoneUse = String(store.getSync('phone.use', 'computer'));
      this.launchPage = String(store.getSync('launch.page', 'home'));
      this.personalHome = String(store.getSync('home.personal', 'true')) !== 'false';
      const raw = String(store.getSync(ListPrefs.COLLAPSED_KEY, ''));
      const ids: string[] = [];
      if (raw.length > 0) {
        for (const id of raw.split(',')) {
          if (id.length > 0) {
            ids.push(id);
          }
        }
      }
      this.collapsed = ids;
    } catch (e) {
      Logger.warn('list preferences unreadable');
    }
  }

  shownFor(id: string): string | undefined {
    try {
      const value = this.store?.getSync(`launch.shown.${id}`, '');
      return value === 'alma' || value === 'both' || value === 'herdr' ? value : undefined;
    } catch (e) {
      return undefined;
    }
  }

  /** The last herdr pane opened on one paired computer, used by cold launch. */
  lastHerdrPaneFor(id: string): string {
    try {
      return String(this.store?.getSync(`launch.lastAgentPage.${id}`, '') ?? '');
    } catch (e) {
      return '';
    }
  }

  async setLastHerdrPane(context: common.Context, id: string, paneID: string): Promise<void> {
    const key = `launch.lastAgentPage.${id}`;
    if (this.lastHerdrPaneFor(id) !== paneID) {
      await this.put(context, key, paneID);
    }
  }

  async setShown(context: common.Context, id: string, value: string): Promise<void> {
    if (this.shownFor(id) !== value) {
      await this.put(context, `launch.shown.${id}`, value);
    }
  }

  async setPhoneUse(context: common.Context, value: string): Promise<void> {
    this.phoneUse = value;
    await this.put(context, 'phone.use', value);
  }

  async setLaunchPage(context: common.Context, value: string): Promise<void> {
    this.launchPage = value;
    await this.put(context, 'launch.page', value);
  }

  async setLayout(context: common.Context, key: string): Promise<void> {
    this.layout = key;
    await this.put(context, ListPrefs.LAYOUT_KEY, key);
  }

  async setProjectsSort(context: common.Context, raw: string): Promise<void> {
    this.projectsSort = raw;
    await this.put(context, ListPrefs.PROJECTS_SORT_KEY, raw);
  }

  async setGtdSort(context: common.Context, raw: string): Promise<void> {
    this.gtdSort = raw;
    await this.put(context, ListPrefs.GTD_SORT_KEY, raw);
  }

  async setCollapsed(context: common.Context, ids: string[]): Promise<void> {
    this.collapsed = ids.slice();
    await this.put(context, ListPrefs.COLLAPSED_KEY, ids.join(','));
  }

  /** `threads.projectOrder.<pairingId>` — the phone's own project order. */
  phoneProjectOrderFor(pairingId: string): string[] {
    try {
      return ProjectOrder.decode(String(this.store?.getSync(ProjectOrder.key(pairingId), '') ?? ''));
    } catch (e) {
      return [];
    }
  }

  /** Saves the phone's order, or drops it (`null`) to follow the computer. */
  async setPhoneProjectOrder(context: common.Context, pairingId: string, ids: string[] | undefined): Promise<void> {
    this.phoneProjectOrder = ids === undefined ? [] : ids.slice();
    await this.put(context, ProjectOrder.key(pairingId), ids === undefined ? '' : ProjectOrder.encode(ids));
  }

  private async put(context: common.Context, key: string, value: string): Promise<void> {
    const store = await this.opened(context);
    if (store === undefined) {
      return;
    }
    try {
      await store.put(key, value);
      await store.flush();
    } catch (e) {
      Logger.warn(`could not record ${key}`);
    }
  }
}
