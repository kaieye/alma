package app

import (
	"encoding/json"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// qoServer answers the accounts of quotaTestReply in the order it was told
// to keep; an old one says nothing of an order.
type qoServer struct {
	mu   sync.Mutex
	ids  []string
	puts [][]string
	old  bool
	fail bool
}

func (s *qoServer) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	switch r.URL.Path {
	case "/api/quotas":
		var all map[string]any
		_ = json.Unmarshal([]byte(quotaTestReply(time.Now())), &all)
		if !s.old {
			all["arranged"] = len(s.ids) > 0
		}
		list := all["accounts"].([]any)
		at := func(v any) int {
			if i := slices.Index(s.ids, v.(map[string]any)["id"].(string)); i >= 0 {
				return i
			}
			return len(s.ids)
		}
		slices.SortStableFunc(list, func(x, y any) int { return at(x) - at(y) })
		_ = json.NewEncoder(w).Encode(all)
	case api.QuotaOrderPath:
		var body struct {
			IDs []string `json:"ids"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		s.puts = append(s.puts, body.IDs)
		if s.fail {
			w.WriteHeader(500)
			_, _ = w.Write([]byte(`{"error":"The order could not be saved"}`))
			return
		}
		s.ids = body.IDs
		_, _ = w.Write([]byte(`{"success":true}`))
	default:
		_, _ = w.Write([]byte(`{}`))
	}
}

func (s *qoServer) sent() [][]string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.puts)
}

// A block in the panel is dragged to its place: the others make way as it
// goes, the foot follows, the computer keeps the order, and the block's menu
// has the way back (GitHub: #1339).
func TestQuotaAccountsDragIntoOrder(t *testing.T) {
	prev := i18n.Language()
	i18n.SetLanguage("en")
	t.Cleanup(func() { i18n.SetLanguage(prev) })
	s := &qoServer{}
	srv := httptest.NewServer(s)
	t.Cleanup(srv.Close)
	store, path := filepath.Join(t.TempDir(), "local.json"), cvLocalPath
	cvLocalPath = func() string { return store }
	t.Cleanup(func() { localFiles.flush(); cvLocalPath = path })
	env := newHdtLayoutHarness(t, 1200, &hdtLayoutHost{}, true, 260)
	a, tt := env.a, env.tt
	a.client = api.NewClient(srv.URL)
	frames := func(n int) {
		for range n {
			env.step(16 * time.Millisecond)
			tt.Frame()
			time.Sleep(time.Millisecond)
		}
	}
	shot := func(name string) {
		dir := os.Getenv("ALMA_SHOTS")
		if dir == "" {
			return
		}
		f, err := os.Create(filepath.Join(dir, "quota-order-"+name+".png"))
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		if err := png.Encode(f, tt.Image()); err != nil {
			t.Fatal(err)
		}
	}
	until := func(what string, cond func() bool) {
		t.Helper()
		for range 400 {
			if frames(1); cond() {
				frames(15)
				return
			}
		}
		shot("failed")
		t.Fatalf("no %s; texts: %q", what, tt.Texts())
	}
	// Each account by a text only its block has.
	marks := map[string]string{"codex:1": "me@example.com · Pro", "codex:2": "Work · Plus", "claude:1": "me@example.com · Max", "agy:1": "Gemini Models", "deepseek:1": "DeepSeek"}
	shown := func() string {
		var ids []string
		y := map[string]float32{}
		for id, text := range marks {
			if at, ok := tt.Find(text); ok {
				ids, y[id] = append(ids, id), at.Y
			}
		}
		slices.SortFunc(ids, func(x, z string) int { return int(y[x] - y[z]) })
		return strings.Join(ids, " ")
	}
	want := func(when, order string) {
		t.Helper()
		if got := shown(); got != order {
			t.Errorf("%s: %q, want %q", when, got, order)
		}
	}
	mid := func(text string) (float32, float32) {
		t.Helper()
		at, ok := tt.Find(text)
		if !ok {
			t.Fatalf("no %q in %q", text, tt.Texts())
		}
		return at.X + 12, at.Y + at.H/2
	}
	hold := func(text, over string) (x, y float32) {
		t.Helper()
		x, y = mid(text)
		tt.Press(x, y)
		tt.Move(x, y+4)
		_, to := mid(over)
		for i := 1; i <= 8; i++ {
			tt.Move(x, y+(to-y)*float32(i)/8)
			frames(1)
		}
		frames(12)
		return x, to
	}

	until("figures in the foot", func() bool { return tt.HasText("24%") })
	if err := tt.Click("24%"); err != nil {
		t.Fatal(err)
	}
	frames(25)
	const usual = "claude:1 codex:1 codex:2 agy:1 deepseek:1"
	want("as it comes", usual)

	x, y := hold("me@example.com · Pro", "me@example.com · Max")
	want("while the block is held", "codex:1 claude:1 codex:2 agy:1 deepseek:1")
	shot("held")
	if n := len(s.sent()); n != 0 {
		t.Errorf("%d orders sent before the block was let go", n)
	}
	tt.Release(x, y)
	until("order on the computer", func() bool { return len(s.sent()) == 1 })
	until("its answer", func() bool { return !a.sb.quota.from[""].busy })
	if got := strings.Join(s.sent()[0], " "); got != "codex:1 claude:1 codex:2 agy:1 deepseek:1" {
		t.Errorf("sent %q", got)
	}
	want("let go", "codex:1 claude:1 codex:2 agy:1 deepseek:1")
	if !a.sb.quota.open {
		t.Error("letting go closed the panel")
	}
	left, _ := tt.Find("62%")
	if right, _ := tt.Find("24%"); left.X >= right.X {
		t.Errorf("the foot has Claude at %.0f before Codex at %.0f", right.X, left.X)
	}

	// The way back is in a block's menu.
	restore := "Restore Default Order"
	menu := func(text string) bool {
		x, y := mid(text)
		tt.RightClickAt(x, y)
		frames(3)
		return slices.Contains(tt.Menu(), restore)
	}
	if !menu("Work · Plus") {
		t.Fatal("no way back in the menu")
	}
	if err := tt.ChooseMenuItem(restore); err != nil {
		t.Fatal(err)
	}
	until("order forgotten", func() bool { return len(s.sent()) == 2 })
	until("its answer", func() bool { return !a.sb.quota.from[""].busy })
	if got := s.sent()[1]; len(got) != 0 {
		t.Errorf("sent %q to forget the order", got)
	}
	want("back", usual)

	// An order the computer could not keep is not shown as if it had.
	s.mu.Lock()
	s.fail = true
	s.mu.Unlock()
	x, y = hold("Work · Plus", "me@example.com · Max")
	tt.Release(x, y)
	until("word of the failure", func() bool { return tt.HasText("The order could not be saved") })
	until("its answer", func() bool { return !a.sb.quota.from[""].busy })
	want("not kept", usual)

	// An older server keeps none: nothing to drag.
	s.mu.Lock()
	s.old = true
	s.mu.Unlock()
	a.quotaFetch(a.sb.quota.from[""], false)
	until("its answer", func() bool { return !a.sb.quota.from[""].busy })
	n := len(s.sent())
	x, y = hold("Work · Plus", "me@example.com · Max")
	tt.Release(x, y)
	frames(20)
	want("an older server", usual)
	if len(s.sent()) != n {
		t.Error("an order was sent to a server that keeps none")
	}
}
