# On-demand Polish and English proofreading with local Language Gate

The **Typing Watcher** runs continuously in the background and observes Accessibility focus, value, and selection notifications, but it never uploads text while the writer types. Proofreading is strictly on demand: pressing `⌃⇧Space` reads the live focused field from the frontmost allowed app, applies the local **App Exclusion List** and sensitive-field checks, and extracts the active sentence around the caret or selection. The **Language Gate** routes Polish and English separately, preserves foreign words and names in both directions, and never replaces them; suppressed text (empty, too short, too long, code, pure Ukrainian, disabled language, or unsupported language) never reaches the network.

When the gate allows Polish or English, the app transitions immediately to a pending `Checking…` state and opens the floating **Floating Suggestion Card** anchored near the caret or field. When OpenRouter returns edits, the same card updates to the diff view; when nothing needs fixing, the card shows a brief `Looks good` confirmation and auto-dismisses after about 1.2 seconds. Typing, caret movement, or focus loss cancels in-flight work and dismisses the card so stale suggestions never overwrite new text. Correction requests use a single configurable OpenRouter model authenticated via an OpenRouter API key stored locally in a user-only `0600` file under Application Support, with separate optional prompt overrides for Polish and English and English-only explanations.

Carbon `RegisterEventHotKey` keeps `⌃⇧Space` registered for the app lifetime with `OptionBits(0)` so the shortcut never leaks a character into the frontmost app, and plain `Tab` (apply) and `Esc` (dismiss) are bound only while the floating card is visible and actionable.

## Considered Options

- **Background debounced checks after a typing pause**: Rejected because typing could trigger automatic uploads and surprise cards while the writer is still composing; pure on-demand `⌃⇧Space` keeps network use and UI strictly user-initiated.
- **Manual on/off toggle for background checking**: Rejected because it adds a mode to manage while still leaving uploads tied to typing rather than an explicit check.
- **Hover-revealed wavy underline overlay**: Rejected as dead weight once cards open immediately from `⌃⇧Space`; the card now carries the full pending, diff, and clean feedback loop without hover polling.
- **Polish-only proofreading with replacement of English and Ukrainian insertions**: Rejected because replacing borrowed words in either direction distorts the writer's meaning and tone, and because English writing deserves proofreading too.
- **Sending all typed text to the LLM for language filtering**: Rejected to protect privacy, avoid unnecessary latency, and prevent API spend on Ukrainian, code, and short labels.
- **Multi-provider routing, local LLM weights, or multi-prompt presets**: Rejected to preserve the `<50 MB` idle RAM target and keep model and prompt configuration simple.

## Consequences

- Typing alone never uploads text; OpenRouter requests happen only after an explicit `⌃⇧Space` check that passes the **Language Gate**.
- The **Language Gate** directly governs API spend and recall for both Polish and English, making deterministic language tests and separate Polish and English fixture suites essential.
- Local SQLite **Correction History**, activity counts, and **Weekly Coaching Reports** record the proofreading language so Insights and Coaching can filter All, Polish, or English rows. Legacy rows migrate as Polish.
- Quiet behavior depends on accurate **App Exclusion List** defaults and reliable sensitive-field detection at check time.
- Cards stay open until `Tab`, `Esc`, Apply/Dismiss, a second `⌃⇧Space`, typing, caret motion, or focus loss; a `Looks good` card also closes itself after about 1.2 seconds.
