<img src="assets/icon.svg" width="64" height="64" alt="">

# refine-reed

Native macOS 14+ writing assistant for Polish and English in pure SwiftPM. Refine Reed reads the focused editable field through macOS Accessibility only when you press `⌃⇧Space`, checks Polish or English on demand, shows a floating `Checking…` card followed by a diff card with wavy underlines and selective edits, and turns accepted changes into a searchable local history and weekly coaching report.

## Build and verify

Requirements: macOS 14 or later and a Swift 6 toolchain. There is no `.xcodeproj` or Xcode project file.

- `scripts/package.sh` builds the release binary and assembles an ad-hoc signed menu bar app at `dist/Refine Reed.app` (`LSUIElement`, macOS 14 minimum).
- `scripts/verify.sh` runs lint, typecheck with warnings as errors, focused integration and end-to-end tests, mock HTTP OpenRouter contract tests, native `NSTextView` end-to-end tests, packaging checks, local snapshot renders, and an idle memory probe. It writes logs and proof images to `artifacts/verification/`.
- `scripts/lint.sh` checks Swift format, script syntax, the no-Xcode-project rule, forbidden input or clipboard APIs, test isolation from live OpenRouter, Keychain, and login items, and protected paths.
- `python3 -m unittest discover -s Evaluation/tests` checks the offline fixture suites and scorer for Polish and English.

Tests never call live OpenRouter, register login items, touch a real Keychain, or bring a window to the foreground.

## Use

1. Run `scripts/package.sh`, open `dist/Refine Reed.app`, and grant Accessibility access in System Settings when the menu bar app asks.
2. Open Settings from the menu bar, paste one OpenRouter API key (stored locally in a user-only `0600` file under Application Support), and adjust the single model ID (`google/gemma-4-26b-a4b-it` provisional default), the Language mode (`Auto`, `Polish only`, or `English only`), or the separate optional Polish and English prompt overrides.
3. Write Polish or English in any app. Typing stays silent; press `⌃⇧Space` to check the active sentence on demand. A `Checking…` card appears above the field immediately, then shows a diff card or a brief `Looks good` confirmation. Use `Tab` to apply enabled edits or `Esc` to dismiss. `Why` explains the change; multiple hunks can be toggled individually before applying.

## Privacy and behavior

- The always-on Typing Watcher observes Accessibility focus, selection, and value notifications so it can cancel stale cards, but typing never uploads text. Only an explicit `⌃⇧Space` reads the live focused field. It does not install key event taps or log keystrokes. `⌃⇧Space` stays registered for the app lifetime, and `Tab`/`Esc` routing inspects only key codes while the card is visible.
- The App Exclusion List skips terminals, code editors, and password managers. Secure and sensitive fields are skipped locally, along with pure Ukrainian, code, disabled languages, and fragments shorter than three letters.
- The local Language Gate routes pure or dominant Polish and English separately. English text may include Polish names such as Łukasz, and Polish text may keep borrowed English or Ukrainian words. Neither direction translates foreign words. Allowed excerpts go to the single configured OpenRouter model, with explanations always returned in English. Keys and field text stay out of logs.
- Accepted corrections, activity counts, and coaching reports live in local SQLite under Application Support and record their proofreading language. Legacy rows default to Polish. Insights supports All, Polish, and English filters, diacritic-insensitive search, date ranges, category charts, and recurring edits.
- Weekly Coaching Reports are generated from the last 7 days automatically on Sunday at 19:00 local time (with catch-up) and on demand from the Coaching screen. On-demand reports honor the selected All, Polish, or English filter; scheduled reports cover all languages.

## Package layout

- `Sources/ReedCore` — pure domain: Language Gate for Polish and English, exclusion policy, typed watcher state machine, selective diff, prompt builder, OpenRouter client, secret/config boundaries, SQLite history, insights, and coaching schedule.
- `Sources/ReedKit` — AppKit and SwiftUI: Accessibility watcher, menu bar controller, floating translucent card, key routing, window and SwiftUI views, app model, idle memory probe.
- `Sources/ReedReed` — menu bar app entry point and `--idle-probe`.
- `Sources/ReedSnapshots` — deterministic local snapshot renderer for visual proof.
- `Tests/ReedTests` — focused integration, mock HTTP, and native end-to-end suites.
- `Evaluation/fixtures` — synthetic Polish and English correction quality fixtures with `Evaluation/score.py` and `Evaluation/tests/`.
- `scripts/` — packaging, lint, and verification entry points.
- `docs/adr/` — architecture decisions, including `0004-always-on-polish-and-english-watcher.md`.

<!-- ci-docs-skip-probe -->
