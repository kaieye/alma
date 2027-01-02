package app

// The files a reply wrote or edited, after it, as one list: the file's
// whole name, its folder and the lines added and removed, each file's diff
// a click away. They were cards, whose narrow columns cut the name and the
// path off, with nothing to tell how much had changed (Discord: 帅脸锋芒).
// It is the list a herdr agent's turn has (hdc_changed.go).

import (
	"path/filepath"
	"strconv"
	"strings"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// w5Change records what a finished Write or Edit changed.
func (d *msgDerived) w5Change(pt *api.Part, path string) {
	name := msgToolName(pt)
	if name == "Edit" {
		if _, ch, ok := w6EditChange(pt, name); ok && !ch.at.missed {
			d.changed.change(path, ch)
			return
		}
	}
	if diffs := toolACPDiffs(pt.Output); len(diffs) > 0 {
		for _, df := range diffs {
			d.changed.change(path, w6ACPChange(df.OldText, df.NewText))
		}
		return
	}
	if name == "Write" {
		if _, ch, ok := w6EditChange(pt, name); ok {
			d.changed.write(path, ch.new)
			return
		}
	}
	d.changed.file(path)
}

// w5ResSplit parts what a reply made from what it changed: the resources
// it names and a document or two it wrote stay cards, to open, and every
// other file goes in the list of changes.
func w5ResSplit(list []msgResource) (cards, changed []msgResource) {
	for _, r := range list {
		if r.derived {
			changed = append(changed, r)
		} else {
			cards = append(cards, r)
		}
	}
	docs := len(changed) <= 2
	for _, r := range changed {
		docs = docs && !r.edited && w5ResIsDoc(r.path)
	}
	if docs {
		return list, nil
	}
	return cards, changed
}

// w5ResIsDoc reports a file made to be read or shown rather than code.
func w5ResIsDoc(path string) bool {
	switch msgFileKind(path) {
	case "artifactDocument", "document", "html", "pdf", "spreadsheet", "presentation", "image":
		return true
	}
	return false
}

// w5ChangedFiles is the listed files with what the reply changed in each,
// the calls that named one file two ways (absolute, relative) together. The
// counts are those of the diff shown, where the calls' places are known.
func w5ChangedFiles(list []msgResource, changes []hdcChangedFile, ws string) []hdcChangedFile {
	out := make([]hdcChangedFile, len(list))
	at := make(map[string]int, len(list))
	for i, r := range list {
		out[i].path = r.path
		at[w5ResKey(r.path)] = i
	}
	for _, ch := range changes {
		abs := w5ResAbs(ch.path, ws)
		if abs == "" {
			abs = ch.path
		}
		i, ok := at[w5ResKey(abs)]
		if !ok {
			continue
		}
		f := &out[i]
		f.add, f.del = f.add+ch.add, f.del+ch.del
		if f.changes == nil {
			f.changes = ch.changes
		} else {
			f.changes = append(f.changes[:len(f.changes):len(f.changes)], ch.changes...)
		}
	}
	for i := range out {
		f := &out[i]
		if n, ok := diffCounts(f.changes); ok && len(f.changes) > 0 {
			f.add, f.del, f.line = n.add, n.del, n.line
		}
	}
	return out
}

// w5ChangedList draws the list: "N files changed +A −B", which folds it,
// then a row a file.
func (a *App) w5ChangedList(c *ui.Context, p *theme.Palette, id string, files []hdcChangedFile, ws string) {
	key := "res:" + id
	flip := func(m *map[string]bool, k string) {
		if *m == nil {
			*m = map[string]bool{}
		}
		(*m)[k] = !(*m)[k]
	}
	folded := a.hdcChangedShown[key] // shown from the start, unlike a turn's footer
	shown := files
	if !a.hdcChangedAll[key] && len(files) > hdcChangedFold+1 {
		shown = files[:hdcChangedFold]
	}
	replyList(c.Key("w5changed")).Children(func() {
		label := msgPlural("chat.endResource.filesChanged", "{{count}} file changed", "{{count}} files changed", len(files))
		h := ui.ButtonBase(c.Key("head")).AlignSelf(ui.Start).MaxWidthPercent(100).MinWidth(0).Height(replyRowH).Gap(6.5).Radius(radiusMd).AlignItems(ui.Center).Justify(ui.Start).
			Label(label).Expanded(!folded)
		if h.Clicked() {
			flip(&a.hdcChangedShown, key)
		}
		h.Children(func() {
			w5ChangedChevron(c, p, h, !folded)
			ui.Text(c, label).FontSize(13.5).LineHeight(replyLineH / 13.5).FontWeight(500).TextColor(p.Foreground).SingleLine().Shrink(1).MinWidth(0)
			add, del := hdcChangedTotals(files)
			ui.Row(c).Gap(4.875).Shrink(0).Children(func() { hdcDiffStat(c, p, add, del) })
		})
		foldBody(c, "files", !folded, foldOpts{}, func(in ui.Element, _ bool) {
			in.Children(func() {
				foldPart(c, "rows", len(shown) == len(files), 0, func(whole, _ bool) {
					rows := shown
					if whole {
						rows = files
					}
					for i := range rows {
						a.w5ChangedRow(c, p, key, &rows[i], ws)
					}
					if whole {
						return
					}
					more := ui.ButtonBase(c.Key("more")).AlignSelf(ui.Start).Height(28).Radius(radiusMd).AlignItems(ui.Center).Justify(ui.Start)
					if more.Clicked() {
						flip(&a.hdcChangedAll, key)
					}
					text := i18n.T("herdr.chat.moreFiles", "{{count}} more", "count", strconv.Itoa(len(files)-len(shown)))
					more.Label(text).Children(func() {
						ui.Text(c, text).FontSize(textXs).LineHeight(lhXs).TextColor(w5ChangedFg(p, more)).Margin(0, 0, 0, w5ChangedNameIn)
					})
				})
			})
		})
	})
}

const (
	w5ChangedArrow = 11.375 // a row's fold arrow
	// The glyph has this much air left of its stroke; without it the arrows
	// stand in from the text and the diffs' boxes.
	w5ChangedArrowIn = w5ChangedArrow * 5 / 24
	w5ChangedNameIn  = w5ChangedArrow - w5ChangedArrowIn + 6.5 // where names start
)

// w5ChangedFg is what answers the pointer on a row of the list: muted until it
// is there. Nothing is filled, as in reply_rows.go: a row stands right over
// the box of its diff, whose edge is the text's.
func w5ChangedFg(p *theme.Palette, row ui.Element) ui.Color {
	fg := p.MutedForeground
	if row.Hovered() {
		fg = p.Foreground
	}
	return fadeColor(row, "fg", fg, hoverDuration)
}

func w5ChangedChevron(c *ui.Context, p *theme.Palette, row ui.Element, open bool) {
	foldTurn(c, ui.Icon(c, luChevronRight).Size(w5ChangedArrow, w5ChangedArrow).Margin(0, 0, 0, -w5ChangedArrowIn).TextColor(w5ChangedFg(p, row)).Shrink(0), open, 0, 90)
}

// w5ChangedRow is one file: a click shows its diff under it, the arrow
// opens the file, and its menu is the card's.
func (a *App) w5ChangedRow(c *ui.Context, p *theme.Palette, key string, f *hdcChangedFile, ws string) {
	fkey := key + "|" + f.path
	act := a.w5FileActsOf(c, f.path, ws)
	name := msgBasename(f.path)
	rel := f.path
	if act.inWs && act.rel != "" {
		rel = act.rel
	}
	dir := strings.TrimRight(strings.TrimSuffix(rel, name), `/\`)
	if home := hdcHome(); home != "" && filepath.IsAbs(dir) && strings.HasPrefix(dir, home) {
		dir = "~" + strings.TrimPrefix(dir, home)
	}
	diffs := len(f.changes) > 0
	open := diffs && a.hdcChangedFlip[fkey]
	ui.Column(c.Key(fkey)).FillWidth().Children(func() {
		row := ui.Row(c.Key("row")).AlignSelf(ui.Start).MaxWidthPercent(100).MinWidth(0).Height(28).AlignItems(ui.Center)
		row.ContextMenu(act.menu)
		row.Children(func() {
			t := ui.ButtonBase(c.Key("toggle")).Shrink(1).MinWidth(0).FillHeight().Gap(6.5).Radius(radiusMd).AlignItems(ui.Center).Justify(ui.Start).
				Label(name).Description(dir).Tooltip(f.path)
			if t.Clicked() {
				if diffs {
					if a.hdcChangedFlip == nil {
						a.hdcChangedFlip = map[string]bool{}
					}
					a.hdcChangedFlip[fkey] = !open
				} else {
					act.open()
				}
			}
			t.Children(func() {
				if diffs {
					w5ChangedChevron(c, p, t, open)
				} else {
					ui.Box(c).Size(w5ChangedArrow-w5ChangedArrowIn, w5ChangedArrow).Shrink(0)
				}
				ui.Image(c, msgFileIcon(msgFileKind(f.path))).Size(14, 14).Shrink(0)
				ui.Row(c).Shrink(1).MinWidth(0).Gap(6.5).AlignItems(ui.Baseline).Children(func() {
					// The folder gives way first; the name only past that.
					ui.Text(c, name).FontSize(12.5).LineHeight(lhXs).TextColor(p.Foreground).SingleLine().Ellipsis("…").Shrink(1).MinWidth(0).TextAlign(ui.Start)
					if dir != "" {
						b := ui.Box(c.Key("dir")).Shrink(1000).MinWidth(0).Clip()
						if r := b.Bounds(); r.H > 0 && r.W < 20 {
							b.Opacity(0) // room for the "…" alone
						}
						b.Children(func() {
							ui.Text(c, dir).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground).SingleLine().Ellipsis("…").MinWidth(0).TextAlign(ui.Start)
						})
					}
				})
				ui.Row(c).Gap(4.875).Shrink(0).MarginEnd(3.25).Children(func() { hdcDiffStat(c, p, f.add, f.del) })
			})
			btn := ghostIcon{w: 22.75, radius: radiusMd, icon: 13, fg: p.MutedForeground, hoverBg: p.Muted}
			if btn.build(c.Key("open"), p, msgIcArrowUpRight, i18n.T("chat.endResource.openResource", "Open {{filename}}", "filename", name)).Clicked() {
				act.open()
			}
		})
		foldBody(c, "diffs", open, foldOpts{}, func(in ui.Element, _ bool) {
			in.Gap(6.5).Padding(1.625, 0, 6.5, 0).Children(func() {
				a.w6DiffChanges(c, p, fkey, f.changes, w6DiffOpts{path: f.path, bare: true, done: true, rows: diffListRows})
			})
		})
	})
}
