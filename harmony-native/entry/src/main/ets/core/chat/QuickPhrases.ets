import { preferences } from '@kit.ArkData';
import { Palette, Tokens } from '../../design/Tokens';

/**
 * Phone-local quick replies and the geometry used by the Send hold gesture.
 * Default phrases are supplied by the caller so the app can use its localized
 * resources without this model owning user-visible copy.
 */
export class QuickPhrases {
  static readonly KEY: string = 'composer.quickPhrases';
  static readonly SENDS_KEY: string = 'composer.quickPhrases.sends';
  static readonly LIMIT: number = 8;
  static readonly ROW_HEIGHT: number = 44;
  static readonly DEAD_ZONE: number = 12;
  static readonly GEARING: number = 2;
  static readonly BOW: number = 34;

  private readonly store: preferences.Preferences;

  constructor(store: preferences.Preferences) {
    this.store = store;
  }

  /** Both phones' starting list, localized by the caller. */
  static defaults(localize: (english: string) => string): string[] {
    return [
      localize('Continue'),
      localize('OK, go ahead'),
      localize('Commit and push'),
      localize('Explain that again, simpler'),
      localize("Stop, don't change anything yet"),
      localize('Thanks!')
    ];
  }

  /** The saved phrases, or the localized defaults before the list is edited. */
  phrases(defaults: string[]): string[] {
    try {
      return QuickPhrases.decode(String(this.store.getSync(QuickPhrases.KEY, '')), defaults);
    } catch (_) {
      return defaults.slice();
    }
  }

  /** Replaces the stored list; `undefined` restores caller-supplied defaults. */
  async setPhrases(phrases: string[] | undefined): Promise<void> {
    try {
      if (phrases === undefined) {
        await this.store.delete(QuickPhrases.KEY);
      } else {
        await this.store.put(QuickPhrases.KEY, QuickPhrases.encode(phrases));
      }
      await this.store.flush();
    } catch (e) {
      throw new Error(e instanceof Error ? e.message : 'Could not save quick phrases.');
    }
  }

  /** Whether selecting a phrase sends it immediately instead of filling the field. */
  sendsRightAway(): boolean {
    try {
      return this.store.getSync(QuickPhrases.SENDS_KEY, false) === true;
    } catch (_) {
      return false;
    }
  }

  async setSendsRightAway(value: boolean): Promise<void> {
    try {
      await this.store.put(QuickPhrases.SENDS_KEY, value);
      await this.store.flush();
    } catch (e) {
      throw new Error(e instanceof Error ? e.message : 'Could not save quick phrase preference.');
    }
  }

  static decode(raw: string | undefined, defaults: string[]): string[] {
    if (raw === undefined || raw.length === 0) {
      return defaults.slice();
    }
    return raw.split('\n').map((phrase: string) => phrase.trim()).filter((phrase: string) => phrase.length > 0);
  }

  static encode(phrases: string[]): string {
    return phrases.map((phrase: string) => phrase.replace(/\r?\n/g, ' ').trim())
      .filter((phrase: string) => phrase.length > 0).join('\n');
  }

  /** Phrase under a thumb rising `rise` units, or undefined in the dead zone. */
  static index(rise: number, count: number): number | undefined {
    if (count <= 0 || rise <= QuickPhrases.DEAD_ZONE) {
      return undefined;
    }
    const index = Math.floor(((rise - QuickPhrases.DEAD_ZONE) * QuickPhrases.GEARING) / QuickPhrases.ROW_HEIGHT);
    return Math.min(index, count - 1);
  }

  /** Leftward bow for one row of the phrase arc. */
  static bowOffset(index: number, count: number): number {
    if (count <= 1) {
      return 0;
    }
    return -QuickPhrases.BOW * Math.sin(Math.PI * (index + 1) / (count + 1));
  }
}

/**
 * Presentational arc for a parent composer that owns the press/slide/release
 * gesture. Pass the localized phrase list and selected row; the component has
 * no independent gesture recognizer and therefore cannot steal TextArea input.
 */
@Component
export struct QuickPhraseArc {
  @Prop phrases: string[] = [];
  @Prop selectedIndex: number = -1;
  @Prop dark: boolean = false;
  @Prop open: boolean = false;

  private visible(): string[] {
    return this.phrases.slice(0, QuickPhrases.LIMIT);
  }

  build() {
    Column({ space: Tokens.spaceSm }) {
      if (this.open) {
        ForEach(this.visible(), (phrase: string, index: number) => {
          Row() {
            Text(phrase)
              .fontSize(Tokens.textBody)
              .fontColor(index === this.selectedIndex
                ? (this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
                : (this.dark ? Palette.foregroundDark : Palette.foreground))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .height(36)
          .padding({ left: 14, right: 14 })
          .backgroundColor(index === this.selectedIndex
            ? (this.dark ? Palette.primaryDark : Palette.primary)
            : (this.dark ? Palette.pillDark : Palette.pill))
          .borderRadius(18)
          .border({ width: 0.5, color: this.dark ? Palette.borderDark : Palette.border })
          .translate({ x: QuickPhrases.bowOffset(index, this.visible().length), y: 0 })
        }, (_phrase: string, index: number) => `quick-phrase-${index}`)
      }
    }
    .alignItems(HorizontalAlign.End)
    .width('100%')
  }
}
