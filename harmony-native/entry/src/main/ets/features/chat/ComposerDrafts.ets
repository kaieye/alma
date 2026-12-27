import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { Logger } from '../../platform/Logger';

/** Unsent text is local to one pairing and one thread, as on iOS and Android. */
export class ComposerDrafts {
  private path: string = '';
  private pending: string | undefined = undefined;
  private timer: number = -1;

  open(context: common.Context | undefined, hostId: string, threadId: string): string {
    this.flush();
    this.path = '';
    if (context === undefined || hostId.length === 0 || threadId.length === 0) {
      return '';
    }
    try {
      const directory = `${context.filesDir}/composer-drafts/host-${encodeURIComponent(hostId)}`;
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory, true);
      }
      this.path = `${directory}/thread-${encodeURIComponent(threadId)}.txt`;
      return fileIo.accessSync(this.path) ? fileIo.readTextSync(this.path) : '';
    } catch (e) {
      Logger.warn('could not load the composer draft');
      return '';
    }
  }

  save(text: string): void {
    if (this.path.length === 0) {
      return;
    }
    this.pending = text;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
    }
    this.timer = setTimeout(() => { this.flush(); }, 350);
  }

  flush(): void {
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    const text = this.pending;
    this.pending = undefined;
    if (text === undefined) {
      return;
    }
    try {
      if (text.trim().length === 0) {
        if (fileIo.accessSync(this.path)) {
          fileIo.unlinkSync(this.path);
        }
        return;
      }
      const next = `${this.path}.tmp`;
      const file = fileIo.openSync(next, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        const bytes = new util.TextEncoder().encodeInto(text);
        if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) {
          throw new Error('Incomplete draft write');
        }
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(next, this.path);
    } catch (e) {
      Logger.warn('could not save the composer draft');
    }
  }
}
