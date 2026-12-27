import { describe, it, expect } from '@ohos/hypium';
import { ChatDays, DayRow, ChatDay } from '../../main/ets/core/threads/ChatDays';

/**
 * The chat list by day, as iOS `ChatDaysTests.swift` checks it: which day a
 * chat stands under, what a day is called, and what the end of a row says.
 * The fixed offset (Shanghai, +480 min) keeps the results independent of the
 * test machine's time zone.
 */
const SHANGHAI: number = 480;
/** Saturday 26 December 2026, 08:40 in Shanghai: still Friday in UTC. */
function at(day: number, hour: number, minute: number = 0, month: number = 12, year: number = 2026): number {
  return Date.UTC(year, month - 1, day, hour, minute) - SHANGHAI * 60000;
}

function ids(rows: DayRow[]): string {
  const out: string[] = [];
  for (const r of rows) {
    out.push(r.groupId.length > 0 ? `[${r.groupId}]` : r.id);
  }
  return out.join(',');
}

function starts(days: ChatDay[]): string {
  const out: string[] = [];
  for (const d of days) {
    out.push(`${d.start}`);
  }
  return out.join(',');
}

export default function chatDaysTest() {
  describe('ChatDays', () => {
    it('puts chats under their own day, newest day first', 0, () => {
      // A chat pinned to the top of an older day must not split that day.
      const rows: DayRow[] = [
        DayRow.chat('a', at(26, 8)),
        DayRow.chat('b', at(26, 0, 1)),
        DayRow.chat('c', at(25, 23, 59)),
        DayRow.chat('d', at(20, 12)),
        DayRow.chat('e', at(25, 9))
      ];
      const days = ChatDays.days(rows, undefined, SHANGHAI);
      expect(days.length).assertEqual(3);
      expect(starts(days)).assertEqual([at(26, 0), at(25, 0), at(20, 0)].join(','));
      expect(ids(days[0].rows)).assertEqual('a,b');
      expect(ids(days[1].rows)).assertEqual('c,e');
      expect(ids(days[2].rows)).assertEqual('d');
    });

    it('keeps nested and grouped chats with their first one', 0, () => {
      const one = DayRow.chat('g1', at(25, 10));
      const two = DayRow.chat('g2', at(21, 10));
      const header = DayRow.header('G');
      const open: DayRow[] = [
        DayRow.chat('lead', at(26, 7)),
        DayRow.chat('kid', at(22, 7), 1),
        header,
        DayRow.chat('g1', at(25, 10)),
        DayRow.chat('g2', at(21, 10))
      ];
      // The rows under a group heading are indented by 1.
      open[3].indent = 1;
      open[4].indent = 1;
      // A Lead child: depth > 0, indent 0.
      open[1].indent = 0;
      const dates = new Map<string, number>();
      dates.set('G', Math.max(one.time, two.time));
      expect(dates.get('G')).assertEqual(at(25, 10));
      let days = ChatDays.days(open, dates, SHANGHAI);
      expect(days.length).assertEqual(2);
      expect(ids(days[0].rows)).assertEqual('lead,kid');
      expect(ids(days[1].rows)).assertEqual('[G],g1,g2');

      // Folded, its chats aren't in the rows: its day is still known.
      days = ChatDays.days([DayRow.header('G'), DayRow.chat('x', at(25, 1))], dates, SHANGHAI);
      expect(days.length).assertEqual(1);
      expect(starts(days)).assertEqual(`${at(25, 0)}`);
      expect(ids(days[0].rows)).assertEqual('[G],x');
    });

    it('names days Today / Yesterday / the date', 0, () => {
      const now = at(26, 8, 40);
      expect(ChatDays.title(at(26, 0), now, SHANGHAI, 'zh')).assertEqual('今天');
      expect(ChatDays.title(at(25, 0), now, SHANGHAI, 'zh')).assertEqual('昨天');
      expect(ChatDays.title(at(24, 0), now, SHANGHAI, 'zh')).assertEqual('前天');
      expect(ChatDays.title(at(23, 0), now, SHANGHAI, 'zh')).assertEqual('12月23日');
      // English has no word for the day before yesterday: it gets its date.
      expect(ChatDays.title(at(26, 0), now, SHANGHAI, 'en')).assertEqual('Today');
      expect(ChatDays.title(at(25, 0), now, SHANGHAI, 'en')).assertEqual('Yesterday');
      expect(ChatDays.title(at(24, 0), now, SHANGHAI, 'en')).assertEqual('December 24');
      expect(ChatDays.title(at(30, 0, 0, 12, 2025), now, SHANGHAI, 'en')).assertEqual('December 30, 2025');
      // A computer whose clock is ahead: not "tomorrow".
      expect(ChatDays.title(at(27, 0), now, SHANGHAI, 'en')).assertEqual('Today');
    });

    it('says the hour today, the weekday this week, else the date', 0, () => {
      const now = at(26, 8, 40);
      expect(ChatDays.short(at(26, 8, 5), now, SHANGHAI, 'zh')).assertEqual('08:05');
      expect(ChatDays.short(at(25, 23, 59), now, SHANGHAI, 'zh')).assertEqual('昨天');
      expect(ChatDays.short(at(24, 1), now, SHANGHAI, 'zh')).assertEqual('前天');
      expect(ChatDays.short(at(22, 1), now, SHANGHAI, 'zh')).assertEqual('周二');
      expect(ChatDays.short(at(19, 1), now, SHANGHAI, 'zh')).assertEqual('12月19日');
      expect(ChatDays.short(at(22, 1), now, SHANGHAI, 'en')).assertEqual('Tue');
      expect(ChatDays.short(at(1, 1, 0, 3), now, SHANGHAI, 'en')).assertEqual('Mar 1');
      expect(ChatDays.short(at(1, 1, 0, 3, 2025), now, SHANGHAI, 'en')).assertEqual('Mar 1, 2025');
    });

    it('uses the phone time zone when none is given', 0, () => {
      const offset = ChatDays.localOffset();
      const now = 1798245600000;
      // Just formatting with the local offset must not throw and must be non-empty.
      expect(ChatDays.title(ChatDays.startOfDay(ChatDays.dayNumber(now, offset), offset), now, offset, 'en')).assertEqual('Today');
      expect(ChatDays.short(now, now, offset, 'en').length > 0).assertTrue();
    });
  });
}
