package app

import (
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// Plain terminals beside an agent (GitHub #1848, #158). A herdr tab can
// hold a shell next to its agent: it has a row of its own under the
// agent's, opens like a chat does, and closes on its own. "New terminal"
// on any row splits one off, to the right or below, in the same folder.

// hdsTermSub is the row menu's New terminal submenu (ctxSubOpen).
const hdsTermSub = "term"

// hdsIsTerm is whether the pane is a plain terminal: no agent runs in it
// and none did.
func hdsIsTerm(pn herdr.Pane) bool {
	return pn.Agent == "" && pn.SessionAgent == "" && pn.Disconnected == nil
}

// hdsShellRow is whether the row is a plain terminal beside something
// else in its tab. What a tab's menu does (rename, mute, close, archive)
// would reach the agent beside it.
func hdsShellRow(cv herdr.Conversation) bool {
	return !hdsIsLead(cv) && hdsIsTerm(cv.Pane)
}

// hdsShellPane is hdsShellRow by the pane.
func hdsShellPane(s herdr.Snapshot, paneID string) bool {
	pn := s.FindPane(paneID)
	return pn != nil && hdsIsTerm(*pn) && herdr.ConversationRowID(s, pn.ID) != pn.TabID
}

// hdsTermTarget is the pane New terminal opens one beside, nil when the
// pane is not running.
func hdsTermTarget(sel hdsSel, pn herdr.Pane) *herdr.Pane {
	if sel.Store == nil || sel.Host == nil || pn.ID == "" || pn.Sleeping || pn.Disconnected != nil {
		return nil
	}
	return &pn
}

// hdsTermCtxMenu is the menu of a plain terminal's own row: open it
// beside the chat, another one beside it, close it.
func (a *App) hdsTermCtxMenu(sel hdsSel, cv herdr.Conversation, x, y float32) *hdsCtxMenu {
	t := cv.Tab
	m := &hdsCtxMenu{tab: &t, x: x, y: y, termOnly: true, term: hdsTermTarget(sel, cv.Pane)}
	if m.term == nil {
		pn := cv.Pane
		m.term = &pn
	}
	if sel.Host != nil {
		m.host = sel.Host.ID
		if an := a.hdcSplitAnchor(); an != "" && an != hdcSplitID(sel.Host.ID, cv.Pane.ID) || a.hdcSplitShown(sel.Host.ID, cv.Pane.ID) {
			m.split = cv.Pane.ID
		}
	}
	return m
}

// hdsTermMenuItem is the New terminal line, which opens its submenu; at is
// the line while that is open.
func (a *App) hdsTermMenuItem(c *ui.Context, p *theme.Palette, hover *subHover, m hdsCtxMenu, open bool) (at ui.Rect, on bool) {
	if m.term == nil || m.host == "" {
		return at, false
	}
	b := sbMenuItem(c, p, "term-sub", luTerminal, p.Foreground, i18n.T("herdr.term.new", "New terminal"), p.Foreground, func() {
		ui.Icon(c, sbIChevronRight).Size(14, 14).TextColor(p.Foreground).Shrink(0)
	})
	hover.trigger(hdsTermSub, b, open)
	if a.hds.ctxSubOpen != hdsTermSub {
		return at, false
	}
	b.Background(p.Muted)
	return b.Bounds(), true
}

// hdsTermSubmenu is where the new terminal goes.
func (a *App) hdsTermSubmenu(c *ui.Context, p *theme.Palette, sel hdsSel, m hdsCtxMenu, x, y float32, open bool) ui.Element {
	s := &a.hds
	sub := ctxMenuPanel(c, "hds-ctx-term", p, 180).Absolute().Left(x).Top(y)
	sub.Children(func() {
		for _, it := range hdsTermSides() {
			if sbMenuItem(c, p, "term-"+it.dir, it.icon, p.Foreground, it.label, p.Foreground, nil).Clicked() && open {
				pn := *m.term
				s.ctxMenu, s.ctxSubOpen = nil, ""
				a.hdsSplitTerm(sel, pn, it.dir)
			}
		}
	})
	return sub
}

type hdsTermSide struct {
	dir   string // herdr's: right or down
	label string
	icon  *ui.SVG
}

func hdsTermSides() []hdsTermSide {
	return []hdsTermSide{
		{"right", i18n.T("herdr.term.splitRight", "Split right"), cvsiColumns2},
		{"down", i18n.T("herdr.term.splitDown", "Split down"), cvsiRows2},
	}
}

func hdsTermCloseLabel() string { return i18n.T("herdr.term.close", "Close terminal…") }

// hdsTermCloseItem closes the terminal the menu is for, and only it.
func (a *App) hdsTermCloseItem(c *ui.Context, p *theme.Palette, sel hdsSel, m hdsCtxMenu, open bool) {
	menuSeparator(c, p)
	if sbMenuItem(c, p, "close", hdsIX, p.Destructive, hdsTermCloseLabel(), p.Destructive, nil).Margin(0).Clicked() && open {
		a.hds.ctxMenu, a.hds.ctxSubOpen = nil, ""
		a.hdsTermClose(sel, *m.tab, *m.term)
	}
}

// hdsTermClose closes one pane of a tab, asking first as closing a tab
// does.
func (a *App) hdsTermClose(sel hdsSel, tab herdr.Tab, pn herdr.Pane) {
	if sel.Host == nil {
		return
	}
	pd := hdsPending{kind: "closePane", tab: tab, pane: pn, host: sel.Host.ID}
	if hdsCloseConfirmOn() {
		a.hdsAsk(&pd)
		return
	}
	a.hdsClose(sel, pd)
}

// hdsTermClosed leaves a terminal that was just closed for what is left of
// its tab.
func (a *App) hdsTermClosed(sel hdsSel, tab herdr.Tab) {
	if sel.Host == nil {
		return
	}
	if lead := herdr.PrimaryPane(sel.State.Snapshot, tab); lead != nil && lead.ID != a.hds.shownPane {
		a.hdsOpenPane(sel.Host.ID, lead.ID)
		return
	}
	a.navigate("/agents")
}

// hdsSplitTerm opens a plain terminal beside pn, in its tab and its
// folder, and shows the two side by side as herdr has them.
func (a *App) hdsSplitTerm(sel hdsSel, pn herdr.Pane, dir string) {
	if sel.Host == nil || sel.Store == nil || a.hds.splitting {
		return
	}
	st, host := sel.Store, sel.Host.ID
	a.hds.splitting = true
	go func() {
		id, err := st.SplitPane(a.ctx, pn.ID, dir, pn.Cwd)
		a.update(func() { a.hds.splitting = false })
		switch {
		case herdr.LacksMethod(err):
			a.update(func() {
				a.pushToast(toastError, i18n.T("herdr.term.update", "Update Alma on that computer to split terminals."), "")
			})
		case err != nil:
			a.hdsFail("herdr.term.splitFailed", "Couldn't open a terminal: {{error}}", err)
		case id != "":
			a.update(func() { a.hdsShowSplitTerm(st, host, pn, id, dir) })
		}
	}()
}

// hdsShowSplitTerm puts the terminal just made beside the pane it was
// split from. Where there is no room for one more it takes the page.
func (a *App) hdsShowSplitTerm(st *herdr.Store, host string, pn herdr.Pane, id, dir string) {
	s := &a.hds
	if st.State().Snapshot.FindPane(id) == nil {
		s.fresh = herdr.Pane{ID: id, WorkspaceID: pn.WorkspaceID, TabID: pn.TabID, Cwd: pn.Cwd, Scrollback: -1}
		s.freshHost, s.freshUntil = host, time.Now().Add(hdsFreshFor)
		artHdDockDrop(host, id) // no dock left from a pane that had this id
		time.AfterFunc(hdsFreshFor, func() { a.update(func() {}) })
	}
	if a.hdcSplitAnchor() != hdcSplitID(host, pn.ID) {
		a.hdsOpenPane(host, pn.ID)
	}
	side := "right"
	if dir == "down" {
		side = "bottom"
	}
	from, to := hdcSplitID(host, pn.ID), hdcSplitID(host, id)
	sp := a.hdcSplit()
	if !cvSplitRoom(sp.trees, from, from, side, to) {
		a.hdsOpenNewPane(host, id)
		return
	}
	a.hdcSplitSet(cvSplitInsert(sp.trees, from, to, side))
	n3bRequestNewPaneFocus(id, time.Now())
}

// hdsTermPageMenu is the right-click menu of a pane's own page: a new
// terminal beside it (GitHub #158), and for a plain terminal beside an
// agent its closing. below: other items come before these.
func (a *App) hdsTermPageMenu(m *ui.Menu, hostID, paneID string, below bool) {
	sel := a.hdsOnHost(a.hdsSelected(), hostID)
	if sel.Store == nil || sel.Host == nil {
		return
	}
	pn := sel.State.Snapshot.FindPane(paneID)
	if pn == nil {
		return
	}
	target, tab := hdsTermTarget(sel, *pn), sel.State.Snapshot.FindTab(pn.TabID)
	if target == nil {
		return
	}
	if below {
		m.Separator()
	}
	for _, it := range hdsTermSides() {
		if m.Item(it.label).Chosen() {
			a.hdsSplitTerm(sel, *target, it.dir)
		}
	}
	if tab == nil || !hdsIsTerm(*pn) {
		return
	}
	if lead := herdr.PrimaryPane(sel.State.Snapshot, *tab); lead == nil || lead.ID == pn.ID {
		return
	}
	m.Separator()
	if m.Item(hdsTermCloseLabel()).Chosen() {
		a.hdsTermClose(sel, *tab, *pn)
	}
}

// hdsTermTextMenu is hdsTermPageMenu on a message, whose text keeps its
// own items first.
func (a *App) hdsTermTextMenu(el ui.Element, sel *hdcSel) {
	if more := a.hdsTermTextItems(sel); more != nil {
		el.ContextMenu(func(m *ui.Menu) {
			m.EditItems()
			more(m)
		})
	}
}

// hdsTermTextItems is what hdsTermTextMenu adds, for a Markdown view,
// whose menu is its own (markdown.Options.MenuItems). Nil for a chat that
// isn't a live pane's (the archive's preview).
func (a *App) hdsTermTextItems(sel *hdcSel) func(*ui.Menu) {
	if sel == nil || sel.Store == nil {
		return nil
	}
	host, pane := sel.HostID, sel.Pane.ID
	return func(m *ui.Menu) { a.hdsTermPageMenu(m, host, pane, true) }
}
