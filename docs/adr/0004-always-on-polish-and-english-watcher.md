# Always-on Polish and English Typing Watcher with local Language Gate

The **Typing Watcher** runs continuously with no manual on/off toggle and relies on a local **App Exclusion List** and **Language Gate** to stay silent in excluded apps, sensitive fields, pure Ukrainian, code, short fragments, and languages disabled by the **Proofreading Language Mode**. The **Language Gate** routes Polish and English separately, preserves foreign words and names in both directions, and never replaces them. Correction requests use a single configurable OpenRouter model authenticated via a macOS Keychain API key, with separate optional prompt overrides for Polish and English and English-only explanations. Ready suggestions stay unobtrusive in the background: native fields with valid per-word Accessibility bounds draw subtle wavy underlines and reveal the **Floating Suggestion Card** on hover (with a 250 ms leave grace) or via `⌥C`; apps without per-word bounds draw no detached fallback indicator and open instantly via `⌥C`. Carbon `RegisterEventHotKey` binds `⌥C` only while a suggestion is ready so Polish `ć` passes through during normal typing, and binds plain `Tab` and `Esc` only while the card is visible.

## Considered Options

- **Polish-only proofreading with replacement of English and Ukrainian insertions**: This was the previous design (ADR 0002). Dropped because replacing borrowed words in either direction distorts the writer's meaning and tone, and because English writing deserves proofreading too. The app now preserves foreign words and adds English grammar, spelling, punctuation, and calque fixes.
- **Manual on/off toggle or hotkey-only trigger**: Rejected because remembering to enable proofreading interrupts everyday writing and misses routine mistakes.
- **Auto-popping cards or detached corner indicators without per-word Accessibility bounds**: Rejected because auto-popping interrupts writing and a detached corner squiggle looks disconnected in Electron and browser inputs; `⌥C` gives instant on-demand reveal instead.
- **Sending all typed text to the LLM for language filtering**: Rejected to protect privacy, avoid unnecessary latency, and prevent API spend on Ukrainian, code, and short labels.
- **Multi-provider routing, local LLM weights, or multi-prompt presets**: Rejected to preserve the `<50 MB` idle RAM target and keep model and prompt configuration simple.

## Consequences

- The **Language Gate** directly governs API spend and recall for both Polish and English, making deterministic language tests and separate Polish and English fixture suites essential.
- Local SQLite **Correction History**, activity counts, and **Weekly Coaching Reports** record the proofreading language so Insights and Coaching can filter All, Polish, or English rows. Legacy rows migrate as Polish.
- Without a manual toggle, quiet behavior depends on accurate **App Exclusion List** defaults and reliable sensitive-field detection.
- Keyboard-revealed cards stay pinned until `Tab`, `Esc`, Apply/Dismiss, typing or caret change, pressing `⌥C` again, or entering and leaving the underline or card; while a suggestion is ready, `⌥C` temporarily toggles the card instead of typing Polish `ć`.
