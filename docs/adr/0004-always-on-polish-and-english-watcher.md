# Always-on Polish and English Typing Watcher with local Language Gate

The **Typing Watcher** runs continuously with no manual on/off toggle and relies on a local **App Exclusion List** and **Language Gate** to stay silent in excluded apps, sensitive fields, pure Ukrainian, code, short fragments, and languages disabled by the **Proofreading Language Mode**. The **Language Gate** routes Polish and English separately, preserves foreign words and names in both directions, and never replaces them. Correction requests use a single configurable OpenRouter model authenticated via a macOS Keychain API key, with separate optional prompt overrides for Polish and English and English-only explanations.

## Considered Options

- **Polish-only proofreading with replacement of English and Ukrainian insertions**: This was the previous design (ADR 0002). Dropped because replacing borrowed words in either direction distorts the writer's meaning and tone, and because English writing deserves proofreading too. The app now preserves foreign words and adds English grammar, spelling, punctuation, and calque fixes.
- **Manual on/off toggle or hotkey-only trigger**: Rejected because remembering to enable proofreading interrupts everyday writing and misses routine mistakes.
- **Sending all typed text to the LLM for language filtering**: Rejected to protect privacy, avoid unnecessary latency, and prevent API spend on Ukrainian, code, and short labels.
- **Multi-provider routing, local LLM weights, or multi-prompt presets**: Rejected to preserve the `<50 MB` idle RAM target and keep model and prompt configuration simple.

## Consequences

- The **Language Gate** directly governs API spend and recall for both Polish and English, making deterministic language tests and separate Polish and English fixture suites essential.
- Local SQLite **Correction History**, activity counts, and **Weekly Coaching Reports** record the proofreading language so Insights and Coaching can filter All, Polish, or English rows. Legacy rows migrate as Polish.
- Without a manual toggle, quiet behavior depends on accurate **App Exclusion List** defaults and reliable sensitive-field detection.
