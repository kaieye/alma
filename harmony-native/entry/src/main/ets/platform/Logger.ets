import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionLogStore } from '../core/logging/ConnectionLog';

const DOMAIN: number = 0x0000;
const TAG: string = 'AlmaHarmony';

/**
 * The client's single logging entry point, so log tags stay searchable in
 * `hdc hilog` and a future build can redirect them without touching callers.
 *
 * Every line is also appended to the process-wide connection log ring buffer
 * (`core/logging/ConnectionLog.ets`), which is what Settings → Connection log
 * shows — the same two-tier arrangement as `Support/Log.kt` / `Log.swift`.
 * The `category` is the second word of the message when it is delegated
 * through `child()` below; the plain static helpers log under `app`.
 */
export class Logger {
  static info(message: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', message);
    ConnectionLogStore.info('app', message);
  }

  static warn(message: string): void {
    hilog.warn(DOMAIN, TAG, '%{public}s', message);
    ConnectionLogStore.info('app', message);
  }

  static error(message: string): void {
    hilog.error(DOMAIN, TAG, '%{public}s', message);
    ConnectionLogStore.error('app', message);
  }

  /** A category-tagged lane: `Logger.lane('relay').warn('...')` lands in the
   *  connection log under the `relay` tag, as the other clients' Log.relay do. */
  static lane(category: string): LogLane {
    return new LogLane(category);
  }
}

/** One tagged logging lane (`relay`, `socket`, `chat`, `app`...). */
export class LogLane {
  private readonly category: string;

  constructor(category: string) {
    this.category = category;
  }

  info(message: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', `[${this.category}] ${message}`);
    ConnectionLogStore.info(this.category, message);
  }

  warn(message: string): void {
    hilog.warn(DOMAIN, TAG, '%{public}s', `[${this.category}] ${message}`);
    ConnectionLogStore.info(this.category, message);
  }

  error(message: string): void {
    hilog.error(DOMAIN, TAG, '%{public}s', `[${this.category}] ${message}`);
    ConnectionLogStore.error(this.category, message);
  }
}
