#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

ART="$ROOT/artifacts/ax-verification"
LOG="$ART/verify-ax.log"
SWIFT_LOG="$ART/swift-test.log"
HELPER_SRC="$ROOT/scripts/fixtures/SyntheticAXEditor/main.swift"
HELPER_PLIST="$ROOT/scripts/fixtures/SyntheticAXEditor/Info.plist"
APP="$ART/fixture/SyntheticAXEditor.app"
HELPER="$APP/Contents/MacOS/SyntheticAXEditor"
EVIDENCE="$ART/evidence"
READY="$ART/helper-control-ready.json"

rm -rf "$ART"
mkdir -p "$ART/fixture" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EVIDENCE"
: > "$LOG"

say() {
    printf '%s\n' "$*" | tee -a "$LOG"
}
fail() {
    printf 'verify-ax: FAIL: %s\n' "$*" | tee -a "$LOG" >&2
    exit 1
}

say "Refine Reed native cross-process AX verification"
say "pwd: $(pwd)"
say "commit: $(git rev-parse HEAD)"
say "branch: $(git branch --show-current)"

[ -f "$HELPER_SRC" ] || fail "missing synthetic editor source: $HELPER_SRC"
[ -f "$HELPER_PLIST" ] || fail "missing synthetic editor Info.plist: $HELPER_PLIST"

SWIFT_BIN="$(xcrun --find swift 2>/dev/null || command -v swift)"
TOOLCHAIN_DIR="$(cd "$(dirname "$SWIFT_BIN")/.." && pwd)"
PLUGIN_DIR="$TOOLCHAIN_DIR/lib/swift/host/plugins/testing"
TEST_FLAGS=(-Xswiftc -warnings-as-errors)
if [ -f "$PLUGIN_DIR/libTestingMacros.dylib" ]; then
    TEST_FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR")
fi

say ""
say "== 1/4 Build synthetic native editor fixture =="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if ! xcrun swiftc -swift-version 5 -warnings-as-errors -framework AppKit -framework WebKit "$HELPER_SRC" -o "$HELPER" >> "$LOG" 2>&1; then
    tail -n 60 "$LOG" >&2
    fail "synthetic editor helper failed to compile"
fi
cp "$HELPER_PLIST" "$APP/Contents/Info.plist"
if ! /usr/bin/plutil -lint "$APP/Contents/Info.plist" >> "$LOG" 2>&1; then
    fail "synthetic editor Info.plist is invalid"
fi
if ! /usr/bin/codesign --force --deep --sign - "$APP" >> "$LOG" 2>&1; then
    fail "synthetic editor ad-hoc signing failed"
fi
say "helper: $HELPER"

say ""
say "== 2/4 Headless loopback control self-test =="
rm -f "$READY"
"$HELPER" --control-only --ready-file "$READY" > "$ART/helper-control.log" 2>&1 &
HELPER_PID=$!
cleanup_helper() {
    if kill -0 "$HELPER_PID" 2>/dev/null; then
        kill "$HELPER_PID" 2>/dev/null || true
        wait "$HELPER_PID" 2>/dev/null || true
    fi
}
trap cleanup_helper EXIT

for ((attempt = 0; attempt < 100; attempt++)); do
    if [ -s "$READY" ]; then break; fi
    if ! kill -0 "$HELPER_PID" 2>/dev/null; then
        fail "control-only helper exited before ready: $(cat "$ART/helper-control.log" 2>/dev/null || true)"
    fi
    sleep 0.05
done
[ -s "$READY" ] || fail "control-only helper did not write its ready file"

CONTROL_PORT="$(python3 - "$READY" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["bind_port"])
PY
)"
[ -n "$CONTROL_PORT" ] || fail "control-only helper did not report a port"

STATE_JSON="$(python3 - "$CONTROL_PORT" <<'PY'
import sys
import urllib.request

opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
with opener.open(f"http://127.0.0.1:{sys.argv[1]}/state", timeout=2) as response:
    print(response.read().decode("utf-8"))
PY
)" || fail "control-only helper did not answer on 127.0.0.1:$CONTROL_PORT"

python3 - "$READY" "$STATE_JSON" "$HELPER_PID" <<'PY'
import json
import sys

ready = json.load(open(sys.argv[1], "r", encoding="utf-8"))
state = json.loads(sys.argv[2])
pid = int(sys.argv[3])
assert ready["pid"] == pid == state["pid"], (ready, state, pid)
assert ready["mode"] == state["mode"] == "control-only", (ready, state)
assert ready["bind_host"] == state["bind_host"] == "127.0.0.1", (ready, state)
assert ready["bind_port"] == state["bind_port"], (ready, state)
assert ready["bundle_id"] == "com.refinereed.fixture.SyntheticAXEditor", ready
PY

if command -v lsof >/dev/null 2>&1; then
    LSOF_OUT="$(lsof -nP -iTCP -sTCP:LISTEN -a -p "$HELPER_PID" 2>/dev/null || true)"
    printf '%s\n' "$LSOF_OUT" >> "$LOG"
    printf '%s\n' "$LSOF_OUT" | grep -q "127\\.0\\.0\\.1:$CONTROL_PORT" \
        || fail "helper listener is not bound to 127.0.0.1:$CONTROL_PORT"
    if printf '%s\n' "$LSOF_OUT" | awk 'NR > 1 && $0 !~ /127\.0\.0\.1:/ { found = 1 } END { exit found ? 0 : 1 }'; then
        fail "helper listener is exposed beyond loopback"
    fi
fi

cleanup_helper
trap - EXIT
say "control-only loopback listener verified on 127.0.0.1:$CONTROL_PORT"

say ""
say "== 3/4 Accessibility prerequisites =="
AQUA_MANAGER="$(launchctl managername 2>/dev/null || true)"
say "launchctl managername: ${AQUA_MANAGER:-unknown}"
if [ "$AQUA_MANAGER" != "Aqua" ]; then
    fail "AX PREREQUISITE UNMET: no Aqua GUI session (launchd manager '${AQUA_MANAGER:-unknown}'). Run this harness in a logged-in dedicated macOS VM or pre-trusted test session."
fi
say "note: Accessibility trust is checked by the swift test runner; this script never grants or changes TCC permissions."

say ""
say "== 4/4 External synthetic native editor AX integration =="
set +e
AX_TEST_ARGS=("${TEST_FLAGS[@]}")
if [ "${REED_AX_SKIP_BUILD:-0}" = "1" ]; then
    AX_TEST_ARGS=(--skip-build)
fi
REED_AX_FIXTURE_EXECUTABLE="$HELPER" REED_AX_EVIDENCE_DIR="$EVIDENCE" \
    swift test "${AX_TEST_ARGS[@]}" --filter ExternalEditorTests > "$SWIFT_LOG" 2>&1
TEST_STATUS=$?
set -e
cat "$SWIFT_LOG" >> "$LOG"

if [ "$TEST_STATUS" -ne 0 ]; then
    PREREQ="$(grep -m1 -o 'AX PREREQUISITE UNMET:.*' "$SWIFT_LOG" || true)"
    if [ -n "$PREREQ" ]; then
        say "verify-ax: FAIL: $PREREQ"
    else
        tail -n 60 "$SWIFT_LOG" >&2
        say "verify-ax: FAIL: ExternalEditorTests exited with status $TEST_STATUS"
    fi
    exit 1
fi

SUMMARY="$(grep -E 'Test run with' "$SWIFT_LOG" | tail -1 || true)"
say "swift test: ${SUMMARY:-passed}"

MISSING_EVIDENCE=0
for name in happy-path stale-focus existing-field on-demand-trigger; do
    if [ ! -s "$EVIDENCE/$name.json" ]; then
        say "verify-ax: FAIL: missing evidence artifact $name.json; AX tests were skipped or did not run"
        MISSING_EVIDENCE=1
    fi
done
if [ "$MISSING_EVIDENCE" -ne 0 ]; then
    exit 1
fi

EVIDENCE_SUMMARY="$(python3 - "$EVIDENCE" <<'PY'
import json
import pathlib
import sys

base = pathlib.Path(sys.argv[1])
happy = json.loads((base / "happy-path.json").read_text(encoding="utf-8"))
stale = json.loads((base / "stale-focus.json").read_text(encoding="utf-8"))
existing = json.loads((base / "existing-field.json").read_text(encoding="utf-8"))
on_demand = json.loads((base / "on-demand-trigger.json").read_text(encoding="utf-8"))

assert happy["editor_pid"] != happy["test_pid"], happy
assert happy["bundle_id"] == "com.refinereed.fixture.SyntheticAXEditor", happy
assert happy["field_id"].startswith(f"{happy['editor_pid']}:"), happy
assert happy["requests_after_typing"] == 0, happy
assert happy["server_requests"] == 1, happy
assert happy["echo_no_reupload"] is True, happy
assert happy["echo_field_changes"] == 0, happy
assert happy["applied_edit_count"] == 3, happy
assert happy["history_records"] == 1, happy
assert happy["applied_text"] == "Wczoraj poszedłem do sklepu i kupiłem kawę.", happy
assert happy["helper_text_after"] == happy["applied_text"], happy
assert happy["helper_selection_after"] == happy["applied_selection"], happy
assert happy["helper_is_active"] is False, happy

assert stale["server_requests"] == 1, stale
assert stale["history_records"] == 0, stale
assert stale["applied_count"] == 0, stale
assert stale["field_b_after"] == "", stale
assert stale["field_a_after"] == "Wczoraj poszłem do sklepu.", stale
assert stale["focused_field_after"] == "b", stale
assert stale["helper_is_active"] is False, stale

assert existing["requests_before_edit"] == 0, existing
assert existing["requests_after_typing"] == 0, existing
assert existing["requests_after_trigger"] == 1, existing
assert existing["edited_text"] != existing["initial_text"], existing
assert existing["helper_is_active"] is False, existing

assert on_demand["original"] == "my nama is maksym", on_demand
assert on_demand["requests_after_typing"] == 0, on_demand
assert on_demand["text_after_trigger"] == "my nama is maksym", on_demand
assert on_demand["text_after_tab"] == "My name is Maksym.", on_demand
assert on_demand["triggered_by_hotkey"] is True, on_demand
assert on_demand["applied_by_hotkey"] is True, on_demand
assert on_demand["checking_phase_observed"] is True, on_demand
assert on_demand["card_visible_while_suggesting"] is True, on_demand
assert on_demand["server_requests"] == 1, on_demand
assert on_demand["helper_is_active"] is False, on_demand

print(
    "evidence: happy_pid={} test_pid={} requests={} typing_requests={} stale_requests={} existing_before={} existing_after_typing={} existing_after_trigger={} on_demand_triggered={} on_demand_applied={} echo_field_changes={}".format(
        happy["editor_pid"],
        happy["test_pid"],
        happy["server_requests"],
        happy["requests_after_typing"],
        stale["server_requests"],
        existing["requests_before_edit"],
        existing["requests_after_typing"],
        existing["requests_after_trigger"],
        on_demand["triggered_by_hotkey"],
        on_demand["applied_by_hotkey"],
        happy["echo_field_changes"],
    )
)
PY
)"
say "$EVIDENCE_SUMMARY"

{
    echo "verify-ax: PASS"
    echo "timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "commit: $(git rev-parse HEAD)"
    echo "branch: $(git branch --show-current)"
    echo "evidence: $EVIDENCE"
} | tee -a "$LOG"
say "logs: $LOG"
