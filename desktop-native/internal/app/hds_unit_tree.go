package app

// The agents under a chat of the agents list, as the tree they are: an agent
// one of them opened stands under that one, to any depth, and every row with
// others under it folds them. The list used to know a lead, its children and
// theirs, and an agent further down was in no row at all: not when it waited
// for an approval, not when it was the chat on screen (postmortem/917).

import (
	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// hdsTreeMax is how many steps in from its lead a row is drawn, as in Alma's
// own list. One further down stands there too, after the one it is under: a
// step takes 19 of the sidebar's 280, and the title is what is left.
const hdsTreeMax = leadNestMax

// hdsTreeRow is an agent under a unit's lead.
type hdsTreeRow struct {
	cv    *herdr.Conversation
	under int  // the row it is under, -1 for the lead's
	end   int  // the rows after it, up to this one, are under it
	done  bool // it has finished, and so has every one under it (hdsKidDone)
	kept  bool // it, or one under it, stays in sight whatever is folded
}

// hdsTree is a unit's children, each after the one it is under.
type hdsTree []hdsTreeRow

// hdsUnitTree puts u's children under the agents that opened them, in u's
// order among those of the same one. A tab is under the tab it is listed
// under, and a further agent of a tab under that tab's lead.
func hdsUnitTree(u *hdsUnit, activeTab string) hdsTree {
	if len(u.Kids) == 0 {
		return nil
	}
	lead := u.Lead.Tab.ID
	deep := false
	for i := range u.Kids {
		if k := &u.Kids[i]; k.Tab.ID != lead && (!hdsIsLead(*k) || k.Under != "" && k.Under != lead) {
			deep = true
			break
		}
	}
	t := make(hdsTree, 0, len(u.Kids))
	if !deep {
		for i := range u.Kids {
			t = append(t, hdsTreeRow{cv: &u.Kids[i], under: -1, end: i + 1})
		}
	} else {
		at := make(map[string]int, len(u.Kids)) // a tab → its lead's place in Kids
		for i := range u.Kids {
			if k := &u.Kids[i]; hdsIsLead(*k) {
				at[k.Tab.ID] = i
			}
		}
		const top = -1
		kids := make(map[int][]int, len(u.Kids))
		for i := range u.Kids {
			k := &u.Kids[i]
			tab := k.Tab.ID
			if hdsIsLead(*k) {
				tab = k.Under
			}
			up, ok := at[tab]
			if !ok || up == i {
				up = top
			}
			kids[up] = append(kids[up], i)
		}
		placed := make([]bool, len(u.Kids))
		var put func(i, under int)
		put = func(i, under int) {
			if placed[i] {
				return
			}
			placed[i] = true
			r := len(t)
			t = append(t, hdsTreeRow{cv: &u.Kids[i], under: under})
			for _, k := range kids[i] {
				put(k, r)
			}
			t[r].end = len(t)
		}
		for _, i := range kids[top] {
			put(i, -1)
		}
		for i := range u.Kids { // none is ever left out of the list, whatever its parents say
			put(i, -1)
		}
	}
	for i := len(t) - 1; i >= 0; i-- { // those under a row come after it
		r := &t[i]
		r.done, r.kept = hdsKidDone(*r.cv, activeTab), hdsKidPinnedWhenParentFolded(*r.cv, activeTab)
		for k := i + 1; k < r.end; k = t[k].end {
			r.done, r.kept = r.done && t[k].done, r.kept || t[k].kept
		}
	}
	return t
}

// under is the rows under row at (-1: the lead), its own and theirs.
func (t hdsTree) under(at int) (lo, hi int) {
	if at < 0 {
		return 0, len(t)
	}
	return at + 1, t[at].end
}

// hidden is how many agents a fold of row at puts away.
func (t hdsTree) hidden(at int) int {
	n := 0
	for i, hi := t.under(at); i < hi; i++ {
		if !t[i].kept {
			n++
		}
	}
	return n
}

// hdsTreeGroup is the rows drawn one step in from the row they are under:
// its own, and at the last step all the ones under those too.
type hdsTreeGroup struct {
	rows []int
	on   []bool // in sight
	shut []bool // a fold over the row's own rows puts them away
	done int    // the finished agents of the fold row, 0 for no such row
	flat bool   // the last step
}

func hdsSubFoldKey(row string) string { return "hdsub:" + row }

// hdsTreeGroupOf is the group under row at, step steps in. shut is whether a
// fold, of that row or of one it is under, puts the group away: then only
// what is kept in sight stays. key is that row's id.
func (a *App) hdsTreeGroupOf(t hdsTree, at, step int, key string, shut bool) hdsTreeGroup {
	g := hdsTreeGroup{flat: step >= hdsTreeMax}
	lo, hi := t.under(at)
	for i := lo; i < hi; {
		g.rows = append(g.rows, i)
		if t[i].done {
			if g.flat {
				g.done++
			} else {
				g.done += t[i].end - i
			}
		}
		if g.flat {
			i++
		} else {
			i = t[i].end
		}
	}
	if g.done < hdsKidFoldMin {
		g.done = 0
	}
	open := g.done == 0 || a.hds.kidsOpen[key]
	g.on, g.shut = make([]bool, len(g.rows)), make([]bool, len(g.rows))
	for n, i := range g.rows {
		s := shut
		if up := t[i].under; g.flat && up != at { // its own stands before it in this group
			s = g.shut[up-lo]
		}
		if s {
			g.on[n] = t[i].kept
		} else {
			g.on[n] = open || !t[i].done
		}
		// One that goes with a fold over it keeps its own rows as they are.
		g.shut[n] = s && (g.flat || g.on[n]) || t[i].end > i+1 && a.lgFolded(hdsSubFoldKey(t[i].cv.RowID()), false)
	}
	if shut {
		g.done = 0
	}
	return g
}

// hdsTreeShown adds the rows in sight under row at to out, top to bottom.
func (a *App) hdsTreeShown(out []herdr.Conversation, t hdsTree, at, step int, key string, shut bool) []herdr.Conversation {
	g := a.hdsTreeGroupOf(t, at, step, key, shut)
	for n, i := range g.rows {
		if !g.on[n] {
			continue
		}
		out = append(out, *t[i].cv)
		if !g.flat && t[i].end > i+1 {
			out = a.hdsTreeShown(out, t, i, step+1, t[i].cv.RowID(), g.shut[n])
		}
	}
	return out
}

// hdsTreeRows draws the rows under over, the row at (-1: the lead), and one
// more for the finished among them.
func (a *App) hdsTreeRows(c *ui.Context, p *theme.Palette, t hdsTree, at, step int, key string, shut bool, over ui.Element, one func(herdr.Conversation, *hdsRowFold) ui.Element) {
	g := a.hdsTreeGroupOf(t, at, step, key, shut)
	fold := len(g.rows) // the fold row is the last
	a.hdsKidRows(c, hdsLinkAbove(over), fold+1, func(n int) string {
		if n == fold {
			return "kid-fold:" + key
		}
		return "kid:" + t[g.rows[n]].cv.RowID()
	}, func(n int) bool {
		if n == fold {
			return g.done > 0
		}
		return g.on[n]
	}, func(n int, above float32, last bool) {
		ui.Column(c.Key("in")).Shrink(0).Padding(0, 0, 0, hdsKidIn()).Children(func() {
			if n == fold {
				hdsKidLinkAt(c, p, above, hdsPlainMid(), last)
				open := a.hds.kidsOpen[key]
				if a.hdsKidFold(c, p, g.done, open) {
					a.hdsKidsOpenSet(key, !open)
				}
				return
			}
			hdsKidLink(c, p, above, last)
			i := g.rows[n]
			cv := *t[i].cv
			if t[i].end == i+1 {
				one(cv, nil)
				return
			}
			row := one(cv, a.hdsSubRowFold(t, i))
			if !g.flat {
				a.hdsTreeRows(c, p, t, i, step+1, cv.RowID(), g.shut[n], row, one)
			}
		})
	})
}

func (a *App) hdsKidsOpenSet(key string, open bool) {
	if !open {
		delete(a.hds.kidsOpen, key)
		return
	}
	if a.hds.kidsOpen == nil {
		a.hds.kidsOpen = map[string]bool{}
	}
	a.hds.kidsOpen[key] = true
}

// hdsSubRowFold is what folds the rows under row i: at the row's end, as its
// lead's is, so every title and mark of a step stands on one line.
func (a *App) hdsSubRowFold(t hdsTree, i int) *hdsRowFold {
	key := hdsSubFoldKey(t[i].cv.RowID())
	f := &hdsRowFold{
		open:     !a.lgFolded(key, false),
		trailing: true,
		tip:      i18n.T("legion.nest.hideSessions", "Hide sub-sessions"),
		onClick:  func() { a.lgToggleFold(key, false) },
	}
	if !f.open {
		f.tip, f.count = i18n.T("legion.nest.showSessions", "Show sub-sessions"), t.hidden(i)
	}
	return f
}
