# Git: details for AGENTS.md

## Keeping a PR current

- Bring a PR up to date by merging `main` into its branch, never by
  force-pushing a rebase: reviewers' context and line comments survive, and
  the squash merge flattens the history anyway.
- Run checks against the commit the PR is based on, not `main` by name, which
  moves while you work.
- A PR that needs another unmerged PR says "builds on #N" in its description;
  it merges after that one, and until then its diff shows the base's commits.
- A push that dismisses a review: re-request that reviewer.

## Conflicts: resolve with the base in view

Merge, rebase and cherry-pick conflicts are resolved with the common ancestor
shown in the markers: run them as `git -c merge.conflictStyle=zdiff3 merge ...`
(or `rebase`, `cherry-pick`). The block then reads `<<<<<<<` ours,
`|||||||` the base, `=======`, theirs, `>>>>>>>`. In a rebase, "ours" is the
branch you are rebasing onto.

For each hunk, work out what each side changed relative to the base, and
apply both changes. A side that compiles is not thereby right.

Accepted: `main` renamed a function and the branch added an argument to a call
of it; the result calls the new name with the new argument.

Rejected: taking one side's hunk whole because it compiles: the branch's hunk
silently undoes the rename, `main`'s drops the argument.

A merge with no conflicts is not proof of a right result. When two lines of
work diverged for long, read both sides of every file changed on both, the
auto-merged ones too, and run the tests that cover them.

## Destructive git runs alone

Anything that deletes work (`git reset --hard`, `git clean`, `git branch -D`,
`git worktree remove --force`, a force-push) runs as its own command, after
the previous step's result has been read, never chained after other steps.

Order: commit, check that the commit landed (`git log -1`); merge or rebase,
check the tip; only then remove. Before a forced removal, save
`git diff HEAD > <file>` somewhere outside the tree, and list untracked files
(`git status --short`) or keep them with `git stash push -u`: staged and
untracked files are what a forced removal destroys.

Accepted: `git merge feature`, then `git log -1 --oneline`, then `git branch
-d feature`, as separate commands with each result read.

Rejected: `git merge feature && git branch -D feature && git worktree remove
--force ../wt` in one line: if the merge stopped half-way, or the tip isn't
what you expected, the branch and its worktree are already gone.

Uncommitted changes you didn't write (another person's, or a tool's) are
stashed (`git stash push -m <why>`), never discarded with `git checkout -- .`
or `git reset --hard`.

## Commit with explicit paths

A bare `git commit` commits the whole index, including files that an editor,
a script or another agent staged since you last looked. Name what the commit
is for, and check what is staged.

Accepted: `git diff --cached --stat`, then
`git commit -m "..." -- crates/larp-core/src/switch.rs`.

Rejected: `git commit -m "..."` in a tree where something else may have staged
files: its changes land under your message.

A rename names both paths, or the staged deletion is left behind and both
files stay in the commit.

One concern per commit. A commit message says what changed and why (see
`docs/agents/coding.md`, "Comments and commit messages").
