package app

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/i18n"
)

// hdsTermFake is a computer whose one workspace has a tab with an agent
// and a shell beside it, and a tab with only a shell. pane.split and
// closing a pane change what it lists, as herdr does.
type hdsTermFake struct {
	mu      sync.Mutex
	panes   []map[string]any
	calls   []string
	refuse  bool // an older Alma, which does not know pane.split
	changed chan struct{}
}

func hdsTermPane(id, tab, title, agent string) map[string]any {
	p := map[string]any{"pane_id": id, "tab_id": tab, "workspace_id": "w1", "cwd": "/Users/me/code/alma", "terminal_title_stripped": title}
	if agent != "" {
		p["agent"], p["agent_status"] = agent, "idle"
	}
	return p
}

func (f *hdsTermFake) snapshot() map[string]any {
	f.mu.Lock()
	defer f.mu.Unlock()
	tabs, panes := []any{}, []any{}
	seen := map[any]bool{}
	for _, p := range f.panes {
		if tab := p["tab_id"]; !seen[tab] {
			seen[tab] = true
			tabs = append(tabs, map[string]any{"tab_id": tab, "workspace_id": "w1", "number": len(tabs) + 1, "label": ""})
		}
		panes = append(panes, p)
	}
	return map[string]any{"version": "1", "tabs": tabs, "panes": panes,
		"workspaces": []any{map[string]any{"workspace_id": "w1", "label": "alma", "tab_count": len(tabs)}}}
}

func (f *hdsTermFake) change(call string, fn func()) {
	f.mu.Lock()
	f.calls = append(f.calls, call)
	fn()
	f.mu.Unlock()
	select {
	case f.changed <- struct{}{}:
	default:
	}
}

func (f *hdsTermFake) called() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.calls)
}

func (f *hdsTermFake) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	js := func(v any) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	ws := func(first ...any) (*websocket.Conn, func(any)) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return nil, nil
		}
		say := func(v any) {
			b, _ := json.Marshal(v)
			_ = c.Write(r.Context(), websocket.MessageText, b)
		}
		for _, v := range first {
			say(v)
		}
		return c, say
	}
	switch r.URL.Path {
	case "/api/herdr/info":
		js(map[string]any{"online": true})
	case "/api/herdr/agents":
		js(map[string]any{"installed": []any{"claude"}, "installable": []any{"claude"}})
	case "/ws/herdr":
		c, say := ws(map[string]any{"type": "herdr", "online": true}, map[string]any{"type": "snapshot", "snapshot": f.snapshot()})
		if c == nil {
			return
		}
		defer c.CloseNow()
		ctx := c.CloseRead(r.Context())
		for {
			select {
			case <-ctx.Done():
				return
			case <-f.changed:
				say(map[string]any{"type": "snapshot", "snapshot": f.snapshot()})
			}
		}
	case "/ws/herdr/screen":
		text := "~/code/alma $ "
		if r.URL.Query().Get("pane") == "p2" {
			text = "~/code/alma $ npm run dev\n\n  ready in 312 ms\n\n  Local:  http://localhost:5173/\n"
		}
		if c, _ := ws(map[string]any{"type": "screen", "seq": 1, "cols": 90, "rows": 30, "read": map[string]any{"text": text}}); c != nil {
			defer c.CloseNow()
			<-c.CloseRead(r.Context()).Done()
		}
	case "/api/herdr/chat/turns":
		js(map[string]any{"session_id": "s1", "turns": []any{}})
	case "/api/herdr/chat":
		items := []any{
			map[string]any{"id": "u1", "kind": "user", "text": "Start the dev server beside you, then fix the list's spacing.", "time": "2026-11-30T10:00:00Z"},
			map[string]any{"id": "a1", "kind": "assistant", "text": "The list's rows now keep 8 px between them.", "time": "2026-11-30T10:01:00Z"},
		}
		js(map[string]any{"session_id": "s1", "page": map[string]any{"items": items, "start": 0, "end": len(items)}})
	case "/ws/herdr/chat":
		if c, _ := ws(); c != nil {
			defer c.CloseNow()
			<-c.CloseRead(r.Context()).Done()
		}
	case "/api/herdr/rpc":
		var body struct {
			Method string
			Params map[string]any
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Method != "pane.split" {
			js(map[string]any{"result": map[string]any{}})
			return
		}
		if f.refuse {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusForbidden)
			_, _ = w.Write([]byte("{\"error\":\"`pane.split` is not available from the phone\"}"))
			return
		}
		f.change(fmt.Sprintf("split %v %v %v", body.Params["target_pane_id"], body.Params["direction"], body.Params["cwd"]), func() {
			f.panes = slices.Insert(f.panes, 2, hdsTermPane("p9", "t1", "zsh", ""))
		})
		js(map[string]any{"result": map[string]any{"type": "pane_info", "pane": map[string]any{"pane_id": "p9", "tab_id": "t1"}}})
	case "/api/herdr/delete":
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		f.change(fmt.Sprintf("delete %v %v", body["pane"], body["session_record"]), func() {
			f.panes = slices.DeleteFunc(f.panes, func(p map[string]any) bool { return p["pane_id"] == body["pane"] })
		})
		js(map[string]any{"ok": true})
	default:
		js(map[string]any{})
	}
}

// hdsTermRig is the whole window on the fake's agent side.
type hdsTermRig struct {
	t      *testing.T
	f      *hdsTermFake
	a      *App
	tt     *ui.Tester
	frames func(int)
}

func newHdsTermRig(t *testing.T) *hdsTermRig {
	t.Helper()
	prev := i18n.Language()
	i18n.SetLanguage("en")
	t.Cleanup(func() { i18n.SetLanguage(prev) })
	t.Setenv("ALMA_NATIVE_PREFS", filepath.Join(t.TempDir(), "ui-prefs.json"))
	f := &hdsTermFake{changed: make(chan struct{}, 8), panes: []map[string]any{
		hdsTermPane("p1", "t1", "Fix the list's spacing", "claude"),
		hdsTermPane("p2", "t1", "npm run dev", ""),
		hdsTermPane("p3", "t2", "htop", ""),
	}}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	a, _ := liveApp()
	ch := make(chan func(), 1024)
	a.post = func(fn func()) { ch <- fn }
	a.hds.reg = herdr.NewRegistry(srv.URL, hdmRemote(), hdsPrefs{})
	a.hds.watched = map[string]bool{}
	t.Cleanup(a.hds.reg.Close)
	a.hds.reg.Subscribe(func() { a.update(func() {}) })
	a.hds.reg.Refresh()
	r := &hdsTermRig{t: t, f: f, a: a, tt: ui.NewTester(a.View, 1280, 800)}
	r.tt.SetScale(2)
	r.frames = func(n int) {
		for range n {
			for drained := false; !drained; {
				select {
				case fn := <-ch:
					fn()
				default:
					drained = true
				}
			}
			r.tt.Advance(8 * time.Millisecond)
			r.tt.Frame()
		}
	}
	r.frames(1)
	a.navigate(a.hdsSidePath(true))
	r.until("the computer online", func() bool {
		hs := a.hdsSelected()
		return hs.Host != nil && hs.State.HerdrOnline && len(hs.State.Snapshot.Panes) == 3
	})
	r.frames(60)
	return r
}

func (r *hdsTermRig) until(what string, ok func() bool) {
	r.t.Helper()
	for end := time.Now().Add(15 * time.Second); !ok(); {
		if time.Now().After(end) {
			r.t.Fatalf("never: %s; shown %q; calls %q", what, r.a.hds.shownPane, r.f.called())
		}
		r.frames(5)
		time.Sleep(5 * time.Millisecond)
	}
	r.frames(40)
}

func (r *hdsTermRig) shot(name string) {
	for _, dark := range []bool{false, true} {
		r.tt.SetDark(dark)
		r.frames(50)
		hdsAgentsShot(r.t, r.tt, name+map[bool]string{false: "-light", true: "-dark"}[dark])
	}
	r.tt.SetDark(false)
	r.frames(30)
}

// row is the sidebar's row with this title.
func (r *hdsTermRig) row(title string) ui.Rect {
	r.t.Helper()
	for _, b := range r.tt.FindAll(title) {
		if b.X < 260 {
			return b
		}
	}
	r.t.Fatalf("no row %q in %q", title, r.tt.Texts())
	return ui.Rect{}
}

func (r *hdsTermRig) click(b ui.Rect) { r.tt.ClickAt(b.X+b.W/2, b.Y+b.H/2); r.frames(40) }
func (r *hdsTermRig) menu(b ui.Rect)  { r.tt.RightClickAt(b.X+b.W/2, b.Y+b.H/2); r.frames(40) }

func (r *hdsTermRig) pick(label string) {
	r.t.Helper()
	b, ok := r.tt.Find(label)
	if !ok {
		r.t.Fatalf("no %q in %q", label, r.tt.Texts())
	}
	r.click(b)
}

// A shell beside an agent has a row of its own, which opens it, and its
// menu and ⌘W end it alone (GitHub #1848).
func TestHdsShellBesideAnAgent(t *testing.T) {
	r := newHdsTermRig(t)
	agent, shell, alone := r.row("Fix the list's spacing"), r.row("npm run dev"), r.row("htop")
	if shell.Y <= agent.Y || alone.Y <= shell.Y {
		t.Errorf("the shell is not under its agent: agent %v shell %v alone %v", agent, shell, alone)
	}
	r.click(agent)
	r.until("the agent open", func() bool { return r.a.hds.shownPane == "p1" })
	r.shot("term-1-agent")
	r.click(r.row("npm run dev"))
	r.until("the shell open", func() bool { return r.a.hds.shownPane == "p2" })
	r.shot("term-2-shell")

	r.menu(r.row("npm run dev"))
	for _, not := range []string{"Rename…", "Archive", "Close tab…", "Mute notifications"} {
		if r.tt.HasText(not) {
			t.Errorf("a shell's menu has %q, which would reach its agent", not)
		}
	}
	r.shot("term-3-shell-menu")
	r.pick("Close terminal…")
	r.shot("term-4-close")
	if got := r.f.called(); len(got) != 0 {
		t.Fatalf("closed before it was confirmed: %q", got)
	}
	r.pick("Close terminal")
	r.until("the shell closed", func() bool { return slices.Equal(r.f.called(), []string{"delete p2 false"}) })
	r.until("its agent shown", func() bool { return r.a.hds.shownPane == "p1" })
	if !r.tt.HasText("htop") {
		t.Error("the other tab went too")
	}
}

// Select Mode takes chats: a shell beside an agent has no tick, and a
// click on it while picking neither ticks nor opens it.
func TestHdsPickSkipsAShellBesideAnAgent(t *testing.T) {
	r := newHdsTermRig(t)
	r.frames(10)
	r.a.hdsPickEnter(hdsPickKey{herdr.LocalHostID, "p1"})
	r.frames(10)
	r.click(r.row("npm run dev"))
	r.frames(10)
	if s := r.a.hds.pick; len(s.at) != 1 || r.a.hds.shownPane == "p2" {
		t.Errorf("ticked %v, shown %q", s.at, r.a.hds.shownPane)
	}
	for _, k := range r.a.hdsPickRows() {
		if k.pane == "p2" {
			t.Error("Select All takes the shell")
		}
	}
	if n := len(r.a.hdsPickRows()); n != 2 {
		t.Errorf("%d chats to pick, want the agent and the tab of its own", n)
	}
	r.shot("term-9-picking")
}

// ⌘W on a shell beside an agent closes the shell, not the tab.
func TestHdsCloseKeyOnAShell(t *testing.T) {
	r := newHdsTermRig(t)
	r.click(r.row("npm run dev"))
	r.until("the shell open", func() bool { return r.a.hds.shownPane == "p2" })
	if !r.a.hdsCloseShown() {
		t.Fatal("⌘W did nothing")
	}
	r.frames(40)
	r.pick("Close terminal")
	r.until("the shell closed", func() bool { return slices.Equal(r.f.called(), []string{"delete p2 false"}) })
	r.until("its agent shown", func() bool { return r.a.hds.shownPane == "p1" })
}

// A terminal opens beside a chat from its row, its page, a message and a
// terminal, in the same folder, and the two are shown side by side
// (GitHub #1848, #158).
func TestHdsSplitATerminal(t *testing.T) {
	split := func(t *testing.T, r *hdsTermRig, from, dir string) {
		t.Helper()
		r.until("the terminal beside it", func() bool { return r.a.hdcSplitShown(herdr.LocalHostID, "p9") })
		if got, want := r.f.called(), []string{"split " + from + " " + dir + " /Users/me/code/alma"}; !slices.Equal(got, want) {
			t.Errorf("asked %q, want %q", got, want)
		}
		if !r.a.hdcSplitShown(herdr.LocalHostID, from) {
			t.Error("the chat it was split from is gone")
		}
	}
	t.Run("row", func(t *testing.T) {
		r := newHdsTermRig(t)
		r.menu(r.row("Fix the list's spacing"))
		r.pick("New terminal")
		r.shot("term-5-row-menu")
		r.pick("Split right")
		split(t, r, "p1", "right")
		r.shot("term-6-split-right")
	})
	t.Run("message", func(t *testing.T) {
		r := newHdsTermRig(t)
		r.click(r.row("Fix the list's spacing"))
		const said = "The list's rows now keep 8 px between them."
		r.until("the reply", func() bool { return r.tt.HasText(said) })
		if err := r.tt.RightClick(said); err != nil {
			t.Fatal(err)
		}
		if got := strings.Join(r.tt.Menu(), "|"); !strings.Contains(got, "Copy") || !strings.Contains(got, "Split right") || !strings.Contains(got, "Split down") {
			t.Errorf("a message's menu is %q", got)
		}
		r.tt.CloseMenu()
		b, _ := r.tt.Find(said)
		r.tt.RightClickAt(b.X+b.W/2, b.Y+b.H+120) // the page's own empty part
		if got := strings.Join(r.tt.Menu(), "|"); !strings.HasPrefix(got, "Split right") {
			t.Errorf("the page's menu is %q", got)
		}
		if err := r.tt.ChooseMenuItem("Split down"); err != nil {
			t.Fatal(err)
		}
		split(t, r, "p1", "down")
		r.shot("term-7-split-down")
	})
	t.Run("terminal", func(t *testing.T) {
		r := newHdsTermRig(t)
		r.click(r.row("npm run dev"))
		r.until("the shell open", func() bool { return r.a.hds.shownPane == "p2" })
		r.frames(60)
		r.tt.RightClickAt(800, 500)
		got := strings.Join(r.tt.Menu(), "|")
		if !strings.Contains(got, "Paste") || !strings.Contains(got, "Split right") || !strings.Contains(got, "Close terminal…") {
			t.Errorf("a terminal's menu is %q", got)
		}
		if err := r.tt.ChooseMenuItem("Split right"); err != nil {
			t.Fatal(err)
		}
		split(t, r, "p2", "right")
	})
	t.Run("its name", func(t *testing.T) {
		prev := i18n.Language()
		r := newHdsTermRig(t)
		i18n.SetLanguage("zh")
		t.Cleanup(func() { i18n.SetLanguage(prev) })
		r.menu(r.row("Fix the list's spacing"))
		r.pick("新终端")
		r.pick("向下拆分")
		split(t, r, "p1", "down")
		r.frames(30)
		// The tab's number names the agent's page, not the terminal's.
		if r.tt.HasText("Tab 1") {
			t.Error("the terminal beside the chat goes by the tab's number")
		}
		r.shot("term-8-split-zh")
	})
	t.Run("an older Alma", func(t *testing.T) {
		r := newHdsTermRig(t)
		r.f.refuse = true
		r.menu(r.row("Fix the list's spacing"))
		r.pick("New terminal")
		r.pick("Split right")
		r.until("the reason", func() bool { return r.tt.HasText("Update Alma on that computer to split terminals.") })
	})
}
