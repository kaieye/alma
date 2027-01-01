import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { OutboxEntry, SendOutbox } from '../../core/chat/SendOutbox';
import { Logger } from '../../platform/Logger';

/** The single persisted map, plus old-scope tombstones that block stale files. */
class ChatOutboxIndex {
  scopes: Map<string, OutboxEntry[]> = new Map<string, OutboxEntry[]>();
  aliases: Map<string, string> = new Map<string, string>();
}

/** Write before clearing the composer so an app kill can recover a pending send. */
export class ChatOutboxStore {
  private static readonly ALIASES_KEY: string = '__aliases';
  private static readonly scopeGenerations: Map<string, number> = new Map<string, number>();
  private path: string = '';
  private scope: string = '';
  private generation: number = 0;

  open(context: common.Context | undefined, hostId: string, threadId: string): OutboxEntry[] {
    this.path = '';
    this.scope = '';
    this.generation = 0;
    const scope = SendOutbox.scope(hostId, threadId);
    if (context === undefined || scope.length === 0) {
      return [];
    }
    try {
      const path = ChatOutboxStore.indexPath(context);
      const index = ChatOutboxStore.readIndex(path);
      if (index === undefined) {
        Logger.warn('Could not read the chat outbox index');
        return [];
      }
      this.path = path;
      this.scope = scope;
      this.generation = ChatOutboxStore.currentGeneration(scope);

      // A current indexed value wins over a leftover legacy file. Removing
      // that file here is safe because the index already owns the data.
      const indexed = index.scopes.get(scope);
      if (indexed !== undefined) {
        ChatOutboxStore.removeLegacy(path, scope);
        ChatOutboxStore.persistAliasCleanup(path, index);
        return indexed;
      }

      // A rename tombstone must win over a legacy file. The old file may have
      // survived a process kill after the atomic index replacement.
      if (index.aliases.has(scope)) {
        if (ChatOutboxStore.legacyExists(path, scope)) {
          ChatOutboxStore.removeLegacy(path, scope);
          if (ChatOutboxStore.legacyExists(path, scope)) return [];
        }
        index.aliases.delete(scope);
        ChatOutboxStore.persistAliasCleanup(path, index);
      }

      const legacy = ChatOutboxStore.readLegacy(path, scope);
      if (legacy.length > 0) {
        index.scopes.set(scope, legacy);
        if (!ChatOutboxStore.writeIndex(path, index)) {
          Logger.warn('Could not migrate the chat outbox');
        } else {
          ChatOutboxStore.removeLegacy(path, scope);
        }
      }
      return legacy;
    } catch (_) {
      Logger.warn('Could not open the chat outbox');
      return [];
    }
  }

  /** Atomically rekeys a draft's sends while preserving each send id. */
  static rename(context: common.Context | undefined, hostId: string, fromThreadId: string, toThreadId: string): boolean {
    if (fromThreadId === toThreadId) return true;
    const from = SendOutbox.scope(hostId, fromThreadId);
    const to = SendOutbox.scope(hostId, toThreadId);
    if (context === undefined || from.length === 0 || to.length === 0) return false;
    try {
      const path = ChatOutboxStore.indexPath(context);
      const index = ChatOutboxStore.readIndex(path);
      if (index === undefined) {
        Logger.warn('Could not read the chat outbox index');
        return false;
      }

      const indexedMoved = index.scopes.get(from);
      if (indexedMoved === undefined && index.aliases.has(from)) {
        // An earlier rename already moved this scope. A leftover legacy file
        // remains tombstoned; once it is gone, the scope can be reused.
        // The original rename already committed, so invalidate old handles
        // even if this call cannot persist cleanup of the stale alias.
        ChatOutboxStore.bumpGeneration(from);
        if (ChatOutboxStore.legacyExists(path, from)) {
          ChatOutboxStore.removeLegacy(path, from);
          if (ChatOutboxStore.legacyExists(path, from)) return true;
        }
        index.aliases.delete(from);
        ChatOutboxStore.writeIndex(path, index);
        return true;
      }
      index.aliases.delete(from);
      const moved = indexedMoved ?? ChatOutboxStore.readLegacy(path, from);
      if (moved.length === 0) {
        ChatOutboxStore.persistAliasCleanup(path, index);
        ChatOutboxStore.bumpGeneration(from);
        return true;
      }

      const indexedExisting = index.scopes.get(to);
      const existing = indexedExisting ?? (index.aliases.has(to) && ChatOutboxStore.legacyExists(path, to)
        ? [] : ChatOutboxStore.readLegacy(path, to));
      index.scopes.set(to, SendOutbox.merge(existing, moved));
      index.scopes.delete(from);
      const oldAliases: string[] = [];
      for (const pair of Array.from(index.aliases.entries())) {
        if (pair[1] === from) oldAliases.push(pair[0]);
      }
      for (const oldScope of oldAliases) {
        if (ChatOutboxStore.legacyExists(path, oldScope)) index.aliases.set(oldScope, to);
        else index.aliases.delete(oldScope);
      }
      // Keep an on-disk tombstone only while the source legacy file exists.
      // The generation bump below protects already-open stores in this process.
      if (ChatOutboxStore.legacyExists(path, from)) index.aliases.set(from, to);
      else index.aliases.delete(from);
      if (!ChatOutboxStore.writeIndex(path, index)) return false;
      ChatOutboxStore.bumpGeneration(from);
      ChatOutboxStore.removeLegacy(path, from);
      ChatOutboxStore.removeLegacy(path, to);
      ChatOutboxStore.persistAliasCleanup(path, index);
      return true;
    } catch (_) {
      Logger.warn('Could not rename the chat outbox');
      return false;
    }
  }

  save(entries: OutboxEntry[]): boolean {
    if (this.path.length === 0 || this.scope.length === 0) {
      return false;
    }
    if (this.generation !== ChatOutboxStore.currentGeneration(this.scope)) return false;
    const index = ChatOutboxStore.readIndex(this.path);
    if (index === undefined) {
      Logger.warn('Could not read the chat outbox index');
      return false;
    }
    if (entries.length === 0) {
      index.scopes.delete(this.scope);
      // If an old file remains, keep a tombstone in the same commit as the
      // deletion so a kill before cleanup cannot resurrect it on next open.
      if (ChatOutboxStore.legacyExists(this.path, this.scope) && !index.aliases.has(this.scope)) {
        index.aliases.set(this.scope, this.scope);
      } else if (!ChatOutboxStore.legacyExists(this.path, this.scope)) {
        index.aliases.delete(this.scope);
      }
    } else {
      // A current-generation store is a fresh owner of this reusable scope.
      // Its indexed entries win over any leftover old file and cleanup follows.
      index.aliases.delete(this.scope);
      index.scopes.set(this.scope, entries);
    }
    if (!ChatOutboxStore.writeIndex(this.path, index)) return false;
    ChatOutboxStore.removeLegacy(this.path, this.scope);
    ChatOutboxStore.persistAliasCleanup(this.path, index);
    return true;
  }

  private static currentGeneration(scope: string): number {
    return ChatOutboxStore.scopeGenerations.get(scope) ?? 0;
  }

  private static bumpGeneration(scope: string): void {
    ChatOutboxStore.scopeGenerations.set(scope, ChatOutboxStore.currentGeneration(scope) + 1);
  }

  private static persistAliasCleanup(path: string, index: ChatOutboxIndex): void {
    const stale: string[] = [];
    for (const scope of index.aliases.keys()) {
      if (!ChatOutboxStore.legacyExists(path, scope)) stale.push(scope);
    }
    if (stale.length === 0) return;
    for (const scope of stale) index.aliases.delete(scope);
    ChatOutboxStore.writeIndex(path, index);
  }

  private static indexPath(context: common.Context): string {
    const dir = `${context.filesDir}/chat-outbox`;
    try {
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
    } catch (_) {
      throw new Error('Could not create the chat outbox directory.');
    }
    return `${dir}/outbox.json`;
  }

  /** `undefined` means corrupt or unreadable; callers must not overwrite it. */
  private static readIndex(path: string): ChatOutboxIndex | undefined {
    try {
      if (!fileIo.accessSync(path)) return new ChatOutboxIndex();
      const raw = JSON.parse(fileIo.readTextSync(path)) as Object;
      if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
      const record = raw as Record<string, Object>;
      const index = new ChatOutboxIndex();
      for (const key of Object.keys(record)) {
        const value = record[key];
        if (key === ChatOutboxStore.ALIASES_KEY) {
          if (value === null || typeof value !== 'object' || Array.isArray(value)) return undefined;
          const aliases = value as Record<string, Object>;
          for (const from of Object.keys(aliases)) {
            const to = aliases[from];
            if (typeof to !== 'string' || to.length === 0) return undefined;
            index.aliases.set(from, to);
          }
        } else {
          if (!Array.isArray(value)) return undefined;
          index.scopes.set(key, SendOutbox.decode(JSON.stringify(value)));
        }
      }
      return index;
    } catch (_) {
      return undefined;
    }
  }

  private static readLegacy(path: string, scope: string): OutboxEntry[] {
    const dir = path.substring(0, path.lastIndexOf('/'));
    const legacyPath = `${dir}/${scope}`;
    try {
      return fileIo.accessSync(legacyPath) ? SendOutbox.decode(fileIo.readTextSync(legacyPath)) : [];
    } catch (_) {
      return [];
    }
  }

  private static legacyExists(path: string, scope: string): boolean {
    const dir = path.substring(0, path.lastIndexOf('/'));
    const legacyPath = `${dir}/${scope}`;
    try {
      return fileIo.accessSync(legacyPath);
    } catch (_) {
      return true;
    }
  }

  private static removeLegacy(path: string, scope: string): void {
    const dir = path.substring(0, path.lastIndexOf('/'));
    const legacyPath = `${dir}/${scope}`;
    try {
      if (fileIo.accessSync(legacyPath)) fileIo.unlinkSync(legacyPath);
    } catch (_) {
      Logger.warn('Could not remove a migrated chat outbox file');
    }
  }

  private static writeIndex(path: string, index: ChatOutboxIndex): boolean {
    const next = `${path}.tmp`;
    try {
      const value: Record<string, Object> = {};
      for (const pair of Array.from(index.scopes.entries())) {
        value[pair[0]] = JSON.parse(SendOutbox.encode(pair[1])) as Object;
      }
      if (index.aliases.size > 0) {
        const aliases: Record<string, Object> = {};
        for (const pair of Array.from(index.aliases.entries())) aliases[pair[0]] = pair[1];
        value[ChatOutboxStore.ALIASES_KEY] = aliases;
      }
      const json = JSON.stringify(value);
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
      fileIo.renameSync(next, path);
      return true;
    } catch (_) {
      Logger.warn('Could not save the chat outbox');
      return false;
    }
  }
}
