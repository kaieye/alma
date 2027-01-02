package herdr

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/yetone/alma/server-go/internal/jsonx"
)

// A worktree taken away under an open chat: the row says so, a "!" command is
// refused, a message goes, and a folder that comes back clears it
// (GitHub: #1802).
func TestPaneFolderGone(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "feature-xyz")
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1_800_000_000, 0)
	turned := 0
	f := NewFolderGone(func() { turned++ })
	f.now, f.goFn = func() time.Time { return now }, func(look func()) { look() }
	id := "p1"
	x := &PaneExtras{Asleep: NewHerdrSleep("", nil), FolderGone: f.Look}
	pane := obj("pane_id", "p1", "agent", "omp", "agent_status", "idle", "cwd", dir)
	// looks twice: the first answer is the one before the look.
	gone := func(p *jsonx.Object) any {
		now = now.Add(folderGoneTTL)
		x.Extras(id, p)
		if o := x.Extras(id, p); o != nil {
			return o.Val("folder_gone")
		}
		return nil
	}
	if g := gone(pane); g != nil {
		t.Fatalf("a folder that is there: %v", g)
	}
	if err := os.Remove(dir); err != nil {
		t.Fatal(err)
	}
	if g := gone(pane); g != dir || turned != 1 {
		t.Fatalf("taken away: %v, told %d times", g, turned)
	}
	// Linux's name for it, and the agent's own folder before the terminal's.
	linux := pane.Clone()
	linux.Set("cwd", "/")
	linux.Set("foreground_cwd", dir+" (deleted)")
	if g := gone(linux); g != dir {
		t.Fatalf("as Linux names it: %v", g)
	}
	// A plain terminal says nothing, nor does a chat on another computer.
	shell := obj("pane_id", "p1", "cwd", dir)
	if g := gone(shell); g != nil {
		t.Fatalf("a terminal: %v", g)
	}
	id = CorePrefix + "box/t1"
	if g := gone(pane); g != nil {
		t.Fatalf("on another computer: %v", g)
	}
	id = "p1"
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if g := gone(pane); g != nil || turned != 2 {
		t.Fatalf("back again: %v, told %d times", g, turned)
	}
}

func TestPaneFolderGoneRefusesCommands(t *testing.T) {
	here := t.TempDir()
	lost := filepath.Join(here, "lost")
	var sent []string
	r := &CallRouter{
		Old: func(method string, params any, _ time.Duration) (any, error) {
			if method == "agent.prompt" {
				text, _ := objOf(params).Val("text").(string)
				sent = append(sent, text)
			}
			return jsonx.NewObject(), nil
		},
		Snapshot: func() *jsonx.Object {
			return obj("panes", []any{
				obj("pane_id", "lost", "agent", "omp", "cwd", lost),
				obj("pane_id", "here", "agent", "omp", "cwd", here),
			})
		},
	}
	for _, c := range []struct {
		pane, text string
		refused    bool
	}{
		{"lost", "!pwd -P", true},
		{"lost", "  !!git status", true},
		{"lost", "go on", false},
		{"lost", "!766\nnot a command", false},
		{"here", "!pwd -P", false},
		{"unknown", "!pwd -P", false},
	} {
		sent = nil
		_, err := r.CallDirect("agent.prompt", obj("target", c.pane, "text", c.text), time.Second)
		var rpc *RPCError
		if refused := errors.As(err, &rpc) && rpc.Code == "folder_gone"; refused != c.refused || refused == (len(sent) > 0) {
			t.Errorf("%s %q: err %v, sent %q", c.pane, c.text, err, sent)
		}
	}
}
