#!/usr/bin/env python3
import argparse
import json
import re
import subprocess
import sys
from collections import Counter, defaultdict

REPO = "larpcity/larp"
MARKER = "<!-- larp-related-prs -->"
HUB_LIMIT = 8
BIG_PR_FILES = 40
MIN_GRAPHQL_POINTS = 100
REF_LIMIT = 8
MAX_ROWS = 15
# The keys --save-json writes (see normalize) and --from-json therefore expects.
FETCHED_PR_KEYS = {"number", "title", "body", "author", "draft", "base", "additions", "deletions", "labels", "files", "commits"}

QUERY = """
query($owner: String!, $name: String!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: OPEN, first: 40, after: $cursor) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number title body isDraft additions deletions baseRefName
        author { login }
        labels(first: 30) { nodes { name } }
        files(first: 100) { nodes { path } }
        commits(first: 100) { nodes { commit { oid } } }
      }
    }
  }
}
"""

REF_WORDS = (
    r"fix(?:e[sd])?|close[sd]?|resolve[sd]?|supersede[sd]?|replace[sd]?|"
    r"duplicate of|follow[- ]up (?:to|of)|stacked on|depends on|based on"
)
SUPERSEDES_WORDS = r"supersede[sd]?|replace[sd]?"
# An unterminated comment runs to the end of the body, as it does when GitHub renders it.
HTML_COMMENT_RE = re.compile(r"<!--.*?(?:-->|\Z)", re.DOTALL)


def number_re(words, repo=REPO):
    """`<word> #N`, and the forms GitHub links the same way: `owner/repo#N` and the PR's or issue's URL. The
    number may be written as code (`` `#N` ``) or as a Markdown link (`[#N](...)`), as in "Depends on: `#1663`"."""
    target = rf"(?:#|(?:https?://github\.com/)?{re.escape(repo)}(?:#|/(?:pull|issues)/))"
    return re.compile(rf"\b(?:{words})\s*:?\s*(?:PR\s*)?[`\[]?{target}(\d+)\b", re.IGNORECASE)


REF_RE = number_re(REF_WORDS)
SUPERSEDES_RE = number_re(SUPERSEDES_WORDS)


def gh(*args, stdin=None):
    # gh speaks UTF-8; the default would be the locale's code page (cp1252 on Windows).
    out = subprocess.run(["gh", *args], input=stdin, capture_output=True, encoding="utf-8")
    if out.returncode != 0:
        sys.exit(f"gh {' '.join(args[:2])} failed: {out.stderr.strip()}")
    return out.stdout


def graphql_remaining():
    return json.loads(gh("api", "rate_limit"))["resources"]["graphql"]["remaining"]


def fetch_open_prs(repo):
    owner, name = repo.split("/")
    prs, cursor = [], None
    while True:
        args = ["api", "graphql", "-f", f"query={QUERY}", "-F", f"owner={owner}", "-F", f"name={name}"]
        if cursor:
            args += ["-F", f"cursor={cursor}"]
        page = json.loads(gh(*args))["data"]["repository"]["pullRequests"]
        prs.extend(normalize(node) for node in page["nodes"])
        if not page["pageInfo"]["hasNextPage"]:
            return prs
        next_cursor = page["pageInfo"]["endCursor"]
        if not next_cursor or next_cursor == cursor:
            # Refetching the same page would loop forever, growing prs without bound.
            sys.exit(f"gh api graphql pagination for {repo} did not advance (endCursor={next_cursor!r})")
        cursor = next_cursor


def _connection_nodes(connection):
    # The labels/files connections are nullable in the GraphQL schema, and a
    # connection's `nodes` may be null or contain nulls for deleted objects.
    if not isinstance(connection, dict):
        return []
    return connection.get("nodes") or []


def normalize(node):
    author = node.get("author")
    return {
        "number": node["number"],
        "title": node.get("title") or "",
        "body": node.get("body") or "",
        "author": (author.get("login") if isinstance(author, dict) else None) or "ghost",
        "draft": node["isDraft"],
        "base": node["baseRefName"],
        "additions": node["additions"],
        "deletions": node["deletions"],
        "labels": [
            label["name"]
            for label in _connection_nodes(node.get("labels"))
            if isinstance(label, dict) and label.get("name")
        ],
        "files": [
            f["path"]
            for f in _connection_nodes(node.get("files"))
            if isinstance(f, dict) and f.get("path")
        ],
        "commits": [
            c["commit"]["oid"]
            for c in _connection_nodes(node.get("commits"))
            if isinstance(c, dict) and isinstance(c.get("commit"), dict) and c["commit"].get("oid")
        ],
    }


NOISE_NAMES = ("Cargo.lock", "Cargo.toml", ".gitignore")


def is_noise(path):
    return path.startswith(("docs/", "locales/")) or path.endswith(".md") or path.rsplit("/", 1)[-1] in NOISE_NAMES


def text(pr):
    return pr["title"] + "\n" + HTML_COMMENT_RE.sub("", pr["body"])


def refs(pr, repo=REPO):
    pattern = REF_RE if repo == REPO else number_re(REF_WORDS, repo)
    return {int(n) for n in pattern.findall(text(pr))} - {pr["number"]}


def supersedes(pr, repo=REPO):
    pattern = SUPERSEDES_RE if repo == REPO else number_re(SUPERSEDES_WORDS, repo)
    return {int(n) for n in pattern.findall(text(pr))} - {pr["number"]}


def unique_prs(prs):
    """One entry per PR number, later entries winning (as the by_number dicts already assumed).

    Duplicate numbers arise when pagination overlaps a PR that changed between pages.
    """
    return list({p["number"]: p for p in prs}.values())


def owners_by(prs, keys):
    owners = defaultdict(set)
    for p in prs:
        for key in keys(p):
            owners[key].add(p["number"])
    return owners


def pairs(numbers):
    ordered = sorted(numbers)
    for i, a in enumerate(ordered):
        for b in ordered[i + 1:]:
            yield a, b


def find_links(prs, hub_limit=HUB_LIMIT, ref_limit=REF_LIMIT, big_pr_files=BIG_PR_FILES, repo=REPO):
    prs = unique_prs(prs)
    by_number = {p["number"]: p for p in prs}
    base = {p["number"]: p["base"] for p in prs}
    links = defaultdict(lambda: {"files": set(), "refs": set(), "stack": False, "supersedes": False})

    def link(a, b):
        return links[(a, b)]

    file_owners = owners_by(
        [p for p in prs if len(p["files"]) <= big_pr_files],
        lambda p: {f for f in p["files"] if not is_noise(f)},
    )
    hub_counts = owners_by(prs, lambda p: set(p["files"]))
    for path, owners in file_owners.items():
        if len(hub_counts[path]) <= hub_limit:
            for a, b in pairs(owners):
                link(a, b)["files"].add(path)

    for r, owners in owners_by(prs, lambda p: refs(p, repo)).items():
        if len(owners) <= ref_limit:
            for a, b in pairs(owners | ({r} if r in by_number else set())):
                link(a, b)["refs"].add(r)

    for owners in owners_by(prs, lambda p: set(p["commits"])).values():
        for a, b in pairs(owners):
            link(a, b)["stack"] = True

    for p in prs:
        for target in supersedes(p, repo) & set(by_number):
            link(*sorted((p["number"], target)))["supersedes"] = True
    return {(a, b): info for (a, b), info in links.items() if base[a] == base[b]}


def is_strong(info, min_files):
    return info["stack"] or info["supersedes"] or bool(info["refs"]) or len(info["files"]) >= min_files


def find_groups(prs, links, min_files=2):
    prs = unique_prs(prs)
    parent = {p["number"]: p["number"] for p in prs}

    def root(n):
        while parent[n] != n:
            parent[n] = parent[parent[n]]
            n = parent[n]
        return n

    for (a, b), info in links.items():
        if is_strong(info, min_files):
            parent[root(a)] = root(b)

    members = defaultdict(list)
    for p in prs:
        members[root(p["number"])].append(p["number"])
    groups = [sorted(m) for m in members.values() if len(m) > 1]
    return sorted(groups, key=lambda g: (-len(g), g[0]))


def neighbours(number, links, min_files=1):
    found = []
    for (a, b), info in links.items():
        if number in (a, b) and is_strong(info, min_files):
            found.append((b if a == number else a, info))
    return sorted(found, key=lambda item: -score(item[1]))


def score(info):
    return 100 * info["stack"] + 50 * info["supersedes"] + 10 * len(info["refs"]) + len(info["files"])


def code_span(path):
    """A path in backticks that cannot break out of its own span."""
    return "`" + path.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").replace("`", "'") + "`"


def reason(info):
    parts = []
    if info["stack"]:
        parts.append("same commits (stack)")
    if info["supersedes"]:
        parts.append("supersedes")
    if info["refs"]:
        parts.append("refs " + ", ".join(f"#{r}" for r in sorted(info["refs"])))
    if info["files"]:
        files = sorted(info["files"])
        shown = ", ".join(code_span(f) for f in files[:3])
        parts.append(f"files {shown}" + (f" (+{len(files) - 3})" if len(files) > 3 else ""))
    return "; ".join(parts)


def cell(text):
    # Backslash first: an existing `\|` must not turn into `\\|`, which Markdown
    # reads as a literal backslash followed by a cell break. \r is a line
    # ending too, alone or as part of \r\n, so it cannot survive into a row.
    return (
        text.replace("\\", "\\\\")
        .replace("|", "\\|")
        .replace("@", "@​")
        .replace("<", "&lt;")
        .replace("\r\n", " ")
        .replace("\r", " ")
        .replace("\n", " ")
    )


def goal(pr):
    goals = [label for label in pr["labels"] if isinstance(label, str) and label.lower().startswith("goal:")]
    return goals[0] if goals else "no goal"


def state(pr):
    labels = [label for label in pr["labels"] if isinstance(label, str)]
    flags = ["draft"] if pr["draft"] else []
    flags += [label for label in labels if label.lower().startswith("pr:") or label.lower() in ("parked", "declined", "reviewed-ready")]
    return ", ".join(flags) or "open"


def row(pr, extra=""):
    size = f"+{pr['additions']}/-{pr['deletions']}"
    return f"| #{pr['number']} | {cell(pr['title'][:80])} | {cell(pr['author'])} | {cell(goal(pr))} | {cell(state(pr))} | {size} |{extra}"


def group_reason(group, links):
    files, refs_seen, stack = Counter(), Counter(), False
    for (a, b), info in links.items():
        if a in group and b in group:
            files.update(info["files"])
            refs_seen.update(info["refs"])
            stack = stack or info["stack"]
    parts = ["contains a stack"] if stack else []
    if refs_seen:
        parts.append("refs " + ", ".join(f"#{r}" for r, _ in refs_seen.most_common(4)))
    if files:
        parts.append("files " + ", ".join(code_span(f) for f, _ in files.most_common(4)))
    return "; ".join(parts)


def hub_files(prs, hub_limit=HUB_LIMIT, limit=15):
    owners = owners_by(prs, lambda p: {f for f in p["files"] if not is_noise(f)})
    hubs = [(path, sorted(nums)) for path, nums in owners.items() if len(nums) > hub_limit]
    return sorted(hubs, key=lambda h: -len(h[1]))[:limit]


def render_report(prs, links, groups):
    prs = unique_prs(prs)
    by_number = {p["number"]: p for p in prs}
    grouped = sum(len(g) for g in groups)
    lines = [
        "# Open PR review groups",
        "",
        f"{len(prs)} open PRs, {len(groups)} groups covering {grouped} PRs. "
        "Review each group together, pick one merge order, merge one PR at a time (AGENTS.md section 4).",
        "",
    ]
    for i, group in enumerate(groups, 1):
        goals = Counter(goal(by_number[n]) for n in group)
        lines += [
            f"## Group {i}: {len(group)} PRs ({', '.join(cell(g) for g, _ in goals.most_common(3))})",
            "",
            f"Linked by: {group_reason(group, links)}",
            "",
            "| PR | Title | Author | Goal | State | Size |",
            "|---|---|---|---|---|---|",
        ]
        lines += [row(by_number[n]) for n in sorted(group, key=lambda n: (by_number[n]["draft"], n))]
        lines.append("")
    lines += [
        "## Hub files",
        "",
        f"Changed by more than {HUB_LIMIT} open PRs, so they don't group PRs. Check them by hand.",
        "",
    ]
    lines += [f"- {code_span(path)} ({len(nums)}): " + " ".join(f"#{n}" for n in nums) for path, nums in hub_files(prs)]
    return "\n".join(lines)


def render_neighbours(pr, prs, links):
    by_number = {p["number"]: p for p in prs}
    found = neighbours(pr["number"], links)[:MAX_ROWS]
    if not found:
        return None
    lines = [
        MARKER,
        "### Related open PRs",
        "Review these together with this PR, pick one merge order, and park or decline duplicates. "
        "Merge one PR at a time (`AGENTS.md` section 4).",
        "",
        "| PR | Title | Author | Goal | State | Size | Overlap |",
        "|---|---|---|---|---|---|---|",
    ]
    lines += [row(by_number[n], f" {cell(reason(info))} |") for n, info in found]
    lines += ["", f"<sub>Generated by `tools/pr-groups`. Hub files touched by more than {HUB_LIMIT} open PRs are ignored.</sub>"]
    return "\n".join(lines)


def post_comment(repo, number, body):
    comments = json.loads(gh("api", "--paginate", "--slurp", f"repos/{repo}/issues/{number}/comments?per_page=100"))
    existing = next((c for page in comments for c in page if MARKER in (c.get("body") or "")), None)
    if body is None:
        if existing:
            body = f"{MARKER}\n### Related open PRs\nNo related open PRs found."
        else:
            return "skipped"
    payload = json.dumps({"body": body})
    if existing:
        gh("api", "-X", "PATCH", f"repos/{repo}/issues/comments/{existing['id']}", "--input", "-", stdin=payload)
        return "updated"
    gh("api", "-X", "POST", f"repos/{repo}/issues/{number}/comments", "--input", "-", stdin=payload)
    return "created"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Group related open PRs for review.")
    parser.add_argument("--repo", default=REPO)
    parser.add_argument("--pr", type=int, help="show the PRs related to this one")
    parser.add_argument("--post", action="store_true", help="with --pr: update the PR's related-PRs comment")
    parser.add_argument("--from-json", help="read open PRs from this file instead of GitHub")
    parser.add_argument("--save-json", help="write the fetched open PRs to this file")
    parser.add_argument("--json", action="store_true", help="print groups as JSON")
    parser.add_argument("--min-files", type=int, default=2, help="shared non-hub files needed to join a group")
    args = parser.parse_args(argv)

    if args.post and not args.pr:
        parser.error("--post needs --pr")

    if args.from_json:
        try:
            with open(args.from_json, encoding="utf-8") as f:
                prs = json.load(f)
        except (OSError, ValueError) as e:
            sys.exit(f"failed to read PRs from {args.from_json}: {e}")
        if not isinstance(prs, list) or not all(isinstance(p, dict) and FETCHED_PR_KEYS <= p.keys() for p in prs):
            sys.exit(f"expected a JSON list of PR objects in {args.from_json}")
    elif args.post and graphql_remaining() < MIN_GRAPHQL_POINTS:
        print(f"Skipped #{args.pr}: GraphQL rate limit is nearly used up; the next CI run refreshes it.")
        return 0
    else:
        prs = fetch_open_prs(args.repo)
    prs = unique_prs(prs)
    if args.save_json:
        with open(args.save_json, "w", encoding="utf-8") as f:
            json.dump(prs, f)

    links = find_links(prs, repo=args.repo)

    if args.pr:
        pr = next((p for p in prs if p["number"] == args.pr), None)
        if pr is None:
            print(f"#{args.pr} is not an open PR.")
            return 0
        body = render_neighbours(pr, prs, links)
        if args.post:
            print(f"#{args.pr}: comment {post_comment(args.repo, args.pr, body)}")
        else:
            print(body or f"No related open PRs for #{args.pr}.")
        return 0

    groups = find_groups(prs, links, args.min_files)
    if args.json:
        print(json.dumps(groups))
    else:
        print(render_report(prs, links, groups))
    return 0


if __name__ == "__main__":
    # A redirected stdout takes the locale's code page (cp1252 on Windows), which has neither the
    # zero-width space cell() writes after "@" nor most non-Latin titles.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
