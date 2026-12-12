# Coding and preparing a PR: details for AGENTS.md

## Shared helpers, not copies

Two pieces of code that read the same thing their own way drift apart: one
gets a fix or a new case and the other doesn't. When a change needs logic
that already exists, call it; when it repeats logic, write the helper and
move the copies onto it in the same PR, or in one right after. A test that
asserts two copies are equal is not a substitute for one source.

The same goes for values. When two places must agree on one (a format's byte
size, a heap's slot count, a cache key's inputs), derive both from one source
and don't store what can be computed.

Accepted: both sites use `size_of::<Slot>()`.

Rejected: the literal `64` written in both, kept equal by hand.

The on/off switches are the worked example. A reader that treats presence as
"on" turns a switch on for `LARP_D3D12_DEBUG=0` (`=0` is still "set"), and
cmd's `set LARP_X=0 && ...` stores `"0 "`, which breaks an exact comparison.

Accepted:

```rust
// One reading for every switch (crates/larp-core/src/switch.rs):
// 1/on/true/yes on; 0/off/false/no/empty off; case and spaces ignored;
// anything else on, with a warning.
let dred = larp_core::switch::on("LARP_D3D12_DRED");
let named = larp_core::switch::on("LARP_NAME_OBJECTS");
```

Rejected:

```rust
// Presence is the switch: =0 turns it on, and every reader decides alone.
let dred = std::env::var_os("LARP_D3D12_DRED").is_some();
let named = std::env::var("LARP_NAME_OBJECTS").as_deref() == Ok("1");
```

A switch of another shape (default-on, opt-in only on an exact word, a
number) uses the function in `switch.rs` that fits (`asked`, `word`,
`exact_on`) or gets a new one beside them, not a local parser.

## One purpose per PR

Every file and line in a PR serves its stated fix or feature. Formatting
passes, a second fix and drive-by refactors go in their own PRs, so each can
be reviewed, bisected and reverted alone.

Accepted: a fix to the audio mixer that changes the mixer and its tests.

Rejected: the same fix plus a rename in the shader translator.

## Changing shared code

A change to a shared function is a change for every caller. List the callers
and check the new behaviour is right for each, including error and exit paths
that must stay fast.

Accepted: a wait added at the one call site that needs it.

Rejected: a 5 s sleep added inside a shared error function, so every caller,
including paths that must exit at once, now waits.

## Commands that act on many items

Before a script or command closes, labels or comments on many PRs or issues,
or edits many files, print exactly what it will touch, check that list, then
run it on that list only.

Accepted: `gh pr list --author <you> ...` printed, checked, then each listed
PR closed.

Rejected: a loop that closes every PR whose title matches a search.

## Types carry the rules

Make an invalid state unrepresentable where the type can carry it: an enum
over a bool or a free string, a type per distinct kind of value (a title
address, a host GPU address, a heap slot). A runtime check stays as the
backstop behind the type. A type that wraps a host limit converts totally
(it rounds, clamps or splits, and counts when it does), because a value the
host rejects can still be valid on the console. In an existing module, "Match
the module" below comes first.

Accepted: `enum Filter { Point, Linear }`.

Rejected: `filter: u32`, with "0 = point, 1 = linear" in a comment.

## Preconditions and access

The callee owns the preconditions every caller needs: check them once at the
entry of the call, not per element or in every caller. A function asks for only
the access it needs.

Accepted: `fn total(sizes: &[u32])`.

Rejected: `fn total(sizes: &mut Vec<u32>)` that only reads.

## Before adding an abstraction or a hand-rolled piece

Name the abstraction's consumers and show their code with and without it. Use
the standard library or a dependency the workspace already has before writing
"just N lines" of your own, and count the tests, docs and upkeep those lines
bring. Existing code shows a shape works, not that it should stay: argue from
guarantees and cost. Name things for what they do, not by metaphor.

A deferral is a tripwire, not a promise: leave a note on the code that must
change, or a test that fails when the awaited event happens, not a comment
"revisit when X".

Accepted: a test asserting the driver limit the workaround assumes, failing
when the limit changes.

Rejected: `// TODO: revisit once the driver is fixed`.

## Order is defined where it is stored

Anything that feeds a cache key, a disk blob, a log line or the order of
submission iterates in a defined order: a `HashMap`'s order is random.

Accepted: collect the keys and sort them, or use a `BTreeMap`, before writing
the blob.

Rejected: writing a blob while iterating a `HashMap`.

## Structure

- A module has one purpose and exports only that interface; dependencies
  point from the wiring toward the core, never back. An entry point stays
  thin and its logic lives in a library module.
- A named struct instead of a tuple with more than three elements or repeated
  element types; tuning values are named constants.
- A new `allow` is item-level and says why. In a file with a file-level
  `#![allow]`, rely on it.

## Gates

A workaround for one vendor or for Wine is gated (`CONTRIBUTING.md` Rule 2);
a change that is correct and no slower everywhere ships everywhere. A gate
tests the property that causes the problem, read where larp can read it:
`on_wine()` and `is_amd()` are for problems caused by Wine or by the vendor
itself.

Accepted: a fallback taken when the device lacks the feature it needs, read
from the device; a vendor check through `is_amd()` or `hwinfo::Vendor`.

Rejected: `if on_wine()` standing in for a driver property that native
drivers can share; a raw PCI vendor id compared in place.

## Match the module

In an existing module, use the neighbours' conventions, including their error
type (`Result<_, String>` or an HRESULT where they use one). A new module may
use its own error types and stricter design.

Accepted: a new function in a module of `Result<_, String>` functions that
returns `Result<_, String>`.

Rejected: a new error enum for that one function.

## New switches

A new `LARP_*` variable or `options.ini` switch needs a stated plan to make it
the default or remove it (AGENTS.md, "Env-var sprawl"). The PR names the event
that triggers that step.

Accepted: a switch that keeps a new path off until it has run on Windows
NVIDIA, Windows AMD and Linux, then becomes the default and is removed.

Rejected: a switch added in case someone needs it.

## Comments and commit messages

Comments and docs state what the code can't show: a constraint, a contract,
the console's or a driver's behaviour. PR and issue numbers, people, dates,
one run's measurements and how the code came to be go in the commit message.
(The backlog issues named in AGENTS.md are pointers to live work, not
history.) A commit message says what changed and why, for a reader of
`git log`; it carries no AI-attribution trailers (`Co-Authored-By:` an AI
tool, "Generated with ...") and no notes about the session that produced it.

Accepted: `// The title reads this slot after the fence signals, so it stays mapped.`

Rejected: `// Fixed in #NNNN after a crash report; this was 64 before.`

## Public items are documented as written

Document every public item when you write it, not in a later pass: what a
caller observes, purpose first, in the mood the module already uses. Module docs are a short
top-down introduction. Don't restate the next line, and delete a comment whose
reason is gone.

Accepted: `/// Reads the switch \`name\`: off when unset or an off word.`

Rejected: `/// Gets the value.` on a function named `value`.
