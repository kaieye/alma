# 916: Starting a second card on a board deleted the first card's uncommitted work

2027-01-02 · GitHub: #1821 · server (Go), released in desktop 0.4.3290

## What happened

Autopilot ran two cards of one board. When the second one started, the first
card's worktree disappeared with everything its agent had not committed yet,
while that agent was still working in it.

## Cause

1. Every card of a board got the same folder, `<filesDir>/<boardID>/worktrees`.
   Only the branch had the card's name.
2. `CreateTrackWorktree` began by making room: if the folder was there, it ran
   `git worktree remove --force` and then `os.RemoveAll`. `--force` is the
   switch that tells git to ignore uncommitted changes.
3. It also used `git worktree add -B`, which points an existing branch of that
   name at the new start and lets go of the commits it had.

Each step looked like a harmless "start clean". Nothing asked whose folder it
was.

## Fix

- Each run has its own folder and branch:
  `<filesDir>/<boardID>/tracks/<cardID>-<trackID>`, `alma/<cardID>-<trackID>`.
- `CreateTrackWorktree` never takes anything away. A folder or a branch of
  that name moves the new one on to the next free number, and the caller gets
  the folder and the branch that were really used.
- It uses `-b`, so git itself refuses to move an existing branch.

## Rules from this

- Code that makes a worktree never removes one. Removing is its own step, on a
  path that is known to belong to the work being put away.
- `--force`, `-B` and `RemoveAll` on a path that an agent or a person writes to
  need a reason in a comment.
- A folder that several runs could share carries the run's id in its name.

## Checks

`TestCreateTrackWorktreeKeepsWhatIsThere` in
`server-go/internal/autopilot/gitops_test.go`, and the two-cards test in
`server-go/internal/board/autopilot_test.go`.
