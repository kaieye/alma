package app

import (
	"strconv"
	"strings"

	"github.com/egoist/mygo/ui"

	"github.com/yetone/alma/desktop-native/internal/api"
	"github.com/yetone/alma/desktop-native/internal/i18n"
	"github.com/yetone/alma/desktop-native/internal/theme"
)

// The Data section's lower cards: RearviewCard (the local trail ledger),
// CrystalCard and ThreadBriefCard (budget dials over a {config, defaults}
// endpoint, saved as they change).

// ---- Shared Web Pages ----

func (a *App) dataSSharedCardsCard(c *ui.Context, p *theme.Palette, _ *dataSState) {
	T := i18n.T
	a.cardSharesEnsureLoaded()
	a.cardShareConfigEnsureLoaded()
	a.cardFlushClipboard(c)
	cs := a.cardShares()

	a2Card(dataSharedPagesAnchor, c, p, func() {
		// Header row: title + count + Refresh (?refresh=1)
		ui.Row(c).Justify(ui.SpaceBetween).AlignItems(ui.Center).Gap(sgRowGapX).Children(func() {
			ui.Column(c).Grow(1).Shrink(1).MinWidth(0).Gap(sgTextY).Children(func() {
				ui.Row(c).Gap(sgIconX).AlignItems(ui.Center).Children(func() {
					ui.Icon(c, bpgIcGlobe).Size(16.25, 16.25).TextColor(p.Foreground).Shrink(0)
					ui.Text(c, T("settings.data.sharedPages.title", "Shared Web Pages")).FontSize(swTitleSize).FontWeight(500).
						LineHeight(swTitleLH / swTitleSize).TextColor(p.Foreground)
					if len(cs.list) > 0 {
						ui.Row(c).Padding(sgChipPadY, sgChipPadX).Radius(999).Background(p.Secondary).Shrink(0).Children(func() {
							ui.Text(c, strconv.Itoa(len(cs.list))).FontSize(textXs).FontWeight(600).LineHeight(lhXs).TextColor(p.SecondaryFg).NoWrap()
						})
					}
				})
				ui.Text(c, T("settings.data.sharedPages.description", "Interactive cards published as web links on share.alma.now. Manage passcodes, expirations, or stop sharing at any time.")).
					FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
			})
			if dataSBtn(c.Key("dataS-shares-refresh"), p, dataSBtnOpts{
				v: dataSBtnOutline, label: T("common.refresh", "Refresh"), icon: bpgIcRefresh, iconSize: 13,
				spin: cs.loading, h: 26, px: sgStep8, gap: sgStep4, iconGapExtra: sgStep4, disabled: cs.loading,
			}).Shrink(0).Clicked() {
				a.cardSharesReloadRefresh(true)
				a.cardShareConfigReload()
			}
		})

		// Active shared cards list
		if len(cs.list) == 0 {
			ui.Text(c, T("settings.data.sharedPages.empty", "No active shared cards yet. Click the Share icon on any card to publish a link.")).
				FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
		} else {
			ui.Column(c.Key("dataS-shares-list")).Gap(sgFieldY).Children(func() {
				for _, item := range cs.list {
					if item == nil {
						continue
					}
					it := item
					title := strings.TrimSpace(it.Title)
					if title == "" {
						title = it.Slug
					}
					locked := it.Visibility == "passcode"
					outdated := it.CurrentHash != "" && it.PublishedHash != "" && it.CurrentHash != it.PublishedHash
					ui.Row(c.Key("sh-"+it.Slug)).Padding(10, 12).Gap(sgRowGapX).Radius(swCardRadius).
						Border(1, p.Border.Alpha(0.55)).Background(p.Muted.Alpha(0.28)).AlignItems(ui.Center).Children(func() {
						ui.Column(c).Grow(1).Shrink(1).MinWidth(0).Gap(4).Children(func() {
							// Row 1: Title + passcode lock pill + update badge
							ui.Row(c).Gap(6).AlignItems(ui.Center).Children(func() {
								ui.Text(c, title).FontSize(12.5).FontWeight(500).TextColor(p.Foreground).
									MaxLines(1).Ellipsis("…").Shrink(1).MinWidth(0)
								if locked {
									_, amberFg, amberBg := cardAmberColors(p)
									ui.Row(c).Padding(1.5, 6).Radius(999).Gap(3).AlignItems(ui.Center).
										Background(amberBg).Shrink(0).Children(func() {
										ui.Icon(c, bpgIcLock).Size(10.5, 10.5).TextColor(amberFg).Shrink(0)
										ui.Text(c, T("cards.locked", "Locked")).FontSize(10.5).FontWeight(500).TextColor(amberFg).NoWrap()
									})
								}
								if outdated {
									amberDot, amberFg, amberBg := cardAmberColors(p)
									ui.Row(c).Padding(1.5, 6).Radius(999).Gap(3).AlignItems(ui.Center).
										Background(amberBg).Shrink(0).Children(func() {
										ui.Box(c).Size(5.5, 5.5).Radius(3).Background(amberDot).Shrink(0)
										ui.Text(c, T("cards.updateAvailable", "Update available")).FontSize(10.5).FontWeight(500).TextColor(amberFg).NoWrap()
									})
								}
							})
							// Row 2: Share URL
							ui.Text(c, it.ShareURL).Font(theme.FontMono).FontSize(11).TextColor(p.MutedForeground).MaxLines(1).Ellipsis("…")
							// Row 3: View count + expiry info
							ui.Row(c).Gap(10).AlignItems(ui.Center).Children(func() {
								ui.Row(c).Gap(4).AlignItems(ui.Center).Shrink(0).Children(func() {
									ui.Icon(c, bpgIcEye).Size(11.5, 11.5).TextColor(p.MutedForeground).Shrink(0)
									ui.Text(c, cardViewsLabel(it.ViewCount)).FontSize(11).TextColor(p.MutedForeground).NoWrap()
								})
								ui.Text(c, cardExpiryLabel(it.ExpiresAt)).FontSize(11).TextColor(p.MutedForeground).NoWrap()
							})
						})
						ui.Row(c).Gap(6).AlignItems(ui.Center).Shrink(0).Children(func() {
							if bpCardMiniBtn(c.Key("cp-"+it.Slug), p, bpgIcCopy, T("common.copy", "Copy"), false).Clicked() {
								c.WriteClipboard(it.ShareURL)
								a.dataSToast(toastSuccess, T("cards.linkCopied", "Link copied to clipboard"))
							}
							if bpCardMiniBtn(c.Key("op-"+it.Slug), p, bpgIcExternal, T("common.open", "Open"), false).Clicked() {
								cardOpenExternal(it.ShareURL)
							}
							if bpCardMiniBtn(c.Key("rm-"+it.Slug), p, bpgIcTrash, T("cards.stopSharing", "Stop sharing"), true).Clicked() {
								a.cardStopShare(it.SourceKey, it.Slug, bpgCardMeta{})
							}
						})
					})
				}
			})
		}

		// Share Server configuration section (GET/PUT /api/cards/config)
		defURL := cs.defaultServerURL()
		curURL := cs.currentServerURL()
		hasToken := cs.cfg != nil && cs.cfg.HasToken
		draftURL := strings.TrimRight(strings.TrimSpace(cs.cfgURL), "/")
		effectiveDraft := draftURL
		if effectiveDraft == "" {
			effectiveDraft = defURL
		}
		urlChanged := effectiveDraft != curURL
		draftToken := strings.TrimSpace(cs.cfgToken)
		dirty := urlChanged || draftToken != ""
		canReset := curURL != defURL || draftURL != ""

		ui.Column(c.Key("dataS-share-cfg")).Gap(sgStackY).
			BorderWidth(sgRule, 0, 0, 0).BorderColor(p.Border.Alpha(0.6)).
			Padding(sgStackY, 0, 0, 0).Children(func() {
			ui.Column(c).Gap(sgTextY).Children(func() {
				ui.Text(c, T("settings.data.sharedPages.serverConfig", "Share Server")).
					FontSize(textSm).FontWeight(500).LineHeight(lhSm).TextColor(p.Foreground)
				ui.Text(c, T("settings.data.sharedPages.serverConfigHint", "Use the default Alma share host or configure your own self-hosted share-server.")).
					FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
			})

			// Share Server URL field
			ui.Column(c.Key("dataS-share-url-wrap")).Gap(sgTextY).Children(func() {
				ui.Text(c, T("settings.data.sharedPages.serverUrl", "Share Server URL")).
					FontSize(textXs).FontWeight(500).LineHeight(lhXs).TextColor(p.Foreground)
				urlIn := dataSInput(c, p, "dataS-share-url", &cs.cfgURL, defURL, p.Foreground).
					FillWidth().Font(theme.FontMono).FontSize(textXs)
				if urlIn.Changed() {
					cs.cfgErr = ""
				}
				if urlIn.Submitted() && dirty && !cs.cfgSaving {
					a.cardShareConfigSave()
				}
			})

			// Optional API Token field + Clear Token button
			ui.Column(c.Key("dataS-share-token-wrap")).Gap(sgTextY).Children(func() {
				ui.Row(c).Gap(sgIconX).AlignItems(ui.Center).Children(func() {
					ui.Text(c, T("settings.data.sharedPages.apiToken", "API Token (optional)")).
						FontSize(textXs).FontWeight(500).LineHeight(lhXs).TextColor(p.Foreground)
					if hasToken {
						ui.Row(c).Padding(sgChipPadY, sgChipPadX).Radius(999).Background(ui.Hex("#10b981").Alpha(0.14)).Shrink(0).Children(func() {
							ui.Text(c, T("settings.data.sharedPages.tokenConfigured", "Configured")).
								FontSize(10.5).FontWeight(500).TextColor(ui.Hex("#10b981")).NoWrap()
						})
					}
				})
				tokPlaceholder := T("settings.data.sharedPages.tokenPlaceholder", "Optional Bearer or self-host API token")
				if hasToken {
					tokPlaceholder = T("settings.data.sharedPages.tokenConfiguredPlaceholder", "Configured — enter a new token to replace")
				}
				ui.Row(c).Gap(sgFieldY).AlignItems(ui.Center).Children(func() {
					tokIn := dataSInput(c, p, "dataS-share-token", &cs.cfgToken, tokPlaceholder, p.Foreground).
						Password().Grow(1).Shrink(1).MinWidth(0).Font(theme.FontMono).FontSize(textXs)
					if tokIn.Changed() {
						cs.cfgErr = ""
					}
					if tokIn.Submitted() && dirty && !cs.cfgSaving {
						a.cardShareConfigSave()
					}
					if hasToken {
						if dataSBtn(c.Key("dataS-share-clear-tok"), p, dataSBtnOpts{
							v: dataSBtnOutline, label: T("settings.data.sharedPages.clearToken", "Clear Token"),
							h: 26, disabled: cs.cfgSaving,
						}).Shrink(0).Clicked() {
							a.cardShareConfigClearToken()
						}
					}
				})
			})

			if cs.cfgErr != "" {
				ui.Text(c, cs.cfgErr).FontSize(textXs).LineHeight(lhXs).TextColor(p.Destructive)
			}

			// Save / Reset to Default actions
			ui.Row(c.Key("dataS-share-cfg-actions")).Gap(sgFieldY).AlignItems(ui.Center).Children(func() {
				if dataSBtn(c.Key("dataS-share-save"), p, dataSBtnOpts{
					v: dataSBtnPrimary, label: T("common.save", "Save"),
					spin: cs.cfgSaving, h: 26, disabled: cs.cfgSaving || !dirty,
				}).Shrink(0).Clicked() {
					a.cardShareConfigSave()
				}
				if dataSBtn(c.Key("dataS-share-reset"), p, dataSBtnOpts{
					v: dataSBtnOutline, label: T("settings.data.sharedPages.resetDefault", "Reset to Default"),
					icon: siDataRotateCcw, iconSize: 13, h: 26, disabled: cs.cfgSaving || !canReset,
				}).Shrink(0).Clicked() {
					a.cardShareConfigReset()
				}
			})
		})
	})
}

// ---- Rearview ----

func (a *App) dataSLoadRearview(st *dataSState) {
	if a.client == nil {
		return
	}
	st.rvLoading = true
	client := a.client
	go func() {
		s, err := client.RearviewStatus(a.ctx)
		entries, _ := client.RearviewEntries(a.ctx, 5)
		a.update(func() {
			st.rvLoading, st.rvLoaded = false, true
			if err == nil {
				st.rvStatus = s
			}
			st.rvEntries = entries
		})
	}()
}

func (a *App) dataSFreeze(st *dataSState) {
	if a.client == nil {
		return
	}
	st.freezing, st.frozenPath = true, ""
	client := a.client
	go func() {
		path, err := client.RearviewFreeze(a.ctx)
		a.update(func() {
			st.freezing = false
			if err == nil && path != "" {
				st.frozenPath = path
			}
			a.dataSLoadRearview(st)
		})
	}()
}

func (a *App) dataSRearviewCard(c *ui.Context, p *theme.Palette, st *dataSState) {
	T := i18n.T
	if !st.rvLoaded && !st.rvLoading {
		a.dataSLoadRearview(st)
	}
	sCard(c, p, func() {
		ui.Column(c).Gap(sgTextY).Children(func() {
			ui.Row(c).Gap(sgIconX).AlignItems(ui.Center).Children(func() {
				ui.Icon(c, siDataMilestone).Size(18, 18).TextColor(p.Foreground).Shrink(0)
				ui.Text(c, T("settings.data.rearview.title", "Rearview")).FontSize(swTitleSize).FontWeight(500).
					LineHeight(swTitleLH / swTitleSize).TextColor(p.Foreground)
				if st.rvStatus != nil && st.rvStatus.PendingMilestoneAck {
					ui.Box(c).Size(6.5, 6.5).Radius(3.25).Background(ui.Hex("#b37c77")).Shrink(0)
				}
				if st.rvStatus != nil {
					// Badge variant="secondary" text-xs.
					ui.Row(c).Padding(sgChipPadY, sgChipPadX).Radius(999).Border(1, ui.Transparent).Background(p.Secondary).Shrink(0).
						Children(func() {
							ui.Text(c, T("settings.data.rearview.count", "{{count}} trails", "count", strconv.Itoa(st.rvStatus.Count))).
								FontSize(textXs).FontWeight(600).LineHeight(lhXs).TextColor(p.SecondaryFg).NoWrap()
						})
				}
			})
			ui.Text(c, T("settings.data.rearview.description", "")).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
		})
		if len(st.rvEntries) > 0 {
			ui.Column(c).Gap(sgTextY).Padding(sgIconX).Radius(swCardRadius).Background(p.Muted.Alpha(0.4)).
				Children(func() {
					for _, e := range st.rvEntries {
						ui.Text(c, e.T+" "+e.C+" "+e.M).Font(theme.FontMono).FontSize(11).LineHeight(1.625).
							TextColor(p.MutedForeground).MaxLines(1).Ellipsis("…")
					}
				})
		}
		ui.Row(c).Gap(sgInlineX).AlignItems(ui.Center).Children(func() {
			icon := siDataSnowflake
			if st.freezing {
				icon = siDataLoader2
			}
			count := 0
			if st.rvStatus != nil {
				count = st.rvStatus.Count
			}
			if dataSBtn(c.Key("dataS-freeze"), p, dataSBtnOpts{v: dataSBtnOutline, label: T("settings.data.rearview.freeze", "Freeze snapshot"),
				icon: icon, iconSize: 13, spin: st.freezing, h: 26, px: sgStep8, gap: sgStep4, iconGapExtra: sgStep4,
				disabled: st.freezing || count == 0}).Shrink(0).Clicked() {
				a.dataSFreeze(st)
			}
			ui.Text(c, T("settings.data.rearview.freezeHint", "")).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground).Shrink(1)
		})
		if st.frozenPath != "" {
			ui.Text(c, st.frozenPath).Font(theme.FontMono).FontSize(11).LineHeight(1.5).TextColor(ui.Hex("#668e79")).
				Selectable()
		}
	})
}

// ---- Crystal / ThreadBrief ----

// dataSCfgCard is one dial card's endpoint state and its number drafts.
type dataSCfgCard struct {
	doc             *api.ConfigDoc
	loading, loaded bool
	saving          int // saves in flight
	drafts          map[string]*string
	focus           map[string]bool
}

// dataSCfgSpec says which card: its endpoint, keys and body.
type dataSCfgSpec struct {
	id, path      string
	icon          *ui.SVG
	title, desc   string // i18n keys
	reset         string
	fallbackTitle string
	body          func(a *App, c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec)
}

var dataSCrystalSpec = &dataSCfgSpec{
	id: "crystal", path: "/api/crystal/config", icon: siDataGem,
	title: "crystal.settings.title", desc: "crystal.settings.description", reset: "crystal.settings.reset",
	fallbackTitle: "Crystallization",
	body:          (*App).dataSCrystalBody,
}

var dataSBriefSpec = &dataSCfgSpec{
	id: "brief", path: "/api/thread-briefs/config", icon: siDataCompass,
	title: "threadBrief.settings.title", desc: "threadBrief.settings.description", reset: "threadBrief.settings.reset",
	fallbackTitle: "Conversation briefs",
	body:          (*App).dataSBriefBody,
}

func (a *App) dataSLoadCfg(cd *dataSCfgCard, path string) {
	if a.client == nil {
		return
	}
	cd.loading = true
	client := a.client
	go func() {
		doc, err := client.GetConfig(a.ctx, path)
		a.update(func() {
			cd.loading, cd.loaded = false, true
			if err == nil && doc.Config != nil {
				cd.doc = doc
			}
		})
	}()
}

// dataSSaveCfg is save(next): the draft becomes the config and goes to
// the server; a failed save re-reads it.
func (a *App) dataSSaveCfg(cd *dataSCfgCard, path string, next map[string]any) {
	if a.client == nil || cd.doc == nil {
		return
	}
	cd.doc.Config = next
	cd.saving++
	client := a.client
	body := dataSCloneMap(next)
	go func() {
		r, err := client.PutConfig(a.ctx, path, body)
		a.update(func() {
			cd.saving--
			if err != nil {
				cd.loaded = false
			}
			a2AdoptConfig(cd, r, err) // a2_settings.go: mutate() → the normalized config
		})
	}()
}

func dataSCloneMap(m map[string]any) map[string]any {
	out := make(map[string]any, len(m))
	for k, v := range m {
		if mm, ok := v.(map[string]any); ok {
			v = dataSCloneMap(mm)
		}
		out[k] = v
	}
	return out
}

// dataSCfgGet reads a dotted path of the config.
func dataSCfgGet(m map[string]any, path string) any {
	parts := strings.Split(path, ".")
	var cur any = m
	for _, k := range parts {
		mm, ok := cur.(map[string]any)
		if !ok {
			return nil
		}
		cur = mm[k]
	}
	return cur
}

// dataSCfgSet is the spread update of a dotted path, on a copy.
func dataSCfgSet(m map[string]any, path string, v any) map[string]any {
	out := dataSCloneMap(m)
	parts := strings.Split(path, ".")
	cur := out
	for _, k := range parts[:len(parts)-1] {
		mm, ok := cur[k].(map[string]any)
		if !ok {
			mm = map[string]any{}
			cur[k] = mm
		}
		cur = mm
	}
	cur[parts[len(parts)-1]] = v
	return out
}

func dataSCfgBool(m map[string]any, path string) bool {
	b, _ := dataSCfgGet(m, path).(bool)
	return b
}

func dataSNumString(v any) string {
	switch n := v.(type) {
	case float64:
		return strconv.FormatFloat(n, 'f', -1, 64)
	case int:
		return strconv.Itoa(n)
	case nil:
		return ""
	}
	return ""
}

func (a *App) dataSConfigCard(c *ui.Context, p *theme.Palette, st *dataSState, spec *dataSCfgSpec) {
	T := i18n.T
	cd := st.cards[spec.id]
	if cd == nil {
		cd = &dataSCfgCard{drafts: map[string]*string{}, focus: map[string]bool{}}
		st.cards[spec.id] = cd
	}
	if !cd.loaded && !cd.loading {
		a.dataSLoadCfg(cd, spec.path)
	}
	if cd.doc == nil {
		return // if (!draft) return null
	}
	sCard(c.Key("dataS-card-"+spec.id), p, func() {
		ui.Column(c).Gap(sgTextY).Children(func() {
			ui.Row(c).Height(26).Gap(sgIconX).AlignItems(ui.Center).Children(func() {
				ui.Icon(c, spec.icon).Size(14, 14).TextColor(p.MutedForeground).Shrink(0)
				ui.Text(c, T(spec.title, spec.fallbackTitle)).FontSize(textSm).FontWeight(500).LineHeight(lhSm).TextColor(p.Foreground)
				if cd.saving > 0 {
					ui.Text(c, T("common.saving", "Saving…")).FontSize(11).LineHeight(czDenLH()).TextColor(p.MutedForeground)
				}
				ui.Box(c).Grow(1)
				if dataSBtn(c.Key("reset"), p, dataSBtnOpts{v: dataSBtnGhost, label: T(spec.reset, "Reset"), icon: siDataRotateCcw, iconSize: 13,
					h: 26, px: sgStep8, gap: sgStep4, fs: textXs, lh: lhXs, fg: p.MutedForeground, hasFg: true}).Shrink(0).Clicked() {
					if cd.doc.Defaults != nil {
						cd.drafts = map[string]*string{}
						a.dataSSaveCfg(cd, spec.path, dataSCloneMap(cd.doc.Defaults))
					}
				}
			})
			ui.Text(c, T(spec.desc, "")).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
		})
		spec.body(a, c, p, cd, spec)
	})
}

// dataSCfgSwitch is a label.flex.items-start.gap-2 around a Switch and
// its text-xs title over the block hint; it saves path on toggle.
func (a *App) dataSCfgSwitch(c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec, path, title, hint string, disabled bool) {
	ui.Row(c.Key("sw-" + path)).Gap(sgFieldY).AlignItems(ui.Start).Children(func() {
		on := dataSCfgBool(cd.doc.Config, path)
		wrap := ui.Box(c).Shrink(0)
		if disabled {
			wrap.Opacity(0.5)
		}
		toggled := false
		wrap.Children(func() { toggled = sSwitch(c, p, title, on) })
		if toggled && !disabled {
			a.dataSSaveCfg(cd, spec.path, dataSCfgSet(cd.doc.Config, path, !on))
		}
		ui.Column(c).Grow(1).Shrink(1).MinWidth(0).Children(func() {
			ui.Text(c, title).FontSize(textXs).LineHeight(lhXs).TextColor(p.Foreground)
			ui.Text(c, hint).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
		})
	})
}

// dataSCfgNum is a label.flex.items-center.gap-1: the text-[11px]
// muted/70 caption and an h-7 text-center number Input w wide. Typing
// edits the draft; the blur saves it.
func (a *App) dataSCfgNum(c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec, path, label string, w float32) {
	// The Input's min: CrystalCard's fields are min={1}, ThreadBriefCard's
	// numberField defaults to 0.
	lo := 0.0
	if spec.id == "crystal" {
		lo = 1
	}
	ui.Row(c.Key("num-" + path)).Gap(sgTight).AlignItems(ui.Center).Children(func() {
		if label != "" {
			ui.Text(c, label).FontSize(11).LineHeight(czDenLH()).TextColor(p.MutedForeground.Alpha(0.7))
		}
		d := cd.drafts[path]
		if d == nil {
			s := dataSNumString(dataSCfgGet(cd.doc.Config, path))
			d = &s
			cd.drafts[path] = d
		}
		if !cd.focus[path] {
			*d = dataSNumString(dataSCfgGet(cd.doc.Config, path))
		}
		in := dataSInput(c, p, "in", d, "", p.Foreground).Width(w).Padding(0, sgTight).Radius(swCardRadius).TextAlign(ui.Center)
		a2NumberStep(in, lo, 1e9, func(n float64) { *d = strconv.FormatFloat(n, 'f', -1, 64) }) // a2_shortcuts.go
		if in.Changed() {
			*d = strings.Map(func(r rune) rune {
				if r >= '0' && r <= '9' {
					return r
				}
				return -1
			}, *d)
		}
		focused := in.Focused()
		if cd.focus[path] && !focused {
			// onBlur: save(draft).
			n, err := strconv.ParseFloat(*d, 64)
			if err != nil {
				n = 0 // Number("") is 0
			}
			a.dataSSaveCfg(cd, spec.path, dataSCfgSet(cd.doc.Config, path, n))
		}
		cd.focus[path] = focused
	})
}

func (a *App) dataSCrystalBody(c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec) {
	T := i18n.T
	ui.Column(c).Gap(sgStackY).Children(func() {
		a.dataSCfgSwitch(c, p, cd, spec, "passiveEnabled", T("crystal.settings.passive", ""), T("crystal.settings.passiveHint", ""), false)
		a.dataSCfgSwitch(c, p, cd, spec, "semanticScanEnabled", T("crystal.settings.semantic", ""), T("crystal.settings.semanticHint", ""), false)
		ui.Column(c).Gap(sgFieldY).BorderWidth(sgRule, 0, 0, 0).BorderColor(p.Border.Alpha(0.6)).Padding(sgStackY, 0, 0, 0).Children(func() {
			ui.Text(c, T("crystal.settings.gatesHint", "")).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
			for _, which := range []string{"contour", "nucleus"} {
				ui.Row(c.Key("gate-" + which)).Gap(sgFieldY).AlignItems(ui.Center).Children(func() {
					ui.Text(c, T("crystal.settings."+which, which)).Width(52).Shrink(0).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
					for _, f := range []string{"count", "turns", "spread"} {
						a.dataSCfgNum(c, p, cd, spec, which+"."+f, T("crystal.settings."+f, f), 45.5)
					}
				})
			}
			ui.Row(c).Gap(sgFieldY).AlignItems(ui.Center).Children(func() {
				ui.Text(c, T("crystal.settings.dormant", "Dormant")).Width(52).Shrink(0).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
				a.dataSCfgNumInput(c, p, cd, spec, "dormantDays", 52)
				ui.Text(c, T("crystal.settings.days", "")).FontSize(11).LineHeight(czDenLH()).TextColor(p.MutedForeground.Alpha(0.7))
			})
		})
	})
}

// dataSCfgNumInput is a number Input without its caption (the dormant
// row's, whose caption follows it).
func (a *App) dataSCfgNumInput(c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec, path string, w float32) {
	ui.Row(c.Key("numi-" + path)).Children(func() {
		a.dataSCfgNum(c, p, cd, spec, path, "", w)
	})
}

func (a *App) dataSBriefBody(c *ui.Context, p *theme.Palette, cd *dataSCfgCard, spec *dataSCfgSpec) {
	T := i18n.T
	enabled := dataSCfgBool(cd.doc.Config, "enabled")
	ui.Column(c).Gap(sgStackY).Children(func() {
		a.dataSCfgSwitch(c, p, cd, spec, "enabled", T("threadBrief.settings.enabled", ""), T("threadBrief.settings.enabledHint", ""), false)
		a.dataSCfgSwitch(c, p, cd, spec, "autoTodo", T("threadBrief.settings.autoTodo", ""), T("threadBrief.settings.autoTodoHint", ""), !enabled)
		a.dataSCfgSwitch(c, p, cd, spec, "projectSuggestions", T("threadBrief.settings.projectSuggestions", ""),
			T("threadBrief.settings.projectSuggestionsHint", ""), !enabled)
		row := func(key, label string, fields [][2]string) {
			ui.Row(c.Key(key)).Wrap().Gap(sgStackY).AlignItems(ui.Center).Children(func() {
				ui.Text(c, label).Width(65).Shrink(0).FontSize(textXs).LineHeight(lhXs).TextColor(p.MutedForeground)
				for _, f := range fields {
					a.dataSCfgNum(c, p, cd, spec, f[0], f[1], 52)
				}
			})
		}
		row("budget", T("threadBrief.settings.budget", "Budget"), [][2]string{
			{"minUserTurns", T("threadBrief.settings.minUserTurns", "")},
			{"minNewChars", T("threadBrief.settings.minNewChars", "")},
		})
		row("cluster", T("threadBrief.settings.cluster", "Convergence"), [][2]string{
			{"cluster.threads", T("threadBrief.settings.clusterThreads", "")},
			{"cluster.spread", T("threadBrief.settings.clusterSpread", "")},
		})
		ui.Text(c, T("threadBrief.settings.clusterHint", "")).FontSize(11).LineHeight(czDenLH()).TextColor(p.MutedForeground)
	})
}
