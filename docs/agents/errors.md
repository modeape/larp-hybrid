# Errors, arithmetic and messages: details for AGENTS.md

## Errors and panics

- A failure that can come from input (title data, a driver, a file, an
  environment variable) is an error, never a panic. `unwrap` and `expect` are
  for an invariant the code has just established, and `expect` says which.
- Correctness comes first: abort or refuse when continuing would use freed or
  wrong-size GPU memory; otherwise skip, count and warn once.
- Arithmetic: `wrapping_*` when reproducing the title's own arithmetic;
  `checked_*` with skip-and-count when the result sizes or addresses memory;
  `saturating_*` only for statistics and budgets (a saturated offset is a
  plausible wrong address).
- `as` between `u32`, `u64` and `usize` for D3D12 fields is normal here; a
  value the title or a driver supplies that narrows and then indexes memory or
  sizes a GPU object is checked, or converted with `try_from`.

Accepted: `let n = u32::try_from(len).map_err(|_| "size too large".to_owned())?;`
for a length read from a title buffer; `.expect("length checked above")`.

Rejected: `len as u32` sizing a GPU buffer; `.unwrap()` on a value parsed
from a file.

## Log lines and messages

Log lines follow `crates/larp-core/src/logging.rs` ("Levels" and "Form"):
subject and a colon first, plain words, every number labelled with its unit,
the right level. Warn once per kind, with a `static` `Once` or `AtomicBool`, and end the message
"(said once)". A message a player may see says what failed, the value, and
what to do, and makes sense pasted into an issue without the code. Logs get
posted publicly: never log a secret, and prefer paths relative to a known root.

Accepted: `pipelines: 3 compiles failed since the last line (expected 0); see
LARP_LOG`.

Rejected: `oops, compile failed again!!`.
