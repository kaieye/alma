package app

import (
	"fmt"
	"math/rand"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// hdsDrawn is the titles hdsUnitRows draws for u, top to bottom, each with
// its left edge.
func hdsDrawn(t *testing.T, a *App, u hdsUnit, active, shot string) (ids []string, left map[string]float32) {
	t.Helper()
	p := theme.Light()
	sel := hdsSel{Host: &herdr.Host{ID: herdr.LocalHostID}}
	tt := ui.NewTester(func(c *ui.Context) {
		ui.Column(c).FillWidth().FillHeight().Padding(8, 8).Background(p.Card).Children(func() {
			a.hdsUnitRows(c, p, sel, u, "", false, active, time.Now().UnixMilli(), false)
		})
	}, 280, 760)
	tt.SetScale(2)
	for range 30 {
		tt.Advance(16 * time.Millisecond)
		tt.Frame()
	}
	if shot != "" {
		saveLegionTestShot(tt, shot)
	}
	type at struct {
		id   string
		x, y float32
	}
	var rows []at
	for _, cv := range append([]herdr.Conversation{u.Lead}, u.Kids...) {
		for _, r := range tt.FindAll(cv.Title) { // the title, not its row's button
			if r.H < 20 && r.H > 0 {
				rows = append(rows, at{cv.RowID(), r.X, r.Y})
				break
			}
		}
	}
	left = map[string]float32{}
	for len(rows) > 0 {
		m := 0
		for i := range rows {
			if rows[i].y < rows[m].y {
				m = i
			}
		}
		ids = append(ids, rows[m].id)
		left[rows[m].id] = rows[m].x
		rows = append(rows[:m], rows[m+1:]...)
	}
	return ids, left
}

func hdsTitled(cv herdr.Conversation, title string) herdr.Conversation {
	cv.Title, cv.Pane.ID, cv.Pane.TabID = title, cv.Tab.ID+"p", cv.Tab.ID
	return cv
}

// A chain of agents, each opened by the one over it. The list drew three of
// them: from the fourth step down an agent was in no row, whatever it was at.
func TestHdsDeepChainIsDrawnWhole(t *testing.T) {
	names := []string{"c", "w", "h", "g", "k", "m", "n"}
	for _, st := range []herdr.AgentStatus{herdr.StatusWorking, herdr.StatusBlocked, herdr.StatusIdle} {
		rows := []herdr.Conversation{hdsTitled(hdsConv("c", herdr.StatusWorking), "chat c")}
		for i := 1; i < len(names); i++ {
			s := herdr.StatusWorking
			if i == len(names)-1 {
				s = st
			}
			rows = append(rows, hdsTitled(hdsWorker(names[i], names[i-1], s), "chat "+names[i]))
		}
		units := hdsUnits(rows)
		if len(units) != 1 {
			t.Fatalf("%s: %d units: %s", st, len(units), hdsUnitIDs(units))
		}
		a := &App{}
		want := strings.Join(names, " ")
		if got := hdsRowIDs(a.hdsUnitShown(herdr.LocalHostID, &units[0], "")); got != want {
			t.Fatalf("%s: shown %q, want %q", st, got, want)
		}
		ids, left := hdsDrawn(t, a, units[0], "", "deep-chain-"+string(st))
		if got := strings.Join(ids, " "); got != want {
			t.Fatalf("%s: drawn %q, want %q", st, got, want)
		}
		for i := 1; i < len(names); i++ {
			step := left[names[i]] - left[names[i-1]]
			if in := i <= hdsTreeMax; in && step < 10 || !in && step != 0 {
				t.Errorf("%s: %s is %.1f in from %s (step %d)", st, names[i], step, names[i-1], i)
			}
		}
	}
}

// Every row with others under it folds them, at every step. What is open or
// waits for an answer stays, with the rows it hangs from.
func TestHdsDeepFolds(t *testing.T) {
	rows := func(k herdr.AgentStatus) []herdr.Conversation {
		return []herdr.Conversation{
			hdsConv("c", herdr.StatusIdle),
			hdsWorker("w", "c", herdr.StatusWorking),
			hdsWorker("h", "w", herdr.StatusWorking),
			hdsWorker("g", "h", herdr.StatusWorking),
			hdsWorker("k", "g", k),
			hdsWorker("k2", "g", herdr.StatusWorking),
			hdsWorker("m", "k", herdr.StatusWorking),
			hdsWorker("x", "c", herdr.StatusWorking),
		}
	}
	all := "c w h g k m k2 x"
	for _, tc := range []struct {
		name   string
		k      herdr.AgentStatus
		active string
		shut   []string
		lead   bool
		want   string
		hidden map[string]int
	}{
		{name: "open", k: herdr.StatusWorking, want: all},
		{name: "first step", k: herdr.StatusWorking, shut: []string{"w"}, want: "c w x", hidden: map[string]int{"w": 5}},
		{name: "third step", k: herdr.StatusWorking, shut: []string{"g"}, want: "c w h g x", hidden: map[string]int{"g": 3}},
		{name: "last step", k: herdr.StatusWorking, shut: []string{"k"}, want: "c w h g k k2 x", hidden: map[string]int{"k": 1}},
		{name: "waiting", k: herdr.StatusBlocked, shut: []string{"w"}, want: "c w h g k x", hidden: map[string]int{"w": 2}},
		{name: "on screen", k: herdr.StatusWorking, active: "m", shut: []string{"h"}, want: "c w h g k m x", hidden: map[string]int{"h": 1}},
		{name: "lead", k: herdr.StatusWorking, lead: true, want: "c", hidden: map[string]int{"c": 7}},
		{name: "lead, waiting", k: herdr.StatusBlocked, lead: true, want: "c w h g k", hidden: map[string]int{"c": 3}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			a := &App{}
			host := "deep-folds-" + tc.name
			u := hdsUnits(rows(tc.k))[0]
			for _, id := range tc.shut {
				key := hdsSubFoldKey(id)
				a.lgToggleFold(key, false)
				t.Cleanup(func() {
					if a.lgFolded(key, false) {
						a.lgToggleFold(key, false)
					}
				})
			}
			if tc.lead {
				a.hdsToggleParentFolded(host, "c")
			}
			if got := hdsRowIDs(a.hdsUnitShown(host, &u, tc.active)); got != tc.want {
				t.Fatalf("shown %q, want %q", got, tc.want)
			}
			tree := hdsUnitTree(&u, tc.active)
			for id, n := range tc.hidden {
				at := -1
				for i := range tree {
					if tree[i].cv.RowID() == id {
						at = i
					}
				}
				if got := tree.hidden(at); got != n {
					t.Errorf("%s counts %d, want %d", id, got, n)
				}
			}
		})
	}
}

// The finished fold into a row at every step, one with others at work under
// it excepted.
func TestHdsDeepFinishedFold(t *testing.T) {
	a := &App{}
	u := hdsUnits([]herdr.Conversation{
		hdsConv("c", herdr.StatusIdle),
		hdsWorker("w", "c", herdr.StatusIdle), // finished, h under it is at work
		hdsWorker("h", "w", herdr.StatusWorking),
		hdsWorker("d1", "h", herdr.StatusDone),
		hdsWorker("d2", "h", herdr.StatusDone),
		hdsWorker("e", "c", herdr.StatusDone),
		hdsWorker("e1", "e", herdr.StatusDone),
	})[0]
	if got, want := hdsRowIDs(a.hdsUnitShown("", &u, "")), "c w h"; got != want {
		t.Fatalf("shown %q, want %q", got, want)
	}
	a.hdsKidsOpenSet("h", true)
	if got, want := hdsRowIDs(a.hdsUnitShown("", &u, "")), "c w h d1 d2"; got != want {
		t.Fatalf("h's open: %q, want %q", got, want)
	}
	a.hdsKidsOpenSet("c", true)
	if got, want := hdsRowIDs(a.hdsUnitShown("", &u, "")), "c w h d1 d2 e e1"; got != want {
		t.Fatalf("both open: %q, want %q", got, want)
	}
}

// Whatever the parents say (a loop, one that is gone, itself), every agent
// is in the tree once, and the rows drawn are the ones hdsUnitShown tells.
func TestHdsTreeLosesNone(t *testing.T) {
	r := rand.New(rand.NewSource(915))
	sts := []herdr.AgentStatus{herdr.StatusWorking, herdr.StatusBlocked, herdr.StatusIdle, herdr.StatusDone}
	for round := range 400 {
		u := hdsUnit{Lead: hdsTitled(hdsConv("c", herdr.StatusIdle), "chat c")}
		n := 1 + r.Intn(12)
		for i := range n {
			id := fmt.Sprintf("t%d", i)
			if i > 0 && r.Intn(6) == 0 { // a further agent of a tab
				u.Kids = append(u.Kids, hdsKid(fmt.Sprintf("t%d", r.Intn(i)), fmt.Sprintf("s%d", i), sts[r.Intn(4)], 0))
			} else {
				u.Kids = append(u.Kids, hdsWorker(id, []string{"c", "gone", ""}[r.Intn(3)], sts[r.Intn(4)]))
				if r.Intn(4) > 0 {
					u.Kids[i].Under = fmt.Sprintf("t%d", r.Intn(n))
				}
			}
			u.Kids[i].Title = fmt.Sprintf("chat %d.", i)
		}
		tree := hdsUnitTree(&u, "")
		seen := map[string]int{}
		for i, row := range tree {
			seen[row.cv.RowID()]++
			if row.under >= i || row.end <= i || row.end > len(tree) {
				t.Fatalf("round %d: row %d = %+v of %d", round, i, row, len(tree))
			}
		}
		for _, k := range u.Kids {
			if seen[k.RowID()] != 1 {
				t.Fatalf("round %d: %s is in the tree %d times", round, k.RowID(), seen[k.RowID()])
			}
		}
		a := &App{}
		for _, k := range u.Kids {
			if r.Intn(4) == 0 {
				a.hdsKidsOpenSet(k.RowID(), true)
			}
		}
		shown := a.hdsUnitShown("", &u, "")
		at := map[string]bool{}
		for _, cv := range shown {
			at[cv.RowID()] = true
		}
		for _, k := range u.Kids {
			if k.Pane.AgentStatus == herdr.StatusBlocked && !at[k.RowID()] {
				t.Fatalf("round %d: %s waits for an answer and is in no row", round, k.RowID())
			}
		}
		if round%20 == 0 {
			ids, _ := hdsDrawn(t, a, u, "", "")
			if got, want := strings.Join(ids, " "), hdsRowIDs(shown); got != want {
				t.Fatalf("round %d: drawn %q, told %q", round, got, want)
			}
		}
	}
}
