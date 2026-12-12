# Verifying and reporting: details for AGENTS.md

## Verify, then report

- Verify against the source, not a proxy. Read the content, not `git diff
  --stat`; a grep count is not a consumer count.
- A claim about larp's code (a function, a feature, a crate, a line) is
  checked against current `main` before it goes into a PR, a doc or a review,
  and an example names things that exist.
- Before relying on a check, ask whether it could have failed had the claim
  been false. An empty set, a warm cache or a timeout that returns nothing
  pass vacuously.
- A listing (an API page, a `gh` call, `head`, a match limit) is complete
  only if you know its limit and that it wasn't reached: paginate, or compare
  with a total count.
- Another tool's or reviewer's finding is a claim: check its premise against
  the code, and against what was already decided, before acting on it. Say
  why for each finding you decline.
- Don't hand a reader a question you could answer yourself.
- Report what the reader needs first: what surprised you or reversed, then
  what you could not verify and why, then "the rest verified" in one clause.

Accepted: `gh api --paginate repos/<owner>/<repo>/pulls/<n>/files` for the
footprint of a PR with many files.

Rejected: `gh pr view --json files`, which returns at most 100 files.

Accepted: "Unverified: the Wine run (no Linux host here). Everything else
checked on the PR head."

Rejected: "Done, should work."
