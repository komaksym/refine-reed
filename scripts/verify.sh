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

section "3/7 Swift tests (all compiled suites)"
TESTS_LOG="$ART/tests.log"
if ! swift test --skip-build > "$TESTS_LOG" 2>&1; then
    cat "$TESTS_LOG" | tee -a "$LOG"
    record "tests: FAILED (swift test --skip-build)"
    exit 1
fi
cat "$TESTS_LOG" >> "$LOG"

TEST_SUMMARY="$(grep -E 'Test run with' "$TESTS_LOG" | tail -1 || true)"
TEST_COUNT="$(printf '%s' "$TEST_SUMMARY" | sed -nE 's/.*Test run with ([0-9]+) tests?.*/\1/p')"
if [ -z "$TEST_COUNT" ] || [ "$TEST_COUNT" -eq 0 ]; then
    say "Missing test summary or zero tests executed: ${TEST_SUMMARY:-<none>}"
    record "tests: FAILED (no tests executed)"
    exit 1
fi
record "tests: $TEST_SUMMARY"

check_suite_passed() {
    local label="$1"
    local suite="$2"
    local evidence
    evidence="$(grep -F "Suite \"$suite\" passed" "$TESTS_LOG" | tail -1 || true)"
    if [ -z "$evidence" ]; then
        record "$label: FAILED ($suite did not run or did not pass)"
        exit 1
    fi
    record "$label: $evidence"
}

section "4/7 Mock HTTP OpenRouter contract"
check_suite_passed "mock HTTP" "OpenRouter over mock HTTP"

section "5/7 Native NSTextView end-to-end"
check_suite_passed "native NSTextView E2E" "NSTextView native E2E"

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
IDLE_HOME="$ART/idle-isolation/home"
IDLE_TMP="$ART/idle-isolation/tmp"
rm -rf "$ART/idle-isolation"
mkdir -p "$IDLE_HOME" "$IDLE_TMP"
IDLE_OUT="$ART/idle-rss.json"
rm -f "$IDLE_OUT" "$ART/idle-probe.log" "$ART/idle-gate-errors.log"
IDLE_STATUS=0
HOME="$IDLE_HOME" CFFIXED_USER_HOME="$IDLE_HOME" TMPDIR="$IDLE_TMP" \
    "$APP/Contents/MacOS/RefineReed" --idle-probe "$IDLE_OUT" > "$ART/idle-probe.log" 2>&1 || IDLE_STATUS=$?
cat "$ART/idle-probe.log" >> "$LOG" || true
if [ -f "$IDLE_OUT" ]; then cat "$IDLE_OUT" >> "$LOG"; fi

IDLE_EVAL="$(python3 - "$IDLE_OUT" "$IDLE_STATUS" 2> "$ART/idle-gate-errors.log" <<'PY'
import json
import os
import sys

limit_mb = 50.0
limit_bytes = int(limit_mb * 1_048_576)
path = sys.argv[1]
exit_status = int(sys.argv[2])
errors = []
if not os.path.exists(path):
    errors.append("idle probe did not write JSON (exit {})".format(exit_status))
    data = {}
else:
    try:
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except Exception as error:
        errors.append("idle probe JSON invalid: {}".format(error))
        data = {}

resident_bytes = int(data.get("resident_size_bytes", 0) or 0)
footprint_bytes = int(data.get("phys_footprint_bytes", 0) or 0)
resident_mb = resident_bytes / 1_048_576.0
footprint_mb = footprint_bytes / 1_048_576.0
reported_resident = data.get("resident_size_mb")
gate_metric = str(data.get("gate_metric", ""))
reported_passed = data.get("passed")
expected_passed = 0 < resident_bytes < limit_bytes and 0 < footprint_bytes
if "resident_size" not in gate_metric:
    errors.append("gate_metric does not name resident_size: {!r}".format(gate_metric))
if "footprint" in gate_metric.lower():
    errors.append("gate_metric still names footprint: {!r}".format(gate_metric))
if float(data.get("limit_mb", 0) or 0) != limit_mb:
    errors.append("limit_mb is not 50: {!r}".format(data.get("limit_mb")))
if not isinstance(reported_resident, (int, float)) or abs(float(reported_resident) - resident_mb) > 0.02:
    errors.append("resident_size_mb does not match resident_size_bytes")
if reported_passed is not expected_passed:
    errors.append("passed={!r} disagrees with resident_size bytes".format(reported_passed))
if data.get("watcher_started") is not True or data.get("watcher_running") is not True:
    errors.append("probe did not start the real watcher")
if data.get("status_item_created") is not True:
    errors.append("status item was not created")
if data.get("window_created") is not False:
    errors.append("idle probe created a window")
if data.get("ax_attachment_isolated") is not True:
    errors.append("probe did not isolate AX attachment")
if "accessibility_trusted" not in data:
    errors.append("probe did not record accessibility trust")
if errors:
    gate_state = "invalid"
elif expected_passed and exit_status == 0:
    gate_state = "pass"
else:
    gate_state = "fail"
print(
    "idle memory: resident_size {:.2f} MB (gate <50 MB) | phys_footprint {:.2f} MB "
    "(observed only) | watcher_started={} | status_item={} | window_created={} | passed={} | "
    "accessibility_trusted={} | ax_attachment_isolated={} | probe_exit={}".format(
        resident_mb,
        footprint_mb,
        str(data.get("watcher_started", False)).lower(),
        str(data.get("status_item_created", False)).lower(),
        str(data.get("window_created", False)).lower(),
        str(data.get("passed", False)).lower(),
        str(data.get("accessibility_trusted", False)).lower(),
        str(data.get("ax_attachment_isolated", False)).lower(),
        exit_status,
    )
)
for error in errors:
    print("idle gate validation error: " + error, file=sys.stderr)
print("IDLE_GATE=" + gate_state)
PY
)" || true
if [ -s "$ART/idle-gate-errors.log" ]; then cat "$ART/idle-gate-errors.log" | tee -a "$LOG"; fi
IDLE_SUMMARY="$(printf '%s\n' "$IDLE_EVAL" | sed -n '1p')"
IDLE_GATE="$(printf '%s\n' "$IDLE_EVAL" | sed -n 's/^IDLE_GATE=//p' | tail -1)"
if [ -z "$IDLE_GATE" ]; then IDLE_GATE="invalid"; fi
record "${IDLE_SUMMARY:-idle memory: FAILED (no probe output)}"
if [ "$IDLE_GATE" != "pass" ]; then
    case "$IDLE_GATE" in
        fail) record "idle RSS gate: FAILED (resident_size >= 50 MB or probe returned nonzero)" ;;
        invalid) record "idle RSS gate: FAILED (probe evidence invalid or incomplete)" ;;
        *) record "idle RSS gate: FAILED ($IDLE_GATE)" ;;
    esac
fi

section "Summary"
VERIFY_RESULT="PASS"
if [ "$IDLE_GATE" != "pass" ]; then
    VERIFY_RESULT="FAIL"
fi
{
    echo "verify: $VERIFY_RESULT"
    if [ "$IDLE_GATE" != "pass" ]; then
        echo "verify_failure: idle RSS resident_size gate ($IDLE_GATE)"
    fi
    echo "timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "commit: $(git rev-parse HEAD)"
    echo "branch: $(git branch --show-current)"
    cat "$SUMMARY"
} > "$ART/summary-final.txt"
cat "$ART/summary-final.txt" | tee -a "$LOG"
say ""
say "Logs and artifacts: $ART"
if [ "$VERIFY_RESULT" != "PASS" ]; then
    exit 1
fi
