package app

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

// cronWords says a cron expression that runs at one time of day on some
// days of the week, or on one day of the month, the way the phones do
// ("周五 18:00"): RoutineSchedule in RoutinesView.swift and
// RoutinesView.kt. "" for any other.
func cronWords(expr string) string {
	f := strings.Fields(expr)
	if len(f) != 5 || f[3] != "*" {
		return ""
	}
	m, err1 := strconv.Atoi(f[0])
	h, err2 := strconv.Atoi(f[1])
	if err1 != nil || err2 != nil || m < 0 || m > 59 || h < 0 || h > 23 {
		return ""
	}
	clock := fmt.Sprintf("%02d:%02d", h, m)
	if f[2] != "*" {
		d, err := strconv.Atoi(f[2])
		if err != nil || d < 1 || d > 31 || f[4] != "*" {
			return ""
		}
		return g4T("settings.cron.monthlyAt", "Monthly on day {{day}} at {{time}}", "day", d, "time", clock)
	}
	on, ok := cronWeekdays(f[4])
	if !ok {
		return ""
	}
	switch on {
	case [7]bool{true, true, true, true, true, true, true}:
		return g4T("settings.cron.dailyAt", "Every day at {{time}}", "time", clock)
	case [7]bool{false, true, true, true, true, true, false}:
		return g4T("settings.cron.weekdaysAt", "Weekdays at {{time}}", "time", clock)
	case [7]bool{0: true, 6: true}:
		return g4T("settings.cron.weekendsAt", "Weekends at {{time}}", "time", clock)
	}
	var days []string
	for i := 1; i <= 7; i++ { // Monday first, as a week is said
		if on[i%7] {
			days = append(days, hdsWeekday(time.Date(2023, 1, 1+i%7, 0, 0, 0, 0, time.UTC), false)) // 2023-01-01 is a Sunday
		}
	}
	sep := ", "
	switch czLang() {
	case "zh", "zh-TW":
		sep = "、"
	case "ja":
		sep = "・"
	}
	return g4T("settings.cron.daysAt", "{{days}} at {{time}}", "days", strings.Join(days, sep), "time", clock)
}

// cronWeekdays reads a cron's day-of-week field ("5", "1,3,5", "mon-fri")
// into the days it names, Sunday first; 7 is Sunday too.
func cronWeekdays(s string) (on [7]bool, ok bool) {
	day := func(s string) (int, bool) {
		if i := strings.Index("sunmontuewedthufrisat", strings.ToLower(s)); len(s) == 3 && i >= 0 && i%3 == 0 {
			return i / 3, true
		}
		n, err := strconv.Atoi(s)
		return n, err == nil && n >= 0 && n <= 7
	}
	for _, part := range strings.Split(s, ",") {
		if part == "*" {
			return [7]bool{true, true, true, true, true, true, true}, true
		}
		from, to, isRange := strings.Cut(part, "-")
		a, ok := day(from)
		if !ok {
			return on, false
		}
		b := a
		if isRange {
			if b, ok = day(to); !ok || b < a {
				return on, false
			}
		}
		for d := a; d <= b; d++ {
			on[d%7] = true
		}
	}
	return on, true
}
