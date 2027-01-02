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

section "1/8 Lint"
if [ "${REED_VERIFY_SKIP_LINT:-0}" = "1" ]; then
    record "lint: skipped (already passed in calling workflow)"
else
    if ! scripts/lint.sh > "$ART/lint.log" 2>&1; then
        cat "$ART/lint.log" | tee -a "$LOG"
        record "lint: FAILED"
        exit 1
    fi
    cat "$ART/lint.log" >> "$LOG"
    record "lint: passed (swift-format, policy, privacy, no Xcode project, script syntax)"
fi

section "2/8 Typecheck and build"
if [ "${REED_VERIFY_SKIP_BUILD:-0}" = "1" ]; then
    record "typecheck: skipped (debug build already passed in calling workflow)"
else
    if ! swift build --build-tests "${TEST_FLAGS[@]}" > "$ART/typecheck.log" 2>&1; then
        cat "$ART/typecheck.log" | tee -a "$LOG"
        record "typecheck: FAILED"
        exit 1
    fi
    cat "$ART/typecheck.log" >> "$LOG"
    record "typecheck: passed (swift build --build-tests, warnings as errors)"
fi

section "3/8 Swift tests (all compiled suites)"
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

section "4/8 Mock HTTP OpenRouter contract"
check_suite_passed "mock HTTP" "OpenRouter over mock HTTP"

section "5/8 Native NSTextView end-to-end"
check_suite_passed "native NSTextView E2E" "NSTextView native E2E"
record "external AX: NOT RUN in verify.sh (run scripts/verify-ax.sh on a pre-trusted macOS host)"

section "6/8 Package and snapshots"
PACKAGE_CONFIG="${REED_VERIFY_CONFIG:-release}"
SNAPSHOT_CONFIG="${REED_VERIFY_SNAPSHOT_CONFIG:-$PACKAGE_CONFIG}"
PACKAGE_ARGS=(--config "$PACKAGE_CONFIG")
if [ "$PACKAGE_CONFIG" = "debug" ] && [ "${REED_VERIFY_SKIP_BUILD:-0}" = "1" ]; then
    PACKAGE_ARGS+=(--skip-build)
fi
if ! scripts/package.sh "${PACKAGE_ARGS[@]}" > "$ART/package.log" 2>&1; then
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
record "package: Refine Reed.app built ($PACKAGE_CONFIG), LSUIElement=true, LSMinimumSystemVersion=14.0, codesign verification passed"

if [ "$SNAPSHOT_CONFIG" = "debug" ] && [ "${REED_VERIFY_SKIP_BUILD:-0}" = "1" ]; then
    require_file "$ROOT/.build/debug/ReedSnapshots"
else
    if ! swift build -c "$SNAPSHOT_CONFIG" --product ReedSnapshots > "$ART/snapshots-build.log" 2>&1; then
        cat "$ART/snapshots-build.log" | tee -a "$LOG"
        record "snapshots: FAILED to build"
        exit 1
    fi
fi
if ! "$ROOT/.build/$SNAPSHOT_CONFIG/ReedSnapshots" "$ART" > "$ART/snapshots.log" 2>&1; then
    cat "$ART/snapshots.log" | tee -a "$LOG"
    record "snapshots: FAILED to render"
    exit 1
fi
cat "$ART/snapshots.log" >> "$LOG"
SNAPSHOT_NOTES=""
for image in insights.png coaching.png settings.png insights-light.png card.png card-dark.png card-why.png card-long.png card-multiline-long.png card-multiline-long-dark.png first-run.png first-run-granted.png; do
    require_file "$ART/$image"
    dims="$(sips -g pixelWidth -g pixelHeight "$ART/$image" 2>/dev/null | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{print w"x"h}')"
    SNAPSHOT_NOTES="$SNAPSHOT_NOTES $image=$dims"
done
record "snapshots:$SNAPSHOT_NOTES"

section "7/8 LaunchServices window, activation and hosted paste check"
LAUNCH_DIR="$ART/launch-window"
LAUNCH_HOME="$LAUNCH_DIR/home"
LAUNCH_TMP="$LAUNCH_DIR/tmp"
LAUNCH_STDOUT="$LAUNCH_DIR/app.stdout.log"
LAUNCH_STDERR="$LAUNCH_DIR/app.stderr.log"
OPEN_BIN="${REED_VERIFY_OPEN_BIN:-/usr/bin/open}"
PGREP_BIN="${REED_VERIFY_PGREP_BIN:-/usr/bin/pgrep}"
LSAPPINFO_BIN="${REED_VERIFY_LSAPPINFO_BIN:-/usr/bin/lsappinfo}"
WINDOW_PROBE="$ROOT/scripts/window-probe.py"
LAUNCH_PID=""
require_file "$WINDOW_PROBE"
PRE_PIDS="$("$PGREP_BIN" -x RefineReed 2>/dev/null || true)"
rm -rf "$LAUNCH_DIR"
mkdir -p "$LAUNCH_HOME" "$LAUNCH_TMP"

new_refine_pids() {
    local pids
    local pid
    pids="$("$PGREP_BIN" -x RefineReed 2>/dev/null || true)"
    if [ -z "$pids" ]; then
        return 0
    fi
    while IFS= read -r pid; do
        if [ -z "$pid" ]; then
            continue
        fi
        case " ${PRE_PIDS:-} " in
            *" $pid "*) continue ;;
        esac
        printf '%s\n' "$pid"
    done <<< "$pids"
}

app_activation_type() {
    local pid="$1"
    "$LSAPPINFO_BIN" info -app "$pid" 2>/dev/null \
        | sed -nE 's/.*type="([^"]+)".*/\1/p' | head -n 1 || true
}

cleanup_launch() {
    local pid
    local pids
    local extra
    local alive
    pids="${LAUNCH_PID:-}"
    extra="$(new_refine_pids 2>/dev/null || true)"
    if [ -n "$extra" ]; then
        pids="$(printf '%s\n%s\n' "$pids" "$extra" | sed '/^$/d' | sort -u)"
    fi
    if [ -z "$pids" ]; then
        return 0
    fi
    while IFS= read -r pid; do
        if [ -n "$pid" ]; then
            kill "$pid" 2>/dev/null || true
        fi
    done <<< "$pids"
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        alive=0
        while IFS= read -r pid; do
            if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
                alive=1
            fi
        done <<< "$pids"
        if [ "$alive" -eq 0 ]; then
            break
        fi
        sleep 0.1
    done
    while IFS= read -r pid; do
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            kill -9 "$pid" 2>/dev/null || true
        fi
    done <<< "$pids"
}
trap cleanup_launch EXIT

if ! HOME="$LAUNCH_HOME" CFFIXED_USER_HOME="$LAUNCH_HOME" TMPDIR="$LAUNCH_TMP" \
    REED_SKIP_AX_PROMPT=1 REED_SKIP_LOGIN_ITEM=1 \
    "$OPEN_BIN" -n \
    --env "HOME=$LAUNCH_HOME" \
    --env "CFFIXED_USER_HOME=$LAUNCH_HOME" \
    --env "TMPDIR=$LAUNCH_TMP" \
    --env "REED_SKIP_AX_PROMPT=1" \
    --env "REED_SKIP_LOGIN_ITEM=1" \
    --stdout "$LAUNCH_STDOUT" \
    --stderr "$LAUNCH_STDERR" \
    "$APP" > "$LAUNCH_DIR/open-launch.log" 2>&1; then
    cat "$LAUNCH_DIR/open-launch.log" | tee -a "$LOG"
    record "launch window: FAILED (LaunchServices open -n failed)"
    exit 1
fi
cat "$LAUNCH_DIR/open-launch.log" >> "$LOG"

for ((attempt = 0; attempt < 50; attempt++)); do
    LAUNCH_PID="$(new_refine_pids | sed -n '1p')"
    if [ -n "$LAUNCH_PID" ]; then
        break
    fi
    sleep 0.1
done
if [ -z "$LAUNCH_PID" ]; then
    cat "$LAUNCH_STDOUT" "$LAUNCH_STDERR" >> "$LOG" 2>/dev/null || true
    record "launch window: FAILED (no new RefineReed process within 5 seconds)"
    exit 1
fi

LAUNCH_ACTIVATION=""
for ((attempt = 0; attempt < 50; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    LAUNCH_ACTIVATION="$(app_activation_type "$LAUNCH_PID")"
    if [ "$LAUNCH_ACTIVATION" = "UIElement" ]; then
        break
    fi
    sleep 0.1
done
if [ "$LAUNCH_ACTIVATION" != "UIElement" ]; then
    cat "$LAUNCH_STDOUT" "$LAUNCH_STDERR" >> "$LOG" 2>/dev/null || true
    record "launch activation: FAILED (pid $LAUNCH_PID ApplicationType='${LAUNCH_ACTIVATION:-unknown}', expected UIElement background accessory app)"
    exit 1
fi
record "launch activation: ApplicationType=UIElement (background accessory app, hidden from Dock and Cmd-Tab)"

LAUNCH_WINDOW=""
for ((attempt = 0; attempt < 50; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    if LAUNCH_WINDOW="$(python3 "$WINDOW_PROBE" "$LAUNCH_PID" --min-width 700 --min-height 500 2>> "$LAUNCH_DIR/window-probe.log")"; then
        break
    fi
    LAUNCH_WINDOW=""
    sleep 0.1
done
if [ -z "$LAUNCH_WINDOW" ]; then
    cat "$LAUNCH_STDOUT" "$LAUNCH_STDERR" "$LAUNCH_DIR/window-probe.log" >> "$LOG" 2>/dev/null || true
    record "launch window: FAILED (pid $LAUNCH_PID had no on-screen layer-0 window >= 700x500 within 5 seconds)"
    exit 1
fi
record "launch window: $LAUNCH_WINDOW"

if ! "$OPEN_BIN" "$APP" > "$LAUNCH_DIR/open-reopen.log" 2>&1; then
    cat "$LAUNCH_DIR/open-reopen.log" | tee -a "$LOG"
    record "reopen window: FAILED (LaunchServices open failed)"
    exit 1
fi
cat "$LAUNCH_DIR/open-reopen.log" >> "$LOG"

REOPEN_WINDOW=""
for ((attempt = 0; attempt < 50; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    if REOPEN_WINDOW="$(python3 "$WINDOW_PROBE" "$LAUNCH_PID" --min-width 700 --min-height 500 2>> "$LAUNCH_DIR/window-probe.log")"; then
        break
    fi
    REOPEN_WINDOW=""
    sleep 0.1
done
REOPEN_NEW_PIDS="$(new_refine_pids | tr '\n' ' ' | sed 's/ $//')"
REOPEN_ALIVE="false"
if kill -0 "$LAUNCH_PID" 2>/dev/null; then
    REOPEN_ALIVE="true"
fi
if [ -z "$REOPEN_WINDOW" ] || [ "$REOPEN_ALIVE" != "true" ] || [ "$REOPEN_NEW_PIDS" != "$LAUNCH_PID" ]; then
    cat "$LAUNCH_STDOUT" "$LAUNCH_STDERR" "$LAUNCH_DIR/window-probe.log" >> "$LOG" 2>/dev/null || true
    record "reopen window: FAILED (same_pid=$LAUNCH_PID alive=$REOPEN_ALIVE new_pids='$REOPEN_NEW_PIDS' window='$REOPEN_WINDOW')"
    exit 1
fi
record "reopen window: same_pid=$LAUNCH_PID alive=true $REOPEN_WINDOW"
REOPEN_ACTIVATION="$(app_activation_type "$LAUNCH_PID")"
if [ "$REOPEN_ACTIVATION" != "UIElement" ]; then
    record "reopen activation: FAILED (pid $LAUNCH_PID ApplicationType='${REOPEN_ACTIVATION:-unknown}', expected UIElement)"
    exit 1
fi
record "reopen activation: ApplicationType=UIElement"
cleanup_launch
trap - EXIT

if [ "${GITHUB_ACTIONS:-}" = "true" ] && [ "${RUNNER_ENVIRONMENT:-}" = "github-hosted" ]; then
    PACKAGED_INTERACTION_LOG="$ART/packaged-interaction.log"
    if ! python3 "$ROOT/scripts/verify-packaged-interaction.py" --app "$APP" > "$PACKAGED_INTERACTION_LOG" 2>&1; then
        cat "$PACKAGED_INTERACTION_LOG" | tee -a "$LOG"
        record "hosted packaged paste: FAILED"
        exit 1
    fi
    cat "$PACKAGED_INTERACTION_LOG" | tee -a "$LOG"
    record "hosted packaged paste: $(grep -E '^interaction: ' "$PACKAGED_INTERACTION_LOG" | tail -1 | sed 's/^interaction: //')"
else
    record "hosted packaged paste: NOT RUN (requires ephemeral hosted VM; local clipboard untouched)"
fi

section "8/8 Idle memory evidence"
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
