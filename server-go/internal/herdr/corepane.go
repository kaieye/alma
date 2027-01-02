package herdr

import (
	"slices"
	"time"

	"github.com/yetone/alma/server-go/internal/jsonx"
)

// Herdr Core knows terminals; which of them share a tab, and how the tab is
// divided, is in Herdr.app's layout (coresource.go layoutDoc). pane.split and
// pane.close, the old herdr's methods of those names, are made of the two.

// SplitTargetParam is pane.split's pane, as the old herdr names it.
const SplitTargetParam = "target_pane_id"

// splitRow and splitColumn are a layout node's types: its children side by
// side, and one under the other.
const (
	splitRow    = "row"
	splitColumn = "column"
)

// splitType is the node a split in an old herdr's direction makes; "" for
// none of them.
func splitType(direction string) string {
	switch direction {
	case "right":
		return splitRow
	case "down":
		return splitColumn
	}
	return ""
}

// tabOfTerminal is the tab a terminal is in and its workspace: the window's,
// else the one the terminal's own labels name (findTab).
func (s *CoreSource) tabOfTerminal(address string) (space, tab *jsonx.Object, err error) {
	doc, err := s.Layout()
	if err != nil {
		return nil, nil, err
	}
	for _, v := range spacesOf(doc) {
		sp := objOf(v)
		tabs, _ := val(sp, "tabs").([]any)
		for _, tv := range tabs {
			if slices.Contains(terminalsIn(val(objOf(tv), "root"), nil), address) {
				return sp, objOf(tv), nil
			}
		}
	}
	t, err := s.terminal(address)
	if err != nil {
		return nil, nil, err
	}
	id, _ := labelOf(t, TabLabel)
	if id == "" {
		id = "new-" + address
	}
	return s.findTab(id)
}

// splitPane is pane.split: a plain shell beside a terminal, in its tab. It
// starts in `cwd`, else where that terminal is, on that terminal's computer.
// With Herdr.app open the layout is the app's: it gives the new terminal a tab
// of its workspace, as it does for every one started outside it.
func (s *CoreSource) splitPane(p *jsonx.Object) (any, error) {
	address := fromCoreID(paramStr(p, SplitTargetParam))
	direction := paramStr(p, "direction")
	kind := splitType(direction)
	if address == "" || kind == "" {
		return nil, &RPCError{Code: "invalid_params", Message: "pane.split needs " + SplitTargetParam + " and a direction: right or down"}
	}
	target, err := s.terminal(address)
	if err != nil {
		return nil, err
	}
	space, tab, err := s.tabOfTerminal(address)
	if err != nil {
		return nil, err
	}
	spaceID, _ := strAt(space, "id")
	tabID, _ := strAt(tab, "id")
	listed, err := s.listedTabs(space, tabID)
	if err != nil {
		return nil, err
	}

	cwd, _ := strAt(p, "cwd")
	var made string
	if machine := MachineOf(address); machine != "" {
		if cwd == "" {
			cwd = cwdOf(target)
		}
		made, err = s.openShellOn(spaceID, cwd, machine)
	} else {
		if cwd == "" {
			cwd = s.hostFolder(target)
		}
		if cwd == "" {
			cwd = s.home
		}
		made, err = s.runShell(spaceID, cwd, nil)
	}
	if err != nil {
		return nil, err
	}
	if !s.appRunning() {
		placed, err := s.editLayout(func(spaces []any) ([]any, any) {
			spaces = listed(spaces)
			for _, v := range spaces {
				if sp := objOf(v); sp != nil && val(sp, "id") == spaceID {
					tabs, _ := val(sp, "tabs").([]any)
					for _, tv := range tabs {
						t := objOf(tv)
						if t == nil || val(t, "id") != tabID {
							continue
						}
						root, ok := besideTerminal(objOf(t.Val("root")), address, made, kind, s.newHex)
						if ok {
							t.Set("root", root)
						}
						return spaces, ok
					}
				}
			}
			return spaces, false
		})
		if err != nil {
			return nil, err
		}
		if placed != true { // the tab was closed meanwhile
			if err := s.placeShell(spaceID, made); err != nil {
				return nil, err
			}
		}
	}
	return obj("pane", obj("pane_id", coreID(made), "workspace_id", coreID(spaceID))), nil
}

// besideTerminal puts a terminal into a tab's tree right after another one:
// into the row (or column) that one is in already, else the two share a new
// one in its place, which takes over the room it had. ok is false when the
// other one isn't there.
func besideTerminal(node *jsonx.Object, beside, made, kind string, hex func() string) (_ *jsonx.Object, ok bool) {
	if node == nil {
		return nil, false
	}
	block := func(size any) *jsonx.Object {
		b := obj("id", "p"+hex(), "type", "block", "content", obj("terminal", made))
		if size != nil {
			b.Set("size", size)
		}
		return b
	}
	if holdsTerminal(node, beside) {
		pair := obj("id", "g"+hex(), "type", kind)
		if size, has := node.Get("size"); has {
			pair.Set("size", size)
			node.Delete("size")
		}
		pair.Set("children", []any{node, block(nil)})
		return pair, true
	}
	children, _ := node.Val("children").([]any)
	for i, v := range children {
		child := objOf(v)
		if child == nil {
			continue
		}
		// A row of one is a tab that isn't divided yet: it can be either.
		if holdsTerminal(child, beside) && (val(node, "type") == kind || len(children) == 1 && val(node, "type") == splitRow) {
			node.Set("type", kind)
			next := append([]any{}, children[:i+1]...)
			next = append(next, block(jsonx.DeepClone(child.Val("size"))))
			node.Set("children", append(next, children[i+1:]...))
			return node, true
		}
		if next, ok := besideTerminal(child, beside, made, kind, hex); ok {
			children[i] = next
			node.Set("children", children)
			return node, true
		}
	}
	return node, false
}

// holdsTerminal is whether a node is the block of a terminal.
func holdsTerminal(node *jsonx.Object, address string) bool {
	c := objOf(val(node, "content"))
	t := val(c, "terminal")
	return jsonx.Truthy(t) && jsonx.ToString(t) == address
}

// withoutTerminal is a tab's tree without one of its terminals: what was
// divided in two for it is whole again. nil when nothing is left.
func withoutTerminal(node *jsonx.Object, address string) *jsonx.Object {
	if node == nil || holdsTerminal(node, address) {
		return nil
	}
	children, has := node.Val("children").([]any)
	if !has {
		return node
	}
	left := make([]any, 0, len(children))
	for _, v := range children {
		child := objOf(v)
		if child == nil {
			left = append(left, v)
			continue
		}
		if next := withoutTerminal(child, address); next != nil {
			left = append(left, next)
		}
	}
	if len(left) == 0 && len(children) > 0 {
		return nil
	}
	if len(left) == 1 && len(children) > 1 && objOf(left[0]).Has("children") {
		only := objOf(left[0])
		if size, has := node.Get("size"); has {
			only.Set("size", size)
		} else {
			only.Delete("size")
		}
		return only
	}
	node.Set("children", left)
	return node
}

// closePane is pane.close: one terminal of a tab ends, and the others stay as
// they are. The last one of a tab takes the tab with it, as tab.close.
func (s *CoreSource) closePane(address string, timeout time.Duration) (any, error) {
	_, tab, err := s.tabOfTerminal(address)
	if err != nil {
		return nil, err
	}
	tabID, _ := strAt(tab, "id")
	if in := terminalsIn(val(tab, "root"), nil); len(in) < 2 {
		return s.callCore("tab.close", obj("tab_id", coreID(tabID)), timeout)
	}
	err = s.closeTerminals([]string{address}, func(spaces []any) []any {
		for _, v := range spaces {
			tabs, _ := val(objOf(v), "tabs").([]any)
			for _, tv := range tabs {
				t := objOf(tv)
				if t == nil || !slices.Contains(terminalsIn(t.Val("root"), nil), address) {
					continue
				}
				if root := withoutTerminal(objOf(t.Val("root")), address); root != nil {
					t.Set("root", root)
				}
			}
		}
		return spaces
	})
	if err != nil {
		return nil, err
	}
	return okResult(), nil
}
