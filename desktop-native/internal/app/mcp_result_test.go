package app

import (
	"encoding/json"
	"os"
	"testing"
)

// An MCP tool's result reads as its words, not as the JSON around them; the
// phones' tests read the same cases (GitHub: #1842).
func TestMCPResultText(t *testing.T) {
	raw, err := os.ReadFile("../../../shared/lib/__fixtures__/mcp-results.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Name   string
		Output json.RawMessage
		Text   *string
	}
	if err := json.Unmarshal(raw, &cases); err != nil || len(cases) < 10 {
		t.Fatalf("%d cases, %v", len(cases), err)
	}
	for _, c := range cases {
		got, ok := mcpResultText(c.Output)
		if ok != (c.Text != nil) {
			t.Errorf("%s: an MCP result = %v", c.Name, ok)
		} else if ok && got != *c.Text {
			t.Errorf("%s:\n%q\nwant\n%q", c.Name, got, *c.Text)
		}
	}
}
