package app

import (
	"strconv"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// A dozen bots took the height of the chats under them: the group lists the
// first five and whoever has something going on, and the rest wait behind
// "Show N more", kept as it was left (GitHub: #1700).
func TestSidebarManyBotsAreShort(t *testing.T) {
	prev := i18n.Language()
	i18n.SetLanguage("en")
	defer i18n.SetLanguage(prev)
	a, _ := liveApp()
	a.client = api.NewClient("http://127.0.0.1:1")
	a.settingsTree = map[string]any{"ui": map[string]any{}}
	a.sidebarShown = true
	a.bots.loaded = true
	bot := func(i int) string { return "Helper " + strconv.Itoa(i) }
	for i := 1; i <= 12; i++ {
		dm := "dm" + strconv.Itoa(i)
		a.bots.bots = append(a.bots.bots, api.BotProfile{ID: "b" + strconv.Itoa(i), Slug: "h" + strconv.Itoa(i), Name: bot(i), Enabled: true, DmThreadID: &dm})
	}
	for i := 1; i <= 6; i++ {
		a.bots.rooms = append(a.bots.rooms, api.BotRoom{ThreadID: "r" + strconv.Itoa(i), Title: "Room " + strconv.Itoa(i)})
	}
	a.sbTouch()
	tt := ui.NewTester(a.View, 1200, 900)
	settle := func() {
		for range 3 {
			tt.Frame()
		}
	}
	settle()
	listed := func() (out []int) {
		for i := 1; i <= 12; i++ {
			if _, ok := tt.Find(bot(i)); ok {
				out = append(out, i)
			}
		}
		return out
	}
	want := func(when string, ids ...int) {
		t.Helper()
		got := listed()
		if len(got) != len(ids) {
			t.Fatalf("%s: bots %v, want %v", when, got, ids)
		}
		for i := range ids {
			if got[i] != ids[i] {
				t.Fatalf("%s: bots %v, want %v", when, got, ids)
			}
		}
	}
	want("at first", 1, 2, 3, 4, 5)
	if !tt.HasText("Show 7 more") {
		t.Fatalf("no row for the rest: %v", tt.Texts())
	}
	// Six rooms all show: a row for the sixth is no taller than "Show 1 more".
	if !tt.HasText("Room 6") {
		t.Fatal("the sixth room made way for a row of its own height")
	}

	// One with news stands with the first ones, in its place.
	a.unread["dm9"] = true
	a.sbTouch()
	settle()
	want("the ninth has news", 1, 2, 3, 4, 5, 9)
	if !tt.HasText("Show 6 more") {
		t.Fatalf("the rest were not counted again: %v", tt.Texts())
	}
	delete(a.unread, "dm9")
	a.sbTouch()
	settle()
	want("it was read", 1, 2, 3, 4, 5)

	tt.Click("Show 7 more")
	tt.Advance(time.Second)
	settle()
	want("all of them", 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
	if all, _ := a.sbBotsKept(sbBotsAllKey("bots")); !all {
		t.Fatal("the long list was not kept")
	}
	tt.Click("Show less")
	tt.Advance(time.Second)
	settle()
	want("short again", 1, 2, 3, 4, 5)
}

func TestSidebarShortCounts(t *testing.T) {
	none := func(int) bool { return false }
	for _, c := range []struct {
		n, more int
		stays   func(int) bool
	}{
		{0, 0, none}, {5, 0, none}, {6, 0, none}, {7, 2, none}, {12, 7, none},
		{7, 0, func(i int) bool { return i == 6 }}, // one left: it shows too
		{9, 0, func(int) bool { return true }},
	} {
		if _, more := sbBotsShort(c.n, c.stays); more != c.more {
			t.Errorf("%d rows: %d wait, want %d", c.n, more, c.more)
		}
	}
}
