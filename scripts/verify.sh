#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

ART="$ROOT/artifacts/verification"
mkdir -p "$ART"
LOG="$ART/verify.log"
SUMMARY="$ART/summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() {
    printf '%s\n' "$*" | tee -a "$LOG"
}
record() {
    printf '%s\n' "$*" >> "$SUMMARY"
    printf '  %s\n' "$*" | tee -a "$LOG"
}
section() {
    printf '\n== %s ==\n' "$*" | tee -a "$LOG"
}
require_file() {
    if [ ! -s "$1" ]; then
        say "MISSING expected artifact: $1"
        exit 1
    fi
}

SWIFT_BIN="$(xcrun --find swift 2>/dev/null || command -v swift)"
TOOLCHAIN_DIR="$(cd "$(dirname "$SWIFT_BIN")/.." && pwd)"
PLUGIN_DIR="$TOOLCHAIN_DIR/lib/swift/host/plugins/testing"
TEST_FLAGS=(-Xswiftc -warnings-as-errors)
if [ -f "$PLUGIN_DIR/libTestingMacros.dylib" ]; then
    TEST_FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR")
fi

say "Refine Reed verification"
say "pwd: $(pwd)"
say "commit: $(git rev-parse HEAD)"
say "branch: $(git branch --show-current)"

section "1/7 Lint"
if ! scripts/lint.sh > "$ART/lint.log" 2>&1; then
    cat "$ART/lint.log" | tee -a "$LOG"
    record "lint: FAILED"
    exit 1
fi
cat "$ART/lint.log" >> "$LOG"
record "lint: passed (swift-format, policy, privacy, no Xcode project, script syntax)"

section "2/7 Typecheck and build"
if ! swift build -Xswiftc -warnings-as-errors > "$ART/typecheck.log" 2>&1; then
    cat "$ART/typecheck.log" | tee -a "$LOG"
    record "typecheck: FAILED"
    exit 1
fi
if ! swift build --build-tests "${TEST_FLAGS[@]}" > "$ART/typecheck-tests.log" 2>&1; then
    cat "$ART/typecheck-tests.log" | tee -a "$LOG"
    record "test typecheck: FAILED"
    exit 1
fi
cat "$ART/typecheck.log" "$ART/typecheck-tests.log" >> "$LOG"
record "typecheck: passed (swift build + test targets, warnings as errors)"

run_suite() {
    local label="$1"
    local suite="$2"
    local tmp="$ART/.last-test.log"
    if ! swift test "${TEST_FLAGS[@]}" --filter "$suite" > "$tmp" 2>&1; then
        cat "$tmp" | tee -a "$LOG"
        record "$label: FAILED ($suite)"
        exit 1
    fi
    cat "$tmp" >> "$LOG"
    local summary
    summary="$(grep -E 'Test run with' "$tmp" | tail -1 || true)"
    if [ -z "$summary" ]; then
        summary="Test run passed ($suite)"
    fi
    echo "$suite|$summary"
    rm -f "$tmp"
}

section "3/7 Unit and integration suites"
UNIT_SUITES=(
    LanguageGateTests
    WatcherStateMachineTests
    TextDiffTests
    MistakeCategoryTests
    ExclusionPolicyTests
    PromptBuilderTests
    HistoryStoreTests
    CoachingTests
    SuggestionCoordinatorTests
    AppModelTests
    SuggestionCardPresentationTests
)
UNIT_TESTS=0
UNIT_SUITE_COUNT=0
for suite in "${UNIT_SUITES[@]}"; do
    result="$(run_suite "unit/integration" "$suite")"
    summary="${result#*|}"
    count="$(printf '%s' "$summary" | sed -nE 's/.*Test run with ([0-9]+) tests?.*/\1/p')"
    if [ -z "$count" ]; then count=0; fi
    UNIT_TESTS=$((UNIT_TESTS + count))
    UNIT_SUITE_COUNT=$((UNIT_SUITE_COUNT + 1))
    say "  $suite: $summary"
done
record "unit/integration: $UNIT_TESTS tests across $UNIT_SUITE_COUNT suites passed"

section "4/7 Mock HTTP OpenRouter contract"
result="$(run_suite "mock HTTP" "OpenRouterHTTPTests")"
summary="${result#*|}"
record "mock HTTP: $summary"

section "5/7 Native NSTextView end-to-end"
result="$(run_suite "native NSTextView E2E" "NSTextViewE2ETests")"
summary="${result#*|}"
record "native NSTextView E2E: $summary"

section "6/7 Package and snapshots"
if ! scripts/package.sh > "$ART/package.log" 2>&1; then
    cat "$ART/package.log" | tee -a "$LOG"
    record "package: FAILED"
    exit 1
fi
cat "$ART/package.log" >> "$LOG"
APP="$ROOT/dist/Refine Reed.app"
require_file "$APP/Contents/MacOS/RefineReed"
require_file "$APP/Contents/Info.plist"
if [ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP/Contents/Info.plist")" != "true" ]; then
    say "LSUIElement is not true"
    exit 1
fi
if [ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")" != "14.0" ]; then
    say "LSMinimumSystemVersion is not 14.0"
    exit 1
fi
if ! /usr/bin/codesign --verify --deep --strict "$APP" > "$ART/codesign.log" 2>&1; then
    cat "$ART/codesign.log" | tee -a "$LOG"
    say "codesign verification failed"
    exit 1
fi
record "package: Refine Reed.app built, LSUIElement=true, LSMinimumSystemVersion=14.0, ad-hoc signature valid"

if ! swift build -c release --product ReedSnapshots > "$ART/snapshots-build.log" 2>&1; then
    cat "$ART/snapshots-build.log" | tee -a "$LOG"
    record "snapshots: FAILED to build"
    exit 1
fi
if ! "$ROOT/.build/release/ReedSnapshots" "$ART" > "$ART/snapshots.log" 2>&1; then
    cat "$ART/snapshots.log" | tee -a "$LOG"
    record "snapshots: FAILED to render"
    exit 1
fi
cat "$ART/snapshots.log" >> "$LOG"
SNAPSHOT_NOTES=""
for image in insights.png coaching.png settings.png insights-light.png card.png card-why.png; do
    require_file "$ART/$image"
    dims="$(sips -g pixelWidth -g pixelHeight "$ART/$image" 2>/dev/null | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{print w"x"h}')"
    SNAPSHOT_NOTES="$SNAPSHOT_NOTES $image=$dims"
done
record "snapshots:$SNAPSHOT_NOTES"

section "7/7 Idle memory evidence"
if ! "$ROOT/.build/release/RefineReed" --idle-probe "$ART/idle-rss.json" 2 > "$ART/idle-probe.log" 2>&1; then
    cat "$ART/idle-probe.log" | tee -a "$LOG" || true
    if [ -f "$ART/idle-rss.json" ]; then cat "$ART/idle-rss.json" | tee -a "$LOG"; fi
    record "idle RSS: FAILED (memory probe returned nonzero)"
    exit 1
fi
cat "$ART/idle-probe.log" >> "$LOG" || true
require_file "$ART/idle-rss.json"
IDLE_SUMMARY="$(python3 - "$ART/idle-rss.json" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    data = json.load(handle)
print(
    "idle memory: phys_footprint {:.2f} MB (<50 MB gate) | resident RSS {:.2f} MB "
    "(includes shared macOS frameworks) | status_item={} | window_created={} | passed={}".format(
        data["phys_footprint_mb"],
        data["resident_size_mb"],
        str(data["status_item_created"]).lower(),
        str(data["window_created"]).lower(),
        str(data["passed"]).lower(),
    )
)
PY
)"
record "$IDLE_SUMMARY"

section "Summary"
{
    echo "verify: PASS"
    echo "timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "commit: $(git rev-parse HEAD)"
    echo "branch: $(git branch --show-current)"
    cat "$SUMMARY"
} > "$ART/summary-final.txt"
cat "$ART/summary-final.txt" | tee -a "$LOG"
say ""
say "Logs and artifacts: $ART"
