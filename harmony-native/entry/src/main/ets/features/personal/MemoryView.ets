import { i18n } from '@kit.LocalizationKit';
import { BotsClient } from '../../core/networking/BotsClient';
import {
  MemoryLook,
  MemorySleep,
  PersonalMemory,
  PersonalMemoryPage
} from '../../core/personal/PersonalModels';
import { Palette, Tokens } from '../../design/Tokens';
import { IconButton } from '../../design/Controls';

/**
 * About You — what Alma remembers (`MemoryView.swift` / `MemoryView.kt`):
 * a headline with how much and when it is tidied, the newest things it
 * learned as panels, the long-held ones as a short list, everything behind
 * the "All N" pill with search, edit and forget (the host's
 * `/api/memories*` routes).
 */
@Component
export struct MemoryView {
  client: BotsClient | undefined = undefined;
  dark: boolean = false;
  onClose: (() => void) | undefined = undefined;

  @State private items: PersonalMemory[] = [];
  @State private total: number = 0;
  @State private sleep: MemorySleep = new MemorySleep();
  @State private loaded: boolean = false;
  @State private error: string = '';
  @State private showAll: boolean = false;
  @State private query: string = '';
  @State private searching: boolean = false;
  @State private searchResults: PersonalMemory[] = [];
  @State private searchFailed: boolean = false;
  @State private editing: PersonalMemory | undefined = undefined;
  @State private showEdit: boolean = false;
  @State private draft: string = '';
  @State private busy: boolean = false;
  private zh: boolean = false;
  private searchToken: number = 0;

  aboutToAppear(): void {
    this.zh = i18n.System.getSystemLanguage().toLowerCase().startsWith('zh');
    this.load();
  }

  build() {
    Column() {
      Row({ space: Tokens.spaceSm }) {
        IconButton({
          icon: $r('sys.symbol.chevron_backward'), iconSize: 20, diameter: 36,
          immersive: true,
          dark: this.dark, label: 'Back', onTap: () => {
            if (this.showAll) {
              this.showAll = false;
              this.query = '';
              this.searchResults = [];
            } else {
              this.onClose?.();
            }
          }
        })
        Text(this.showAll ? (this.zh ? '记忆' : 'Memories') : (this.zh ? '关于你' : 'About You'))
          .fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.showAll) {
          IconButton({
            icon: $r('sys.symbol.arrow_clockwise'), iconSize: 18, diameter: 36,
            immersive: true,
            tint: this.secondary(), dark: this.dark, label: this.zh ? '刷新' : 'Refresh',
            onTap: () => { this.load(); }
          })
        }
      }
      .width('100%')
      .padding({ left: Tokens.spaceSm, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceSm })

      if (this.showAll) {
        this.allList()
      } else {
        this.overview()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? Palette.backgroundDark : Palette.background)
    .bindSheet($$this.showEdit, this.editSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: true,
      backgroundColor: this.dark ? Palette.backgroundDark : Palette.background,
      onDisappear: () => { this.editing = undefined; }
    })
  }

  @Builder
  private overview() {
    Scroll() {
      Column({ space: Tokens.spaceSm }) {
        Text(this.headline()).fontSize(Tokens.textBody).fontWeight(FontWeight.Medium).fontColor(this.fg()).width('100%')
        Text(this.tidyLine()).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
        if (!this.loaded) {
          LoadingProgress().width(28).height(28).margin({ top: Tokens.spaceLg })
        } else if (this.total === 0) {
          Text(this.zh ? '告诉 Alma 你在意什么，它会记在这里。' : 'Tell Alma what matters to you and it keeps it here.')
            .fontSize(Tokens.textCaption).fontColor(this.secondary()).padding({ top: Tokens.spaceSm })
        } else {
          ForEach(MemoryLook.recent(this.items), (memory: PersonalMemory) => {
            this.memoryPanel(memory)
          }, (memory: PersonalMemory) => memory.id)
          if (MemoryLook.kept(this.items, MemoryLook.recent(this.items)).length > 0) {
            this.keptPanel(MemoryLook.kept(this.items, MemoryLook.recent(this.items)))
          }
          Button(`${this.zh ? '全部' : 'All'} ${this.total}`)
            .height(40).borderRadius(20)
            .fontSize(Tokens.textBody).fontColor(this.fg()).backgroundColor(Color.Transparent)
            .onClick(() => { this.showAll = true; })
        }
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.secondary())
        }
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }
    .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
  }

  @Builder
  private allList() {
    Column({ space: Tokens.spaceSm }) {
      TextInput({ placeholder: this.zh ? '搜索记忆' : 'Search memories', text: this.query })
        .width('100%').height(40).borderRadius(10)
        .fontColor(this.fg()).backgroundColor(this.card())
        .onChange((value: string) => { this.onQuery(value); })
      if (this.searching) {
        LoadingProgress().width(20).height(20)
      }
      if (this.shownAll().length === 0) {
        Text(this.zh ? '没有匹配的记忆。' : 'No matching memories.')
          .fontSize(Tokens.textBody).fontColor(this.secondary()).padding(Tokens.spaceMd)
      } else {
        Scroll() {
          Column({ space: Tokens.spaceSm }) {
            ForEach(this.shownAll(), (memory: PersonalMemory) => {
              Column({ space: 4 }) {
                Text(memory.content).fontSize(Tokens.textBody).fontColor(this.fg()).width('100%')
                Text(MemoryLook.header(memory)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
              }
              .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceSm)
              .backgroundColor(this.card()).borderRadius(10)
              .onClick(() => { this.beginEdit(memory); })
              .gesture(LongPressGesture().onAction(() => { this.confirmForget(memory); }))
            }, (memory: PersonalMemory) => memory.id)
            if (this.items.length < this.total && this.query.trim().length === 0) {
              Text(this.zh ? `只显示最新的 ${this.items.length} / 共 ${this.total} 条。` : `Showing the newest ${this.items.length} of ${this.total}.`)
                .fontSize(Tokens.textCaption).fontColor(this.secondary())
            }
            if (this.searchFailed) {
              Text(this.zh ? '搜索失败，下面是本地筛选结果。' : 'Search failed; showing local matches.')
                .fontSize(Tokens.textCaption).fontColor(this.secondary())
            }
            Button(this.zh ? '刷新' : 'Refresh')
              .fontSize(Tokens.textCaption).height(34).fontColor(this.secondary()).backgroundColor(Color.Transparent)
              .onClick(() => { this.load(); })
          }.width('100%')
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }
    }
    .width('100%').layoutWeight(1)
    .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm })
  }

  @Builder
  private memoryPanel(memory: PersonalMemory) {
    Column({ space: Tokens.spaceXs }) {
      Text(MemoryLook.header(memory)).fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      Text(memory.content).fontSize(Tokens.textHeadline).fontColor(this.fg()).maxLines(5).width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
    .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private keptPanel(memories: PersonalMemory[]) {
    Column({ space: Tokens.spaceSm }) {
      Text(this.zh ? '一直记得' : 'Always kept').fontSize(Tokens.textCaption).fontColor(this.secondary()).width('100%')
      ForEach(memories, (memory: PersonalMemory) => {
        Text(memory.content).fontSize(Tokens.textBody).fontColor(this.fg()).maxLines(2).width('100%')
          .padding({ top: 6, bottom: 6 })
      }, (memory: PersonalMemory) => memory.id)
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(Tokens.spaceMd)
    .backgroundColor(this.card()).borderRadius(Tokens.radiusCard)
  }

  @Builder
  private editSheet() {
    if (this.editing !== undefined) {
      Column({ space: Tokens.spaceSm }) {
        Text(this.zh ? '编辑记忆' : 'Edit memory').fontSize(Tokens.textTitle).fontWeight(FontWeight.Medium).fontColor(this.fg())
        TextArea({ text: this.draft })
          .width('100%').height(140).borderRadius(10)
          .fontSize(Tokens.textBody).fontColor(this.fg()).backgroundColor(this.card())
          .enabled(!this.busy)
          .onChange((value: string) => { this.draft = value; })
        if (this.error.length > 0) {
          Text(this.error).fontSize(Tokens.textCaption).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
        }
        Row({ space: Tokens.spaceSm }) {
          Button(this.zh ? '忘记' : 'Forget').height(42).layoutWeight(1).borderRadius(12)
            .fontSize(Tokens.textBody).fontColor(this.dark ? Palette.destructiveDark : Palette.destructive)
            .backgroundColor(this.card()).enabled(!this.busy)
            .onClick(() => { this.confirmForget(this.editing as PersonalMemory, true); })
          Button(this.busy ? (this.zh ? '保存中…' : 'Saving…') : (this.zh ? '保存' : 'Save'))
            .height(42).layoutWeight(1).borderRadius(12)
            .fontSize(Tokens.textBody)
            .fontColor(this.dark ? Palette.primaryForegroundDark : Palette.primaryForeground)
            .backgroundColor(this.dark ? Palette.primaryDark : Palette.primary)
            .enabled(!this.busy && this.draft.trim().length > 0 && this.editing !== undefined
              && this.draft.trim() !== (this.editing as PersonalMemory).content)
            .onClick(() => { this.saveEdit(); })
        }.width('100%')
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: Tokens.spaceMd, right: Tokens.spaceMd, top: Tokens.spaceSm, bottom: Tokens.spaceLg })
    }
  }

  private headline(): string {
    if (this.error.length > 0 && this.total === 0 && this.loaded) {
      return this.zh ? '没有可显示的。' : 'Nothing to show.';
    }
    if (!this.loaded) {
      return this.zh ? '关于你' : 'About You';
    }
    if (this.total === 0) {
      return this.zh ? '还没有记住任何东西。' : 'Nothing remembered yet.';
    }
    return this.zh ? `记得 ${this.total} 件事。` : (this.total === 1 ? 'Remembers 1 thing.' : `Remembers ${this.total} things.`);
  }

  private tidyLine(): string {
    if (this.error.length > 0) {
      return this.error;
    }
    const today = MemoryLook.newToday(this.items);
    const added = this.zh
      ? (today === 0 ? '今天没有新记忆' : `今天 +${today}`)
      : (today === 0 ? 'nothing new today' : (today === 1 ? '1 new today' : `${today} new today`));
    if (this.sleep.nextRunDate.length > 0) {
      return this.zh ? `每晚整理，下次 ${this.sleep.nextRunDate}，${added}。` : `Tidied nightly at ${this.sleep.nextRunDate}, ${added}.`;
    }
    return this.zh ? `${added}。` : `${added.charAt(0).toUpperCase()}${added.substring(1)}.`;
  }

  private shownAll(): PersonalMemory[] {
    const q = this.query.trim();
    if (q.length === 0) {
      return this.items;
    }
    // When the full list was loaded, filter it locally as both phone apps do.
    if (this.items.length >= this.total) {
      return this.items.filter((memory: PersonalMemory) => MemoryLook.matches(memory, q));
    }
    // A truncated list asks the host's semantic search (`POST /api/memories/search`).
    return this.searchResults;
  }

  private onQuery(value: string): void {
    this.query = value;
    this.searchFailed = false;
    const q = value.trim();
    const token = ++this.searchToken;
    if (q.length === 0 || this.items.length >= this.total) {
      this.searching = false;
      this.searchResults = [];
      return;
    }
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.searching = true;
    client.searchMemories(q).then((results: PersonalMemory[]) => {
      if (token === this.searchToken) {
        this.searchResults = results;
        this.searching = false;
        this.searchFailed = false;
      }
    }).catch(() => {
      if (token === this.searchToken) {
        this.searching = false;
        this.searchFailed = true;
        this.searchResults = this.items.filter((memory: PersonalMemory) => MemoryLook.matches(memory, q));
      }
    });
  }

  private load(): void {
    const client = this.client;
    if (client === undefined) {
      this.loaded = true;
      this.error = this.zh ? '没有连接到主机。' : 'The personal service is not connected.';
      return;
    }
    this.error = '';
    client.memorySleep().then((sleep: MemorySleep) => { this.sleep = sleep; }).catch(() => {});
    client.memoryPage(300, 0).then((page: PersonalMemoryPage) => {
      this.items = page.items;
      this.total = page.total;
      this.loaded = true;
      if (this.query.trim().length > 0 && page.items.length < page.total) {
        this.onQuery(this.query);
      }
    }).catch((e: Error) => {
      this.loaded = true;
      this.error = e.message;
    });
  }

  private beginEdit(memory: PersonalMemory): void {
    if (this.busy) {
      return;
    }
    this.error = '';
    this.draft = memory.content;
    this.editing = memory;
    this.showEdit = true;
  }

  private saveEdit(): void {
    const memory = this.editing;
    const client = this.client;
    if (memory === undefined || client === undefined || this.busy) {
      return;
    }
    const content = this.draft.trim();
    if (content.length === 0) {
      return;
    }
    this.busy = true;
    this.error = '';
    client.updateMemory(memory.id, content).then((updated: PersonalMemory) => {
      this.busy = false;
      this.items = this.items.map((row: PersonalMemory) => row.id === updated.id ? updated : row);
      this.searchResults = this.searchResults.map((row: PersonalMemory) => row.id === updated.id ? updated : row);
      this.editing = undefined;
      this.showEdit = false;
    }).catch((e: Error) => {
      this.busy = false;
      this.error = e.message;
    });
  }

  private confirmForget(memory: PersonalMemory, fromSheet: boolean = false): void {
    if (this.busy) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: this.zh ? '忘记这条记忆？' : 'Forget this memory?',
      message: memory.content.length > 80 ? `${memory.content.substring(0, 80)}…` : memory.content,
      autoCancel: true,
      primaryButton: { value: this.zh ? '取消' : 'Cancel', action: () => {} },
      secondaryButton: {
        value: this.zh ? '忘记' : 'Forget',
        fontColor: this.dark ? Palette.destructiveDark : Palette.destructive,
        action: () => { this.forget(memory, fromSheet); }
      }
    });
  }

  private forget(memory: PersonalMemory, fromSheet: boolean): void {
    const client = this.client;
    if (client === undefined || this.busy) {
      return;
    }
    const beforeItems = this.items;
    const beforeTotal = this.total;
    const beforeResults = this.searchResults;
    this.busy = true;
    this.error = '';
    this.items = this.items.filter((row: PersonalMemory) => row.id !== memory.id);
    this.total = Math.max(0, this.total - 1);
    this.searchResults = this.searchResults.filter((row: PersonalMemory) => row.id !== memory.id);
    if (fromSheet) {
      this.editing = undefined;
      this.showEdit = false;
    }
    client.deleteMemory(memory.id).then(() => {
      this.busy = false;
      this.load();
    }).catch((e: Error) => {
      // Put the row back, as both clients do on a failed forget.
      this.items = beforeItems;
      this.total = beforeTotal;
      this.searchResults = beforeResults;
      this.busy = false;
      this.error = e.message;
    });
  }

  private fg(): string {
    return this.dark ? Palette.foregroundDark : Palette.foreground;
  }

  private secondary(): string {
    return this.dark ? Palette.mutedForegroundDark : Palette.mutedForeground;
  }

  private card(): string {
    return this.dark ? '#242429' : '#f6f6f8';
  }
}
