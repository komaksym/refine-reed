# Idle memory report

## Goal and gate

Keep Refine Reed as a native Swift menu bar app and hold the real idle path to
`task_vm_info.resident_size` under 50 MB. `phys_footprint` stays recorded as a
separate observation, not as the gate.

## Baseline (`a75f7cd`, restored from `1b5743a`)

- Initial `--idle-probe`: resident_size 70.28 MB, phys_footprint 12.52 MB
  (user-cited baseline: 70.42 / 12.75 MB).
- The old probe gated on `phys_footprint < 50`, reported `passed: true`, and
  left `watcher_started: false` because probe mode skipped the real startup
  path.
- `a75f7cd` was committed separately so the fixes below can be cherry-picked.

## Fixes (`949faef`)

- `ReedMemoryMetrics.sample()` returns `nil` on `task_info` failure; the probe
  fails closed instead of passing with zero bytes.
- `IdleProbeReport` gates on `resident_size < 50 MB`, records footprint
  separately, and records watcher/status-item/window/AX-isolation facts.
- Probe mode runs the same watcher start and timers as normal launch, and
  `verify.sh` runs the packaged `Refine Reed.app` in an isolated temporary
  home (`HOME`, `CFFIXED_USER_HOME`, `TMPDIR`) with no private data access,
  login-item changes, foreground window, or network setup.
- Idle startup now defers History/AppModel/SwiftUI window, `URLSession`
  creation, the wavy overlay panel, the key monitor, Keychain read, and
  login-item query until interaction. Scheduled coaching generation and the
  watcher/card behavior remain intact.
- Tests were written first in `Tests/ReedTests/IdleMemoryProbeTests.swift`
  and added to `scripts/verify.sh`.

## Measured result

Packaged isolated probe (`dist/Refine Reed.app/Contents/MacOS/RefineReed`):

```sh
scripts/package.sh
TMP="$(mktemp -d)"
mkdir -p "$TMP/home" "$TMP/tmp"
HOME="$TMP/home" CFFIXED_USER_HOME="$TMP/home" TMPDIR="$TMP/tmp" \
  "dist/Refine Reed.app/Contents/MacOS/RefineReed" --idle-probe "$TMP/idle-rss.json"
cat "$TMP/idle-rss.json"
```

- Resident_size: 67.19 to 72.63 MB across repeated runs (typical warm run
  72.3 MB). Phys_footprint: 12.74 to 13.17 MB.
- `status_item_created: true`, `window_created: false`,
  `watcher_started: true`, `watcher_running: true`,
  `accessibility_trusted: false`, `ax_attachment_isolated: true`.
- `passed: false`; probe exits 1. The honest resident gate remains red.

Verification run from a clean checkout of `949faef`:

- lint passed (in an isolated copy with the branch's pre-existing `.github`
  divergence from `3197e36` removed; see base issue below)
- typecheck passed with warnings as errors
- 99 tests passed in 14 suites (including 4 new idle-probe gate tests)
- package, codesign, snapshots passed
- packaged idle probe: resident_size 72.36 MB, phys_footprint 12.88 MB,
  watcher_started=true, status_item=true, window_created=false, passed=false

Reproduce the tests:

```sh
SWIFT_BIN="$(xcrun --find swift)"
PLUGIN_DIR="$(cd "$(dirname "$SWIFT_BIN")/.." && pwd)/lib/swift/host/plugins/testing"
swift test -Xswiftc -warnings-as-errors -Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR" --filter IdleMemoryProbeTests
```

Base issue: on this branch `scripts/lint.sh` already fails the protected-path
check for `.github/pull_request_template.md` and `.github/workflows/ci.yml`
relative to `3197e36`; those files were not modified by this work.

## Unavoidable floor on this host

Host: macOS 27.2.1 (26B131), arm64, Swift 6.4.2.

Minimal packaged Swift/AppKit probes compiled against the same SDK measured:

| Probe | resident_size | phys_footprint |
| --- | ---: | ---: |
| `NSApplication.shared` + accessory policy, no run loop | 31.20 MB | 6.97 MB |
| `CFRunLoopRun` only (no AppKit event dispatching) | 31.20 MB | 6.97 MB |
| `NSStatusItem` + `CFRunLoopRun`, no `NSApplication.run` | 40.42 MB | 11.33 MB |
| `NSApplication.run`, no status item | 56.98 MB | 8.16 MB |
| `NSStatusItem` + `NSApplication.run` | 67.45 MB | 12.25 MB |

The first `NSApplication.nextEvent` call (required for a functional menu bar
item and normal event handling) causes AppKit on macOS 27 to load
`WritingToolsUI` and its transitive graph (SwiftUI, AppIntents, WebKit and
others); `DYLD_PRINT_LIBRARIES=1` shows the load starting at that point.
`resident_size` counts those shared framework pages. The menu-bar floor is
about 67 MB, and even a bare event loop without a status item is about 57 MB,
both above 50 MB. The app now sits at that floor within run-to-run noise; no
honest app-level change can get below 50 MB on this OS without dropping the
menu bar/event loop or changing a system-wide Writing Tools setting.
