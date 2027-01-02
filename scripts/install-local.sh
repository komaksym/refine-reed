#!/usr/bin/env bash
# Installs a CI-built Refine Reed into ~/Applications, re-signed with the stable
# local identity so the Accessibility grant survives future updates.
# No local Swift build runs. Usage: scripts/install-local.sh [ci-run-id]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

IDENTITY="${REED_LOCAL_SIGNING_IDENTITY:-Refine Reed Local Signing}"
DEST_DIR="${REED_INSTALL_DIR:-$HOME/Applications}"
DEST="$DEST_DIR/Refine Reed.app"
BUNDLE_ID="com.refinereed.app"

say() { printf 'install-local: %s\n' "$*"; }
fail() {
    printf 'install-local: FAIL: %s\n' "$*" >&2
    exit 1
}

RUN_ID="${1:-}"
if [ -z "$RUN_ID" ]; then
    git fetch --quiet origin main
    MAIN_SHA="$(git rev-parse origin/main)"
    RUN_ID="$(gh run list --branch main --workflow CI --status success --limit 20 \
        --json databaseId,headSha --jq ".[] | select(.headSha == \"$MAIN_SHA\") | .databaseId" | head -n1)"
    [ -n "$RUN_ID" ] || fail "no successful CI run for origin/main $MAIN_SHA yet"
fi
RUN_SHA="$(gh run view "$RUN_ID" --json headSha,conclusion --jq 'select(.conclusion == "success") | .headSha')"
[ -n "$RUN_SHA" ] || fail "CI run $RUN_ID did not succeed"
say "CI run $RUN_ID at $RUN_SHA"

KEYCHAIN="$(bash "$ROOT/scripts/local-signing-identity.sh")"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
gh run download "$RUN_ID" -n refine-reed-package -D "$WORK/artifact"
/usr/bin/ditto -x -k "$WORK/artifact/dist/Refine Reed.zip" "$WORK/unpacked"
STAGED="$WORK/unpacked/Refine Reed.app"
[ -d "$STAGED" ] || fail "artifact is missing Refine Reed.app"
/usr/bin/codesign --verify --deep --strict "$STAGED" || fail "CI artifact signature is invalid"

/usr/bin/codesign --force --deep --sign "$IDENTITY" --keychain "$KEYCHAIN" "$STAGED"
/usr/bin/codesign --verify --deep --strict "$STAGED" || fail "re-signed app failed verification"
REQUIREMENT="$(/usr/bin/codesign -d -r- "$STAGED" 2>&1 | sed -n 's/^designated => //p')"
case "$REQUIREMENT" in
    *"identifier \"$BUNDLE_ID\""*"certificate leaf"*) ;;
    *) fail "unexpected designated requirement: $REQUIREMENT" ;;
esac

if pgrep -x RefineReed >/dev/null; then
    pkill -x RefineReed || true
    for _ in $(seq 1 50); do
        pgrep -x RefineReed >/dev/null || break
        sleep 0.1
    done
    pgrep -x RefineReed >/dev/null && fail "running Refine Reed did not quit"
fi

mkdir -p "$DEST_DIR"
rm -rf "$DEST"
/usr/bin/ditto "$STAGED" "$DEST"
/usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
/usr/bin/codesign --verify --deep --strict "$DEST" || fail "installed app failed verification"
[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$DEST/Contents/Info.plist")" = "true" ] \
    || fail "LSUIElement is not true"

/usr/bin/open -g -j "$DEST" --args --background
PID=""
for _ in $(seq 1 50); do
    PID="$(pgrep -x RefineReed | head -n1 || true)"
    [ -n "$PID" ] && break
    sleep 0.1
done
[ -n "$PID" ] || fail "Refine Reed did not start"

say "installed $DEST from $RUN_SHA (pid $PID)"
say "designated requirement: $REQUIREMENT"
say "Accessibility stays granted across future installs signed with \"$IDENTITY\"."
