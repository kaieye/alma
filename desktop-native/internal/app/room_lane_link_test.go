package app

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/yetone/alma/desktop-native/internal/api"
)

// A link a bot hands out may be to the hidden thread it thinks in, which
// reads like its room: the room opens, Back returns to where the link was,
// and nothing typed can land in the hidden one (GitHub: alma-releases#1060).
func TestALinkToARoomsInnerThreadOpensTheRoom(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasPrefix(r.URL.Path, "/api/threads/lane1"):
			_, _ = w.Write([]byte(`{"id":"lane1","title":"Room lane · Alma · Team","metadata":{"teamChannel":true,"botLane":{"botId":"alma","roomThreadId":"room1"}},"messages":[]}`))
		case strings.HasPrefix(r.URL.Path, "/api/threads/room1"):
			_, _ = w.Write([]byte(`{"id":"room1","title":"Team","metadata":{"botRoom":true},"messages":[]}`))
		default:
			_, _ = w.Write([]byte(`{}`))
		}
	}))
	t.Cleanup(srv.Close)
	a, _ := liveApp()
	t.Cleanup(a.Close)
	a.threads = append(a.threads, api.Thread{ID: "room1", Title: "Team", UpdatedAt: time.Now().UTC().Format(time.RFC3339)})
	posted := make(chan func(), 1024)
	a.post = func(fn func()) { posted <- fn }
	a.client = api.NewClient(srv.URL)

	a.almaLinkOpen("alma://thread/lane1")
	for end := time.Now().Add(5 * time.Second); a.current != "room1" && time.Now().Before(end); {
		drain(posted, 20*time.Millisecond, nil)
	}
	if a.current != "room1" {
		t.Fatalf("the link left the window on %q, want the room", a.current)
	}
	if a.threadByID("lane1") != nil {
		t.Error("the hidden thread got into the list")
	}
	a.goBack()
	if a.current != "t1" {
		t.Errorf("Back went to %q, want the chat the link was in", a.current)
	}
}
