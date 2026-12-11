# Group related open PRs

Finds open PRs that should be reviewed together (`AGENTS.md` section 4: review
related PRs together, merge them one at a time). Needs Python 3.9 or newer and
an authenticated `gh`.

    python pr_groups.py                 # every review group, as Markdown
    python pr_groups.py --pr 2073       # the PRs related to one PR
    python pr_groups.py --json          # groups as lists of PR numbers
    python -m unittest

Two open PRs on the same base branch are related when they:

- share a commit (one is stacked on the other);
- name the same issue or PR after a keyword such as `Fixes`, `Closes`,
  `Supersedes`, `Replaces`, `Duplicate of`, `Follow-up to` or `Depends on`,
  also when the number is written as code or as a link (`` `#12` ``,
  `[#12](...)`). A bare `#376` does not count, because the PR template
  mentions it. An issue named by more than 8 open PRs is an umbrella and is
  ignored;
- change the same source file. Docs, locales, `Cargo.toml`, `Cargo.lock` and
  `.gitignore` do not count. Neither do hub files changed by more than 8 open
  PRs, such as `crates/larp-gpu/src/host.rs`, nor any file of a PR that changes
  more than 40 files, such as branch syncs.

`--pr` lists every related PR. A review group needs a shared commit, a shared
issue or at least two shared files (`--min-files`), so that groups don't chain
through one common file into one large blob.

The `Related PR Grouper` workflow runs `--pr <number> --post` after CI finishes
on a pull request. It keeps one comment on the PR up to date, marked
`<!-- larp-related-prs -->`. It runs from the default branch with a read-only
checkout of this folder, so it never runs code from the PR. Each run fetches
every open PR, about 15 GraphQL points, against the workflow token's 1,000 an
hour. Below 100 points left, `--post` skips the update and the next CI run on
that PR catches up. The report ends with the hub files and the PRs that touch
them, because those overlaps never form a group.

`--from-json` and `--save-json` read and write the fetched PRs, so the
thresholds can be tuned without calling GitHub again.

## Find matching PR patch IDs

Compare a related set of open PRs without changing branches or repository state:

    python patch_duplicates.py --pr 2507 2505 2469
    python patch_duplicates.py --pr 2507 2505 2469 --json

The tool runs `gh pr diff` and groups matching `git patch-id --verbatim` values while preserving whitespace. Matches are candidates only: patch IDs preserve whitespace but do not compare all context, so inspect the complete diffs before deciding.
It is deliberately read-only and requires at least two explicit PR numbers; it
never closes PRs or assumes that different patch IDs mean changes are unrelated.
Patch IDs are a triage hint, not a substitute for comparing the actual diffs and reviewing source.
