package herdr

import (
	"fmt"
	"strings"
	"testing"

	"github.com/yetone/alma/server-go/internal/jsonx"
)

// splitRig is a window with one tab, whose tree is root, and two terminals.
func splitRig(t *testing.T, running bool, root string) (*ccallHC, *CoreSource, string) {
	t.Helper()
	dir := t.TempDir()
	n := 0
	h := &ccallHC{
		made: 100,
		terminals: []any{
			obj("address", "t1", "state", "live", "cwd", dir, "labels", obj(SpaceLabel, "s1")),
			obj("address", "t2", "state", "live", "cwd", dir, "labels", obj(SpaceLabel, "s1")),
			obj("address", "t3", "state", "live", "cwd", dir, "labels", obj(SpaceLabel, "s1")),
		},
		machines: []any{},
		doc: obj("version", 1.0, "value", obj("spaces", []any{
			obj("id", "s1", "name", "one", "tabs", []any{obj("id", "a", "name", "tab a", "root", jobj(t, root))}),
		})),
	}
	return h, NewCoreSource(h, CoreSourceOptions{
		Home:       dir,
		AppRunning: func() bool { return running },
		Now:        func() float64 { return 1_000 },
		Hex:        func() string { n++; return fmt.Sprintf("%04d", n) },
	}), dir
}

// shape is a layout's tree in short: row(t1 column(t2 t3)), with the sizes
// that are set.
func shape(v any) string {
	n := objOf(v)
	size := ""
	if s, ok := n.Get("size"); ok {
		size = "=" + jsonx.ToString(s)
	}
	if a := val(objOf(val(n, "content")), "terminal"); a != nil {
		return jsonx.ToString(a) + size
	}
	var in []string
	for _, c := range asList(val(n, "children")) {
		in = append(in, shape(c))
	}
	return jsonx.ToString(val(n, "type")) + size + "(" + strings.Join(in, " ") + ")"
}

func tabShapes(h *ccallHC) string {
	var out []string
	for _, sp := range spacesOf(h.doc) {
		for _, tb := range asList(val(objOf(sp), "tabs")) {
			out = append(out, shape(val(objOf(tb), "root")))
		}
	}
	return strings.Join(out, " | ")
}

const (
	splitOne    = `{"id":"r","type":"row","children":[{"id":"b1","type":"block","content":{"terminal":"t1"}}]}`
	splitTwo    = `{"id":"r","type":"row","children":[{"id":"b1","type":"block","size":2,"content":{"terminal":"t1"}},{"id":"b2","type":"block","size":1,"content":{"terminal":"t2"}}]}`
	splitNested = `{"id":"r","type":"row","children":[{"id":"b1","type":"block","content":{"terminal":"t1"}},{"id":"c","type":"column","size":3,"children":[{"id":"b2","type":"block","content":{"terminal":"t2"}},{"id":"b3","type":"block","content":{"terminal":"t3"}}]}]}`
	splitBare   = `{"id":"b1","type":"block","content":{"terminal":"t1"}}`
)

func TestSplitPane(t *testing.T) {
	for _, tc := range []struct{ name, root, target, direction, want string }{
		{"right of the only one", splitOne, "t1", "right", "row(t1 t100)"},
		{"below the only one", splitOne, "t1", "down", "column(t1 t100)"},
		{"right, in a row", splitTwo, "t1", "right", "row(t1=2 t100=2 t2=1)"},
		{"below, in a row", splitTwo, "t1", "down", "row(column=2(t1 t100) t2=1)"},
		{"below, in a column of a row", splitNested, "t2", "down", "row(t1 column=3(t2 t100 t3))"},
		{"right, in a column of a row", splitNested, "t3", "right", "row(t1 column=3(t2 row(t3 t100)))"},
		{"a tab that is one block", splitBare, "t1", "down", "column(t1 t100)"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, src, _ := splitRig(t, false, tc.root)
			got, err := src.Call("pane.split", obj("target_pane_id", "hc:"+tc.target, "direction", tc.direction, "focus", false), 0)
			if err != nil {
				t.Fatal(err)
			}
			if at := jsonx.MarshalString(got); at != `{"pane":{"pane_id":"hc:t100","workspace_id":"hc:s1"}}` {
				t.Errorf("answered %s", at)
			}
			if at := tabShapes(h); at != tc.want {
				t.Errorf("the tab is %s, want %s", at, tc.want)
			}
		})
	}
}

// With Herdr.app open the layout is the app's: the shell starts, in the
// workspace, and nothing is written over the app's own.
func TestSplitPaneWithTheAppOpen(t *testing.T) {
	h, src, _ := splitRig(t, true, splitOne)
	if _, err := src.Call("pane.split", obj("target_pane_id", "hc:t1", "direction", "right"), 0); err != nil {
		t.Fatal(err)
	}
	if at := tabShapes(h); at != "row(t1)" {
		t.Errorf("the app's layout was changed: %s", at)
	}
	if h.find("t100") == nil {
		t.Error("no shell was started")
	}
}

func TestSplitPaneRefuses(t *testing.T) {
	for name, tc := range map[string]struct {
		params *jsonx.Object
		code   string
	}{
		"no such direction": {obj("target_pane_id", "hc:t1", "direction", "left"), "invalid_params"},
		"no direction":      {obj("target_pane_id", "hc:t1"), "invalid_params"},
		"a pane long gone":  {obj("target_pane_id", "hc:t9", "direction", "right"), "pane_not_found"},
	} {
		h, src, _ := splitRig(t, false, splitOne)
		_, err := src.Call("pane.split", tc.params, 0)
		if !strings.HasPrefix(rpcCode(err), tc.code+":") {
			t.Errorf("%s: %v, want %s", name, err, tc.code)
		}
		if h.made != 100 || tabShapes(h) != "row(t1)" {
			t.Errorf("%s: something was made: %s", name, tabShapes(h))
		}
	}
}

// Closing one terminal of a tab leaves the others running where they are.
func TestClosePane(t *testing.T) {
	for _, tc := range []struct{ name, root, pane, want, closed string }{
		{"one of two", splitTwo, "t2", "row(t1=2)", "t2"},
		{"one of a column in a row", splitNested, "t3", "row(t1 column=3(t2))", "t3"},
		{"the one beside a column", splitNested, "t1", "column(t2 t3)", "t1"},
		{"the last one takes the tab", splitOne, "t1", "", "t1"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			h, src, _ := splitRig(t, false, tc.root)
			if _, err := src.Call("pane.close", obj("pane_id", "hc:"+tc.pane), 0); err != nil {
				t.Fatal(err)
			}
			if at := tabShapes(h); at != tc.want {
				t.Errorf("left: %s, want %s", at, tc.want)
			}
			if at, want := strings.Join(h.closed, " "), fmt.Sprintf(`["kill",15000,"%s"] ["rm",5000,"%s"]`, tc.closed, tc.closed); at != want {
				t.Errorf("closed %s, want %s", at, want)
			}
		})
	}
	h, src, _ := splitRig(t, false, splitTwo)
	if _, err := src.Call("pane.close", obj("pane_id", "hc:t9"), 0); !strings.HasPrefix(rpcCode(err), "pane_not_found:") || len(h.closed) != 0 {
		t.Errorf("a pane long gone: %v, closed %q", err, h.closed)
	}
}
