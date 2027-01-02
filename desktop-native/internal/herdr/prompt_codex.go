package herdr

// Codex CLI 0.180+ queues non-blocking request_user_input_async questions
// collapsed at the bottom of the TUI while continuing to work or after a turn:
//
//	• Queued follow-up inputs
//	  ? 1 question
//	    ⇧← to answer
//
// With multiple questions in the queue, "? 2 questions" appears instead.
// Pressing shift+left opens the questions in the input box's place, one at a
// time (codexQuestion):
//
//	• Queued follow-up inputs
//
//	  1 of 2                                1 of 2
//	  Which mode do you prefer?
//	                                        What should the branch be called?
//	  › 1. Option A
//	    2. Option B                         Type your answer
//	    3. Other
//	                                        enter submit   ⌃] skip   ⇧→ …
//	  enter submit   ⌃] skip   ⇧→ …

import (
	"strconv"
	"strings"

	"github.com/yetone/alma/desktop-native/internal/lazyre"
)

var (
	reCodexQueuedCount = lazyre.New(`^(?:[•●·]\s*)?\?\s+(\d+)\s+questions?\b`)
	reCodexQueuedHint  = lazyre.New(`(?i)(?:⇧←|shift\+←|shift\+left)\s+to\s+answer\b`)

	// The opened questions: ctrl+] is "⌃]" on a Mac, "ctrl+]" on Windows and
	// "^]" on Linux.
	reCodexAskHead = lazyre.New(`^(?:[•●·]\s*)?Queued follow-up inputs$`)
	reCodexAskKeys = lazyre.New(`(?i)(?:⌃|\^|ctrl\s?\+\s?)\]\s+skip\b`)
	reCodexAskTips = lazyre.New(`^(?:option \d+/\d+|\S+\s+(?:submit|accept)|option \d+/\d+\s+\S+\s+(?:submit|accept))$`)
	reCodexAskAll  = lazyre.New(`\boption \d+/(\d+)\b`)
	reCodexAskOf   = lazyre.New(`^(\d+) of (\d+)$`)
	reCodexAskRow  = lazyre.New(`^(›\s+)?(\d+)\.\s+(.*)$`)
	// reCodexAskPlace is the header codexQuestion makes of "1 of 2".
	reCodexAskPlace = lazyre.New(`^Question \d+/\d+$`)
)

// codexQueuedRow returns the line index of the "⇧← to answer" hint and the
// queued question count when Codex's collapsed async question indicator is
// visible near the bottom of the screen; the opened questions' keys row and
// 0; or (-1, 0).
func codexQueuedRow(lines []string) (row, count int) {
	if foot, _ := codexQuestion(lines); foot >= 0 {
		return foot, 0
	}
	start := max(0, len(lines)-25)
	for i := len(lines) - 1; i >= start; i-- {
		t := trimFrame(lines[i])
		if !reCodexQueuedHint.MatchString(t) {
			continue
		}
		for j, seen := i-1, 0; j >= start && seen < 2; j-- {
			prev := trimFrame(lines[j])
			if prev == "" {
				continue
			}
			seen++
			if m := reCodexQueuedCount.FindStringSubmatch(prev); m != nil {
				n, err := strconv.Atoi(m[1])
				if err == nil && n > 0 {
					return i, n
				}
			}
		}
	}
	return -1, 0
}

// isCodexQueuedPrompt reports whether p was built from Codex's collapsed
// "Queued follow-up inputs / ? N question / ⇧← to answer" indicator.
func isCodexQueuedPrompt(p *PendingPrompt) bool {
	return p != nil && len(p.Options) == 1 && len(p.Options[0].Keys) == 1 &&
		len(p.Options[0].Keys[0]) == 1 && p.Options[0].Keys[0][0] == "shift+left"
}

// codexQueuedQuestions turns Codex's collapsed async question indicator into
// a PendingPrompt whose action sends shift+left to open the overlay.
func codexQueuedQuestions(lines []string) *PendingPrompt {
	if _, p := codexQuestion(lines); p != nil {
		return p
	}
	row, count := codexQueuedRow(lines)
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
	return &PendingPrompt{
		Question: &q,
		Options: []PromptOption{
			{Number: "1", Label: label, Keys: [][]string{{"shift+left"}}},
		},
		Cursor: -1,
		Hints:  &hints,
	}
}

// codexQuestion is the question Codex shows in the input box's place, and the
// row of its keys; (-1, nil) when none is open. A question without choices
// is one field for the user's words. One with choices ends in a row for
// them, "Other", which takes what is typed as soon as the cursor is on it;
// a digit would be typed there too, so choices go by the cursor.
func codexQuestion(lines []string) (int, *PendingPrompt) {
	foot, under := -1, 0
	for i := len(lines) - 1; i >= max(0, len(lines)-25) && under <= 3; i-- {
		t := trimFrame(lines[i])
		if reCodexAskKeys.MatchString(t) {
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
		if reCodexAskHead.MatchString(trimFrame(lines[i])) {
			head = i
			break
		}
	}
	if head < 0 {
		return -1, nil
	}
	keys := []string{}
	for _, l := range lines[foot:] {
		if t := trimFrame(l); t != "" {
			keys = append(keys, t)
		}
	}
	// A narrow pane puts the first keys on rows of their own.
	end := foot
	for end > head+1 && reCodexAskTips.MatchString(trimFrame(lines[end-1])) {
		end--
		keys = append([]string{trimFrame(lines[end])}, keys...)
	}
	hints := strings.Join(keys, "   ")

	// Blank rows part the messages that wait, the question and its answer.
	var parts [][]string
	part := []string{}
	for _, l := range append(append([]string(nil), lines[head+1:end]...), "") {
		if t := trimFrame(l); t != "" {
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
	p := &PendingPrompt{Cursor: -1, Hints: &hints}
	if m := reCodexAskOf.FindStringSubmatch(parts[0][0]); m != nil {
		header := "Question " + m[1] + "/" + m[2]
		p.Header = &header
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
	if m := reCodexAskAll.FindStringSubmatch(hints); m != nil {
		all, _ = strconv.Atoi(m[1])
	}
	first := -1
	for i, l := range answer {
		if m := reCodexAskRow.FindStringSubmatch(l); m != nil {
			if first < 0 {
				first = i
			}
			if m[1] != "" {
				p.Cursor = i
			}
		}
	}
	if first >= 0 && (p.Cursor >= 0 || all > 0) {
		if first > 0 {
			asked = append(asked, answer[:first])
		}
		codexQuestionChoices(p, answer[first:], all)
	} else {
		words, rows := "", len(answer)
		for _, l := range answer {
			words = promptJoin(words, l)
		}
		erase := len([]rune(words)) + rows - 1
		if words == "Type your answer" {
			words, erase = "Type something", 0
		}
		p.Cursor = 0
		p.Options = []PromptOption{{
			Number: "1", Label: words, Selected: true,
			Write: &PromptWrite{Erase: erase, Done: [][]string{{"enter"}}},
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
		p.Question = &question
	}
	return foot, p
}

// codexQuestionChoices fills p with the numbered rows; all is how many there
// are when some are off the screen, 0 when every one shows.
func codexQuestionChoices(p *PendingPrompt, rows []string, all int) {
	p.Cursor = -1
	wraps := 0
	for _, l := range rows {
		if m := reCodexAskRow.FindStringSubmatch(l); m != nil {
			n, _ := strconv.Atoi(m[2])
			last := 0
			if k := len(p.Options); k > 0 {
				last, _ = strconv.Atoi(p.Options[k-1].Number)
			}
			if last == 0 || n == last+1 {
				if m[1] != "" {
					p.Cursor = len(p.Options)
				}
				p.Options = append(p.Options, PromptOption{Number: m[2], Label: m[3], Selected: m[1] != ""})
				wraps = 0
				continue
			}
		}
		o := &p.Options[len(p.Options)-1]
		o.Label = promptJoin(o.Label, l)
		wraps++
	}
	own := len(p.Options) - 1
	if n, _ := strconv.Atoi(p.Options[own].Number); all > 0 && n != all {
		return
	}
	o := &p.Options[own]
	o.Write = &PromptWrite{Erase: len([]rune(o.Label)) + wraps, Done: [][]string{{"enter"}}}
	if o.Label == "Other" || o.Label == "Other (write an answer)" {
		o.Label, o.Write.Erase = "Type something", 0
	}
	if steps, ok := p.StepsTo(own); !ok {
		o.Keys = [][]string{{o.Number}}
	} else if steps != 0 {
		o.Keys = [][]string{MoveKeys(steps)}
	}
}
