# Contributing

Thanks for looking. The project is young, so the rules are short.

## Ground rules

- **Never show a number you cannot stand behind.** If a source fails or cannot be
  trusted, return `.unavailable(reason)`; never zero, never a guess.
- **The engine has no UI imports.** `SightglassEngine` must build without AppKit
  or SwiftUI so the command-line tool and tests can use it.
- **Rates use measured elapsed time** from a monotonic clock, never the nominal
  sampling interval.
- **No new outbound network calls** without a switch in Settings that is off by default.
- Swift 6 language mode with strict concurrency; no `@unchecked Sendable` without
  a comment that says why it is safe.

## Working on it

```bash
swift build
swift test
make run
```

Xcode is not required. Tests use Swift Testing (`import Testing`).

## Adding a metric

1. Add a reader under `Sources/SightglassEngine/Samplers/` behind the matching
   sampler protocol, returning `Reading` values.
2. Add a row to `docs/capabilities.md` saying where the number comes from and on
   which hardware it was checked.
3. Add a unit test with a stub source. Tests must not depend on the live machine
   state beyond "the call succeeds".

## Changes to `design/`

`design/` holds exported design sources. Do not edit it by hand in a code change.

## Commits and pull requests

Small commits with a message that says why. One topic per pull request. Run
`swift build -c release && swift test` before opening it.
