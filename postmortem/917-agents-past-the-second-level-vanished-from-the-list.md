# 917: An agent opened by an agent's agent was not in the Agents list

2027-01-02 · desktop, iOS, Android, server (Go)

## What happened

A chat that started another chat, which started another, showed two levels in
the desktop's Agents list. Everything deeper had no row at all: with the chain
c → w → h → g → k, the list had c, w and h. Nothing said that g and k existed,
also when one of them waited for an approval. The phones showed every row, but
flat, one step under the top chat, so who had started which could not be read.

Nobody reported it. We found it when a user asked whether Alma can show a deep
tree.

## Cause

- Desktop: the rows were built by two nested loops, the chat's kids and then
  the kids of each. A kid whose parent was itself a grandkid was in the map of
  parents and was never reached. The loops had no "and the rest" branch, so
  the rows were dropped without a sound.
- Phones: `swarmUnder` walked each chain up to the top tab and kept only that.
  The steps between were thrown away before the list was made.
- Android also stopped after 8 steps and took whatever tab it stood at for the
  top one.
- Phones, Needs You: one agent that asks moves its whole chat to Needs You,
  and that section drew a single flat row for it. By status the chat has no
  other place in the list, so an approval anywhere in the tree hid all of it.
- A chat opened with `alma herdr new` had no parent at all, though the server
  was told which pane had asked (`caller_pane`, used for the group only).

## Fix

- One tree, the same rules on three clients (`hds_unit_tree.go`,
  `KidTree.swift`, `KidTree.kt`): every kid is placed exactly once. A parent
  that is missing, or a ring of parents, puts the kid directly under the chat.
- Every level folds by its own button. A folded level keeps the rows that ask
  something, and the open chat, in sight, with the rows they are under.
- Needs You on the phones draws the tree too, by status. In a list by
  workspace or category, and for a pinned chat, it stays one row, since the
  tree stands there. The chat's row opens the agent that asked only when that
  agent has no row of its own.
- The indent stops after 4 steps on the desktop and 3 on the phones. Deeper
  rows stand at the last step, each after the one it is under.
- `alma herdr new` from inside a herdr chat writes the label `alma.opener` on
  the new terminal. `--no-parent` leaves it out.

## Nearly shipped with it: silent chats

"Listed under" already meant more than the list. The inbox leaves out the
reply of any pane with a parent, since a coordinator reads its worker's. A
chat opened with `alma herdr new` has nobody who reads it (only Alma's own
agent follows such a chat), so nesting it the easy way, with the swarm's
`alma.lead` label, would have ended the "finished" rows of exactly these
chats. They have their own label and the snapshot marks them `opened_by_chat`;
the inbox keeps treating them as chats of their own.

Herdr Core's own `parent` was not used, for the reason in 814: it also decides
which session a chat shows.

## Limits

- Chats of the old herdr have no labels, so one opened from there, or in
  there, is listed on its own.
- A new chat on another computer (`--computer`) is listed on its own: a label
  names a terminal beside it.

## Rules from this

- A list made from a tree counts what it placed. Two nested loops are two
  levels, not a tree.
- Test a chain of five, a missing parent and a ring, not only a parent with
  kids.
- Draw a new kind of row in every section the chat can be in. The fixture for
  the phones first had no agent that asked, and looked right.
- Before a second feature sets a relation that exists, look up everything that
  reads it. Here one reader of three took "has a parent" for "somebody waits
  for it".

## Checks

`hds_unit_tree_test.go`, `KidTreeTests.swift`, `KidTreeTest.kt`,
`FoldBeforeStatusUITests.testAgentsUnderAgents`,
`TestChatsNestUnderTheOneThatOpenedThem`, `TestNewChatIsListedUnderItsCaller`,
`TestCoreShellUnderOpenerPane`, `TestInboxHerdrUnderAnother`.
