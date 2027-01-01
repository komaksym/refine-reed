import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
RUNNER = REPO_ROOT / "scripts" / "run-polish-benchmark.py"


def write_helper(directory: Path, body: str) -> Path:
    helper = directory / "fake-benchmark-helper"
    helper.write_text(f"#!/usr/bin/env python3\n{body}\n", encoding="utf-8")
    helper.chmod(0o755)
    return helper


def clean_ci_env() -> dict[str, str]:
    return {
        key: value
        for key, value in os.environ.items()
        if key not in {"CI", "GITHUB_ACTIONS"}
    }


class BenchmarkRunnerGuardTests(unittest.TestCase):
    def run_runner(self, arguments, env=None, helper=None, timeout=10):
        command = [sys.executable, str(RUNNER), *arguments]
        if helper is not None:
            command[2:2] = ["--helper", str(helper)]
        return subprocess.run(
            command,
            cwd=REPO_ROOT,
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
        )

    def test_runner_refuses_local_and_defaults_to_dry_run_on_hosted_ci(self):
        refused = self.run_runner(["--dry-run"], env=clean_ci_env(), timeout=5)
        self.assertEqual(refused.returncode, 2)
        self.assertIn("hosted", refused.stderr.lower())

        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "invocation.json"
            helper = write_helper(
                Path(tmp),
                """import json
import os
import sys
from pathlib import Path
Path(os.environ["FAKE_HELPER_LOG"]).write_text(
    json.dumps({"argv": sys.argv[1:], "cwd": os.getcwd()}),
    encoding="utf-8",
)""",
            )
            env = clean_ci_env()
            env["GITHUB_ACTIONS"] = "true"
            env["RUNNER_ENVIRONMENT"] = "github-hosted"
            env["FAKE_HELPER_LOG"] = str(log_path)
            completed = self.run_runner([], env=env, helper=helper, timeout=5)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            invocation = json.loads(log_path.read_text(encoding="utf-8"))

        self.assertIn("--dry-run", invocation["argv"])
        self.assertEqual(invocation["argv"][-2:], ["--root", str(REPO_ROOT)])
        self.assertEqual(Path(invocation["cwd"]).resolve(), REPO_ROOT.resolve())


if __name__ == "__main__":
    unittest.main()
