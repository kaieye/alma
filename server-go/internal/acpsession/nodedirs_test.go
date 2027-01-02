package acpsession

import (
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// A room's background task got its agent from Node, which had found no npx on
// the PATH Alma started with: the bare name came back and nothing started,
// while the same bot answered in the room (GitHub: #1847, z-sxuh).
func TestABareProgramIsFoundAgain(t *testing.T) {
	ClearAcpProbeCaches()
	t.Cleanup(ClearAcpProbeCaches)
	root := t.TempDir()
	old, files := filepath.Join(root, "Old"), filepath.Join(root, "Program Files")
	npx := filepath.Join(files, "nodejs", "npx.CMD")
	writeExe(t, npx, nil)
	writeExe(t, filepath.Join(old, "git.exe"), nil)
	env := map[string]string{"PATH": old, "Path": old}
	h := Host{GOOS: "windows", Home: t.TempDir(), Getenv: func(k string) string { return env[k] },
		Environ: func() []string { return []string{"Path=" + old} }, FreshPath: func() string { return old + ";" + filepath.Dir(npx) }}
	args := []string{"-y", "@agentclientprotocol/codex-acp"}
	cfg := SessionConfig{Command: "npx", Args: args, Cwd: root}
	want := append([]string{"/d", "/s", "/c", "call", npx}, args...)

	// Added to Windows' PATH after Alma started.
	if got := h.found(cfg); got.Command != "cmd.exe" || !slices.Equal(got.Args, want) || got.Cwd != root {
		t.Fatal(got.Command, got.Args)
	}
	// On no PATH at all: where Node's installer puts it.
	h.FreshPath = func() string { return old }
	if got := h.found(cfg); got.Command != "npx" {
		t.Fatal(got.Command, got.Args)
	}
	env["ProgramFiles"] = files
	if got := h.found(cfg); got.Command != "cmd.exe" || !slices.Equal(got.Args, want) {
		t.Fatal(got.Command, got.Args)
	}
	// npx.cmd looks for node beside itself and on the PATH, which gets the
	// folder too, once however it is spelled.
	if _, p := h.AugmentedAcpPath(); !strings.HasSuffix(p, old+";"+filepath.Dir(npx)) {
		t.Fatal(p)
	}
	env["Path"] = old + ";" + strings.ToUpper(filepath.Dir(npx)) + `\`
	if _, p := h.AugmentedAcpPath(); strings.Count(strings.ToLower(p), strings.ToLower(filepath.Dir(npx))) != 1 {
		t.Fatal(p)
	}

	// Left as they are: a program already found, another computer's, and
	// any off Windows.
	for name, c := range map[string]SessionConfig{
		"found":    {Command: "cmd.exe", Args: want},
		"a path":   {Command: `C:\tools\agent`, Args: args},
		"over ssh": {Command: "npx", Args: args, StdinFirst: "A=1"},
	} {
		if got := h.found(c); got.Command != c.Command || !slices.Equal(got.Args, c.Args) {
			t.Fatal(name, got.Command, got.Args)
		}
	}
	h.GOOS = "darwin"
	if got := h.found(cfg); got.Command != "npx" {
		t.Fatal(got.Command)
	}
}

// The agent that starts is the program that was found.
func TestGetOrCreateFindsTheProgram(t *testing.T) {
	ClearAcpProbeCaches()
	t.Cleanup(ClearAcpProbeCaches)
	r := newRig(t)
	files := t.TempDir()
	npx := filepath.Join(files, "nodejs", "npx.CMD")
	writeExe(t, npx, nil)
	r.m.d.Host = fakeHost(t, map[string]string{"ProgramFiles": files})
	r.m.d.Host.GOOS = "windows"
	s, err := r.m.GetOrCreate("th", "prov", SessionConfig{Command: "npx", Args: []string{"-y", "x"}, Cwd: files})
	if err != nil {
		t.Fatal(err)
	}
	if got := r.spawns[0]; got.Command != "cmd.exe" || !slices.Contains(got.Args, npx) || s.Config.Command != "cmd.exe" {
		t.Fatal(got.Command, got.Args)
	}
	// The next turn finds the same agent at work.
	if again, err := r.m.GetOrCreate("th", "prov", SessionConfig{Command: "npx", Args: []string{"-y", "x"}, Cwd: files}); err != nil || again != s || len(r.spawns) != 1 {
		t.Fatal(err, len(r.spawns))
	}
}
