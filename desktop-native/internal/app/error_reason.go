package app

// Why a reply failed, in one place: the live error card and the note a cut
// reply keeps (metadata.turnError, server-go turns/turnerror.go) draw it the
// same way.

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// errorReason is the error's own words: a line of it, and the rest under
// Details.
func (a *App) errorReason(c *ui.Context, p *theme.Palette, ts *threadState, headline, detail string) {
	ui.Text(c, headline).Selectable().FontSize(textXs).LineHeight(lhXs).TextColor(p.Destructive.Alpha(.9))
	if detail != "" {
		ui.Row(c.Key("err-disc")).Gap(10).Margin(4, 0, 0, 0).AlignItems(ui.Center).Children(func() {
			lbl := i18n.T("chat.errorDetails.show", "Details ▸")
			if ts.errDetailOpen {
				lbl = i18n.T("chat.errorDetails.hide", "Hide details ▾")
			}
			tog := ui.ButtonBase(c.Key("toggle")).Label(lbl)
			tog.Children(func() {
				t := ui.Text(c, lbl).FontSize(textXs).LineHeight(lhXs).FontWeight(500).TextColor(p.Destructive.Alpha(.75))
				if tog.Hovered() {
					t.Underline()
				}
			})
			if tog.Clicked() {
				ts.errDetailOpen = !ts.errDetailOpen
			}
			if ts.errDetailOpen {
				cpLbl := i18n.T("common.copy", "Copy")
				cp := ui.ButtonBase(c.Key("copy")).Label(cpLbl)
				cp.Children(func() {
					t := ui.Text(c, cpLbl).FontSize(textXs).LineHeight(lhXs).FontWeight(500).TextColor(p.MutedForeground)
					if cp.Hovered() {
						t.Underline()
					}
				})
				if cp.Clicked() {
					c.WriteClipboard(detail)
					a.uxCommitHaptic()
					a.showToast(i18n.T("common.copied", "Copied"))
				}
			}
		})
		if ts.errDetailOpen {
			ui.Box(c.Key("err-raw")).Margin(4, 0, 0, 0).Padding(6, 8).Radius(radiusSm).
				Background(p.Foreground.Alpha(.04)).Border(1, p.Border.Alpha(.6)).Children(func() {
				ui.Text(c, detail).Selectable().Font(theme.FontMono).FontSize(11).LineHeight(1.45).TextColor(p.MutedForeground)
			})
		}
	}
}

// cutReason is why m's reply was cut off: what happened in a few words
// ("Usage limit reached · Resets at 10:23 AM"; "" when only the provider's
// words say it) and those words, split as uxSplitError does. All "" for a
// reply from before they were kept.
func cutReason(m *api.Message, now time.Time) (title, headline, detail string) {
	raw, ok := msgMetaRaw(m, "turnError")
	if !ok {
		return "", "", ""
	}
	var e struct {
		Message string `json:"message"`
	}
	if json.Unmarshal(raw, &e) != nil {
		return "", "", ""
	}
	words := strings.TrimSpace(e.Message)
	limit, at := ux33Parse(raw)
	if !limit {
		headline, detail = uxSplitError(words)
		return "", headline, detail
	}
	// The title says it is a limit; the provider's words say which one and
	// until when, so they show as they are.
	if headline = uxTruncateHeadline(words); headline != words {
		detail = words
	}
	title = i18n.T("chat.usageLimit", "Usage limit reached")
	if at.After(now) {
		at = at.Local()
		when := fxSysTime(at)
		if y, d := at.Year(), at.YearDay(); y != now.Local().Year() || d != now.Local().YearDay() {
			when = fxSysMonthDay(at) + " " + when
		}
		title += " · " + i18n.T("chat.usageLimitResets", "Resets at {{time}}", "time", when)
	}
	return title, headline, detail
}
