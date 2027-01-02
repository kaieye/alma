package acpsession

import (
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/yetone/alma/server-go/ai/jsjson"
)

func bytesJSON(s string) string {
	var b []string
	for _, c := range []byte(s) {
		b = append(b, fmt.Sprint(c))
	}
	return "[" + strings.Join(b, ",") + "]"
}

// The shapes are Grok CLI 1.0's own; its words are made up (GitHub: #1846).
func TestSlimToolOutput(t *testing.T) {
	long := "PASS\nok  example 0.1s\n"
	for _, c := range []struct{ name, in, want string }{
		{"a file", `{"type":"ReadFile","FileContent":{"content":"a\nb","content_concise":"a…","raw_output":"1→a\n2→b","absolute_path":"/w/a.go","offset":1,"total_lines":2}}`,
			`{"type":"ReadFile","FileContent":{"content":"a\nb","absolute_path":"/w/a.go","offset":1,"total_lines":2}}`},
		{"an edit", `{"type":"SearchReplace","EditsApplied":{"old_string":"a","new_string":"b","tool_output_for_prompt":"Edited a.go","tool_output_for_prompt_concise":"Edited","absolute_path":"/w/a.go","edits":{"details":[{"line":1}]}}}`,
			`{"type":"SearchReplace","EditsApplied":{"old_string":"a","new_string":"b","tool_output_for_prompt":"Edited a.go","absolute_path":"/w/a.go","edits":{"details":[{"line":1}]}}}`},
		{"a command", `{"type":"Bash","output":` + bytesJSON(long) + `,"output_for_prompt":"PASS\nok","output_delta":` + bytesJSON("ok") + `,"exit_code":0,"total_bytes":22}`,
			`{"type":"Bash","output":"PASS\nok","exit_code":0,"total_bytes":22}`},
		{"a command's bytes alone", `{"type":"Bash","output":` + bytesJSON("好\n") + `,"exit_code":1}`, `{"type":"Bash","output":"好\n","exit_code":1}`},
		{"cut inside a character", `{"type":"Bash","output":` + bytesJSON("好的"[1:5]) + `,"truncated":true}`, `{"type":"Bash","output":"","truncated":true}`},
		{"a search", `{"type":"Grep","stdout":` + bytesJSON("a.go:1:needle in the hay\n") + `}`, `{"type":"Grep","stdout":"a.go:1:needle in the hay\n"}`},
		{"a picture's bytes", `{"type":"Bash","output":[137,80,78,71,0,1,2,3],"output_for_prompt":"<binary>","exit_code":0}`, `{"type":"Bash","output":"<binary>","exit_code":0}`},
		// Left as they are.
		{"numbers that mean themselves", `{"type":"Scores","output":[97,88,100]}`, ""},
		{"more than a byte", `{"type":"Bash","output":[97,300],"exit_code":0}`, ""},
		{"no text in it", `{"type":"Bash","output":[0,1,2,3,4,5,6,7],"exit_code":0}`, ""},
		{"a short form alone", `{"type":"ReadFile","FileContent":{"content":"","content_concise":"a…"}}`, ""},
		{"a folder", `{"type":"ListDir","Content":{"content":"a\nb","absolute_root_path":"/w"}}`, ""},
		{"another agent's", `{"output":` + bytesJSON(long) + `,"exit_code":0,"stdout":"x","stdout_for_prompt":"y"}`, ""},
		{"text", `"hello"`, ""},
		{"nothing", `null`, ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			var in, want any
			if err := json.Unmarshal([]byte(c.in), &in); err != nil {
				t.Fatal(err)
			}
			if c.want == "" {
				c.want = c.in
			}
			_ = json.Unmarshal([]byte(c.want), &want)
			got, changed := SlimToolOutput(in)
			if !reflect.DeepEqual(got, want) || changed != (c.in != c.want) {
				b, _ := json.Marshal(got)
				t.Fatalf("changed %v: %s", changed, b)
			}
			// What came in stays as it was.
			var again any
			_ = json.Unmarshal([]byte(c.in), &again)
			if !reflect.DeepEqual(in, again) {
				t.Fatal("the input was written to")
			}
			if _, twice := SlimToolOutput(got); twice {
				t.Fatal("a second pass changes it again")
			}
		})
	}
}

// The stream that is stored gets the one copy, and so does what is recorded.
func TestToolOutputIsStoredOnce(t *testing.T) {
	r := newUpdRig(t)
	out := r.m.observeUpdate(r.s, r.h, jobj(t, `{"sessionId":"s1","update":{"sessionUpdate":"tool_call_update","toolCallId":"g1","title":"Run","status":"completed","rawOutput":{"type":"Bash","output":`+bytesJSON("built\n")+`,"output_for_prompt":"built\n","exit_code":0}}}`))
	if s := jsjson.MarshalString(out); !strings.Contains(s, `"output":"built\n"`) || strings.Contains(s, "for_prompt") || strings.Contains(s, "98,") {
		t.Fatal(s)
	}
}
