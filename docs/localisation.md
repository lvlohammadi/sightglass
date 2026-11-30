# Localisation

Sightglass is in English. Every string a person reads is meant to be translatable; this page
says how far that is true today.

## How it works

- One String Catalog, `Sources/SightglassUI/Resources/Localizable.xcstrings`, holds the strings
  of the app **and** of the engine and module targets. `scripts/make-app.sh` compiles it into
  the app bundle's `.lproj` folders.
- The app's views use `String(localized:)`, `Text` and the other SwiftUI initialisers.
- The engine and module targets write `String(localized: "…", bundle: .sightglass)`.
  `Bundle.sightglass` (`Sources/SightglassEngine/Core/Localization.swift`) is the app bundle,
  found both from the app and from the command-line tool inside it, so `sightglass` in
  Terminal speaks the app's language.
- `scripts/update-strings.sh` extracts from all of these targets; CI fails when the catalog is
  out of date (`--check`).
- Layouts mirror for right-to-left languages; `--render` draws `rtl-*` images of every panel,
  the Settings sections and the first run to check them.

## Localisable today

- All app text: panels, windows, Settings, menus, alerts, first run, Shortcuts actions.
- Every "unavailable" reason the engine and module targets give with a dash (195 of them,
  in the engine, Developer, AI, Network, Packages, History and Insights targets).

## Not yet localisable

- **Insights sentences.** Each rule builds its summary from fragments ("used … on average for
  …"); translating fragments would give wrong word order. Each rule needs one whole sentence
  with arguments before it can be translated. The fact labels ("average", "for") likewise.
- **Command-line output**: table headings, help text and messages are English strings in
  `SightglassCLI`. JSON keys stay English on purpose.
- Other reasons passed as plain `String` parameters rather than `.unavailable("…")` literals.

## Languages

English only. A second language (Persian was considered) is added only when it can be
translated and reviewed to a professional standard by a fluent speaker, with its right-to-left
layout checked in the gallery. That review has not happened, so no translation ships.
