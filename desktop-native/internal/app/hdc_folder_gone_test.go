package app

import (
	"testing"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// A chat whose folder was taken away says so in one line over the composer,
// until it is closed; a folder that goes later says so again (#1802).
func TestHdcFolderGoneBar(t *testing.T) {
	a := &App{}
	p := theme.Light()
	pane := herdr.ChatPaneOf(herdr.Snapshot{}, herdr.Pane{ID: "hc:w1", Agent: "codex", AgentStatus: "idle",
		FolderGone: "/Users/me/work/alma-fix"})
	ps := &hdcPaneSt{key: "local:hc:w1", sel: &hdcSel{HostID: "local", Pane: pane}}
	tt := ui.NewTester(func(c *ui.Context) {
		ui.Column(c).Width(560).Children(func() {
			if hdcFolderGoneShows(ps, ps.sel.Pane) {
				a.hdcFolderGoneBar(c, p, ps)
			}
		})
	}, 600, 120)
	tt.Frame()
	if !tt.HasText("The folder alma-fix is gone") || !tt.HasText("Choose Another") {
		t.Fatalf("the line: %v", tt.Texts())
	}
	if tt.HasText("Archive") {
		t.Fatal("offers to archive on a computer that can't")
	}
	if err := tt.Click("Close"); err != nil {
		t.Fatal(err)
	}
	tt.Frame()
	if tt.HasText("The folder alma-fix is gone") {
		t.Fatal("still there after it was closed")
	}
	ps.sel.Pane.FolderGone = "/Users/me/work/other"
	tt.Frame()
	if !tt.HasText("The folder other is gone") {
		t.Fatalf("the next folder: %v", tt.Texts())
	}
	ps.sel.Pane.FolderGone = ""
	tt.Frame()
	if tt.HasText("is gone") {
		t.Fatal("the folder is there again, and the line too")
	}
}

func TestHdcFolderName(t *testing.T) {
	for path, want := range map[string]string{
		"/Users/me/work/alma-fix": "alma-fix", "/Users/me/work/alma-fix/": "alma-fix",
		`C:\Users\me\work\fix`: "fix", "/": "/", `C:\`: "C:",
	} {
		if got := hdcFolderName(path); got != want {
			t.Errorf("%q is %q, want %q", path, got, want)
		}
	}
}
