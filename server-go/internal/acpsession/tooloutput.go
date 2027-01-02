package acpsession

import (
	"math"
	"strings"
	"unicode"
	"unicode/utf8"
)

// Grok sends what a tool returned several times over in one rawOutput: a
// command's output as a list of byte numbers and again as text, a file as
// `content`, `raw_output` and `content_concise`. All of it was stored, drawn
// and sent back to the model, so a room's bot that reads files filled its
// context with copies (GitHub: #1846). SlimToolOutput keeps one readable
// copy.

const forPrompt = "_for_prompt"

// byteFields are the fields a command's bytes come in.
var byteFields = []string{"output", "stdout", "stderr", "output_delta", "raw_output", "content"}

// slimDepth is how deep Grok nests: {type, FileContent: {…}}, {type,
// EditsApplied: {…, edits: {…}}}.
const slimDepth = 3

// SlimToolOutput is out with one readable copy of each text, and whether
// that differs from out, which is not changed. Only an object that names its
// type as Grok's do is looked at; any other agent's passes as it is.
func SlimToolOutput(out any) (any, bool) {
	o, _ := out.(map[string]any)
	if o == nil || str(o["type"]) == "" {
		return out, false
	}
	return slimObject(o, slimDepth)
}

func slimObject(o map[string]any, depth int) (map[string]any, bool) {
	slim, changed := o, false
	write := func() {
		if !changed {
			changed = true
			slim = make(map[string]any, len(o))
			for k, v := range o {
				slim[k] = v
			}
		}
	}
	// The bytes of a command's output, as the text they are.
	for _, k := range byteFields {
		list, ok := o[k].([]any)
		if !ok {
			continue
		}
		if text, ok := bytesText(list, ranCommand(o)); ok {
			write()
			slim[k] = text
		}
	}
	for k, v := range o {
		switch v := v.(type) {
		case map[string]any:
			if depth > 0 {
				if in, ok := slimObject(v, depth-1); ok {
					write()
					slim[k] = in
				}
			}
		case string:
			// What the model is shown takes the field's own name, where
			// every client reads it.
			if base, ok := strings.CutSuffix(k, forPrompt); ok && base != "" && v != "" && textOrBytes(slim[base]) {
				write()
				slim[base] = v
				delete(slim, k)
			}
		}
	}
	// A short form beside the whole, and the file again beside its content.
	for k := range o {
		if base, ok := strings.CutSuffix(k, "_concise"); ok && hasText(o[base]) {
			write()
			delete(slim, k)
		}
	}
	if _, ok := o["raw_output"]; ok && hasText(slim["content"]) {
		write()
		delete(slim, "raw_output")
	}
	if d := str(slim["output_delta"]); d != "" && strings.Contains(str(slim["output"]), d) {
		write()
		delete(slim, "output_delta")
	}
	return slim, changed
}

func hasText(v any) bool { return str(v) != "" }

// textOrBytes reports text, or bytes that spell none (a picture printed to
// the terminal), which nobody reads.
func textOrBytes(v any) bool {
	switch v := v.(type) {
	case string:
		return true
	case []any:
		for _, n := range v {
			if f, ok := n.(float64); !ok || f < 0 || f > 255 {
				return false
			}
		}
		return true
	}
	return false
}

// ranCommand reports an object that tells of a command's run.
func ranCommand(o map[string]any) bool {
	for _, k := range []string{"exit_code", "exitCode", "total_bytes", "truncated"} {
		if _, ok := o[k]; ok {
			return true
		}
	}
	for k := range o {
		if strings.HasSuffix(k, forPrompt) {
			return true
		}
	}
	return false
}

// bytesText is the text a list of byte numbers spells. Outside a command's
// run a short list may be numbers that mean themselves, so it takes sixteen.
func bytesText(list []any, ran bool) (string, bool) {
	if !ran && len(list) < 16 {
		return "", false
	}
	b := make([]byte, len(list))
	for i, v := range list {
		f, ok := v.(float64)
		if !ok || f < 0 || f > 255 || f != math.Trunc(f) {
			return "", false
		}
		b[i] = byte(f)
	}
	// A cut output can start or end inside a character.
	start, end := 0, len(b)
	for start < min(3, len(b)) && !utf8.RuneStart(b[start]) {
		start++
	}
	for i := 1; i <= 3 && end-i >= start; i++ {
		if c := b[end-i]; utf8.RuneStart(c) {
			if c >= utf8.RuneSelf && !utf8.FullRune(b[end-i:end]) {
				end -= i
			}
			break
		}
	}
	text := string(b[start:end])
	if !utf8.ValidString(text) {
		return "", false
	}
	odd := 0
	for _, r := range text {
		if !unicode.IsPrint(r) && !unicode.IsSpace(r) && r != 0x1b && r != '\b' && r != 0x07 {
			odd++
		}
	}
	if odd*20 > utf8.RuneCountInString(text) {
		return "", false
	}
	return text, true
}
