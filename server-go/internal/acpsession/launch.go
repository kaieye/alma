package acpsession

// acp-launch.ts + windows-spawn-utils.ts's resolveSpawnableCommand: how an
// ACP agent process is launched — which package backs each built-in agent,
// installed binary → `npx -y <package>` fallback, and the environment it runs
// under (PATH augmentation, isolated npm cache, auth-env scrubbing).

import (
	"bytes"
	"encoding/binary"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"

	"github.com/yetone/alma/server-go/internal/lazyre"
	"github.com/yetone/alma/server-go/internal/winpath"
)

// Host is what launch resolution reads from the machine; tests fake it.
type Host struct {
	GOOS          string
	Home          string
	Getenv        func(string) string
	Environ       func() []string
	ResourcesPath string

	// FreshPath is the PATH as Windows has it now (winpath.Now); nil or ""
	// leaves the one this process was started with.
	FreshPath func() string
}

// DefaultHost is this process's host.
func DefaultHost() Host {
	home, _ := os.UserHomeDir()
	return Host{GOOS: runtime.GOOS, Home: home, Getenv: os.Getenv, Environ: os.Environ, ResourcesPath: os.Getenv("ALMA_RESOURCES_PATH"), FreshPath: winpath.Now}
}

func (h Host) win() bool { return h.GOOS == "windows" }

func (h Host) getenv(k string) string {
	if h.Getenv == nil {
		return ""
	}
	return h.Getenv(k)
}

func (h Host) delim() string {
	if h.win() {
		return ";"
	}
	return ":"
}

func fileExists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

var hasExtRE = lazyre.New(`(?i)\.[a-z0-9]+$`)

func splitNonEmpty(s, sep string) []string {
	var out []string
	for _, p := range strings.Split(s, sep) {
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

func (h Host) pathExts(command string) []string {
	if !h.win() || hasExtRE.MatchString(command) {
		return []string{""}
	}
	ext := h.getenv("PATHEXT")
	if ext == "" {
		ext = ".EXE;.CMD;.BAT;.COM"
	}
	return strings.Split(ext, ";")
}

// commandCandidatesOnPath is commandCandidatesOnPath.
func (h Host) commandCandidatesOnPath(command string) []string {
	p := h.widened(h.getenv("PATH"))
	for _, d := range h.nodeDirs() {
		p += h.delim() + d
	}
	return h.commandCandidatesIn(command, p)
}

func (h Host) commandCandidatesIn(command, pathValue string) []string {
	var out []string
	for _, dir := range splitNonEmpty(pathValue, h.delim()) {
		for _, ext := range h.pathExts(command) {
			if c := filepath.Join(dir, command+ext); fileExists(c) {
				out = append(out, c)
			}
		}
	}
	return out
}

var (
	probeMu          sync.Mutex
	acpCommandCache  = map[string]string{}
	commandOnPathMap = map[string]bool{}
)

// ClearAcpProbeCaches is clearAcpProbeCaches (a test seam).
func ClearAcpProbeCaches() {
	probeMu.Lock()
	defer probeMu.Unlock()
	acpCommandCache = map[string]string{}
	commandOnPathMap = map[string]bool{}
}

// FindCommand is where command is on the PATH agents run under, "" when it
// isn't there.
func (h Host) FindCommand(command string) string {
	_, p := h.AugmentedAcpPath()
	if c := h.commandCandidatesIn(command, p); len(c) > 0 {
		return c[0]
	}
	return ""
}

// isAbsPath is path.isAbsolute on the host's OS.
func (h Host) isAbsPath(p string) bool {
	if h.win() {
		return winAbsRE.MatchString(p) || strings.HasPrefix(p, `\`) || strings.HasPrefix(p, "/")
	}
	return strings.HasPrefix(p, "/")
}

var winAbsRE = lazyre.New(`(?i)^[a-z]:[\\/]`)

// ResolveAcpCommand is resolveAcpCommand, cached for the process's lifetime.
func (h Host) ResolveAcpCommand(command string) string {
	probeMu.Lock()
	v, ok := acpCommandCache[command]
	probeMu.Unlock()
	if ok {
		return v
	}
	v = h.resolveAcpCommandUncached(command)
	probeMu.Lock()
	acpCommandCache[command] = v
	probeMu.Unlock()
	return v
}

var windowsNativeBinaries = map[string]string{
	"codex-acp": "node_modules/@zed-industries/codex-acp/node_modules/@zed-industries/codex-acp-win32-x64/bin/codex-acp.exe",
}

func (h Host) resolveAcpCommandUncached(command string) string {
	if h.isAbsPath(command) {
		return command
	}
	if !h.win() {
		all := h.commandCandidatesOnPath(command)
		if len(all) == 0 {
			return command
		}
		for _, p := range all {
			for _, m := range []string{"/node_modules/", "/npm/", "/node/", "/pnpm/", "/mise/"} {
				if strings.Contains(p, m) {
					return p
				}
			}
		}
		return all[0]
	}
	rel, ok := windowsNativeBinaries[command]
	if !ok {
		return command
	}
	if c := h.commandCandidatesOnPath(command); len(c) > 0 && strings.HasSuffix(strings.ToLower(c[0]), ".cmd") {
		if exe := filepath.Join(filepath.Dir(c[0]), rel); fileExists(exe) {
			return exe
		}
	}
	return command
}

// AcpAgentSetting is one built-in ACP agent.
type AcpAgentSetting struct {
	PackageName string
	BinName     string
	DefaultArgs []string
	InstallHint string
	// NpxVersion is the version or dist-tag the npx fallback asks for.
	// "latest" makes npx check the registry on each launch; without one, npx
	// keeps running whatever version its cache got first, however old.
	NpxVersion string
}

// CodexAcpPackage is the maintained Codex ACP adapter. Zed's
// @zed-industries/codex-acp is deprecated; its last release (0.16.0) exits on
// start when ~/.codex/config.toml sets model_reasoning_effort = "max".
const CodexAcpPackage = "@agentclientprotocol/codex-acp"

// BuiltinAcpAgents is BUILTIN_ACP_AGENTS, keyed by the provider row's
// acpCommand (claude-code-acp launches the acp-extension-claude fork).
var BuiltinAcpAgents = map[string]AcpAgentSetting{
	"claude-code-acp": {"acp-extension-claude", "acp-extension-claude", []string{}, "npm install -g acp-extension-claude", ""},
	"codex-acp":       {PackageName: CodexAcpPackage, BinName: "codex-acp", DefaultArgs: []string{}, InstallHint: "npm install -g " + CodexAcpPackage, NpxVersion: "latest"},
	"gemini":          {"@google/gemini-cli", "gemini", []string{"--experimental-acp"}, "npm install -g @google/gemini-cli", ""},
	"agy-acp":         {"agy-acp", "agy-acp", []string{}, "npm install -g agy-acp", ""},
	"dsh":             {PackageName: "@deepseek-ai/dsh", BinName: "dsh", DefaultArgs: []string{"--profile", "acp"}, InstallHint: "npm install -g @deepseek-ai/dsh", NpxVersion: "latest"},
	"codebuddy":       {PackageName: "@tencent-ai/codebuddy-code", BinName: "codebuddy", DefaultArgs: []string{"--acp"}, InstallHint: "npm install -g @tencent-ai/codebuddy-code", NpxVersion: "latest"},
}

// LegacyCodexAcpPackage is Zed's deprecated adapter.
const LegacyCodexAcpPackage = "@zed-industries/codex-acp"

// IsLegacyCodexAcp reports whether an installed codex-acp bin (a symlink, a
// shim or the Windows native exe) points into Zed's deprecated package.
func IsLegacyCodexAcp(file string) bool {
	has := func(t string) bool {
		return strings.Contains(strings.ReplaceAll(t, `\`, "/"), LegacyCodexAcpPackage)
	}
	if has(file) {
		return true
	}
	real, err := filepath.EvalSymlinks(file)
	if err != nil {
		return false
	}
	return has(real) || has(string(readHead(real, 4096)))
}

var shimExtRE = lazyre.New(`(?i)\.(cmd|exe|ps1)$`)

func lastPathSegment(p string) string {
	i := strings.LastIndexAny(p, `\/`)
	return p[i+1:]
}

// IsAgyAcpLaunch is isAgyAcpLaunch.
func IsAgyAcpLaunch(resolvedCommand string, args []string) bool {
	if shimExtRE.ReplaceAllString(lastPathSegment(resolvedCommand), "") == "agy-acp" {
		return true
	}
	if !IsNpxCommand(resolvedCommand) {
		return false
	}
	for _, a := range args {
		if a == "agy-acp" || strings.HasPrefix(a, "agy-acp@") {
			return true
		}
	}
	return false
}

// DefaultAgyBinaryPath is where the Antigravity CLI installer puts agy.
func (h Host) DefaultAgyBinaryPath() string {
	if h.win() {
		local := h.getenv("LOCALAPPDATA")
		if local == "" {
			local = filepath.Join(h.Home, "AppData", "Local")
		}
		return filepath.Join(local, "agy", "bin", "agy.exe")
	}
	return filepath.Join(h.Home, ".local", "bin", "agy")
}

func readHead(file string, size int) []byte {
	f, err := os.Open(file)
	if err != nil {
		return nil
	}
	defer f.Close()
	b := make([]byte, size)
	n, _ := io.ReadFull(f, b)
	return b[:n]
}

func isShebangScript(file string) bool {
	return bytes.HasPrefix(readHead(file, 2), []byte("#!"))
}

// isNativeExecutable: Mach-O (thin or fat), ELF or PE — what the agy CLI is.
func isNativeExecutable(file string) bool {
	b := readHead(file, 4)
	if len(b) >= 2 && b[0] == 'M' && b[1] == 'Z' {
		return true
	}
	if len(b) < 4 {
		return false
	}
	switch binary.BigEndian.Uint32(b) {
	case 0xcffaedfe, 0xcefaedfe, 0xfeedfacf, 0xfeedface, 0xcafebabe, 0x7f454c46:
		return true
	}
	return false
}

var (
	agyIDEMarkerRE = lazyre.New(`ELECTRON_RUN_AS_NODE|\bcli\.js\b`)
	agyExecRE      = lazyre.New(`(?m)^\s*exec\s+(?:"([^"]+)"|'([^']+)'|([^\s"';&|]+))`)
)

// AgyWrapperTarget is agyWrapperTarget: the native CLI a `#!` script named
// agy execs (Homebrew's antigravity-cli cask), or "" — the IDE's VS Code
// launcher never execs a native agy.
func AgyWrapperTarget(file string) string {
	head := readHead(file, 64*1024)
	if !bytes.HasPrefix(head, []byte("#!")) || agyIDEMarkerRE.Match(head) {
		return ""
	}
	for _, m := range agyExecRE.FindAllSubmatch(head, -1) {
		t := string(m[1]) + string(m[2]) + string(m[3])
		if filepath.IsAbs(t) && isNativeExecutable(t) {
			return t
		}
	}
	return ""
}

// isAgyOnlyDir: a PATH dir holding nothing but agy / Antigravity launchers.
func isAgyOnlyDir(dir string) bool {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return false
	}
	for _, e := range entries {
		n := strings.ToLower(e.Name())
		if !strings.HasPrefix(n, ".") && !strings.HasPrefix(n, "agy") && !strings.HasPrefix(n, "antigravity") {
			return false
		}
	}
	return true
}

// ResolveAgyCliPath is resolveAgyCliPath: the Antigravity CLI to run
// `agy acp` with — AGY_BIN, the official install, or the first CLI agy on
// PATH, never the IDE's shim; "" when none is installed.
func (h Host) ResolveAgyCliPath(pathValue string, env map[string]string) string {
	if b := env["AGY_BIN"]; b != "" && fileExists(b) {
		return b
	}
	if official := h.DefaultAgyBinaryPath(); fileExists(official) {
		return official
	}
	names := []string{"agy"}
	if h.win() {
		names = []string{"agy.exe", "agy"}
	}
	for _, dir := range strings.Split(pathValue, h.delim()) {
		if dir == "" {
			continue
		}
		for _, n := range names {
			if f := filepath.Join(dir, n); fileExists(f) && (!isShebangScript(f) || AgyWrapperTarget(f) != "") {
				return f
			}
		}
	}
	return ""
}

// AgyLaunchOverrides is agyLaunchOverrides: env so agy-acp finds the CLI
// agy, never the Antigravity IDE's bash shim of the same name. A CLI agy on
// PATH (native, or a wrapper that execs it) is always pinned via AGY_BIN by
// its full path: agy-acp spawns AGY_BIN ?? "agy" through node-pty, whose
// Windows ConPTY looks a bare "agy" up without trying ".exe" and fails the
// turn with "Internal error: File not found: " (X: @involvements). A shim
// dir is dropped only when it holds nothing else — dropping
// /opt/homebrew/bin took node and npx with it.
func (h Host) AgyLaunchOverrides(pathValue string, env map[string]string) map[string]string {
	out := map[string]string{}
	if b := env["AGY_BIN"]; b != "" && fileExists(b) {
		return out
	}
	if official := h.DefaultAgyBinaryPath(); fileExists(official) {
		out["AGY_BIN"] = official
		return out
	}
	names := []string{"agy"}
	if h.win() {
		names = []string{"agy.exe", "agy"}
	}
	parts := strings.Split(pathValue, h.delim())
	shims := map[string]bool{}
	for _, dir := range parts {
		if dir == "" {
			continue
		}
		found := ""
		for _, n := range names {
			if f := filepath.Join(dir, n); fileExists(f) {
				found = f
				break
			}
		}
		if found == "" {
			continue
		}
		if !isShebangScript(found) || AgyWrapperTarget(found) != "" {
			out["AGY_BIN"] = found
			return out
		}
		shims[dir] = true
	}
	var kept []string
	for _, dir := range parts {
		if !shims[dir] || !isAgyOnlyDir(dir) {
			kept = append(kept, dir)
		}
	}
	if len(kept) != len(parts) {
		out[h.pathEnvKey()] = strings.Join(kept, h.delim())
	}
	return out
}

// AcpNpmCacheDir is ACP_NPM_CACHE_DIR: npx's isolated cache.
func (h Host) AcpNpmCacheDir() string { return filepath.Join(h.Home, ".alma", "npm-cache") }

func (h Host) acpExtraPathDirs() []string {
	home := h.Home
	return []string{
		filepath.Join(home, ".local", "bin"), filepath.Join(home, "bin"), filepath.Join(home, ".claude", "local"),
		"/usr/local/bin", "/opt/homebrew/bin", "/opt/homebrew/sbin",
		filepath.Join(home, ".bun", "bin"), filepath.Join(home, ".cargo", "bin"), filepath.Join(home, ".npm-global", "bin"),
		filepath.Join(home, ".opencode", "bin"), // its installer's; the PATH line goes to one shell's file only
	}
}

// codexAppDirs is where OpenAI's Mac app keeps the Codex it comes with, for
// a Mac whose only Codex that is (GitHub: alma-releases#1189). It goes last:
// one the person installed comes first.
func (h Host) codexAppDirs() []string {
	if h.GOOS != "darwin" {
		return nil
	}
	for _, apps := range []string{filepath.Join(h.Home, "Applications"), "/Applications"} {
		for _, app := range []string{"ChatGPT.app", "Codex.app"} {
			for _, sub := range []string{"codex-cli/bin", ""} {
				if d := filepath.Join(apps, app, "Contents", "Resources", sub); fileExists(filepath.Join(d, "codex")) {
					return []string{d}
				}
			}
		}
	}
	return nil
}

// nodeDirs is where Node's Windows installer and npm put their programs, for
// a PATH that lost them: a room's background task found no npx on a computer
// that runs it by hand (GitHub: #1847). They go last, so the Node a version
// manager chose comes first.
func (h Host) nodeDirs() []string {
	if !h.win() {
		return nil
	}
	var out []string
	for _, d := range [][]string{{"ProgramFiles", "nodejs"}, {"LOCALAPPDATA", "Programs", "nodejs"}, {"APPDATA", "npm"}} {
		if base := h.getenv(d[0]); base != "" {
			if dir := filepath.Join(append([]string{base}, d[1:]...)...); fileExists(dir) {
				out = append(out, dir)
			}
		}
	}
	return out
}

// widened is cur, a PATH, with the folders added to Windows' PATH since Alma
// started behind it.
func (h Host) widened(cur string) string {
	if !h.win() || h.FreshPath == nil {
		return cur
	}
	return winpath.Widen(cur, h.FreshPath())
}

// pathEnvKey is the case-correct PATH key (Windows uses Path).
func (h Host) pathEnvKey() string {
	if !h.win() {
		return "PATH"
	}
	if h.Environ != nil {
		for _, kv := range h.Environ() {
			if k, _, _ := strings.Cut(kv, "="); strings.EqualFold(k, "path") {
				return k
			}
		}
	}
	return "Path"
}

// IsNpxCommand is isNpxCommand.
func IsNpxCommand(command string) bool {
	base := strings.ToLower(lastPathSegment(strings.ReplaceAll(strings.TrimSpace(command), `\`, "/")))
	return base == "npx" || base == "npx.cmd"
}

func (h Host) isCommandOnPath(bin string) bool {
	probeMu.Lock()
	v, ok := commandOnPathMap[bin]
	probeMu.Unlock()
	if ok {
		return v
	}
	v = len(h.commandCandidatesOnPath(bin)) > 0
	probeMu.Lock()
	commandOnPathMap[bin] = v
	probeMu.Unlock()
	return v
}

// SpawnableCommand is a {command, args} pair spawnable without a shell.
type SpawnableCommand struct {
	Command string   `json:"command"`
	Args    []string `json:"args"`
}

// ResolvedAcpLaunch adds how it was resolved ("local" | "npx").
type ResolvedAcpLaunch struct {
	SpawnableCommand
	Launcher string `json:"launcher"`
	Source   string `json:"source"`
}

var msysRE = lazyre.New(`^/([a-zA-Z])/(.*)$`)

// Msys2PathToWindows is msys2PathToWindows (Windows only).
func (h Host) Msys2PathToWindows(p string) string {
	if !h.win() || p == "" {
		return p
	}
	m := msysRE.FindStringSubmatch(p)
	if m == nil {
		return p
	}
	return winNormalize(strings.ToUpper(m[1]) + `:\` + strings.ReplaceAll(m[2], "/", `\`))
}

// winNormalize is path.win32.normalize for a drive-absolute path.
func winNormalize(p string) string {
	drive, rest := p[:2], p[3:]
	var out []string
	for _, s := range strings.FieldsFunc(rest, func(r rune) bool { return r == '\\' || r == '/' }) {
		switch s {
		case ".":
		case "..":
			if len(out) > 0 {
				out = out[:len(out)-1]
			}
		default:
			out = append(out, s)
		}
	}
	tail := ""
	if strings.HasSuffix(rest, `\`) && len(out) > 0 {
		tail = `\`
	}
	return drive + `\` + strings.Join(out, `\`) + tail
}

// cmdExe is cmdWrapper: cmd.exe /d /s /c call <wrapper> …. A wrapper under
// C:\Program Files gets quoted, and with /s cmd strips the first and last
// quote of a line that starts with one, so `"C:\Program Files\nodejs\npx.cmd"
// -y …` ran `C:\Program` (Discord: wankeycheng). Led by call, the line no
// longer starts with a quote.
func cmdExe(wrapper string, args []string) SpawnableCommand {
	return SpawnableCommand{"cmd.exe", append([]string{"/d", "/s", "/c", "call", wrapper}, args...)}
}

// ResolveSpawnable is resolveSpawnableCommand: a no-op off Windows; on
// Windows a .cmd/.bat goes through cmd.exe /c and a bare name prefers a .exe.
func (h Host) ResolveSpawnable(command string, args []string) SpawnableCommand {
	if args == nil {
		args = []string{}
	}
	if !h.win() || command == "" {
		return SpawnableCommand{command, args}
	}
	n := h.Msys2PathToWindows(command)
	lower := strings.ToLower(n)
	if strings.HasSuffix(lower, ".exe") {
		return SpawnableCommand{n, args}
	}
	if strings.HasSuffix(lower, ".cmd") || strings.HasSuffix(lower, ".bat") {
		return cmdExe(n, args)
	}
	if h.isAbsPath(n) {
		if fileExists(n + ".exe") {
			return SpawnableCommand{n + ".exe", args}
		}
		if fileExists(n + ".cmd") {
			return cmdExe(n+".cmd", args)
		}
		return SpawnableCommand{n, args}
	}
	var cands []string
	for _, c := range h.commandCandidatesOnPath(command) {
		cands = append(cands, h.Msys2PathToWindows(c))
	}
	for _, c := range cands {
		if strings.HasSuffix(strings.ToLower(c), ".exe") {
			return SpawnableCommand{c, args}
		}
	}
	for _, c := range cands {
		if l := strings.ToLower(c); strings.HasSuffix(l, ".cmd") || strings.HasSuffix(l, ".bat") {
			return cmdExe(c, args)
		}
	}
	if len(cands) > 0 {
		return SpawnableCommand{cands[0], args}
	}
	return SpawnableCommand{n, args}
}

// ResolveAcpLaunch is resolveAcpLaunch: absolute path → as-is; installed on
// PATH (the agent's real binName) → that binary; a known agent → npx -y
// <package>; otherwise passthrough for a clear ENOENT.
func (h Host) ResolveAcpLaunch(command string, args []string) ResolvedAcpLaunch {
	if command == "agy" {
		// The Antigravity CLI's own ACP server, `agy acp` — resolved like the
		// adapter resolves agy, so the IDE's `agy` shim is never launched.
		final := args
		if len(final) == 0 {
			final = []string{"acp"}
		}
		_, pathValue := h.AugmentedAcpPath()
		if bin := h.ResolveAgyCliPath(pathValue, map[string]string{"AGY_BIN": h.getenv("AGY_BIN")}); bin != "" {
			return ResolvedAcpLaunch{h.ResolveSpawnable(bin, final), "local", "agy-cli"}
		}
		return ResolvedAcpLaunch{h.ResolveSpawnable(command, final), "local", "unresolved"}
	}
	agent, known := BuiltinAcpAgents[command]
	final := args
	if len(final) == 0 {
		final = []string{}
		if known {
			final = append(final, agent.DefaultArgs...)
		}
	}
	if h.isAbsPath(command) {
		return ResolvedAcpLaunch{h.ResolveSpawnable(command, final), "local", "absolute-path"}
	}
	bin := command
	if known {
		bin = agent.BinName
	}
	if h.isCommandOnPath(bin) {
		resolved := h.ResolveAcpCommand(bin)
		// A global codex-acp that is still Zed's deprecated 0.16.0 has no Fast
		// mode and never updates: run the maintained adapter instead
		// (Discord: Sloan — /fast said the model had none).
		if !(command == "codex-acp" && IsLegacyCodexAcp(resolved)) {
			return ResolvedAcpLaunch{h.ResolveSpawnable(resolved, final), "local", "path"}
		}
	}
	if known {
		spec := agent.PackageName
		if agent.NpxVersion != "" {
			spec += "@" + agent.NpxVersion
		}
		return ResolvedAcpLaunch{h.ResolveSpawnable(h.npxExecutable(), append([]string{"-y", spec}, final...)), "npx", "npx:" + agent.PackageName}
	}
	return ResolvedAcpLaunch{h.ResolveSpawnable(command, final), "local", "unresolved"}
}

// npxExecutable is npxExecutable: npx by absolute path off Windows, found on
// the PATH the agent runs under, so a PATH override can't make it ENOENT.
func (h Host) npxExecutable() string {
	if h.win() {
		return "npx"
	}
	_, p := h.AugmentedAcpPath()
	if c := h.commandCandidatesIn("npx", p); len(c) > 0 {
		return c[0]
	}
	return "npx"
}

// AugmentedAcpPath is augmentedAcpPath: the inherited PATH with the extra
// login-shell dirs that exist prepended, and on Windows the folders added to
// PATH since Alma started behind it.
func (h Host) AugmentedAcpPath() (key, value string) {
	key = h.pathEnvKey()
	cur := h.widened(h.getenv(key))
	parts := strings.Split(cur, h.delim())
	var add []string
	for _, d := range h.acpExtraPathDirs() {
		present := false
		for _, p := range parts {
			present = present || p == d
		}
		if !present && fileExists(d) {
			add = append(add, d)
		}
	}
	if len(add) > 0 {
		cur = strings.Join(add, h.delim()) + h.delim() + cur
	}
	for _, d := range append(h.codexAppDirs(), h.nodeDirs()...) {
		if !slices.ContainsFunc(parts, func(p string) bool { return h.sameDir(p, d) }) {
			cur = strings.TrimSuffix(cur, h.delim()) + h.delim() + d
		}
	}
	return key, cur
}

// BuildAcpEnv is buildAcpEnv: overrides merged over the process env for an
// agent spawn. apiEnv's nil values are skipped (TS undefined).
func (h Host) BuildAcpEnv(resolvedCommand string, apiEnv map[string]*string, resolvedArgs []string) map[string]string {
	out := map[string]string{}
	key, value := h.AugmentedAcpPath()
	out[key] = value
	if IsAgyAcpLaunch(resolvedCommand, resolvedArgs) {
		env := map[string]string{"AGY_BIN": h.getenv("AGY_BIN")}
		for k, v := range h.AgyLaunchOverrides(out[key], env) {
			out[k] = v
		}
	}
	if IsNpxCommand(resolvedCommand) {
		out["npm_config_cache"] = h.AcpNpmCacheDir()
		out["NPM_CONFIG_CACHE"] = h.AcpNpmCacheDir()
	}
	for _, g := range []string{"CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"} {
		if h.getenv(g) != "" {
			out[g] = ""
		}
	}
	str := func(k string) string {
		if v := apiEnv[k]; v != nil {
			return *v
		}
		return ""
	}
	if str("ANTHROPIC_AUTH_TOKEN") != "" && str("ANTHROPIC_API_KEY") == "" && h.getenv("ANTHROPIC_API_KEY") != "" {
		out["ANTHROPIC_API_KEY"] = ""
	}
	for k, v := range apiEnv {
		if v != nil {
			out[k] = *v
		}
	}
	return out
}

// sameDir reports whether two PATH entries are one folder; Windows minds
// neither case nor a backslash at the end.
func (h Host) sameDir(a, b string) bool {
	if !h.win() {
		return a == b
	}
	return strings.EqualFold(strings.TrimRight(a, `\`), strings.TrimRight(b, `\`))
}

// found is cfg with its program looked up again when it is only a name on
// Windows. Node describes the turns Go leaves to it, and it looks on the PATH
// Alma started with: a program added since comes back as its bare name, which
// Windows does not start when it is a .cmd as npx is (GitHub: #1847). A
// program for another computer is left as it is.
func (h Host) found(cfg SessionConfig) SessionConfig {
	if !h.win() || cfg.SpawnCwd != "" || cfg.StdinFirst != "" || cfg.Command == "" ||
		strings.ContainsAny(cfg.Command, `/\`) || filepath.Ext(cfg.Command) != "" {
		return cfg
	}
	sp := h.ResolveAcpSpawn(cfg.Command, cfg.Args)
	cfg.Command, cfg.Args = sp.Command, sp.Args
	return cfg
}

// ResolveAcpSpawn is resolveAcpSpawn.
func (h Host) ResolveAcpSpawn(command string, args []string) SpawnableCommand {
	return h.ResolveAcpLaunch(command, args).SpawnableCommand
}

// AcpInstallHint is getAcpInstallHint.
func AcpInstallHint(command string) string {
	if command == "agy" {
		return "Install the Antigravity CLI (https://antigravity.google/cli), then run `agy` once to sign in"
	}
	if a, ok := BuiltinAcpAgents[command]; ok {
		return a.InstallHint
	}
	return `Install the "` + command + `" CLI and ensure it is on your PATH`
}

// AcpInitTimeoutMs is acpInitTimeoutMs: generous for an npx cold start.
func AcpInitTimeoutMs(launcher string) int {
	if launcher == "npx" {
		return 90_000
	}
	return 15_000
}

// PurgeAcpNpxCache is purgeAcpNpxCache (best effort).
func (h Host) PurgeAcpNpxCache() { _ = os.RemoveAll(filepath.Join(h.AcpNpmCacheDir(), "_npx")) }
