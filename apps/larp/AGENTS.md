# Launcher

- Start with [the CLI](src/main.rs) for argument parsing and
  [startup](src/run.rs) for image mapping, import binding, and execution.
  `larp run` can exercise mapping and binding without running the title.
  The execution path is selected by `--execute`.
- For changes to paths or defaults, check the CLI and environment precedence.
  Keep caches, captures, and other derived outputs outside source checkouts.
  The workspace policy lives in [larp-core](../../crates/larp-core/src/policy.rs).
- [The build script](build.rs) compiles replacement shaders. When checking a
  source build, verify the expected shader directory and both supported heap
  layouts.
