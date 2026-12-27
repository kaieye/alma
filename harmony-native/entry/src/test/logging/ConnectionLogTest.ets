import { describe, it, expect } from '@ohos/hypium';
import {
  ConnectionLog,
  ConnectionLogStore,
  LogEntry
} from '../../main/ets/core/logging/ConnectionLog';

/**
 * The connection log ring buffer: the 600-entry cap, the timestamp / text
 * formatting, the range filter and the process-wide store. Port of Android's
 * `LogStore` behaviour (cap 600, stamp HH:mm:ss.SSS).
 */
export default function connectionLogTest() {
  describe('ConnectionLog', () => {
    it('keeps entries in order and caps the buffer at 600', 0, () => {
      const log = new ConnectionLog();
      for (let i = 0; i < 650; i++) {
        log.append('info', 'socket', `line ${i}`, 1000 + i);
      }
      const rows = log.snapshot();
      expect(rows.length).assertEqual(ConnectionLog.CAPACITY);
      expect(ConnectionLog.CAPACITY).assertEqual(600);
      // The oldest 50 were dropped: the buffer starts at line 50.
      expect(rows[0].message).assertEqual('line 50');
      expect(rows[rows.length - 1].message).assertEqual('line 649');
    });

    it('assigns a unique id to every entry and keeps the level and category', 0, () => {
      const log = new ConnectionLog();
      const a = log.info('relay', 'Tunnel ready', 100);
      const b = log.error('socket', 'Socket error: boom', 200);
      expect(a.id === b.id).assertFalse();
      expect(a.level).assertEqual('info');
      expect(b.level).assertEqual('error');
      expect(a.category).assertEqual('relay');
      expect(b.isError()).assertTrue();
      expect(a.isError()).assertFalse();
      expect(log.size()).assertEqual(2);
      expect(log.isEmpty()).assertFalse();
    });

    it('clears the buffer', 0, () => {
      const log = new ConnectionLog();
      log.info('app', 'one', 1);
      log.info('app', 'two', 2);
      expect(log.size()).assertEqual(2);
      log.clear();
      expect(log.size()).assertEqual(0);
      expect(log.snapshot().length).assertEqual(0);
      expect(log.isEmpty()).assertTrue();
    });

    it('formats a timestamp as HH:mm:ss.SSS in local time', 0, () => {
      // Local-time constructor: the formatter reads local fields, so the
      // instant is expressed in local time on every machine.
      const at = new Date(2026, 11, 27, 9, 5, 3, 7).getTime();
      expect(ConnectionLog.stamp(at)).assertEqual('09:05:03.007');
      const late = new Date(2026, 0, 1, 23, 59, 59, 999).getTime();
      expect(ConnectionLog.stamp(late)).assertEqual('23:59:59.999');
      const zero = new Date(2026, 0, 1, 0, 0, 0, 0).getTime();
      expect(ConnectionLog.stamp(zero)).assertEqual('00:00:00.000');
    });

    it('formats one entry and the whole log as text', 0, () => {
      const log = new ConnectionLog();
      log.info('socket', 'Threads socket open', 5000);
      log.error('relay', 'Relay failed: timeout', 6000);
      const rows = log.snapshot();
      expect(rows[0].at).assertEqual(5000);
      const text = ConnectionLog.text(rows);
      const lines = text.split('\n');
      expect(lines.length).assertEqual(2);
      expect(lines[0].indexOf('socket') >= 0).assertTrue();
      expect(lines[0].indexOf('Threads socket open') >= 0).assertTrue();
      expect(lines[1].indexOf('relay') >= 0).assertTrue();
      expect(lines[1].indexOf('Relay failed: timeout') >= 0).assertTrue();
      // One entry's format starts with the stamp.
      expect(ConnectionLog.format(rows[0]).startsWith(ConnectionLog.stamp(5000))).assertTrue();
    });

    it('filters by since-range: everything, last hour, last 10 minutes', 0, () => {
      const log = new ConnectionLog();
      const now = 10_000_000;
      log.info('app', 'old', now - 2 * 60 * 60 * 1000);
      log.info('app', 'recent', now - 20 * 60 * 1000);
      log.info('app', 'newest', now - 60 * 1000);
      const rows = log.snapshot();
      expect(ConnectionLog.since(rows, undefined).length).assertEqual(3);
      expect(ConnectionLog.since(rows, now - 60 * 60 * 1000).length).assertEqual(2);
      const ten = ConnectionLog.since(rows, now - 10 * 60 * 1000);
      expect(ten.length).assertEqual(1);
      expect(ten[0].message).assertEqual('newest');
    });

    it('builds the export header: device · status · timestamp', 0, () => {
      const at = new Date(2026, 11, 27, 9, 5, 3, 0).getTime();
      const header = ConnectionLog.header('Alma 1.0', 'connected', at);
      expect(header.indexOf('Alma 1.0') >= 0).assertTrue();
      expect(header.indexOf('connected') >= 0).assertTrue();
      expect(header.indexOf('2026-12-27') >= 0).assertTrue();
      expect(header.indexOf('09:05:03') >= 0).assertTrue();
      expect(header.indexOf(' · ') >= 0).assertTrue();
    });

    it('shares one process-wide connection log through ConnectionLogStore', 0, () => {
      const shared = ConnectionLogStore.log();
      const before = shared.size();
      ConnectionLogStore.info('view', 'shared line');
      expect(ConnectionLogStore.log() === shared).assertTrue();
      expect(shared.size()).assertEqual(before + 1);
      const rows = shared.snapshot();
      expect(rows[rows.length - 1].message).assertEqual('shared line');
      expect(rows[rows.length - 1].category).assertEqual('view');
    });
  });
}
