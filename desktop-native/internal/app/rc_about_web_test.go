package app

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"
	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// A browser tab's About said "updates unsupported" of a server that updates
// itself (GitHub: #1840). It now checks, downloads and restarts that server,
// and loads itself again once the new version answers.
func TestTheWebAboutUpdatesItsServer(t *testing.T) {
	prevLang := i18n.Language()
	i18n.SetLanguage("en")
	defer i18n.SetLanguage(prevLang)
	var mu sync.Mutex
	version, status := "0.4.3267", "idle"
	var posts []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost {
			posts = append(posts, r.URL.Path)
		}
		switch r.URL.Path {
		case "/api/update/status":
			_ = json.NewEncoder(w).Encode(map[string]any{"version": version, "autoUpdateSupported": true,
				"autoUpdateStatus": map[string]any{"status": status, "version": "0.4.3286"}})
		case "/api/update/check":
			status = "update-available"
			_ = json.NewEncoder(w).Encode(map[string]any{"status": status, "version": "0.4.3286"})
		case "/api/update/download":
			status = "update-downloaded"
			_ = json.NewEncoder(w).Encode(map[string]any{"status": status})
		case "/api/update/install":
			_ = json.NewEncoder(w).Encode(map[string]any{"status": "installing"})
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	reloads := 0
	prev, prevReload := aboutOfServer, rcAboutReload
	aboutOfServer, rcAboutReload = true, func() { reloads++ }
	defer func() { aboutOfServer, rcAboutReload = prev, prevReload }()

	a := New()
	a.client = api.NewClient(srv.URL)
	posted := make(chan func(), 1024)
	a.post = func(fn func()) { posted <- fn }
	tt := ui.NewTester(func(c *ui.Context) {
		p := a.palette(c)
		c.Root().Background(p.Background).TextColor(p.Foreground).Padding(24)
		a.settingsAbout(c, p)
	}, 760, 560)
	until := func(words string) {
		t.Helper()
		for range 200 {
			drain(posted, 20*time.Millisecond, nil)
			tt.Advance(20 * time.Millisecond)
			tt.Frame()
			if tt.HasText(words) {
				return
			}
		}
		t.Fatalf("no %q on the page: %q", words, tt.Texts())
	}
	until("0.4.3267")
	until("Check now")
	if !tt.HasText("Discord community") {
		t.Error("the page lost its Help")
	}
	tt.Click("Check now")
	until("Download now")
	artThumbShot(t, tt, "about-web-available")
	tt.Click("Download now")
	until("Restart now")
	tt.Click("Restart now")
	until("Restart to apply update?")
	// The dialog's own button is the last one drawn.
	all := tt.FindAll("Restart now")
	r := all[len(all)-1]
	tt.ClickAt(r.X+r.W/2, r.Y+r.H/2)
	until("Restarting…")
	if reloads != 0 {
		t.Fatal("loaded again before the server was back")
	}
	mu.Lock()
	version, status = "0.4.3286", "idle"
	mu.Unlock()
	a.rcAboutOnReconnect()
	until("0.4.3286")
	if reloads != 1 {
		t.Errorf("loaded again %d times, want once", reloads)
	}
	mu.Lock()
	defer mu.Unlock()
	if want := []string{"/api/update/check", "/api/update/download", "/api/update/install"}; !slices.Equal(posts, want) {
		t.Errorf("asked the server %v, want %v", posts, want)
	}
}
