package app

import (
	"strings"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/herdr"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// A chat whose folder was taken away (a worktree removed, a drive put out)
// looked like every other one, and its next command ran somewhere else
// (GitHub: #1802). One line over the composer says so, with the two ways on:
// another folder, or the chat put away. An agent that took its own worktree
// away when it was done may still be asked for the next thing, so the line
// goes away when it is closed.

// hdcFolderGoneShows is whether the line stands over the composer.
func hdcFolderGoneShows(ps *hdcPaneSt, pane herdr.ChatPane) bool {
	return pane.FolderGone != "" && ps.folderGoneSeen != pane.FolderGone
}

// hdcFolderName is a folder's own name, of a path of any system.
func hdcFolderName(path string) string {
	t := strings.TrimRight(path, `/\`)
	if i := strings.LastIndexAny(t, `/\`); i >= 0 {
		t = t[i+1:]
	}
	if t == "" {
		return path
	}
	return t
}

// hdcOn is the computer sel's chat runs on, as the sidebar's dialogs and
// actions take it.
func (a *App) hdcOn(sel *hdcSel) hdsSel { return a.hdsOnHost(a.hdsSelected(), sel.HostID) }

// hdcOtherFolder opens the new workspace dialog with sel's agent in it: a
// running agent can't be moved, so another folder is another chat.
func (a *App) hdcOtherFolder(sel *hdcSel) {
	on := a.hdcOn(sel)
	if on.Store == nil {
		return
	}
	a.hdsOpenNewWorkspace(on)
	if kind := herdr.AgentKind(sel.Pane.Agent); sel.Pane.HasChat() || herdr.AgentHasChat(sel.Pane.Agent) {
		a.hds.newWsAgent = kind
	}
}

func (a *App) hdcFolderGoneBar(c *ui.Context, p *theme.Palette, ps *hdcPaneSt) {
	sel := ps.sel
	if sel == nil || sel.Pane.FolderGone == "" {
		return
	}
	pane := sel.Pane
	label := i18n.T("herdr.health.folderGone", "The folder {{name}} is gone", "name", hdcFolderName(pane.FolderGone))
	hdcBar(c, p, "hdc-folder-gone", 4.875).Gap(4.875).Children(func() {
		ui.Icon(c, cmpFolderX).Size(12, 12).TextColor(p.MutedForeground).Shrink(0)
		ui.Text(c, label).Grow(1).MinWidth(0).Margin(0, 0, 0, 3.25).FontSize(13).LineHeight(1.4).
			TextColor(p.Foreground).TextAlign(ui.Start).MaxLines(1).Ellipsis("…").Tooltip(pane.FolderGone)
		act := func(key, label string) bool {
			b := hdcBarGhostBtn(c, p, key, label)
			b.Children(func() {
				ui.Text(c, label).FontSize(12).FontWeight(500).LineHeight(1.4).TextColor(p.Foreground)
			})
			return b.Clicked()
		}
		if act("folder", i18n.T("herdr.health.folderOther", "Choose Another")) {
			a.hdcOtherFolder(sel)
		}
		if on := a.hdcOn(sel); on.State.CanArchive && act("archive", i18n.T("herdr.menu.archive", "Archive")) {
			a.hdsArchivePane(on, pane.ID)
		}
		if (ghostIcon{w: hdcBarItemH, radius: 9999, icon: 11.375, fg: p.MutedForeground, hoverFg: p.Foreground}).
			build(c.Key("close"), p, hdciX, i18n.T("common.close", "Close")).Clicked() {
			ps.folderGoneSeen = pane.FolderGone
		}
	})
}
