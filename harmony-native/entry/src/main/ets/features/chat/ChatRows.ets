import { ChatMessageDto } from '../../core/networking/AlmaApi';

/** Keeps the lazy list in sync with the ledger while preserving the send key. */
export class ChatRows implements IDataSource {
  private rows: ChatMessageDto[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): ChatMessageDto {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((current: DataChangeListener) => current !== listener);
  }

  replace(rows: ChatMessageDto[]): void {
    const previous = this.rows;
    this.rows = rows;
    const length = Math.min(previous.length, rows.length);
    const changes: DataOperation[] = [];
    for (let index = 0; index < length; index++) {
      if (previous[index].sendKey() !== rows[index].sendKey()) {
        for (const listener of this.listeners) {
          listener.onDatasetChange([{ type: DataOperationType.RELOAD }]);
        }
        return;
      }
      if (previous[index] !== rows[index]) {
        changes.push({ type: DataOperationType.CHANGE, index: index });
      }
    }
    if (rows.length > previous.length) {
      changes.push({ type: DataOperationType.ADD, index: length, count: rows.length - length });
    } else if (rows.length < previous.length) {
      changes.push({ type: DataOperationType.DELETE, index: length, count: previous.length - length });
    }
    if (changes.length > 0) {
      for (const listener of this.listeners) {
        listener.onDatasetChange(changes);
      }
    }
  }
}
