package app

import (
	"slices"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// A long Bots or Rooms group lists its first rows, in the order they were
// put in, and those with something going on; the rest wait behind "Show N
// more", which stays as it was left (GitHub: #1700). A dozen bots took the
// height of the chats under them, and folding the group hid them all.
const sbBotsFew = 5

// sbBotsAllKey is where sbBotsSetOpen keeps that group key lists every row.
func sbBotsAllKey(key string) string { return key + ":all" }

// sbBotsShort says which of a group's n rows show while it is short, and how
// many wait: its first few and those that stay. nil when all of them do; one
// row never makes way for a "Show 1 more" of its own height.
func sbBotsShort(n int, stays func(i int) bool) (show []bool, more int) {
	if n <= sbBotsFew+1 {
		return nil, 0
	}
	show = make([]bool, n)
	for i := range show {
		if show[i] = i < sbBotsFew || stays(i); !show[i] {
			more++
		}
	}
	if more < 2 {
		return nil, 0
	}
	return show, more
}

// sbBotStays keeps a bot's row in a short group: its chat or one of its
// topics is open, at work or has news, or it speaks in a room.
func (a *App) sbBotStays(b *api.BotProfile) bool {
	if a.bots.order.dragged == b.ID { // held, over a row that only stays
		return true
	}
	if b.DmThreadID != nil && a.sbThreadStays(*b.DmThreadID) || slices.ContainsFunc(a.botTopicIDs(b), a.sbThreadStays) {
		return true
	}
	mood := a.botMoodOf(b)
	return mood != botMoodIdle && mood != botMoodSleep
}

// sbThreadStays is a chat that is open, at work or has news.
func (a *App) sbThreadStays(id string) bool {
	return id != "" && (a.current == id || a.generating[id] || a.threadUnread(id))
}

// sbBotsSome draws the group key's n rows, or only some of them with "Show N
// more" under them.
func (a *App) sbBotsSome(c *ui.Context, p *theme.Palette, key string, n int, stays func(i int) bool, row func(i int)) {
	show, more := sbBotsShort(n, stays)
	all, _ := a.sbBotsKept(sbBotsAllKey(key))
	foldPart(c, "sb-bots-some-"+key, all || more == 0, 0, func(whole, _ bool) {
		for i := range n {
			if whole || show == nil || show[i] {
				row(i)
			}
		}
	})
	if more == 0 {
		return
	}
	label := i18n.T("sidebar.gtd.showMore", "Show {{count}} more", "count", more)
	if all {
		label = i18n.T("sidebar.gtd.showLess", "Show less")
	}
	ui.Box(c.Key("sb-bots-more-"+key+"-box")).Padding(0, 0, 1, sbHeadInset()).Children(func() {
		sbHeadRule(c, p, 0)
		// Where the next name would start.
		b := ui.ButtonBase(c.Key("sb-bots-more-" + key)).FillWidth().Height(24).PaddingStart(sbNavSubPad + 16 + sbBotsRowGap).PaddingEnd(sbHeadEnd).
			Radius(mgNavSubRadius).Justify(ui.Start).AlignItems(ui.Center).Label(label)
		fg := p.MutedForeground
		if b.Hovered() {
			fg = p.Foreground
		}
		b.Transition(colorFade(hoverDuration))
		fg = fadeColor(b, fgKey{}, fg, hoverDuration)
		b.Children(func() {
			ui.Text(c, label).FontSize(mgTextLabel).LineHeight(1.43).TextColor(fg).NoWrap()
		})
		if b.Clicked() {
			a.sbBotsSetOpen(sbBotsAllKey(key), !all)
		}
	})
}
