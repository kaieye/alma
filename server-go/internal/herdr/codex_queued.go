package herdr

// Codex CLI 0.180+ queues non-blocking request_user_input_async questions
// collapsed at the bottom of the TUI while continuing to work or after a turn:
//
//	• Queued follow-up inputs
//	  ? 1 question
//	    ⇧← to answer
//
// Pressing shift+left opens the questions in the input box's place, one at a
// time (codexPanel).
// Mirrors shared/lib/herdr/prompt.ts codexQueuedRow / codexQueuedPrompt.

import (
	"strconv"
	"strings"

	"github.com/yetone/alma/server-go/internal/lazyre"
)

var (
	codexQueuedCountRe = lazyre.New(`^(?:[•●·]` + jsS + `*)?\?` + jsS + `+([0-9]+)` + jsS + `+` + ci("question") + `[sS]?\b`)
	codexQueuedHintRe  = lazyre.New(`(?:⇧←|` + ci("shift") + `\+(?:←|` + ci("left") + `))` + jsS + `+` + ci("to") + jsS + `+` + ci("answer") + `\b`)

	// The opened questions: ctrl+] is "⌃]" on a Mac, "ctrl+]" on Windows and
	// "^]" on Linux.
	codexPanelHeadRe = lazyre.New(`^(?:[•●·]` + jsS + `*)?Queued follow-up inputs$`)
	codexPanelKeysRe = lazyre.New(`(?:⌃|\^|` + ci("ctrl") + jsS + `?\+` + jsS + `?)\]` + jsS + `+` + ci("skip") + `\b`)
	codexPanelTipsRe = lazyre.New(`^(?:option [0-9]+/[0-9]+|[^\t ]+` + jsS + `+(?:submit|accept)|option [0-9]+/[0-9]+` + jsS + `+[^\t ]+` + jsS + `+(?:submit|accept))$`)
	codexPanelAllRe  = lazyre.New(`\boption [0-9]+/([0-9]+)\b`)
	codexPanelOfRe   = lazyre.New(`^([0-9]+) of ([0-9]+)$`)
	codexPanelRowRe  = lazyre.New(`^(›` + jsS + `+)?([0-9]+)\.` + jsS + `+(` + jsDot + `*)$`)
)

// CodexQueuedRow returns the line index of the "⇧← to answer" hint and the
// queued question count when Codex's collapsed async question indicator is
// visible near the bottom of the screen; the opened questions' keys row and
// 0; or (-1, 0).
func CodexQueuedRow(lines []string) (row, count int) {
	if foot, _ := codexPanel(lines); foot >= 0 {
		return foot, 0
	}
	start := max(0, len(lines)-25)
	for i := len(lines) - 1; i >= start; i-- {
		t := strings.TrimFunc(lines[i], isFrame)
		if !codexQueuedHintRe.MatchString(t) {
			continue
		}
		for j, seen := i-1, 0; j >= start && seen < 2; j-- {
			prev := strings.TrimFunc(lines[j], isFrame)
			if prev == "" {
				continue
			}
			seen++
			if m := codexQueuedCountRe.FindStringSubmatch(prev); m != nil {
				n, err := strconv.Atoi(m[1])
				if err == nil && n > 0 {
					return i, n
				}
			}
		}
	}
	return -1, 0
}

func codexQueuedPrompt(lines []string) *pendingPrompt {
	if _, p := codexPanel(lines); p != nil {
		return p
	}
	row, count := CodexQueuedRow(lines)
	if row < 0 {
		return nil
	}
	q := "1 question waiting"
	label := "Answer question (⇧←)"
	if count > 1 {
		q = strconv.Itoa(count) + " questions waiting"
		label = "Answer questions (⇧←)"
	}
	hints := "⇧← to answer"
	return &pendingPrompt{
		question: &q,
		options: []promptOption{
			{number: "1", label: label, keys: [][]string{{"shift+left"}}},
		},
		hints: &hints,
	}
}

// codexPanel is the question Codex shows in the input box's place, and the
// row of its keys; (-1, nil) when none is open. A question without choices
// is one field for the user's words. One with choices ends in a row for
// them, "Other", which takes what is typed as soon as the cursor is on it;
// a digit would be typed there too, so choices go by the cursor.
func codexPanel(lines []string) (int, *pendingPrompt) {
	foot, under := -1, 0
	for i := len(lines) - 1; i >= max(0, len(lines)-25) && under <= 3; i-- {
		t := strings.TrimFunc(lines[i], isFrame)
		if codexPanelKeysRe.MatchString(t) {
			foot = i
			break
		}
		if t != "" {
			under++
		}
	}
	if foot < 0 {
		return -1, nil
	}
	head := -1
	for i := foot - 1; i >= max(0, foot-60); i-- {
		if codexPanelHeadRe.MatchString(strings.TrimFunc(lines[i], isFrame)) {
			head = i
			break
		}
	}
	if head < 0 {
		return -1, nil
	}
	keys := []string{}
	for _, l := range lines[foot:] {
		if t := strings.TrimFunc(l, isFrame); t != "" {
			keys = append(keys, t)
		}
	}
	// A narrow pane puts the first keys on rows of their own.
	end := foot
	for end > head+1 && codexPanelTipsRe.MatchString(strings.TrimFunc(lines[end-1], isFrame)) {
		end--
		keys = append([]string{strings.TrimFunc(lines[end], isFrame)}, keys...)
	}
	hints := strings.Join(keys, "   ")

	// Blank rows part the messages that wait, the question and its answer.
	var parts [][]string
	part := []string{}
	for _, l := range append(append([]string(nil), lines[head+1:end]...), "") {
		if t := strings.TrimFunc(l, isFrame); t != "" {
			part = append(part, t)
		} else if len(part) > 0 {
			parts, part = append(parts, part), []string{}
		}
	}
	for len(parts) > 0 && strings.HasPrefix(parts[0][0], "↳") {
		parts = parts[1:]
	}
	if len(parts) == 0 {
		return -1, nil
	}
	p := &pendingPrompt{hints: &hints}
	if codexPanelOfRe.MatchString(parts[0][0]) {
		if parts[0] = parts[0][1:]; len(parts[0]) == 0 {
			parts = parts[1:]
		}
		if len(parts) == 0 {
			return -1, nil
		}
	}
	answer := parts[len(parts)-1]
	asked := append([][]string(nil), parts[:len(parts)-1]...)
	all := 0
	if m := codexPanelAllRe.FindStringSubmatch(hints); m != nil {
		all, _ = strconv.Atoi(m[1])
	}
	first, cursor := -1, false
	for i, l := range answer {
		if m := codexPanelRowRe.FindStringSubmatch(l); m != nil {
			if first < 0 {
				first = i
			}
			if m[1] != "" {
				cursor = true
			}
		}
	}
	if first >= 0 && (cursor || all > 0) {
		if first > 0 {
			asked = append(asked, answer[:first])
		}
		codexPanelChoices(p, answer[first:], all)
	} else {
		words, rows := "", len(answer)
		for _, l := range answer {
			words = promptJoin(words, l)
		}
		erase := len([]rune(words)) + rows - 1
		if words == "Type your answer" {
			words, erase = "Type something", 0
		}
		p.cursor = new(int)
		p.options = []promptOption{{
			number: "1", label: words, selected: true,
			write: &promptWrite{erase: erase, done: [][]string{{"enter"}}},
		}}
	}
	question := ""
	for _, part := range asked {
		text := ""
		for _, l := range part {
			text = promptJoin(text, l)
		}
		if question != "" {
			question += "\n"
		}
		question += text
	}
	if question != "" {
		p.question = &question
	}
	return foot, p
}

// codexPanelChoices fills p with the numbered rows; all is how many there
// are when some are off the screen, 0 when every one shows.
func codexPanelChoices(p *pendingPrompt, rows []string, all int) {
	wraps := 0
	for _, l := range rows {
		if m := codexPanelRowRe.FindStringSubmatch(l); m != nil {
			n, _ := strconv.Atoi(m[2])
			last := 0
			if k := len(p.options); k > 0 {
				last, _ = strconv.Atoi(p.options[k-1].number)
			}
			if last == 0 || n == last+1 {
				if m[1] != "" {
					row := len(p.options)
					p.cursor = &row
				}
				p.options = append(p.options, promptOption{number: m[2], label: m[3], selected: m[1] != ""})
				wraps = 0
				continue
			}
		}
		o := &p.options[len(p.options)-1]
		o.label = promptJoin(o.label, l)
		wraps++
	}
	own := len(p.options) - 1
	if n, _ := strconv.Atoi(p.options[own].number); all > 0 && n != all {
		return
	}
	o := &p.options[own]
	o.write = &promptWrite{erase: len([]rune(o.label)) + wraps, done: [][]string{{"enter"}}}
	if o.label == "Other" || o.label == "Other (write an answer)" {
		o.label, o.write.erase = "Type something", 0
	}
	if steps, ok := stepsTo(p, own); !ok {
		o.keys = [][]string{{o.number}}
	} else if steps != 0 {
		o.keys = [][]string{moveKeys(steps)}
	}
}
