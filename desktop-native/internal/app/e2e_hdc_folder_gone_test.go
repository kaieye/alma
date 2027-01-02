//go:build e2e

package app

import (
	"strings"
	"testing"
)

// The line in the whole chat, on both themes, and its two ways on.
func TestE2EHdcFolderGone(t *testing.T) {
	for _, dark := range []bool{false, true} {
		name := "light"
		if dark {
			name = "dark"
		}
		t.Run(name, func(t *testing.T) {
			hdcE2ESel = func(s *hdcSel) { s.Pane.FolderGone, s.Pane.AgentStatus = "/Users/me/work/alma-fix", "idle" }
			t.Cleanup(func() { hdcE2ESel = nil })
			e := hdcE2ESetup(t, dark)
			e.cur = "p2" // p1's agent is at work
			tt := e.tt
			e.until(t, "the line", func() bool { return tt.HasText("Choose Another") })
			shot(t, tt, "hdc-folder-gone-"+name)
			if err := tt.Click("Choose Another"); err != nil {
				t.Fatal(err)
			}
			e.until(t, "the dialog", func() bool { return tt.HasText("New workspace") })
			shot(t, tt, "hdc-folder-gone-dialog-"+name)
			if got := strings.Join(tt.Texts(), "|"); !strings.Contains(got, "Claude") {
				t.Fatalf("the chat's own agent isn't in the dialog: %v", got)
			}
		})
	}
}
