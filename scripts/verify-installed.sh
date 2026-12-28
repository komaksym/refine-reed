#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ "${GITHUB_ACTIONS:-}" != "true" ] || [ "${RUNNER_ENVIRONMENT:-}" != "github-hosted" ]; then
    printf 'verify-installed: FAIL: refusing to run outside a GitHub-hosted Actions runner (require GITHUB_ACTIONS=true and RUNNER_ENVIRONMENT=github-hosted)\n' >&2
    exit 2
fi

if [ "$#" -ne 1 ]; then
    printf 'usage: scripts/verify-installed.sh <signed-app-zip>\n' >&2
    exit 2
fi

ARCHIVE="$1"
case "$ARCHIVE" in
    /*) ;;
    *) ARCHIVE="$ROOT/$ARCHIVE" ;;
esac

RUNNER_TMP="${RUNNER_TEMP:-}"
if [ -z "$RUNNER_TMP" ] || [ ! -d "$RUNNER_TMP" ]; then
    printf 'verify-installed: FAIL: RUNNER_TEMP must point to an existing hosted-runner temp directory\n' >&2
    exit 1
fi

if [ ! -s "$ARCHIVE" ]; then
    printf 'verify-installed: FAIL: missing signed app zip: %s\n' "$ARCHIVE" >&2
    exit 1
fi

WORK="$(mktemp -d "$RUNNER_TMP/refine-reed-installed.XXXXXX")"
EXTRACT="$WORK/extracted"
APP="$EXTRACT/Refine Reed.app"
LOG_DIR="$WORK/logs"
HOME_DIR="$WORK/home"
TMP_DIR="$WORK/tmp"
mkdir -p "$EXTRACT" "$LOG_DIR" "$HOME_DIR" "$TMP_DIR"
LOG="$LOG_DIR/verify-installed.log"
: > "$LOG"

say() {
    printf '%s\n' "$*" | tee -a "$LOG"
}
fail() {
    printf 'verify-installed: FAIL: %s\n' "$*" | tee -a "$LOG" >&2
    exit 1
}

DITTO_BIN="${REED_VERIFY_DITTO_BIN:-/usr/bin/ditto}"
CODESIGN_BIN="${REED_VERIFY_CODESIGN_BIN:-/usr/bin/codesign}"
PLIST_BUDDY_BIN="${REED_VERIFY_PLIST_BUDDY_BIN:-/usr/libexec/PlistBuddy}"
LSAPPINFO_BIN="${REED_VERIFY_LSAPPINFO_BIN:-/usr/bin/lsappinfo}"
OPEN_BIN="${REED_VERIFY_OPEN_BIN:-/usr/bin/open}"
PGREP_BIN="${REED_VERIFY_PGREP_BIN:-/usr/bin/pgrep}"
OSASCRIPT_BIN="${REED_VERIFY_OSASCRIPT_BIN:-/usr/bin/osascript}"
WINDOW_PROBE="${REED_VERIFY_WINDOW_PROBE:-$ROOT/scripts/window-probe.py}"
POLL_ATTEMPTS="${REED_VERIFY_POLL_ATTEMPTS:-50}"
POLL_INTERVAL="${REED_VERIFY_POLL_INTERVAL:-0.1}"

say "Refine Reed installed app verification"
say "archive: $ARCHIVE"
say "runner: ${ImageOS:-unknown} ($RUNNER_ENVIRONMENT)"
say "isolated work directory: $WORK"

if ! "$DITTO_BIN" -x -k "$ARCHIVE" "$EXTRACT" > "$LOG_DIR/extract.log" 2>&1; then
    cat "$LOG_DIR/extract.log" | tee -a "$LOG" >&2
    fail "could not extract signed app zip"
fi
[ -d "$APP" ] || fail "extracted archive is missing Refine Reed.app at its root"
[ -x "$APP/Contents/MacOS/RefineReed" ] || fail "extracted app is missing executable Contents/MacOS/RefineReed"
[ -s "$APP/Contents/Info.plist" ] || fail "extracted app is missing Contents/Info.plist"
say "extracted: $APP"

if ! "$CODESIGN_BIN" --verify --deep --strict --verbose=2 "$APP" > "$LOG_DIR/codesign.log" 2>&1; then
    cat "$LOG_DIR/codesign.log" | tee -a "$LOG" >&2
    fail "code signature verification failed"
fi
cat "$LOG_DIR/codesign.log" | tee -a "$LOG"

BUNDLE_ID="$("$PLIST_BUDDY_BIN" -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>>"$LOG" || true)"
[ "$BUNDLE_ID" = "com.refinereed.app" ] || fail "unexpected bundle identifier: ${BUNDLE_ID:-missing}"
say "bundle: com.refinereed.app"

PRE_PIDS="$("$PGREP_BIN" -x RefineReed 2>/dev/null || true)"
LAUNCH_PID=""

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

window_for_pid() {
    python3 "$WINDOW_PROBE" "$1" --min-width 700 --min-height 500 2>> "$LOG_DIR/window-probe.log"
}

lsappinfo_field() {
    local pid="$1"
    local key="$2"
    "$LSAPPINFO_BIN" info -app "$pid" 2>/dev/null | sed -nE "s/.*${key}=\"([^\"]+)\".*/\1/p" | head -n 1
}

if ! HOME="$HOME_DIR" CFFIXED_USER_HOME="$HOME_DIR" TMPDIR="$TMP_DIR" \
    REED_SKIP_AX_PROMPT=1 REED_SKIP_LOGIN_ITEM=1 \
    "$OPEN_BIN" -n \
    --env "HOME=$HOME_DIR" \
    --env "CFFIXED_USER_HOME=$HOME_DIR" \
    --env "TMPDIR=$TMP_DIR" \
    --env "REED_SKIP_AX_PROMPT=1" \
    --env "REED_SKIP_LOGIN_ITEM=1" \
    --stdout "$LOG_DIR/app.stdout.log" \
    --stderr "$LOG_DIR/app.stderr.log" \
    "$APP" > "$LOG_DIR/open-launch.log" 2>&1; then
    cat "$LOG_DIR/open-launch.log" | tee -a "$LOG" >&2
    fail "LaunchServices open -n failed"
fi
cat "$LOG_DIR/open-launch.log" >> "$LOG"

for ((attempt = 0; attempt < POLL_ATTEMPTS; attempt++)); do
    LAUNCH_PID="$(new_refine_pids | sed -n '1p')"
    if [ -n "$LAUNCH_PID" ]; then
        break
    fi
    sleep "$POLL_INTERVAL"
done
if [ -z "$LAUNCH_PID" ]; then
    cat "$LOG_DIR/app.stdout.log" "$LOG_DIR/app.stderr.log" >> "$LOG" 2>/dev/null || true
    fail "no new RefineReed process appeared within 5 seconds"
fi

ACTIVATION_TYPE=""
for ((attempt = 0; attempt < POLL_ATTEMPTS; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    ACTIVATION_TYPE="$(lsappinfo_field "$LAUNCH_PID" type)"
    if [ "$ACTIVATION_TYPE" = "UIElement" ]; then
        break
    fi
    ACTIVATION_TYPE=""
    sleep "$POLL_INTERVAL"
done
if [ -z "$ACTIVATION_TYPE" ]; then
    ACTUAL_TYPE="$(lsappinfo_field "$LAUNCH_PID" type || true)"
    fail "pid $LAUNCH_PID did not register an accessory activation policy (expected UIElement, got '${ACTUAL_TYPE:-unknown}')"
fi
say "activation policy: accessory (pid=$LAUNCH_PID lsappinfo type=\"$ACTIVATION_TYPE\")"

WINDOW=""
for ((attempt = 0; attempt < POLL_ATTEMPTS; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    if WINDOW="$(window_for_pid "$LAUNCH_PID")"; then
        break
    fi
    WINDOW=""
    sleep "$POLL_INTERVAL"
done
if [ -z "$WINDOW" ]; then
    cat "$LOG_DIR/app.stdout.log" "$LOG_DIR/app.stderr.log" "$LOG_DIR/window-probe.log" >> "$LOG" 2>/dev/null || true
    fail "pid $LAUNCH_PID had no visible layer-0 window >= 700x500 within 5 seconds"
fi
say "visible window: $WINDOW"

if ! "$OSASCRIPT_BIN" - "$LAUNCH_PID" > "$LOG_DIR/close-window.log" 2>&1 <<'APPLESCRIPT'
on run argv
    set targetPID to (item 1 of argv) as integer
    tell application "System Events"
        tell (first application process whose unix id is targetPID)
            click button 1 of window 1
        end tell
    end tell
end run
APPLESCRIPT
then
    cat "$LOG_DIR/close-window.log" | tee -a "$LOG" >&2
    fail "could not close window via System Events close button"
fi
cat "$LOG_DIR/close-window.log" >> "$LOG"

CLOSED=false
for ((attempt = 0; attempt < POLL_ATTEMPTS; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    if ! window_for_pid "$LAUNCH_PID" >/dev/null; then
        CLOSED=true
        break
    fi
    sleep "$POLL_INTERVAL"
done
if [ "$CLOSED" != "true" ]; then
    cat "$LOG_DIR/app.stdout.log" "$LOG_DIR/app.stderr.log" "$LOG_DIR/window-probe.log" >> "$LOG" 2>/dev/null || true
    fail "window did not close after System Events close request (pid $LAUNCH_PID)"
fi
if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
    fail "pid $LAUNCH_PID exited when its window closed instead of staying available for LaunchServices reopen"
fi
CLOSED_PIDS="$(new_refine_pids | tr '\n' ' ' | sed 's/ $//')"
if [ "$CLOSED_PIDS" != "$LAUNCH_PID" ]; then
    fail "closing window changed running RefineReed processes (expected '$LAUNCH_PID', got '$CLOSED_PIDS')"
fi
say "window closed: pid=$LAUNCH_PID still running with no visible layer-0 window"

if ! "$OPEN_BIN" "$APP" > "$LOG_DIR/open-reopen.log" 2>&1; then
    cat "$LOG_DIR/open-reopen.log" | tee -a "$LOG" >&2
    fail "LaunchServices reopen failed"
fi
cat "$LOG_DIR/open-reopen.log" >> "$LOG"

REOPEN_WINDOW=""
for ((attempt = 0; attempt < POLL_ATTEMPTS; attempt++)); do
    if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
        break
    fi
    if REOPEN_WINDOW="$(window_for_pid "$LAUNCH_PID")"; then
        break
    fi
    REOPEN_WINDOW=""
    sleep "$POLL_INTERVAL"
done
REOPEN_PIDS="$(new_refine_pids | tr '\n' ' ' | sed 's/ $//')"
REOPEN_ALIVE="false"
if kill -0 "$LAUNCH_PID" 2>/dev/null; then
    REOPEN_ALIVE="true"
fi
if [ -z "$REOPEN_WINDOW" ] || [ "$REOPEN_ALIVE" != "true" ] || [ "$REOPEN_PIDS" != "$LAUNCH_PID" ]; then
    cat "$LOG_DIR/app.stdout.log" "$LOG_DIR/app.stderr.log" "$LOG_DIR/open-reopen.log" "$LOG_DIR/window-probe.log" >> "$LOG" 2>/dev/null || true
    fail "reopen did not keep the same process with a visible window (same_pid=$LAUNCH_PID alive=$REOPEN_ALIVE new_pids='$REOPEN_PIDS' window='$REOPEN_WINDOW')"
fi
say "reopen: same_pid=$LAUNCH_PID alive=true $REOPEN_WINDOW"

cleanup_launch
trap - EXIT
say "verify-installed: PASS"
