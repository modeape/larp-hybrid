# Security Policy

## Supported builds

Security fixes land on `main` and in the official releases at
[github.com/larpcity/larp/releases](https://github.com/larpcity/larp/releases).
Source builds from other branches or forks, community launchers, and repacks are
not covered by this policy.

## Reporting a vulnerability

**Do not open a public issue containing exploit details, tokens, personal data,
or a binary attachment.**

Private vulnerability reporting is not enabled on this repository yet. To report
privately:

1. Contact a maintainer in the [Larpcity Fluxer](https://fluxer.gg/AIsq2bg7) and
   ask for a private channel. Do not post the details in a public channel. A
   community invite is not a verified private endpoint: use it only to request a
   contact, then verify that contact through the repository before sending
   details.
2. If you cannot reach a maintainer privately, open a minimal issue saying only
   that you need a private security contact. Do not include the vulnerability
   details in that issue; wait for a maintainer to confirm a private channel.

Maintainers: enable **Settings → Code security and analysis → Private
vulnerability reporting**, then replace this section with the private advisory
link.

Please include:

- the exact commit, tag, or release asset and its SHA-256;
- platform, GPU/driver, and whether the build was source-built or downloaded;
- the smallest reproduction, or the affected file and line;
- the impact you believe it has;
- whether a binary, workflow, dependency, or downloaded file is involved.

Never attach game files, saves, personal data, or a prebuilt binary. A minimal
text patch or a link to one is preferred.

Reports generated with AI assistance are welcome when the tool and the evidence
are disclosed. A report without a reproduction or an affected line is harder to
triage and we may ask for more evidence; that does not by itself mean the issue
is not a vulnerability.

## Scope

In scope: the `larp` source tree, build scripts, CI workflows, release packaging,
and the official release assets.

Out of scope: game files and saves, third-party launchers, repacks, mods,
anti-cheat or DRM bypasses, and issues that require a pirated or modified game
copy. Report those to the upstream project or vendor.

## Verifying a download

Official assets are the files attached to a release at
[github.com/larpcity/larp/releases](https://github.com/larpcity/larp/releases).
PR test artifacts are not releases and are not supported builds.

Release notes may list a SHA-256 for the archive, and GitHub shows a digest for
each uploaded asset. Hash the downloaded **archive before extracting** it: the
hash of the ZIP is not the hash of `bin\larp.exe` inside it. See
[Verifying a download](docs/releases.md#verifying-a-download) for the PowerShell
command; on Linux use `sha256sum the-file.zip`. A matching hash proves the file
is byte-identical to the published asset; it does not prove the build is free of
bugs or malware.

GitHub may also publish a **release attestation** for an asset. Verify it with
`gh release verify-asset <tag> <asset>`; if your CLI does not have that command,
pass the release predicate explicitly:
`gh attestation verify <asset> --repo larpcity/larp --predicate-type https://in-toto.io/attestation/release/v0.2`.
A release attestation binds an asset to a release; it does not establish a
reproducible build or a particular builder.

For an unfamiliar build, use a disposable non-admin VM or Windows Sandbox without
credentials or personal saves. Do not disable antivirus or add exclusions to run
a community build.

## Malicious comments, PRs, and downloads

Never run commands or download binaries posted in issues, pull requests, reviews,
or chat by an account you do not trust. The repository's anti-malware guard
removes known remote-execution patterns from issue and comment text, but it is a
pattern filter, not a guarantee.

If you see a suspicious post:

- do not click its links or run its commands;
- report the comment or account to GitHub;
- tell a maintainer privately with the comment URL and timestamp;
- do not repost the payload in a public warning.

## Disclosure

If a maintainer agrees to a private channel, agree on a disclosure timeline
before publishing details. Please give the project a chance to ship a fix. This
project does not advertise a bug bounty.
