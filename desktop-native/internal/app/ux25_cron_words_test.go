package app

import (
	"testing"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// A bot's weekly routine read "0 18 * * 5" in its list.
func TestCronScheduleSaysDaysInWords(t *testing.T) {
	was := i18n.Language()
	t.Cleanup(func() { i18n.SetLanguage(was) })
	for _, c := range []struct{ expr, en, zh string }{
		{"0 18 * * 5", "Fri at 18:00", "周五 18:00"},
		{"30 9 * * 1,3,5", "Mon, Wed, Fri at 09:30", "周一、周三、周五 09:30"},
		{"0 20 * * 0", "Sun at 20:00", "周日 20:00"},
		{"0 20 * * 7", "Sun at 20:00", "周日 20:00"},
		{"0 10 * * 6,0", "Weekends at 10:00", "周末 10:00"},
		{"0 9 * * MON-FRI", "Weekdays at 09:00", "工作日 09:00"},
		{"0 9 * * 1-5", "Weekdays at 09:00", "工作日 09:00"},
		{"5 7 * * *", "Every day at 07:05", "每天 07:05"},
		{"0 9 1 * *", "Monthly on day 1 at 09:00", "每月 1 日 09:00"},
		// Anything else is shown as it is.
		{"*/10 9-18 * * *", "*/10 9-18 * * *", "*/10 9-18 * * *"},
		{"0 9 1 1 *", "0 9 1 1 *", "0 9 1 1 *"},
		{"0 9 1 * 1", "0 9 1 * 1", "0 9 1 * 1"},
		{"0 25 * * 1", "0 25 * * 1", "0 25 * * 1"},
		{"0 9 * * 5-1", "0 9 * * 5-1", "0 9 * * 5-1"},
		{"0 9 * * 8", "0 9 * * 8", "0 9 * * 8"},
	} {
		j := api.CronJob{ScheduleType: "cron", Schedule: c.expr}
		i18n.SetLanguage("en")
		if got := cronSchedule(j); got != c.en {
			t.Errorf("%s en = %q, want %q", c.expr, got, c.en)
		}
		i18n.SetLanguage("zh")
		if got := cronSchedule(j); got != c.zh {
			t.Errorf("%s zh = %q, want %q", c.expr, got, c.zh)
		}
	}
}
