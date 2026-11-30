# Test coverage

PRD section 18.13 asks for coverage to be reported, with a target of **85% of engine lines**.
These are line coverage figures from a real run of the whole suite; `scripts/coverage.sh`
reproduces them (it runs `swift test --enable-code-coverage`, merges every test bundle's
profile and counts each source line once).

**Run:** 2026-11-30 on an M3 Pro with macOS 27.2.1, at commit `95d9d5d` (branch
`feat/system-integration-2`), all 1,073 tests passing.

| Target | Lines covered | Coverage |
|---|---|---|
| SightglassEngine | 4,095 of 4,421 | **92.6%** |
| SightglassHelperKit | 350 of 378 | 92.6% |
| CSightglassPrivate | 34 of 37 | 91.9% |
| SightglassHistory | 3,305 of 3,658 | 90.3% |
| SightglassAI | 2,595 of 3,001 | 86.5% |
| SightglassInsights | 1,545 of 1,847 | 83.6% |
| SightglassDeveloper | 3,169 of 3,843 | 82.5% |
| SightglassPackages | 3,321 of 4,274 | 77.7% |
| SightglassNetwork | 2,213 of 3,845 | 57.6% |
| SightglassCLI | 444 of 1,126 | 39.4% |
| SightglassUI | 10,605 of 34,531 | 30.7% |
| **All** | 31,676 of 60,961 | 52.0% |

**The engine meets its 85% target.** Where the rest falls short, and why:

- **SightglassUI (30.7%)** is mostly SwiftUI view bodies, which unit tests do not execute.
  Its models, formatters, state machines and the menu bar item's widths are tested
  (`Tests/SightglassUITests`, `Tests/SightglassModelsTests`); the views are checked by the
  `--render` gallery, which is not counted here.
- **SightglassNetwork (57.6%)**: the live per-connection statistics feed is skipped on CI
  runners and needs this Mac's network; parsing and attribution are tested.
- **SightglassCLI (39.4%)**: 27 tests cover argument parsing and the output of `vitals`, `top`,
  `insights`, `receipt`, `history`, `ports`, `worktrees` and the metrics endpoint; the other
  commands, many flag combinations and error messages are not covered.

Not counted: `SightglassApp` (the app's entry point and its App Intents), the command-line and
helper executables' entry points, and the benchmark tool, which have no test bundle.
