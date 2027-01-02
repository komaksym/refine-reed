# $correct rules

Every repeated mistake has an automated enforcer. Run the enforcer and keep it
green. Never weaken a rule or delete its test to pass the build.

| Repeated mistake | Automated enforcer |
| --- | --- |
| Adding synthetic input: `CGEventPost`, `CGEventCreateKeyboardEvent`, `CGEventTap`, `NSEvent` global/local monitors, or `kEventHotKeyExclusive`. | `scripts/lint.sh` bans these in `Sources/` and names the exact fix. |
| Touching the clipboard with `NSPasteboard` outside `Sources/ReedKit/ScopedPasteboardFallback.swift`, logging clipboard data, or forgetting to restore the user's clipboard after the AX Edit-menu fallback. | `scripts/lint.sh` restricts `NSPasteboard` to the scoped helper; `AXPrivacyReplacementTests` asserts snapshot-once/restore-once and zero clipboard touches for native AX. |
| Shipping a Lexical, Electron, `contenteditable`, or inline-pill editor replacement without proving paste/delete fallback works. | `AXPrivacyReplacementTests` covers plain text, +1 pill offset, pure deletion, multi-edit restore, unalignable selection, native AX, and failure paths; hosted CI runs `scripts/verify-packaged-interaction.swift` with real `NSTextView` plus `WKWebView` `contenteditable` scenarios and sentinel clipboard checks. |
| Storing secrets through `SecItemCopyMatching` or `SecItemAdd` instead of the file store. | `scripts/lint.sh` bans both in `Sources/` and points to `FileSecretStore` in `Sources/ReedCore/Configuration.swift`. |
| Launching the installed app without `--background`, flipping `LSUIElement`, or running `tccutil reset`. | `scripts/lint.sh` checks `scripts/install-local.sh`; `LaunchPresentationTests` checks background launch presentation; packaging and install checks verify `LSUIElement = true`. |
| Claiming editor replacement or launch behavior is fixed without running the real artifact. | Hosted CI `Mac Verify (macOS 26)` runs `scripts/lint.sh`, `AXPrivacyReplacementTests`, `scripts/verify-packaged-interaction.swift`; the required `Verify` gate fails unless that job passes or the change is docs-only. Local Swift build/test commands are not a substitute. |
