# Unsafe, FFI and shared layouts: details for AGENTS.md

## Every unsafe block says why it is sound

A `// SAFETY:` comment on every `unsafe` block names the invariant and who
upholds it. An `unsafe fn` documents its contract under `# Safety`, and inside
it each unsafe operation is still in an `unsafe {}` block
(`unsafe_op_in_unsafe_fn` is denied in the workspace).

Accepted: `// SAFETY: ptr comes from Box::into_raw in new() and is freed only
in Drop, so it is valid and unaliased here.`

Rejected: `// SAFETY: this is fine.`

## Unsafe stays behind a module boundary

Wrap unsafe code in a safe API in its own module. Privacy is the only limit on
how far an unsafe invariant reaches, so the fields the invariant depends on
are private and set by a constructor that checks them.

Accepted: a private `len` that only the module's constructor and methods set.

Rejected: a `pub len` whose agreement with the pointer every caller must
uphold.

## Layouts shared with the title, D3D12.X or a driver

A `repr(C)` struct that another party reads or writes gets a `const` assert of
its size and of its field offsets, so a changed field breaks the build.

Accepted:

```rust
const _: () = assert!(size_of::<Clock>() == 32);
const _: () = assert!(std::mem::offset_of!(Movie, open_flags) == 0x20);
```

Rejected: a `repr(C)` struct read by the title with no assert, so adding a
field shifts every later one without a failure.

## Panics at an FFI boundary

A panic that reaches an `extern "C"` or `extern "system"` boundary aborts the
process, and a foreign exception (C++ or SEH from the title or a driver)
unwinding into Rust frames is undefined behaviour. In a function that returns
a result, return the failure code; in one that returns nothing, skip, count
and warn once. In non-test code, `catch_unwind` belongs at a hook or FFI
boundary and nowhere else.

Accepted: an `extern "system"` function that returns an error `HRESULT` when
its helper returns `Err`.

Rejected: `.unwrap()` on that helper inside the `extern "system"` function.

## GPU lifetimes are invariants

A resource outlives every submission that can still reference it. Hand it to
`host::retire` (`crates/larp-gpu/src/host.rs`), or encode the lifetime in its
type; a comment alone is not enforcement.

Accepted: `retire(buffer)` after recording the last copy that reads `buffer`.

Rejected: dropping `buffer` right after recording the copy, with a comment
that the GPU is surely done.
