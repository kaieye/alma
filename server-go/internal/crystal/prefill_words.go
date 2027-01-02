package crystal

import (
	"database/sql"
	"strconv"
	"strings"

	"github.com/yetone/alma/server-go/internal/uilang"
)

// The clerk's prompt and the words Alma fills in by itself. They were
// Chinese for everyone: an English object came back with a Chinese checklist
// (GitHub: #1805). Chinese keeps the prompt that was tuned with it; every
// other language has the English one and is told which to write in.

// prefillLang is the language a checklist is filled in, and how the prompt
// names it.
func prefillLang(db *sql.DB, name string, sources []source) (key, asks string) {
	var b strings.Builder
	b.WriteString(name)
	for _, s := range sources {
		b.WriteString("\n" + s.text)
	}
	text := b.String()
	key = uilang.For(db, text)
	asks = uilang.Name(key)
	if uilang.Picked(db) == "" && uilang.Of(text) == "" && !isChinese(key) {
		// Plain Latin letters don't say which language they are.
		asks = "the language most of the material is written in (" + asks + " if that is unclear)"
	}
	return key, asks
}

func isChinese(lang string) bool { return lang == uilang.Chinese || lang == uilang.ChineseTW }

// prefillHints is what each field asks for, in the prompt's language.
func prefillHints(lang string) map[string]string {
	if isChinese(lang) {
		return fieldHints
	}
	return fieldHintsEn
}

// prefillSystem is the clerk's instructions.
func prefillSystem(lang, asks, name string) string {
	switch {
	case lang == uilang.ChineseTW:
		return "你是一个资料整理员。根据来源材料，为对象「" + name + "」预填清单字段。\n" + prefillSystemTail + "\n所有 value 都用繁體中文（台灣）書寫。"
	case isChinese(lang):
		return "你是一个资料整理员。根据来源材料，为对象「" + name + "」预填清单字段。\n" + prefillSystemTail
	}
	return `You are a careful archivist. Fill in the checklist of the object "` + name + `" from the source material.` + "\n" + prefillSystemTailEn + "\nWrite every value in " + asks + ", keeping names, code and product names as they are."
}

const prefillSystemTailEn = `For each field to fill, output {"value": "...", "sources": ["tag", ...]}. Use the field names exactly as given. sources must cite the tags of the given material (without the square brackets, e.g. "turn:..." or "note:..."), and only material that really supports the value.
You may draw a value together from the material and the fields already filled (a one-sentence definition from what the object is used for, its boundaries from its definition, its source from where the material comes from), but it must rest on the material. Output null only for a field the material says nothing about; never make anything up.
Output one JSON object whose keys are the field names, and nothing else.`

// prefillQuestion is the fields to fill, those already filled and the
// material.
func prefillQuestion(lang string, empty []string, filled [][2]string, sources []source) string {
	todo, done, from, colon := "Fields to fill:", "Already filled (for reference, don't repeat):", "Material:", ": "
	if isChinese(lang) {
		todo, done, from, colon = "待填字段:", "已填字段（供参考，勿重复输出）:", "材料:", "："
	}
	hints := prefillHints(lang)
	lines := []string{todo}
	for _, f := range empty {
		if h := hints[f]; h != "" {
			lines = append(lines, "- "+f+colon+h)
		} else {
			lines = append(lines, "- "+f)
		}
	}
	if len(filled) > 0 {
		lines = append(lines, "", done)
		for _, e := range filled {
			label := e[0]
			if l := fieldLabel(fieldHints, e[0]); l != "" && isChinese(lang) {
				label += "（" + l + "）"
			}
			lines = append(lines, "- "+label+colon+e[1])
		}
	}
	lines = append(lines, "", from)
	for _, src := range sources {
		lines = append(lines, "["+src.tag+"]"+recordedAt(lang, src.at)+" "+src.text)
	}
	return strings.Join(lines, "\n")
}

// recordedAt is a material's line prefix: "（记录于 2026-12-01 14:03）".
func recordedAt(lang, iso string) string {
	t := localStamp(iso)
	switch {
	case t == "":
		return ""
	case isChinese(lang):
		return "（记录于 " + t + "）"
	}
	return " (recorded " + t + ")"
}

// daysBetween joins the first and the last day of the time field.
func daysBetween(lang, first, last string) string {
	switch lang {
	case uilang.Chinese, uilang.ChineseTW:
		return first + " 至 " + last
	case uilang.Japanese:
		return first + "〜" + last
	}
	return first + " – " + last
}

// drawnFrom is the source field Alma fills in by itself: "From 2
// conversations, 1 note".
func drawnFrom(lang string, turns, notes int) string {
	t, n := strconv.Itoa(turns), strconv.Itoa(notes)
	before, sep := "", ", "
	var turn, note string
	switch lang {
	case uilang.Chinese:
		before, sep, turn, note = "来自 ", "、", t+" 段对话", n+" 条笔记"
	case uilang.ChineseTW:
		before, sep, turn, note = "來自 ", "、", t+" 段對話", n+" 則筆記"
	case uilang.Japanese:
		sep, turn, note = "、", "会話 "+t+" 件", "メモ "+n+" 件"
	case uilang.Korean:
		turn, note = "대화 "+t+"개", "메모 "+n+"개"
	case uilang.Russian:
		turn, note = "чаты: "+t, "заметки: "+n
	case uilang.Vietnamese:
		before, turn, note = "Từ ", t+" cuộc trò chuyện", n+" ghi chú"
	case uilang.Turkish:
		turn, note = t+" sohbet", n+" not"
	default:
		before, turn, note = "From ", t+" conversations", n+" notes"
		if turns == 1 {
			turn = "1 conversation"
		}
		if notes == 1 {
			note = "1 note"
		}
	}
	var parts []string
	if turns > 0 {
		parts = append(parts, turn)
	}
	if notes > 0 {
		parts = append(parts, note)
	}
	return before + strings.Join(parts, sep)
}

// fieldLabel is the word a hint starts with ("定义", "Definition"): a model
// at times answers under it and not under the field's own name.
func fieldLabel(hints map[string]string, field string) string {
	label, _, _ := strings.Cut(hints[field], "——")
	return strings.TrimSpace(label)
}

var fieldHintsEn = map[string]string{
	"identity":          "Identity——who or what it is: its name and what marks it out",
	"time":              "Time——when it happened or existed; if the material doesn't say, use the recorded time in brackets before the material",
	"participants":      "Participants——the people, organizations or roles involved",
	"source":            "Source——where this comes from (which conversation, note, document or person)",
	"status":            "Status——its state or progress now (in progress, done, to be verified…)",
	"definition":        "Definition——what it is, in one sentence",
	"includes":          "Includes——what belongs to it: cases, parts, its typical range",
	"excludes":          "Excludes——what doesn't belong to it: things easily taken for it that aren't",
	"examples":          "Examples——concrete examples in the material",
	"statement":         "Statement——the main point it makes",
	"scope":             "Scope——where it applies or what it covers",
	"supporting":        "Supporting——the evidence or reasons for it",
	"opposing":          "Opposing——the evidence that speaks against it, questions or limits it",
	"trigger":           "Trigger——when or on what condition it starts",
	"inputs":            "Inputs——the information, material or resources it needs",
	"steps":             "Steps——what to do, in order",
	"outputs":           "Outputs——what it produces",
	"failure_handling":  "Failure handling——what to do when it goes wrong",
	"permissions":       "Permissions——the permissions needed, and who may run it",
	"subjects":          "Subjects——the people, things or situations it binds",
	"conditions":        "Conditions——when it takes effect",
	"forbidden_allowed": "Forbidden and allowed——what it forbids and what it allows",
	"exceptions":        "Exceptions——where it doesn't apply",
	"stop_conditions":   "Stop conditions——when it lapses or stops",
	"goal":              "Goal——what it is meant to achieve",
	"deliverables":      "Deliverables——the concrete results to hand over",
	"version":           "Version——its version number or stage",
	"rights_status":     "Rights——copyright, licence or ownership",
}
