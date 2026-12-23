<img src="assets/icon.svg" width="64" height="64" alt="">

# refine-reed

Native, Polish-only macOS 14+ writing assistant in pure SwiftPM. Refine Reed watches editable text fields through macOS Accessibility, checks Polish and code-switched Polish after a typing pause, shows a translucent diff card with wavy underlines and selective edits, and turns accepted changes into a searchable local history and weekly coaching report.

## Build and verify

Requirements: macOS 14 or later and a Swift 6 toolchain. There is no `.xcodeproj` or Xcode project file.

- `scripts/package.sh` builds the release binary and assembles an ad-hoc signed menu bar app at `dist/Refine Reed.app` (`LSUIElement`, macOS 14 minimum).
- `scripts/verify.sh` runs lint, typecheck with warnings as errors, unit and integration tests, mock HTTP OpenRouter contract tests, native `NSTextView` end-to-end tests, packaging checks, local snapshot renders, and an idle memory probe. It writes logs and proof images to `artifacts/verification/`.
- `scripts/lint.sh` checks Swift format, script syntax, the no-Xcode-project rule, forbidden input or clipboard APIs, test isolation from live OpenRouter, Keychain, and login items, and protected paths.

Tests never call live OpenRouter, register login items, touch a real Keychain, or bring a window to the foreground.

## Use

1. Run `scripts/package.sh`, open `dist/Refine Reed.app`, and grant Accessibility access in System Settings when the menu bar app asks.
2. Open Settings from the menu bar, paste one OpenRouter API key (stored in the macOS Keychain), and adjust the single model ID (`google/gemma-4-26b-a4b-it` provisional default) or optional prompt override if needed.
3. Write Polish in any app. After a typing pause, the card appears above the field. Use `Tab` to apply enabled edits or `Esc` to dismiss. `Why` explains the change; multiple hunks can be toggled individually before applying.

## Privacy and behavior

- The always-on Typing Watcher reacts only to Accessibility value, selection, and focus notifications. It does not install key event taps or log keystrokes. `Tab` and `Esc` routing inspects only key codes while the card is visible.
- The App Exclusion List skips terminals, code editors, and password managers. Secure and sensitive fields are skipped locally, along with pure English, pure Ukrainian, and code.
- Polish and code-switched Polish (English or Ukrainian insertions) pass the local Language Gate and go to the single configured OpenRouter model. Keys and field text stay out of logs.
- Accepted corrections and coaching reports live in local SQLite under Application Support. Insights supports diacritic-insensitive search, date ranges, category charts, and recurring edits.
- Weekly Coaching Reports are generated from the last 7 days automatically on Sunday at 19:00 local time (with catch-up) and on demand from the Coaching screen.

## Package layout

- `Sources/ReedCore` — pure domain: Language Gate, exclusion policy, typed watcher state machine, selective diff, prompt builder, OpenRouter client, Keychain/config boundaries, SQLite history, insights, and coaching schedule.
- `Sources/ReedKit` — AppKit and SwiftUI: Accessibility watcher, menu bar controller, floating translucent card, wavy underline overlay, key routing, window and SwiftUI views, app model, idle memory probe.
- `Sources/ReedReed` — menu bar app entry point and `--idle-probe`.
- `Sources/ReedSnapshots` — deterministic local snapshot renderer for visual proof.
- `Tests/ReedTests` — Swift Testing suites and mock HTTP server.
- `scripts/` — packaging, lint, and verification entry points.
