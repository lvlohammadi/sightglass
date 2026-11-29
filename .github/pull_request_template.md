## What and why

<!-- What this changes and why. One topic per pull request. -->

## How it was checked

<!-- Real command output: `swift build` (no warnings), `./scripts/test.sh`, and for a
screen, `make render` in light and dark. For a figure, what it was compared with. -->

## Checklist

- [ ] `swift build` finishes with zero warnings and `./scripts/test.sh` passes
- [ ] No unavailable reading is shown or summed as zero
- [ ] No new network call, or it is off by default and listed in the README's privacy section
- [ ] Figures defined in `FigureDefinition.all` and `docs/ARCHITECTURE.md`; screens checked against `docs/DESIGN.md` section 14
- [ ] A line under `[Unreleased]` in `CHANGELOG.md` if a user would notice
