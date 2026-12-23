import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURE_SUITE = REPO_ROOT / "Evaluation" / "PolishBenchmark" / "FixtureSuite.swift"
BENCHMARK_CLI = REPO_ROOT / "Evaluation" / "PolishBenchmark" / "BenchmarkCLI.swift"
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


class DeterministicFixtureRootTests(unittest.TestCase):
    def test_fixture_paths_use_explicit_root_or_cwd_without_ancestor_search(self):
        source = FIXTURE_SUITE.read_text(encoding="utf-8")

        for forbidden in (
            "appendAncestors",
            "deletingLastPathComponent",
            "Bundle.main",
            "while true",
        ):
            self.assertNotIn(forbidden, source)
        self.assertIn("currentDirectoryPath", source)
        self.assertIn("static func discover(root: URL? = nil)", source)

    def test_cli_exposes_explicit_root_for_deterministic_discovery(self):
        source = BENCHMARK_CLI.read_text(encoding="utf-8")

        self.assertIn('case "--root":', source)
        self.assertIn("BenchmarkPaths.discover(root: options.root)", source)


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

    def test_runner_refuses_local_execution_without_explicit_opt_in(self):
        completed = self.run_runner(["--dry-run"], env=clean_ci_env(), timeout=5)

        self.assertEqual(completed.returncode, 2)
        self.assertIn("hosted", completed.stderr.lower())

    def test_runner_defaults_to_dry_run_with_deterministic_root_under_hosted_ci(self):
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
        self.assertEqual(
            invocation["argv"][-2:],
            ["--root", str(REPO_ROOT)],
        )
        self.assertEqual(Path(invocation["cwd"]).resolve(), REPO_ROOT.resolve())

    def test_generic_ci_flag_does_not_authorize_local_execution(self):
        env = clean_ci_env()
        env["CI"] = "true"
        with tempfile.TemporaryDirectory() as tmp:
            helper = write_helper(Path(tmp), "raise SystemExit(1)")
            result = self.run_runner(["--dry-run"], env=env, helper=helper)
        self.assertIn("refusing", result.stderr)

    def test_runner_kills_helper_after_timeout(self):
        with tempfile.TemporaryDirectory() as tmp:
            helper = write_helper(Path(tmp), "import time\ntime.sleep(10)")
            started = time.monotonic()

            completed = self.run_runner(
                ["--local", "--timeout", "0.4", "--rss-mb", "512", "--dry-run"],
                env=clean_ci_env(),
                helper=helper,
                timeout=5,
            )
            elapsed = time.monotonic() - started

        self.assertEqual(completed.returncode, 124, completed.stderr)
        self.assertIn("timeout", completed.stderr.lower())
        self.assertLess(elapsed, 4.0)

    def test_runner_kills_helper_after_rss_cap_is_exceeded(self):
        with tempfile.TemporaryDirectory() as tmp:
            helper = write_helper(Path(tmp), "import time\ntime.sleep(10)")

            completed = self.run_runner(
                ["--local", "--timeout", "5", "--rss-mb", "1", "--dry-run"],
                env=clean_ci_env(),
                helper=helper,
                timeout=5,
            )

        self.assertEqual(completed.returncode, 125, completed.stderr)
        self.assertIn("rss", completed.stderr.lower())


if __name__ == "__main__":
    unittest.main()
