# Console services

- Follow an import from the [registry](src/registry.rs) into
  [its service module](src/modules/). Inspect guest structure layouts,
  ownership, and callback timing before changing argument marshalling.
- Keep executable-build shims tied to the detected build. Use the general
  service implementation when the behavior applies across builds.
- When changing input, check the physical pad path, keyboard/mouse fallback,
  and focus or reconnect behavior affected by the change. Include failure
  cases in service tests, especially for handles and asynchronous completion.
