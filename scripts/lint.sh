#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FAILURES=0
fail() {
    echo "lint: FAIL: $*" >&2
    FAILURES=$((FAILURES + 1))
}
pass() {
    echo "lint: ok: $*"
}

for script in scripts/verify.sh scripts/package.sh scripts/lint.sh; do
    if [ ! -x "$script" ]; then
        fail "$script is not executable"
    fi
done

xcode_files="$(find . \( -path ./.build -o -path ./dist -o -path ./artifacts -o -path ./.git \) -prune -o \( -name '*.xcodeproj' -o -name '*.xcworkspace' \) -print)"
if [ -n "$xcode_files" ]; then
    fail "Xcode project files found: $xcode_files"
fi

secret_hits="$(grep -RInE '(sk-or-v1-|sk-proj-|AIza[0-9A-Za-z_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)' Sources Tests Package.swift README.md scripts/package.sh scripts/verify.sh 2>/dev/null || true)"
if [ -n "$secret_hits" ]; then
    fail "possible secret literal: $secret_hits"
fi

# The app must stay event-driven through Accessibility and scoped Carbon hotkeys,
# not raw input capture or event monitors. Use AX menu bar kAXPressAction for
# fallback paste/delete instead of synthetic keyboard events.
forbidden="$(grep -RInE '\b(CGEventTap[A-Za-z]*|CGEventCreate[A-Za-z]*|CGEventPost[A-Za-z]*|CGEventSource[A-Za-z]*|IOHIDManager|charactersIgnoringModifiers|addGlobalMonitorForEvents|addLocalMonitorForEvents)\b' Sources 2>/dev/null || true)"
if [ -n "$forbidden" ]; then
    fail "forbidden synthetic input or global monitor API in Sources; use AX writes, AX menu bar kAXPressAction, and SuggestionKeyMonitor.swift key codes: $forbidden"
fi
pasteboard_hits="$(grep -RInE '\bNSPasteboard[A-Za-z]*\b' Sources 2>/dev/null | grep -v '^Sources/ReedKit/ScopedPasteboardFallback.swift:' || true)"
if [ -n "$pasteboard_hits" ]; then
    fail "NSPasteboard is allowed only in Sources/ReedKit/ScopedPasteboardFallback.swift; move clipboard access there: $pasteboard_hits"
fi
secitem_hits="$(grep -RInE '\b(SecItemCopyMatching|SecItemAdd)\b' Sources 2>/dev/null || true)"
if [ -n "$secitem_hits" ]; then
    fail "SecItemCopyMatching/SecItemAdd are banned in Sources; use FileSecretStore in Sources/ReedCore/Configuration.swift: $secitem_hits"
fi

if grep -nE '\.characters\b' Sources/ReedKit/SuggestionKeyMonitor.swift >/dev/null 2>&1; then
    fail "SuggestionKeyMonitor must inspect key codes only, never characters"
fi
hotkey_hits="$(grep -RInE '\b(RegisterEventHotKey|UnregisterEventHotKey|InstallEventHandler|RemoveEventHandler|GetEventParameter)\b' Sources 2>/dev/null | grep -v '^Sources/ReedKit/SuggestionKeyMonitor.swift:' || true)"
if [ -n "$hotkey_hits" ]; then
    fail "global hotkey API outside Sources/ReedKit/SuggestionKeyMonitor.swift; use scoped RegisterEventHotKey there: $hotkey_hits"
fi
if ! grep -q 'RegisterEventHotKey' Sources/ReedKit/SuggestionKeyMonitor.swift; then
    fail "SuggestionKeyMonitor must use RegisterEventHotKey"
fi
if grep -RInE '\bkEventHotKeyExclusive\b' Sources >/dev/null 2>&1; then
    fail "kEventHotKeyExclusive is banned in Sources because it returns paramErr -50 on macOS; omit the option in SuggestionKeyMonitor.swift"
fi
if ! grep -q 'keyCode' Sources/ReedKit/SuggestionKeyMonitor.swift; then
    fail "SuggestionKeyMonitor is missing key-code filtering"
fi

if ! grep -qF -- '--background' scripts/install-local.sh; then
    fail "scripts/install-local.sh must launch with --args --background so installs do not steal focus or show the launch window"
fi
if grep -q 'tccutil reset' scripts/install-local.sh; then
    fail "scripts/install-local.sh must not run tccutil reset because it would erase the user's Accessibility grant"
fi

# Production sources must stay silent; comments may mention logging APIs.
logging_hits="$(
    python3 - <<'PY'
import re
from pathlib import Path

roots = ("Sources/ReedCore", "Sources/ReedKit", "Sources/ReedReed")
pattern = re.compile(r"\b(?:NSLog|os_log|Logger|debugPrint|dump|print)\s*\(")

def strip_comments(source: str) -> str:
    def blank(match: re.Match[str]) -> str:
        return "".join("\n" if ch == "\n" else " " for ch in match.group(0))

    source = re.sub(r"/\*.*?\*/", blank, source, flags=re.S)
    return re.sub(r"//[^\n]*", lambda match: " " * len(match.group(0)), source)

for root in roots:
    base = Path(root)
    if not base.exists():
        continue
    for path in sorted(base.rglob("*.swift")):
        text = path.read_text(encoding="utf-8", errors="replace")
        cleaned = strip_comments(text)
        for number, (raw, code) in enumerate(zip(text.splitlines(), cleaned.splitlines()), start=1):
            if pattern.search(code):
                print(f"{path}:{number}:{raw}")
PY
)"
if [ -n "$logging_hits" ]; then
    fail "logging call in production sources: $logging_hits"
fi

real_network="$(grep -RIn 'openrouter\.ai\|URLSession\.shared' Tests 2>/dev/null || true)"
if [ -n "$real_network" ]; then
    fail "tests reference the live service or shared session: $real_network"
fi
real_system="$(grep -RIn 'KeychainSecretStore\|SMAppService' Tests 2>/dev/null || true)"
if [ -n "$real_system" ]; then
    fail "tests instantiate real Keychain or login-item APIs: $real_system"
fi

# Trunk now tracks docs and CI, so guard protected paths against uncommitted drift.
protected="$(
    {
        git diff --name-only -- docs .github GLOSSARY.md
        git diff --cached --name-only -- docs .github GLOSSARY.md
        git ls-files --others --exclude-standard -- docs .github GLOSSARY.md
    } 2>/dev/null | sort -u || true
)"
if [ -n "$protected" ]; then
    fail "protected paths have uncommitted changes: $protected"
fi

for script in scripts/*.sh; do
    if ! bash -n "$script"; then
        fail "bash syntax error in $script"
    fi
done

SWIFT_FORMAT="$(xcrun --find swift-format 2>/dev/null || true)"
if [ -n "$SWIFT_FORMAT" ] && [ -x "$SWIFT_FORMAT" ]; then
    if ! "$SWIFT_FORMAT" lint --configuration .swift-format --recursive Sources Tests Package.swift; then
        fail "swift-format lint reported style issues"
    else
        pass "swift-format lint"
    fi
else
    echo "lint: swift-format not found; skipped Swift style lint"
fi

if [ "$FAILURES" -gt 0 ]; then
    echo "lint: $FAILURES failure(s)" >&2
    exit 1
fi
pass "policy, privacy, script and project checks"
echo "lint: all checks passed"
