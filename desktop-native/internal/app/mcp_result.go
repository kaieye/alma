package app

import (
	"bytes"
	"encoding/json"
	"maps"
	"reflect"
	"slices"
	"strings"
)

// An MCP tool's result as text (GitHub: #1842): its text blocks with their
// real line breaks, then what its structured content adds, a field a line.
// Drawn as JSON, the words sat escaped on one line inside a wrapper. The
// phones read it the same way (MCPResult.swift, McpResult.kt); the three
// share shared/lib/__fixtures__/mcp-results.json.

type mcpBlock struct {
	Type     string `json:"type"`
	Text     string `json:"text"`
	MimeType string `json:"mimeType"`
	URI      string `json:"uri"`
	Resource struct {
		Text     string `json:"text"`
		URI      string `json:"uri"`
		MimeType string `json:"mimeType"`
	} `json:"resource"`
}

// mcpResultText is raw as text, and whether raw is an MCP result at all.
func mcpResultText(raw json.RawMessage) (string, bool) {
	raw = bytes.TrimSpace(raw)
	if len(raw) == 0 {
		return "", false
	}
	var o struct {
		Content    json.RawMessage `json:"content"`
		Structured json.RawMessage `json:"structuredContent"`
	}
	switch raw[0] {
	case '[':
		o.Content = raw
	case '{':
		var fields map[string]json.RawMessage
		if json.Unmarshal(raw, &fields) != nil {
			return "", false
		}
		for k := range fields {
			switch k {
			case "content", "structuredContent", "isError", "_meta":
			default: // a tool's own object that happens to have a "content"
				return "", false
			}
		}
		o.Content, o.Structured = fields["content"], fields["structuredContent"]
	default:
		return "", false
	}
	var blocks []mcpBlock
	if c := bytes.TrimSpace(o.Content); len(c) == 0 || c[0] != '[' || json.Unmarshal(c, &blocks) != nil {
		return "", false
	}
	if raw[0] == '[' && len(blocks) == 0 {
		return "", false
	}
	var parts []string
	for _, b := range blocks {
		s, ok := b.words()
		if !ok {
			return "", false
		}
		if s = strings.Trim(s, "\r\n"); strings.TrimSpace(s) != "" {
			parts = append(parts, s)
		}
	}
	text := strings.Join(parts, "\n")
	said := mcpJSON(text)
	if said != nil {
		text = mcpEncode(said, "  ")
	}
	if more := mcpFields(o.Structured, text, said); more != "" {
		if text != "" {
			text += "\n\n"
		}
		text += more
	}
	return text, true
}

// words is what a block says; false for one that is no MCP block.
func (b mcpBlock) words() (string, bool) {
	kind := func(t string) string {
		if t == "" {
			t = b.Type
		}
		return "[" + t + "]"
	}
	switch b.Type {
	case "text":
		return b.Text, true
	case "image", "audio":
		return kind(b.MimeType), true
	case "resource_link":
		return b.URI, b.URI != ""
	case "resource":
		if b.Resource.Text != "" {
			return b.Resource.Text, true
		}
		if b.Resource.URI != "" {
			return b.Resource.URI, true
		}
		return kind(b.Resource.MimeType), true
	}
	return "", false
}

// mcpJSON is the object or list s holds, nil for anything else.
func mcpJSON(s string) any {
	if s = strings.TrimSpace(s); s == "" || s[0] != '{' && s[0] != '[' {
		return nil
	}
	var v any
	if json.Unmarshal([]byte(s), &v) != nil {
		return nil
	}
	return v
}

// mcpEncode is v as JSON, with <, > and & as themselves.
func mcpEncode(v any, indent string) string {
	var b bytes.Buffer
	e := json.NewEncoder(&b)
	e.SetEscapeHTML(false)
	e.SetIndent("", indent)
	e.Encode(v)
	return strings.TrimSpace(b.String())
}

// mcpFields is the structured content's fields the text doesn't say yet, in
// the order of their names, a field a line.
func mcpFields(raw json.RawMessage, text string, said any) string {
	var v map[string]any
	if json.Unmarshal(raw, &v) != nil || len(v) == 0 || reflect.DeepEqual(said, any(v)) {
		return ""
	}
	var lines []string
	for _, k := range slices.Sorted(maps.Keys(v)) {
		var s string
		switch x := v[k].(type) {
		case nil:
			continue
		case string:
			if s = strings.TrimSpace(x); s == "" || strings.Contains(text, s) {
				continue
			}
		default:
			s = mcpEncode(x, "")
		}
		if strings.Contains(s, "\n") {
			s = "\n" + s
		} else {
			s = " " + s
		}
		lines = append(lines, k+":"+s)
	}
	return strings.Join(lines, "\n")
}
