package app

import (
	"testing"

	"github.com/yetone/alma/desktop-native/internal/herdr"
)

// hdsTreeOf is what a unit of kids shows under its lead "lead", with how many
// finished ones its fold row counts.
func hdsTreeOf(a *App, kids []herdr.Conversation, active string, shut bool) (shown []herdr.Conversation, folded int, t hdsTree) {
	u := hdsUnit{Lead: hdsConv("lead", herdr.StatusIdle), Kids: kids}
	t = hdsUnitTree(&u, active)
	return a.hdsTreeShown(nil, t, -1, 1, "lead", shut), a.hdsTreeGroupOf(t, -1, 1, "lead", shut).done, t
}

// X: C2hhh1992761 — a lead that started many agents filled the list with
// them after they finished. Finished ones fold under one row; the open
// chat, one at work or asking, and agents a person opened stay rows.
func TestHdsKidsShownFoldsFinished(t *testing.T) {
	a := &App{}
	kid := func(id string, st herdr.AgentStatus, under, parent string) herdr.Conversation {
		return herdr.Conversation{Tab: herdr.Tab{ID: id}, Pane: herdr.Pane{ID: id + "p", Agent: "claude", AgentStatus: st, Parent: parent}, Under: under}
	}
	kids := []herdr.Conversation{
		kid("w1", herdr.StatusDone, "lead", ""),
		kid("w2", herdr.StatusWorking, "lead", ""),
		kid("w3", herdr.StatusIdle, "lead", ""),
		kid("w4", herdr.StatusBlocked, "lead", ""),
		kid("h1", herdr.StatusDone, "", "leadp"), // hc run --bg helper
		kid("s1", herdr.StatusIdle, "", ""),      // a split a person opened
		kid("w5", herdr.StatusDone, "lead", ""),  // the open chat
	}
	shown, folded, _ := hdsTreeOf(a, kids, "w5", false)
	if folded != 3 {
		t.Fatalf("folded = %d, want 3", folded)
	}
	if got, want := hdsRowIDs(shown), "w2 w4 s1 w5"; got != want {
		t.Fatalf("shown = %q, want %q", got, want)
	}
	a.hdsKidsOpenSet("lead", true)
	shown, folded, _ = hdsTreeOf(a, kids, "w5", false)
	if folded != 3 || len(shown) != len(kids) {
		t.Fatalf("open: %d shown, %d folded", len(shown), folded)
	}
	a.hdsKidsOpenSet("lead", false)
	// One finished child stays a row: a fold row would save nothing.
	shown, folded, _ = hdsTreeOf(a, kids[:2], "", false)
	if folded != 0 || len(shown) != 2 {
		t.Fatalf("one finished: %d shown, %d folded", len(shown), folded)
	}
}

func TestHdsKidsShownWithParentFold(t *testing.T) {
	a := &App{}
	kid := func(id string, st herdr.AgentStatus, under string) herdr.Conversation {
		return herdr.Conversation{Tab: herdr.Tab{ID: id}, Pane: herdr.Pane{ID: id + "p", Agent: "claude", AgentStatus: st}, Under: under}
	}
	kids := []herdr.Conversation{
		kid("w1", herdr.StatusWorking, "lead"),
		kid("w2", herdr.StatusWorking, "lead"),
		kid("w3", herdr.StatusDone, "lead"),
		kid("w4", herdr.StatusBlocked, "lead"),
		kid("s1", herdr.StatusIdle, ""),
		kid("w5", herdr.StatusDone, "lead"),
	}
	// An open parent: a single finished one stays a row.
	shown, folded, _ := hdsTreeOf(a, kids, "w5", false)
	if folded != 0 || len(shown) != len(kids) {
		t.Fatalf("open with 1 done: shown=%d folded=%d", len(shown), folded)
	}
	// A shut one keeps only the blocked and the open chat.
	shown, folded, tree := hdsTreeOf(a, kids, "w5", true)
	if got, want := hdsRowIDs(shown), "w4 w5"; got != want || folded != 0 || tree.hidden(-1) != 4 {
		t.Fatalf("shut: shown=%q folded=%d hidden=%d, want %q 0 4", got, folded, tree.hidden(-1), want)
	}
	for n := 1; n <= 2; n++ { // all at work: all go, a single one too
		shown, folded, tree = hdsTreeOf(a, kids[:n], "", true)
		if len(shown) != 0 || folded != 0 || tree.hidden(-1) != n {
			t.Fatalf("%d working, shut: shown=%d folded=%d hidden=%d", n, len(shown), folded, tree.hidden(-1))
		}
	}
}

func TestHdsParentFoldStateToggle(t *testing.T) {
	a := &App{}
	host := "test-host-parent-fold"
	if a.hdsParentFolded(host, "t1") {
		t.Fatal("default should be expanded")
	}
	a.hdsToggleParentFolded(host, "t1")
	if !a.hdsParentFolded(host, "t1") {
		t.Fatal("expected folded after toggle")
	}
	a.hdsToggleParentFolded(host, "t1")
	if a.hdsParentFolded(host, "t1") {
		t.Fatal("expected expanded after second toggle")
	}
}
