package app

import (
	"path/filepath"
	"testing"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/herdr"
)

// An agent's card in an Alma chat opens it on the computer it runs on, also
// when that computer's agents were shown before and another one was picked
// since, on the Alma side: the page kept "Connecting…" for good, because it
// took the computer for followed already (GitHub: alma-releases#1095).
func TestHdsCardOpensOnItsComputerAgain(t *testing.T) {
	t.Setenv("ALMA_NATIVE_PREFS", filepath.Join(t.TempDir(), "ui-prefs.json"))
	a := New()
	t.Cleanup(a.Close)
	a.post = func(func()) {}
	a.client = api.NewClient("http://127.0.0.1:1")
	a.settingsTree = map[string]any{}
	reg := herdr.NewRegistry("http://127.0.0.1:1", rcFakeRemote{[]herdr.RemoteHost{{ID: "pc", Label: "Windows"}}}, hdsPrefs{})
	reg.Refresh()
	t.Cleanup(reg.Close)
	a.hds.reg, a.hds.watched = reg, map[string]bool{}

	card := func() {
		a.hdsOpenPane("pc", "hc:t1")
		rv := a.hdsFollowRoute() // what the page does as it draws
		if rv.sel.Host == nil || rv.sel.Host.ID != "pc" {
			t.Fatalf("the card's page shows %+v, want the computer pc", rv.sel.Host)
		}
	}
	card()
	a.navigate("chat-1")          // back to the conversation
	reg.Select(herdr.LocalHostID) // this computer picked on the Alma side (rcCommit)
	card()

	// The same through history: back to the conversation, forward again.
	a.goBack()
	reg.Select(herdr.LocalHostID)
	a.goForward()
	if rv := a.hdsFollowRoute(); rv.sel.Host == nil || rv.sel.Host.ID != "pc" {
		t.Fatalf("forward shows %+v, want the computer pc", rv.sel.Host)
	}
}
