# Threads, locks, atomics and GPU waits: details for AGENTS.md

For per-call cost see `docs/agents/hot-paths.md`.

## Memory orderings say what they pair with

Use `Relaxed` for counters and statistics, a `Release` store paired with an
`Acquire` load to publish data, and `SeqCst` only where two threads each store
one flag and then load the other's (store-then-load), with a comment saying
so. A comment names what each non-`Relaxed` ordering synchronizes with.

Accepted: `// Release: pairs with the Acquire load in poll(), which then reads
the entry.`

Rejected: `SeqCst` "to be safe", with no comment.

In existing code, "Match the module" (`docs/agents/coding.md`) applies: this is
the rule for code you write or change.

## No lock across a host call, a wait or the title

Never hold a lock across a host D3D12 call, a fence wait or a call into the
title: another thread that needs the lock waits as long as the GPU or the
title takes. Code that takes a second lock names the order in a comment.

Accepted: copy what the call needs out under the lock, release it, then call.

Rejected: holding the lock around a `WaitForSingleObject` on a fence.

## Every GPU wait has a timeout and a log line

A wait on the card is bounded, and a wait that runs long says so in the log,
naming what is waiting, then keeps waiting or fails with a message. See
`wait_card_bounded`, `wait_card` and `wait_long` in
`crates/larp-gpu/src/host.rs`, which also watch for device removal.

Accepted: a wait in slices that warns once it runs long, naming the submission it waits
on, and fails when the device is removed.

Rejected: `WaitForSingleObject(event, INFINITE)`: a hang with nothing in the
log.

## Lock-free code is checked where the target can't show the bug

larp targets x86-64, where a wrong `Release`/`Acquire` pair rarely shows up at
run time. New lock-free code gets a model (loom) or a run under Miri with
`-Zmiri-many-seeds` on a module free of Win32 calls (Miri can't run them), or
it uses a `Mutex`.

## Poisoning and counters

- Lock poisoning is advisory: `lock().unwrap_or_else(|e| e.into_inner())` is
  fine for data that stays valid after a panic. Unsafe code never relies on
  poisoning for soundness.
- A counter written by several threads is per-thread (or per-list) and summed
  when reported. Atomics that different threads write never share a cache
  line: see the `#[repr(align(64))]` `Slot` in `crates/larp-gpu/src/stall.rs`.

Accepted: one counter per recording thread, added up on the report line.

Rejected: one `AtomicU64` bumped by every thread on every draw.
