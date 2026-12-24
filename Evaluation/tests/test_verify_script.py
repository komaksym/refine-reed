import os
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
VERIFY_SH = REPO_ROOT / "scripts" / "verify.sh"

PASSING_HTTP = '✔ Suite "OpenRouter over mock HTTP" passed after 0.020 seconds.\n'
PASSING_E2E = '✔ Suite "NSTextView native E2E" passed after 1.400 seconds.\n'


def write_executable(path, body):
    path.write_text(body, encoding="utf-8")
    path.chmod(0o755)


class VerifyScriptTest(unittest.TestCase):
    def run_verify(
        self,
        test_output,
        test_status=0,
        skip_snapshot=None,
        window_probe_fail=None,
        open_fail=None,
    ):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "bin").mkdir()
            verify_copy = root / "scripts" / "verify.sh"
            verify_copy.write_text(VERIFY_SH.read_text(encoding="utf-8"), encoding="utf-8")
            verify_copy.chmod(0o755)
            write_executable(
                root / "scripts" / "window-probe.py",
                """#!/usr/bin/env python3
import os
import sys

pid = sys.argv[1]
if os.environ.get("FAKE_WINDOW_PROBE_FAIL"):
    print("no on-screen layer-0 window for pid " + pid, file=sys.stderr)
    sys.exit(1)
print(
    f"pid={pid} layer=0 on_screen=true window_id=42 x=560 y=172 width=800 height=735"
)
""",
            )
            write_executable(root / "scripts" / "lint.sh", "#!/usr/bin/env bash\nexit 0\n")
            write_executable(
                root / "scripts" / "package.sh",
                """#!/usr/bin/env bash
set -euo pipefail
APP="dist/Refine Reed.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/MacOS/RefineReed" <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
printf '{"phys_footprint_bytes": 10485760, "phys_footprint_mb": 10.0, "resident_size_bytes": 20971520, "resident_size_mb": 20.0, "gate_metric": "resident_size < 50 MB (task_vm_info.resident_size, RSS)", "limit_mb": 50.0, "passed": true, "watcher_started": true, "watcher_running": true, "status_item_created": true, "window_created": false, "ax_attachment_isolated": true, "accessibility_trusted": false}\\n' > "$2"
PROBE
chmod +x "$APP/Contents/MacOS/RefineReed"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RefineReed</string>
<key>CFBundleIdentifier</key><string>local.refine-reed.test</string>
<key>LSUIElement</key><false/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
/usr/bin/codesign --force --deep --sign - "$APP" >/dev/null 2>&1
""",
            )

            fixture = root / "swift-test-output.txt"
            fixture.write_text(test_output, encoding="utf-8")
            swift_log = root / "swift-invocations.log"
            fake_swift = root / "bin" / "swift"
            write_executable(
                fake_swift,
                """#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$FAKE_SWIFT_LOG"
if [ "$1" = "test" ]; then
    cat "$FAKE_TEST_OUTPUT"
    exit "${FAKE_TEST_STATUS:-0}"
fi
exit 0
""",
            )
            write_executable(
                root / "bin" / "xcrun",
                f"""#!/usr/bin/env bash
printf '%s\\n' "{fake_swift}"
""",
            )
            write_executable(
                root / "bin" / "git",
                """#!/usr/bin/env bash
if [ "$1 $2" = "rev-parse HEAD" ]; then
    echo 0123456789abcdef0123456789abcdef01234567
elif [ "$1 $2" = "branch --show-current" ]; then
    echo test-branch
else
    exec /usr/bin/git "$@"
fi
""",
            )
            write_executable(
                root / "bin" / "sips",
                """#!/usr/bin/env bash
printf '  pixelWidth: 1600\\n  pixelHeight: 1470\\n'
""",
            )
            write_executable(
                root / "bin" / "open",
                """#!/usr/bin/env bash
set -euo pipefail
mode="${FAKE_OPEN_FAIL:-}"
if [ "${1:-}" = "-n" ]; then
    if [ "$mode" = "launch" ]; then
        echo "fake open launch failed" >&2
        exit 1
    fi
    /bin/sleep 30 &
    printf '%s\\n' "$!" > "$FAKE_OPEN_PID_FILE"
else
    if [ "$mode" = "reopen" ]; then
        echo "fake open reopen failed" >&2
        exit 1
    fi
fi
exit 0
""",
            )
            write_executable(
                root / "bin" / "pgrep",
                """#!/usr/bin/env bash
set -euo pipefail
if [ -s "$FAKE_OPEN_PID_FILE" ]; then
    pid="$(cat "$FAKE_OPEN_PID_FILE")"
    if kill -0 "$pid" 2>/dev/null; then
        printf '%s\\n' "$pid"
        exit 0
    fi
fi
exit 1
""",
            )

            snapshots = root / ".build" / "release" / "ReedSnapshots"
            snapshots.parent.mkdir(parents=True)
            write_executable(
                snapshots,
                """#!/usr/bin/env bash
set -euo pipefail
for image in insights.png coaching.png settings.png insights-light.png card.png card-dark.png card-why.png card-long.png first-run.png first-run-granted.png; do
    if [ "$image" != "${FAKE_SKIP_SNAPSHOT:-}" ]; then
        printf 'png' > "$1/$image"
    fi
done
""",
            )
            write_executable(root / "bin" / "lsappinfo", """#!/bin/bash
[[ "$1" == info && "$2" == -app ]] || exit 1
echo 'type="Foreground"'
""")
            env = os.environ.copy()
            env.update(
                {
                    "PATH": f"{root / 'bin'}:{env['PATH']}",
                    "FAKE_SWIFT_LOG": str(swift_log),
                    "FAKE_TEST_OUTPUT": str(fixture),
                    "FAKE_TEST_STATUS": str(test_status),
                    "FAKE_SKIP_SNAPSHOT": skip_snapshot or "",
                    "FAKE_WINDOW_PROBE_FAIL": window_probe_fail or "",
                    "FAKE_OPEN_FAIL": open_fail or "",
                    "FAKE_OPEN_PID_FILE": str(root / "fake-open.pid"),
                    "REED_VERIFY_OPEN_BIN": str(root / "bin" / "open"),
                    "REED_VERIFY_PGREP_BIN": str(root / "bin" / "pgrep"),
                    "REED_VERIFY_LSAPPINFO_BIN": str(root / "bin" / "lsappinfo"),
                    "GITHUB_ACTIONS": "false",
                }
            )
            result = subprocess.run(
                ["bash", str(verify_copy)],
                cwd=root,
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
            artifacts = root / "artifacts" / "verification"
            summary = (artifacts / "summary.txt").read_text(encoding="utf-8")
            log = (artifacts / "verify.log").read_text(encoding="utf-8")
            invocations = swift_log.read_text(encoding="utf-8").splitlines()
            return result, summary, log, invocations

    def test_unfiltered_run_covers_new_suite_and_records_required_evidence(self):
        output = (
            '✔ Suite "Temporary verification probe" passed after 0.001 seconds.\n'
            + PASSING_HTTP
            + PASSING_E2E
            + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        )
        result, summary, log, invocations = self.run_verify(output)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("verify: PASS", result.stdout)
        self.assertIn("Test run with 96 tests in 14 suites passed", summary)
        self.assertIn('mock HTTP: ✔ Suite "OpenRouter over mock HTTP" passed', summary)
        self.assertIn('native NSTextView E2E: ✔ Suite "NSTextView native E2E" passed', summary)
        self.assertIn(
            "external AX: NOT RUN in verify.sh (run scripts/verify-ax.sh on a pre-trusted macOS host)",
            summary,
        )
        self.assertIn("card-dark.png=1600x1470", summary)
        self.assertIn("card-long.png=1600x1470", summary)
        self.assertIn("launch window: pid=", summary)
        self.assertIn("launch activation: ApplicationType=Foreground", summary)
        self.assertIn("width=800 height=735", summary)
        self.assertIn("reopen window: same_pid=", summary)
        self.assertIn("reopen activation: ApplicationType=Foreground", summary)
        self.assertIn("hosted packaged paste: NOT RUN", summary)
        self.assertIn("Temporary verification probe", log)

        test_runs = [line for line in invocations if line.startswith("test ")]
        self.assertEqual(test_runs, ["test --skip-build"])
        self.assertFalse(any("--filter" in line for line in invocations))
        build_tests = [line for line in invocations if line.startswith("build --build-tests")]
        self.assertEqual(len(build_tests), 1)
        self.assertIn("-Xswiftc -warnings-as-errors", build_tests[0])
        plain_builds = [
            line
            for line in invocations
            if line.startswith("build ")
            and "--build-tests" not in line
            and "-c release" not in line
        ]
        self.assertEqual(plain_builds, [])

    def test_failing_new_suite_fails_verification(self):
        output = (
            '✘ Suite "Temporary verification probe" failed after 0.001 seconds with 1 issue.\n'
            + PASSING_HTTP
            + PASSING_E2E
            + "✘ Test run with 96 tests in 14 suites failed after 1.401 seconds with 1 issue.\n"
        )
        result, summary, log, _ = self.run_verify(output, test_status=1)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("tests: FAILED (swift test --skip-build)", summary)
        self.assertIn("Temporary verification probe", log)
        self.assertNotIn("verify: PASS", result.stdout)

    def test_zero_tests_fail_verification(self):
        result, summary, log, _ = self.run_verify(
            "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.\n"
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("tests: FAILED (no tests executed)", summary)
        self.assertIn("zero tests executed", log)

    def test_missing_test_summary_fails_verification(self):
        result, summary, _, _ = self.run_verify("")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("tests: FAILED (no tests executed)", summary)

    def test_missing_mock_http_suite_fails_verification(self):
        output = PASSING_E2E + "✔ Test run with 10 tests in 2 suites passed after 1.401 seconds.\n"
        result, summary, _, _ = self.run_verify(output)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("mock HTTP: FAILED (OpenRouter over mock HTTP did not run or did not pass)", summary)

    def test_missing_nstextview_suite_fails_verification(self):
        output = PASSING_HTTP + "✔ Test run with 10 tests in 2 suites passed after 1.401 seconds.\n"
        result, summary, _, _ = self.run_verify(output)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("native NSTextView E2E: FAILED (NSTextView native E2E did not run or did not pass)", summary)

    def test_missing_card_dark_snapshot_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        result, _, log, _ = self.run_verify(output, skip_snapshot="card-dark.png")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("MISSING expected artifact:", log)
        self.assertIn("card-dark.png", log)

    def test_missing_card_long_snapshot_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        result, _, log, _ = self.run_verify(output, skip_snapshot="card-long.png")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("MISSING expected artifact:", log)
        self.assertIn("card-long.png", log)

    def test_missing_first_run_snapshot_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        for image in ("first-run.png", "first-run-granted.png"):
            with self.subTest(image=image):
                result, _, log, _ = self.run_verify(output, skip_snapshot=image)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("MISSING expected artifact:", log)
                self.assertIn(image, log)

    def test_missing_launch_window_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        result, summary, log, _ = self.run_verify(output, window_probe_fail="1")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("launch window: FAILED (pid", summary)
        self.assertIn("no on-screen layer-0 window >= 700x500", summary)
        self.assertIn("no on-screen layer-0 window for pid", log)

    def test_launch_open_failure_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        result, summary, log, _ = self.run_verify(output, open_fail="launch")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("launch window: FAILED (LaunchServices open -n failed)", summary)
        self.assertIn("fake open launch failed", log)

    def test_reopen_failure_fails_verification(self):
        output = PASSING_HTTP + PASSING_E2E + "✔ Test run with 96 tests in 14 suites passed after 1.401 seconds.\n"
        result, summary, log, _ = self.run_verify(output, open_fail="reopen")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("reopen window: FAILED (LaunchServices open failed)", summary)
        self.assertIn("fake open reopen failed", log)


if __name__ == "__main__":
    unittest.main()
