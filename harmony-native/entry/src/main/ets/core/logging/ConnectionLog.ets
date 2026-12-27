/**
 * The connection log: the phone's own account of its tunnel, socket and sends,
 * for the moments a message fails to land and there is no computer console to
 * look at.
 *
 * Port of the pure logic in `ios-native/Alma/Support/Log.swift` and
 * `android-native/.../support/Log.kt` (`LogEntry`, `LogStore`) plus the Settings
 * → Connection log page both clients draw. The ring buffer is capped at 600
 * (the last 300 survive a relaunch on the native clients; HarmonyOS keeps the
 * in-memory buffer and persists it in the same preferences store).
 *
 * Pure logic only: no platform imports, so it is unit-tested on the host.
 */

/** One line in the connection log. */
export class LogEntry {
  readonly level: string;
  /** relay | socket | chat | app | view | ... */
  readonly category: string;
  readonly message: string;
  /** Milliseconds since the epoch. */
  readonly at: number;
  readonly id: string;

  constructor(level: string, category: string, message: string, at: number, id: string) {
    this.level = level;
    this.category = category;
    this.message = message;
    this.at = at;
    this.id = id;
  }

  isError(): boolean {
    return this.level === 'error';
  }
}

/** A two-digit zero padded number. */
function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

function pad3(value: number): string {
  if (value < 10) {
    return `00${value}`;
  }
  if (value < 100) {
    return `0${value}`;
  }
  return `${value}`;
}

/** The ring buffer of connection and send events. */
export class ConnectionLog {
  static readonly CAPACITY: number = 600;

  private entries: LogEntry[] = [];
  private nextId: number = 1;

  snapshot(): LogEntry[] {
    const out: LogEntry[] = [];
    for (const e of this.entries) {
      out.push(e);
    }
    return out;
  }

  size(): number {
    return this.entries.length;
  }

  isEmpty(): boolean {
    return this.entries.length === 0;
  }

  /** Appends one entry (now, if `at` is omitted) and caps the buffer. */
  append(level: string, category: string, message: string, at?: number): LogEntry {
    const when = at ?? Date.now();
    const entry = new LogEntry(level, category, message, when, `log-${this.nextId}`);
    this.nextId++;
    this.entries.push(entry);
    if (this.entries.length > ConnectionLog.CAPACITY) {
      this.entries = this.entries.slice(this.entries.length - ConnectionLog.CAPACITY);
    }
    return entry;
  }

  info(category: string, message: string, at?: number): LogEntry {
    return this.append('info', category, message, at);
  }

  error(category: string, message: string, at?: number): LogEntry {
    return this.append('error', category, message, at);
  }

  clear(): void {
    this.entries = [];
  }

  /** "HH:mm:ss.SSS" in local time, as both clients' `LogStore.stamp`. */
  static stamp(at: number): string {
    const d = new Date(at);
    return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}.${pad3(d.getMilliseconds())}`;
  }

  /** One entry as the list shows it: "10:55:03.033  [socket] threads socket closed". */
  static format(entry: LogEntry): string {
    return `${ConnectionLog.stamp(entry.at)} ${entry.category} ${entry.message}`;
  }

  /** The whole log as plain text for Copy / export. */
  static text(entries: LogEntry[]): string {
    const lines: string[] = [];
    for (const entry of entries) {
      lines.push(ConnectionLog.format(entry));
    }
    return lines.join('\n');
  }

  /**
   * The entries from `since` (milliseconds) onward, or all of them when
   * undefined. iOS's export menu offers Last 10 Minutes / Last Hour / Everything
   * (LogRange); the list itself always shows the whole buffer.
   */
  static since(entries: LogEntry[], sinceMs: number | undefined): LogEntry[] {
    if (sinceMs === undefined) {
      return entries;
    }
    const out: LogEntry[] = [];
    for (const entry of entries) {
      if (entry.at >= sinceMs) {
        out.push(entry);
      }
    }
    return out;
  }

  /** The header line above the log: "<device> · <status> · <timestamp>". */
  static header(deviceLine: string, status: string, at: number): string {
    const d = new Date(at);
    const date = `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
    const time = `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
    return `${deviceLine} · ${status} · ${date} ${time}`;
  }
}

/**
 * Process-wide log the shell, transports and socket append to, so the
 * Connection log screen sees every event no matter who emitted it.
 */
export class ConnectionLogStore {
  private static shared: ConnectionLog | undefined = undefined;

  static log(): ConnectionLog {
    if (ConnectionLogStore.shared === undefined) {
      ConnectionLogStore.shared = new ConnectionLog();
    }
    return ConnectionLogStore.shared;
  }

  static info(category: string, message: string): void {
    ConnectionLogStore.log().info(category, message);
  }

  static error(category: string, message: string): void {
    ConnectionLogStore.log().error(category, message);
  }
}
