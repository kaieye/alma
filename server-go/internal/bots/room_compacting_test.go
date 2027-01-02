package bots

import (
	"encoding/json"
	"slices"
	"testing"
	"time"
)

// A bot's lane was summed up for nine minutes while the room said it was
// thinking (GitHub: #1846): the room now says what goes on, and stops saying
// it when that is done or the turn ends before it is.
func TestRoomSaysALaneIsCompacting(t *testing.T) {
	g := newGroupFixture(t)
	event := func(typ, lane string) {
		f, _ := json.Marshal(map[string]any{"type": typ, "data": map[string]any{"threadId": lane, "byAgent": true}})
		g.orch.ObserveThreadEvent(f)
	}
	compacting := func() []string {
		r, _ := g.orch.GetRoom(g.ctx, g.room.ThreadID)
		return r.Runtime.CompactingBotIDs
	}
	told := func(want ...string) {
		t.Helper()
		waitForCondition(t, 2*time.Second, func() bool {
			g.host.evMu.Lock()
			defer g.host.evMu.Unlock()
			for i := len(g.host.events) - 1; i >= 0; i-- {
				e := g.host.events[i]
				if m, ok := e.data.(map[string]any); ok && e.typ == "room_state_changed" && m["threadId"] == g.room.ThreadID {
					ids, ok := m["compactingBotIds"].([]string)
					return ok && slices.Equal(ids, want)
				}
			}
			return false
		})
	}
	release := make(chan struct{})
	g.devTurns(`{"actionable": false}`, func(_ int, _ StartBotTurnOpts, stop <-chan struct{}) (string, string) {
		select {
		case <-release:
		case <-stop:
		}
		return "done", ""
	})
	if got := compacting(); got == nil || len(got) != 0 {
		t.Fatalf("at rest: %#v, want an empty list", got)
	}
	g.owner(t, "@developer carry on")
	g.waitTurns(t, 1)
	lane := g.turns()[0].ThreadID

	// Another chat's is not the room's.
	event("context_compaction_started", "th_elsewhere")
	if got := compacting(); len(got) != 0 {
		t.Fatal(got)
	}
	event("context_compaction_started", lane)
	if got := compacting(); !slices.Equal(got, []string{g.dev.ID}) {
		t.Fatalf("compacting = %v", got)
	}
	told(g.dev.ID)
	event("context_compacted", lane)
	if got := compacting(); len(got) != 0 {
		t.Fatal(got)
	}
	told()

	// The turn ends with no word that the compaction did.
	event("context_compaction_started", lane)
	told(g.dev.ID)
	close(release)
	g.settle(t)
	if got := compacting(); len(got) != 0 {
		t.Fatal(got)
	}
	told()
}
