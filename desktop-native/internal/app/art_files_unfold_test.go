package app

import (
	"testing"

	"github.com/egoist/mygo/ui"
)

// A file opened from a chat folds the explorer for its preview; Files
// brought up again from the dock shows the explorer.
func TestArtFilesTabUnfoldsExplorer(t *testing.T) {
	a, _ := liveApp()
	a.sidebarShown = true
	s := a.artS()
	s.lastCurrent = "t1"
	s.wsID, s.threadID = "ws1", "t1"
	s.open, s.contentVisible = true, true
	s.tab = artTabFiles
	s.files.loaded, s.files.wrapLoaded = true, true
	a.artSetExplorerCollapsed(s, true) // ts_fileref / src_resources: a chat's file
	tt := ui.NewTester(a.View, 1280, 900)
	mdSettle(tt)
	if !s.explorerCollapsed {
		t.Fatal("the chat's file preview lost its fold")
	}
	a.artSetTab(artTabDiff)
	mdSettle(tt)
	if err := tt.Click("Files"); err != nil {
		t.Fatal(err)
	}
	mdSettle(tt)
	if s.tab != artTabFiles || s.explorerCollapsed {
		t.Fatalf("Files tab: tab %q, explorer folded %v", s.tab, s.explorerCollapsed)
	}

	// ⌘⌥B reopening the dock onto Files.
	a.artSetExplorerCollapsed(s, true)
	a.artToggle()
	a.artToggle()
	if !s.open || s.explorerCollapsed {
		t.Fatalf("⌘⌥B: open %v, explorer folded %v", s.open, s.explorerCollapsed)
	}
}

// The explorer folded with its own button stays folded beside a file when
// Files is brought up again, here and in another chat; its button, or no
// file to show, brings the tree back (GitHub: #1843).
func TestArtExplorerFoldIsKept(t *testing.T) {
	a, _ := liveApp()
	t.Cleanup(func() { artPrefSet(artExplorerFoldedPref, false) })
	s := a.artS()
	s.wsID, s.threadID = "ws1", "t1"
	s.files.selected = "a.go"
	a.artFoldByHand(s, true)

	a.artUnfoldOnFiles(s, artTabDiff)
	a.artUnfoldOnFiles(s, artTabFiles)
	if !s.explorerCollapsed {
		t.Fatal("Files brought up again unfolded the explorer the user folded")
	}
	other := "b.go"
	a.c1ArtResumeFile(s, &c1ArtDockSession{SelectedFilePath: &other})
	if !s.files.pendingFolded {
		t.Fatal("another chat's file brings the explorer back")
	}
	s.files.pending = ""
	a.c1ArtResumeFile(s, &c1ArtDockSession{})
	if s.explorerCollapsed {
		t.Fatal("no file open and no tree either: an empty pane")
	}

	s.files.selected = "a.go"
	a.artFoldByHand(s, false)
	a.artSetExplorerCollapsed(s, true) // a chat's file folds it for its preview
	a.artUnfoldOnFiles(s, artTabFiles)
	if s.explorerCollapsed {
		t.Fatal("a fold of the preview's own was kept")
	}
}
