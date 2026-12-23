# Always-on Typing Watcher with local Language Gate and single OpenRouter model

The **Typing Watcher** runs continuously with no manual on/off toggle, relying on a local **App Exclusion List** and **Language Gate** to stay silent in excluded apps, sensitive fields, pure English, pure Ukrainian, and code while letting Polish and **Code-Switched Polish** proceed to correction. Correction requests use a single configurable OpenRouter model authenticated via a macOS Keychain API key, paired with one editable prompt override.

## Considered Options

- **Manual on/off toggle or hotkey-only trigger**: Rejected because remembering to enable proofreading interrupts everyday writing and misses routine mistakes.
- **Sending all typed text to the LLM for language filtering**: Rejected to protect privacy, avoid unnecessary latency, and prevent API spend on English, Ukrainian, and code.
- **Multi-provider routing, local LLM weights, or multi-prompt presets**: Rejected to preserve the `<50 MB` idle RAM target and keep model and prompt configuration simple.

## Consequences

- Accuracy of the local **Language Gate** directly governs API spend and recall on **Code-Switched Polish**, making deterministic language fixtures essential.
- Without a manual toggle, quiet behavior depends entirely on accurate **App Exclusion List** defaults and reliable sensitive-field detection.
