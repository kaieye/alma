import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { OutboxEntry, SendOutbox } from '../../core/chat/SendOutbox';
import { Logger } from '../../platform/Logger';

/** Write before clearing the composer so an app kill can recover a pending send. */
export class ChatOutboxStore {
  private path: string = '';

  open(context: common.Context | undefined, hostId: string, threadId: string): OutboxEntry[] {
    this.path = '';
    const scope = SendOutbox.scope(hostId, threadId);
    if (context === undefined || scope.length === 0) {
      return [];
    }
    const path = `${context.filesDir}/chat-outbox/${scope}`;
    try {
      const dir = path.substring(0, path.lastIndexOf('/'));
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
      this.path = path;
      return fileIo.accessSync(path) ? SendOutbox.decode(fileIo.readTextSync(path)) : [];
    } catch (_) {
      Logger.warn('Could not open the chat outbox');
      return [];
    }
  }

  save(entries: OutboxEntry[]): boolean {
    if (this.path.length === 0) {
      return false;
    }
    const next = `${this.path}.tmp`;
    try {
      const json = SendOutbox.encode(entries);
      if (json === '[]') {
        if (fileIo.accessSync(this.path)) {
          fileIo.unlinkSync(this.path);
        }
        return true;
      }
      const file = fileIo.openSync(next, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        const bytes = new util.TextEncoder().encodeInto(json);
        if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) {
          throw new Error('Incomplete outbox write');
        }
        fileIo.fsyncSync(file.fd);
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.renameSync(next, this.path);
      return true;
    } catch (_) {
      Logger.warn('Could not save the chat outbox');
      return false;
    }
  }
}
