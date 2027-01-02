package autopilot

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func initTestRepo(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	ctx := context.Background()
	if _, err := gitRun(ctx, dir, "init", "-b", "main"); err != nil {
		t.Fatal(err)
	}
	if _, err := gitRun(ctx, dir, "config", "user.name", "Test"); err != nil {
		t.Fatal(err)
	}
	if _, err := gitRun(ctx, dir, "config", "user.email", "test@example.com"); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(filepath.Join(dir, "app.txt"), []byte("v1\n"), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "check_test.go"), []byte("package main\n"), 0o644)
	if _, err := gitRun(ctx, dir, "add", "-A"); err != nil {
		t.Fatal(err)
	}
	if _, err := gitRun(ctx, dir, "commit", "-m", "init"); err != nil {
		t.Fatal(err)
	}
	return dir
}

func TestGitScopeArchiveResetAndDiff(t *testing.T) {
	ctx := context.Background()
	dir := initTestRepo(t)
	base, err := HeadCommit(ctx, dir)
	if err != nil {
		t.Fatal(err)
	}

	// Touch frozen test file -> scope guard catches it.
	_ = os.WriteFile(filepath.Join(dir, "check_test.go"), []byte("package main // hacked\n"), 0o644)
	_, viols, err := CheckScope(ctx, dir, base, nil, DefaultFrozenPaths())
	if err != nil || len(viols) != 1 {
		t.Fatalf("expected 1 violation, got %v (err=%v)", viols, err)
	}
	_ = ResetToKept(ctx, dir, base, nil)

	// Touch mutable app.txt -> snapshot commit -> archive ref -> reset -> diff still readable!
	_ = os.WriteFile(filepath.Join(dir, "app.txt"), []byte("v2 experiment\n"), 0o644)
	oid, ds, changed, err := SnapshotCommit(ctx, dir, base, "attempt 1")
	if err != nil || !changed || ds.Files != 1 {
		t.Fatalf("snapshot: oid=%s ds=%+v changed=%v err=%v", oid, ds, changed, err)
	}
	ref, err := ArchiveRef(ctx, dir, "c_test1", 1, oid)
	if err != nil || ref == "" {
		t.Fatalf("archive ref: ref=%s err=%v", ref, err)
	}
	if err := ResetToKept(ctx, dir, base, nil); err != nil {
		t.Fatal(err)
	}
	afterReset, _ := os.ReadFile(filepath.Join(dir, "app.txt"))
	if string(afterReset) != "v1\n" {
		t.Fatalf("reset failed: %q", string(afterReset))
	}
	// Undone attempt is STILL diffable via its archived ref!
	diff, err := AttemptDiff(ctx, dir, base, ref, 16384)
	if err != nil || !strings.Contains(diff, "+v2 experiment") {
		t.Fatalf("expected undone diff to remain readable: err=%v diff=%s", err, diff)
	}
	// Prune removes the archived ref.
	if err := PruneAttemptRefs(ctx, dir, "c_test1"); err != nil {
		t.Fatal(err)
	}
}

func TestWorktreeBootstrapSymlinks(t *testing.T) {
	repo := initTestRepo(t)
	wt := t.TempDir()
	_ = os.MkdirAll(filepath.Join(repo, ".venv"), 0o755)
	_ = os.WriteFile(filepath.Join(repo, ".env.local"), []byte("FOO=bar\n"), 0o644)
	_ = os.MkdirAll(filepath.Join(repo, ".alma"), 0o755)
	_ = os.WriteFile(filepath.Join(repo, ".alma", "worktree.json"), []byte(`{"symlinks":[".venv","../escape"],"copies":[".env.local"]}`), 0o644)

	cfg, err := LoadWorktreeConfig(repo)
	if err != nil || cfg == nil {
		t.Fatalf("load cfg: %+v err=%v", cfg, err)
	}
	if len(cfg.Symlinks) != 1 || cfg.Symlinks[0] != ".venv" {
		t.Fatalf("traversal symlink not filtered: %+v", cfg.Symlinks)
	}
	if err := ApplyWorktreeBootstrap(repo, wt, cfg); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(filepath.Join(wt, ".venv")); err != nil {
		t.Fatalf("expected symlink .venv in wt: %v", err)
	}
	if raw, err := os.ReadFile(filepath.Join(wt, ".env.local")); err != nil || string(raw) != "FOO=bar\n" {
		t.Fatalf("expected copied .env.local: %q err=%v", string(raw), err)
	}
}

// What is in a track's folder is somebody's work: a folder or a branch of
// that name only moves the new one on (GitHub: #1821).
func TestCreateTrackWorktreeKeepsWhatIsThere(t *testing.T) {
	ctx, repo := context.Background(), initTestRepo(t)
	dir := filepath.Join(t.TempDir(), "tracks", "card-t1")
	first, branch, err := CreateTrackWorktree(ctx, repo, dir, "alma/card-t1", "")
	if err != nil || first != dir || branch != "alma/card-t1" {
		t.Fatalf("first: %s %s %v", first, branch, err)
	}
	draft := filepath.Join(first, "draft.txt")
	if err := os.WriteFile(draft, []byte("not committed"), 0o644); err != nil {
		t.Fatal(err)
	}
	second, branch2, err := CreateTrackWorktree(ctx, repo, dir, "alma/card-t1", "")
	if err != nil || second != dir+"-2" || branch2 != "alma/card-t1-2" {
		t.Fatalf("second: %s %s %v", second, branch2, err)
	}
	if b, err := os.ReadFile(draft); err != nil || string(b) != "not committed" {
		t.Fatalf("the first run's draft: %q %v", b, err)
	}
	// The folder is gone, its branch is kept for review.
	if err := RemoveTrackWorktree(ctx, repo, second); err != nil {
		t.Fatal(err)
	}
	third, branch3, err := CreateTrackWorktree(ctx, repo, dir, "alma/card-t1", "")
	if err != nil || third != dir+"-3" || branch3 != "alma/card-t1-3" {
		t.Fatalf("third: %s %s %v", third, branch3, err)
	}
	// Another repository's card at the same path leaves it alone too.
	if d, _, err := CreateTrackWorktree(ctx, initTestRepo(t), dir, "alma/card-t1", ""); err != nil || d == first {
		t.Fatalf("other repository: %s %v", d, err)
	}
	if _, err := os.Stat(draft); err != nil {
		t.Fatal(err)
	}
}
