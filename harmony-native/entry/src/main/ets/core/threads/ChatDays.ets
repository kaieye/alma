/**
 * The chat list's days: Recents stands under Today, Yesterday and dates, and
 * the grouped layouts say a chat's day or hour at the end of its row.
 *
 * Port of `ios-native/Alma/Threads/ChatDays.swift` and
 * `android-native/.../threads/ChatDays.kt`. Pure functions over epoch
 * milliseconds: a UTC offset in minutes east of UTC is passed in, so the same
 * code runs in local time on a device and at a fixed offset in tests.
 */

/** One entry of the list `days` groups: a chat, or a thread group's heading. */
export class DayRow {
  id: string = '';
  /** When the chat last moved (epoch ms); ignored for a group heading. */
  time: number = 0;
  /** 1 when the row is indented under the preceding heading or chat. */
  indent: number = 0;
  /** A Lead chat's depth (0 = top level); a chat keeps its children with it. */
  depth: number = 0;
  /** Set on a thread group heading (the group id); empty on a chat row. */
  groupId: string = '';

  static chat(id: string, time: number, depth: number = 0): DayRow {
    const row = new DayRow();
    row.id = id;
    row.time = time;
    row.depth = depth;
    return row;
  }

  static header(groupId: string): DayRow {
    const row = new DayRow();
    row.id = groupId;
    row.groupId = groupId;
    return row;
  }
}

/** One day of the list: midnight at its start (epoch ms) and its rows. */
export class ChatDay {
  readonly start: number;
  readonly rows: DayRow[];

  constructor(start: number, rows: DayRow[]) {
    this.start = start;
    this.rows = rows;
  }
}

class CivilDate {
  year: number = 1970;
  month: number = 1;
  day: number = 1;
}

export class ChatDays {
  private static readonly DAY_MS: number = 86400000;

  /** The phone's UTC offset in minutes east of UTC (Shanghai: 480). */
  static localOffset(at: number = Date.now()): number {
    return -new Date(at).getTimezoneOffset();
  }

  /**
   * Rows gathered by day, the newest day first. A chat with chats nested
   * under it, or a thread group with its chats, stays in one piece, under the
   * day of its first chat; `groupDates` has a folded group's, whose chats
   * aren't in the rows.
   */
  static days(rows: DayRow[], groupDates?: Map<string, number>, offsetMin?: number): ChatDay[] {
    const out: ChatDay[] = [];
    const at = new Map<number, number>();
    let i = 0;
    while (i < rows.length) {
      let end = i + 1;
      let time: number;
      if (rows[i].groupId.length > 0) {
        while (end < rows.length && rows[end].indent === 1) {
          end++;
        }
        const known = groupDates?.get(rows[i].groupId);
        if (known !== undefined) {
          time = known;
        } else if (end > i + 1) {
          time = rows[i + 1].time;
        } else {
          time = 0;
        }
      } else {
        while (end < rows.length && rows[end].groupId.length === 0 && rows[end].indent === 0
          && rows[end].depth > 0) {
          end++;
        }
        time = rows[i].time;
      }
      const day = ChatDays.dayNumber(time, offsetMin);
      const bucket = at.get(day);
      if (bucket !== undefined) {
        for (let k = i; k < end; k++) {
          out[bucket].rows.push(rows[k]);
        }
      } else {
        const slice: DayRow[] = [];
        for (let k = i; k < end; k++) {
          slice.push(rows[k]);
        }
        at.set(day, out.length);
        out.push(new ChatDay(ChatDays.startOfDay(day, offsetMin), slice));
      }
      i = end;
    }
    out.sort((a: ChatDay, b: ChatDay) => b.start - a.start);
    return out;
  }

  /**
   * Today, yesterday, the day before yesterday where the language has a
   * word for it (Chinese), else the date.
   */
  static title(dayStart: number, now: number, offsetMin?: number, lang?: string): string {
    const language = ChatDays.lang(lang);
    const near = ChatDays.near(dayStart, now, offsetMin, language);
    if (near !== undefined) {
      return near;
    }
    const day = ChatDays.civil(ChatDays.dayNumber(dayStart, offsetMin));
    const today = ChatDays.civil(ChatDays.dayNumber(now, offsetMin));
    const sameYear = day.year === today.year;
    if (language === 'zh') {
      return sameYear
        ? `${day.month}月${day.day}日`
        : `${day.year}年${day.month}月${day.day}日`;
    }
    const monthName = ChatDays.MONTHS_EN[day.month - 1];
    return sameYear ? `${monthName} ${day.day}` : `${monthName} ${day.day}, ${day.year}`;
  }

  /**
   * The end of a row: the hour today, the day's name this week, else the
   * date. Chinese uses a 24-hour clock, English a 12-hour one.
   */
  static short(at: number, now: number, offsetMin?: number, lang?: string): string {
    const language = ChatDays.lang(lang);
    const day = ChatDays.dayNumber(at, offsetMin);
    const todayNumber = ChatDays.dayNumber(now, offsetMin);
    const away = todayNumber - day;
    if (away <= 0) {
      const local = at + (offsetMin ?? ChatDays.localOffset(at)) * 60000;
      let hour = Math.floor(local / 3600000) % 24;
      if (hour < 0) {
        hour += 24;
      }
      let minute = Math.floor(local / 60000) % 60;
      if (minute < 0) {
        minute += 60;
      }
      const mm = minute < 10 ? `0${minute}` : `${minute}`;
      if (language === 'zh') {
        const hh = hour < 10 ? `0${hour}` : `${hour}`;
        return `${hh}:${mm}`;
      }
      const suffix = hour < 12 ? 'AM' : 'PM';
      const h12 = hour % 12 === 0 ? 12 : hour % 12;
      return `${h12}:${mm} ${suffix}`;
    }
    const near = ChatDays.near(at, now, offsetMin, language);
    if (near !== undefined) {
      return near;
    }
    const civil = ChatDays.civil(day);
    if (away < 7) {
      const weekday = ChatDays.weekday(day);
      return language === 'zh' ? ChatDays.WEEKDAYS_ZH[weekday] : ChatDays.WEEKDAYS_EN[weekday];
    }
    const today = ChatDays.civil(todayNumber);
    const sameYear = civil.year === today.year;
    if (language === 'zh') {
      return sameYear
        ? `${civil.month}月${civil.day}日`
        : `${civil.year}年${civil.month}月${civil.day}日`;
    }
    // iOS' "MMMd" template writes March short as "Mar" at the end of a row.
    const monthName = ChatDays.MONTHS_EN_SHORT[civil.month - 1];
    return sameYear ? `${monthName} ${civil.day}` : `${monthName} ${civil.day}, ${civil.year}`;
  }

  /** The local calendar day number (days since 1970-01-01 in that zone). */
  static dayNumber(ms: number, offsetMin?: number): number {
    return Math.floor((ms + (offsetMin ?? ChatDays.localOffset(ms)) * 60000) / ChatDays.DAY_MS);
  }

  /** Epoch milliseconds of local midnight starting that day. */
  static startOfDay(dayNumber: number, offsetMin?: number): number {
    if (offsetMin !== undefined) {
      return dayNumber * ChatDays.DAY_MS - offsetMin * 60000;
    }
    const civil = ChatDays.civil(dayNumber);
    const midnight = new Date(0);
    midnight.setFullYear(civil.year, civil.month - 1, civil.day);
    midnight.setHours(0, 0, 0, 0);
    return midnight.getTime();
  }

  /** An ISO timestamp as epoch ms; undefined when it does not parse. */
  static isoToMs(text: string): number | undefined {
    if (text.length === 0) {
      return undefined;
    }
    const ms = Date.parse(text);
    return Number.isNaN(ms) ? undefined : ms;
  }

  private static lang(raw?: string): string {
    if (raw !== undefined && raw.toLowerCase().startsWith('zh')) {
      return 'zh';
    }
    return 'en';
  }

  /** Today and the two days before it, in the words the language has. */
  private static near(at: number, now: number, offset: number | undefined, lang: string): string | undefined {
    let away = ChatDays.dayNumber(now, offset) - ChatDays.dayNumber(at, offset);
    // A computer's clock a little ahead: a chat from tomorrow is today's.
    if (away < 0) {
      away = 0;
    }
    if (away > 2) {
      return undefined;
    }
    if (lang === 'zh') {
      return ChatDays.NEAR_ZH[away];
    }
    if (away === 0) {
      return 'Today';
    }
    if (away === 1) {
      return 'Yesterday';
    }
    // "2 days ago" is a count, not a day's name: English gets the date.
    return undefined;
  }

  /** The civil date of a local day number (Howard Hinnant's algorithm). */
  private static civil(dayNumber: number): CivilDate {
    let z = dayNumber + 719468;
    const era = Math.floor(z / 146097);
    const doe = z - era * 146097;
    const yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
    let year = yoe + era * 400;
    const doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
    const mp = Math.floor((5 * doy + 2) / 153);
    const day = doy - Math.floor((153 * mp + 2) / 5) + 1;
    let month = mp + (mp < 10 ? 3 : -9);
    if (month <= 2) {
      year += 1;
    }
    const out = new CivilDate();
    out.year = year;
    out.month = month;
    out.day = day;
    return out;
  }

  /** 0 = Sunday … 6 = Saturday (1970-01-01 was a Thursday). */
  private static weekday(dayNumber: number): number {
    return ((dayNumber + 4) % 7 + 7) % 7;
  }

  private static readonly MONTHS_EN: string[] = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  private static readonly MONTHS_EN_SHORT: string[] = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  private static readonly WEEKDAYS_EN: string[] = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  private static readonly WEEKDAYS_ZH: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
  private static readonly NEAR_ZH: string[] = ['今天', '昨天', '前天'];
}
