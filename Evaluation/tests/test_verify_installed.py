import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
VERIFY_INSTALLED = REPO_ROOT / "scripts" / "verify-installed.sh"
CI_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "ci.yml"


def write_executable(path, body):
    path.write_text(body, encoding="utf-8")
    path.chmod(0o755)


class InstalledAppWorkflowTest(unittest.TestCase):
    def test_ci_runs_fast_macos_26_job_on_pinned_macos_15_artifact(self):
        workflow = CI_WORKFLOW.read_text(encoding="utf-8")
        match = re.search(
            r"(?ms)^  installed-app:\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)",
            workflow,
        )
        self.assertIsNotNone(match, "ci.yml must define an installed-app job")
        job = match.group(1)

        self.assertRegex(job, r"(?m)^    needs: verify$")
        self.assertRegex(job, r"(?m)^    runs-on: macos-26$")
        timeout = re.search(r"(?m)^    timeout-minutes: (\d+)$", job)
        self.assertIsNotNone(timeout, "installed-app must set a short timeout")
        self.assertLessEqual(int(timeout.group(1)), 5)
        self.assertRegex(job, r"actions/checkout@[0-9a-f]{40}\b")
        self.assertRegex(job, r"(?m)^\s+persist-credentials: false$")
        self.assertRegex(job, r"actions/download-artifact@[0-9a-f]{40}\b")
        self.assertNotRegex(job, r"actions/([a-z-]+)@v\d")
        self.assertRegex(job, r"(?m)^\s+name: refine-reed-package$")
        self.assertRegex(job, r"(?m)^\s+path: downloaded-artifact$")
        self.assertIn(
            'bash scripts/verify-installed.sh "downloaded-artifact/dist/Refine Reed.zip"',
            job,
        )
        self.assertIn(
            'python3 scripts/verify-packaged-interaction.py --app "installed-verification/Refine Reed.app"',
            job,
        )
        self.assertNotIn("scripts/package.sh", job)
        self.assertNotIn("swift ", job)
        self.assertNotIn("secrets.", job)
        self.assertNotIn("tccutil", job)
        self.assertNotIn("TCC.db", job)


class VerifyInstalledScriptTest(unittest.TestCase):
    def run_verify_installed(self, env_overrides=None):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scripts = root / "scripts"
            bin_dir = root / "bin"
            state = root / "state"
            runner_temp = root / "runner-temp"
            for path in (scripts, bin_dir, state, runner_temp):
                path.mkdir(parents=True)

            self.assertTrue(
                VERIFY_INSTALLED.is_file(),
                "scripts/verify-installed.sh must exist",
            )
            verify_copy = scripts / "verify-installed.sh"
            verify_copy.write_text(VERIFY_INSTALLED.read_text(encoding="utf-8"), encoding="utf-8")
            verify_copy.chmod(0o755)

            write_executable(
                scripts / "window-probe.py",
                """#!/usr/bin/env python3
import os
import sys

state = os.environ["FAKE_STATE"]
pid = int(sys.argv[1])
if os.environ.get("FAKE_WINDOW_PROBE_FAIL") == "1":
    print("no on-screen window", file=sys.stderr)
    sys.exit(1)
try:
    os.kill(pid, 0)
except OSError:
    print(f"process {pid} is not running", file=sys.stderr)
    sys.exit(1)
if os.path.exists(os.path.join(state, "closed")):
    print(f"no on-screen layer-0 window for pid {pid}", file=sys.stderr)
    sys.exit(1)
print(
    f"pid={pid} layer=0 on_screen=true window_id=42 x=560 y=172 width=800 height=735"
)
""",
            )

            write_executable(
                bin_dir / "ditto",
                """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_STATE/ditto.log"
if [ "${FAKE_DITTO_FAIL:-0}" = "1" ]; then
    echo "fake ditto failed" >&2
    exit 1
fi
for last in "$@"; do :; done
app="$last/Refine Reed.app"
mkdir -p "$app/Contents/MacOS"
printf '#!/usr/bin/env bash\\nexit 0\\n' > "$app/Contents/MacOS/RefineReed"
chmod +x "$app/Contents/MacOS/RefineReed"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.refinereed.app</string>
<key>CFBundleExecutable</key><string>RefineReed</string>
</dict></plist>
PLIST
""",
            )

            write_executable(
                bin_dir / "codesign",
                """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_STATE/codesign.log"
if [ "${FAKE_CODESIGN_FAIL:-0}" = "1" ]; then
    echo "fake codesign: invalid signature" >&2
    exit 1
fi
""",
            )

            write_executable(
                bin_dir / "plistbuddy",
                """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_STATE/plistbuddy.log"
if [ "${FAKE_PLIST_FAIL:-0}" = "1" ]; then
    echo "fake plistbuddy failed" >&2
    exit 1
fi
printf 'com.refinereed.app\\n'
""",
            )

            write_executable(
                bin_dir / "lsappinfo",
                """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_STATE/lsappinfo.log"
for last in "$@"; do :; done
if ! kill -0 "$last" 2>/dev/null; then
    exit 1
fi
printf '"Refine Reed" ASN:0x0-0x1234:\\n'
printf '    bundleID="com.refinereed.app"\\n'
printf '    pid = %s token=[sess=1 pid=%s] type="%s" flavor=3 Version="1.0"\\n' \\
    "$last" "$last" "${FAKE_ACTIVATION_TYPE:-UIElement}"
""",
            )

            write_executable(
                bin_dir / "open",
                """#!/usr/bin/env bash
set -euo pipefail
mode="reopen"
if [ "${1:-}" = "-n" ]; then
    mode="launch"
fi
{
    printf 'MODE=%s\\n' "$mode"
    for arg in "$@"; do
        printf 'ARG=%s\\n' "$arg"
    done
} >> "$FAKE_STATE/open.log"
if [ "$mode" = "launch" ]; then
    if [ "${FAKE_OPEN_LAUNCH_FAIL:-0}" = "1" ]; then
        echo "fake open launch failed" >&2
        exit 1
    fi
    /bin/sleep 60 &
    printf '%s\\n' "$!" > "$FAKE_STATE/pid"
    printf '%s\\n' "$!" > "$FAKE_STATE/launched.pid"
    rm -f "$FAKE_STATE/closed"
else
    if [ "${FAKE_OPEN_REOPEN_FAIL:-0}" = "1" ]; then
        echo "fake open reopen failed" >&2
        exit 1
    fi
    if [ "${FAKE_REOPEN_NEW_PID:-0}" = "1" ]; then
        old="$(cat "$FAKE_STATE/pid" 2>/dev/null || true)"
        if [ -n "$old" ]; then
            kill "$old" 2>/dev/null || true
        fi
        /bin/sleep 60 &
        printf '%s\\n' "$!" > "$FAKE_STATE/pid"
    fi
    rm -f "$FAKE_STATE/closed"
fi
""",
            )

            write_executable(
                bin_dir / "pgrep",
                """#!/usr/bin/env bash
set -euo pipefail
if [ -s "$FAKE_STATE/pid" ]; then
    pid="$(cat "$FAKE_STATE/pid")"
    if kill -0 "$pid" 2>/dev/null; then
        printf '%s\\n' "$pid"
        exit 0
    fi
fi
exit 1
""",
            )

            write_executable(
                bin_dir / "osascript",
                """#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_STATE/osascript.log"
cat > "$FAKE_STATE/osascript.stdin"
printf '%s\\n' "${2:-}" > "$FAKE_STATE/closed.pid"
if [ "${FAKE_CLOSE_FAIL:-0}" = "1" ]; then
    echo "fake close failed" >&2
    exit 1
fi
if [ "${FAKE_CLOSE_NOOP:-0}" = "1" ]; then
    exit 0
fi
touch "$FAKE_STATE/closed"
""",
            )

            archive = root / "downloaded-artifact" / "dist" / "Refine Reed.zip"
            archive.parent.mkdir(parents=True)
            archive.write_bytes(b"fake zip bytes")

            env = os.environ.copy()
            env.update(
                {
                    "PATH": f"{bin_dir}:{env['PATH']}",
                    "GITHUB_ACTIONS": "true",
                    "RUNNER_ENVIRONMENT": "github-hosted",
                    "RUNNER_TEMP": str(runner_temp),
                    "FAKE_STATE": str(state),
                    "REED_VERIFY_DITTO_BIN": str(bin_dir / "ditto"),
                    "REED_VERIFY_CODESIGN_BIN": str(bin_dir / "codesign"),
                    "REED_VERIFY_PLIST_BUDDY_BIN": str(bin_dir / "plistbuddy"),
                    "REED_VERIFY_LSAPPINFO_BIN": str(bin_dir / "lsappinfo"),
                    "REED_VERIFY_OPEN_BIN": str(bin_dir / "open"),
                    "REED_VERIFY_PGREP_BIN": str(bin_dir / "pgrep"),
                    "REED_VERIFY_OSASCRIPT_BIN": str(bin_dir / "osascript"),
                    "REED_VERIFY_POLL_ATTEMPTS": "5",
                    "REED_VERIFY_POLL_INTERVAL": "0.01",
                }
            )
            if env_overrides:
                env.update({key: str(value) for key, value in env_overrides.items()})

            result = subprocess.run(
                ["bash", str(verify_copy), "downloaded-artifact/dist/Refine Reed.zip"],
                cwd=root,
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )

            def read(path):
                return path.read_text(encoding="utf-8") if path.exists() else ""

            launched_pid = read(state / "launched.pid").strip()
            data = {
                "result": result,
                "runner_temp": str(runner_temp),
                "ditto_log": read(state / "ditto.log"),
                "codesign_log": read(state / "codesign.log"),
                "plistbuddy_log": read(state / "plistbuddy.log"),
                "lsappinfo_log": read(state / "lsappinfo.log"),
                "open_log": read(state / "open.log"),
                "osascript_log": read(state / "osascript.log"),
                "osascript_script": read(state / "osascript.stdin"),
                "launched_pid": launched_pid,
                "closed_pid": read(state / "closed.pid").strip(),
            }
            if launched_pid:
                try:
                    os.kill(int(launched_pid), 0)
                    data["launched_alive"] = True
                except OSError:
                    data["launched_alive"] = False
            else:
                data["launched_alive"] = False
            return data

    def test_success_path_verifies_signed_app_policy_window_close_and_same_process_reopen(self):
        data = self.run_verify_installed()
        result = data["result"]

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("verify-installed: PASS", result.stdout)
        self.assertIn("activation policy: accessory", result.stdout)
        self.assertIn("visible window: pid=", result.stdout)
        self.assertIn("window closed: pid=", result.stdout)
        self.assertIn("reopen: same_pid=", result.stdout)
        self.assertIn("-x -k", data["ditto_log"])
        self.assertIn("--verify --deep --strict", data["codesign_log"])
        self.assertIn("Print :CFBundleIdentifier", data["plistbuddy_log"])
        self.assertIn("System Events", data["osascript_script"])
        self.assertIn("button 1 of window 1", data["osascript_script"])
        self.assertEqual(data["launched_pid"], data["closed_pid"])
        self.assertFalse(data["launched_alive"], "script must clean up the launched app process")

        open_lines = data["open_log"].splitlines()
        self.assertIn("MODE=launch", open_lines)
        self.assertIn("MODE=reopen", open_lines)
        self.assertEqual(open_lines.count("MODE=launch"), 1)
        self.assertEqual(open_lines.count("MODE=reopen"), 1)
        for expected_arg in (
            "ARG=--env",
            f"ARG=HOME={data['runner_temp']}/refine-reed-installed.",
            "ARG=CFFIXED_USER_HOME=",
            "ARG=TMPDIR=",
            "ARG=REED_SKIP_AX_PROMPT=1",
            "ARG=REED_SKIP_LOGIN_ITEM=1",
            "ARG=--stdout",
            "ARG=--stderr",
        ):
            self.assertTrue(
                any(line.startswith(expected_arg) for line in open_lines),
                f"missing isolated launch argument prefix {expected_arg!r} in {open_lines}",
            )
        launch_part, reopen_part = data["open_log"].split("MODE=reopen", 1)
        self.assertIn("ARG=-n", launch_part.splitlines())
        self.assertNotIn("ARG=--env", reopen_part)

    def test_refuses_to_run_outside_github_hosted_runner(self):
        data = self.run_verify_installed(
            {"GITHUB_ACTIONS": "", "RUNNER_ENVIRONMENT": "self-hosted"}
        )
        result = data["result"]

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("GitHub-hosted", result.stderr)
        self.assertEqual(data["ditto_log"], "")
        self.assertEqual(data["open_log"], "")
        self.assertEqual(data["osascript_log"], "")

    def test_invalid_signature_fails_before_launching(self):
        data = self.run_verify_installed({"FAKE_CODESIGN_FAIL": "1"})
        result = data["result"]

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("signature verification failed", result.stdout + result.stderr)
        self.assertIn("invalid signature", result.stdout + result.stderr)
        self.assertEqual(data["open_log"], "")
        self.assertEqual(data["osascript_log"], "")

    def test_non_accessory_activation_policy_fails(self):
        data = self.run_verify_installed({"FAKE_ACTIVATION_TYPE": "Foreground"})
        result = data["result"]

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("accessory activation policy", result.stdout + result.stderr)
        self.assertIn("Foreground", result.stdout + result.stderr)
        self.assertIn("MODE=launch", data["open_log"])
        self.assertNotIn("MODE=reopen", data["open_log"])
        self.assertEqual(data["osascript_log"], "")

    def test_window_must_actually_close_before_reopen(self):
        data = self.run_verify_installed({"FAKE_CLOSE_NOOP": "1"})
        result = data["result"]

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("window did not close", result.stdout + result.stderr)
        self.assertIn("MODE=launch", data["open_log"])
        self.assertNotIn("MODE=reopen", data["open_log"])

    def test_reopen_must_keep_same_process_and_show_visible_window(self):
        data = self.run_verify_installed({"FAKE_REOPEN_NEW_PID": "1"})
        result = data["result"]

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("same process", result.stdout + result.stderr)
        self.assertIn("MODE=reopen", data["open_log"])


if __name__ == "__main__":
    unittest.main()
