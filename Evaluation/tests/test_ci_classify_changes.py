import importlib.util
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "ci-classify-changes.py"
SPEC = importlib.util.spec_from_file_location("ci_classify_changes", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(MODULE)


class CIClassifyChangesTests(unittest.TestCase):
    def test_docs_only_skips_ci(self):
        result = MODULE.classify(
            [
                "README.md",
                "docs/adr/0003-fast-three-layer-verification-pyramid.md",
                ".github/pull_request_template.md",
            ],
            event_name="pull_request",
        )
        self.assertFalse(result["run_ci"])
        self.assertFalse(result["run_release"])

    def test_workflow_change_runs_ci_and_release_on_pr_and_push(self):
        for event in ("pull_request", "push"):
            result = MODULE.classify([".github/workflows/ci.yml"], event_name=event)
            self.assertTrue(result["run_ci"], event)
            self.assertTrue(result["run_release"], event)

    def test_app_code_pr_runs_debug_only_while_main_push_runs_release(self):
        pr = MODULE.classify(
            ["Sources/ReedCore/TextDiff.swift"], event_name="pull_request"
        )
        self.assertTrue(pr["run_ci"])
        self.assertFalse(pr["run_release"])

        push = MODULE.classify(["Sources/ReedCore/TextDiff.swift"], event_name="push")
        self.assertTrue(push["run_ci"])
        self.assertTrue(push["run_release"])

    def test_packaging_script_change_runs_release_in_pr(self):
        for path in (
            "scripts/package.sh",
            "scripts/verify-installed.sh",
            "scripts/verify-packaged-interaction.swift",
            "scripts/verify-packaged-interaction.py",
            "scripts/window-probe.py",
            "scripts/local-signing-identity.sh",
        ):
            pr = MODULE.classify([path], event_name="pull_request")
            self.assertTrue(pr["run_ci"], path)
            self.assertTrue(pr["run_release"], path)

    def test_test_only_change_skips_release_on_main_push(self):
        push = MODULE.classify(
            ["Tests/ReedTests/HistoryStoreTests.swift"], event_name="push"
        )
        self.assertTrue(push["run_ci"])
        self.assertFalse(push["run_release"])

    def test_electron_verifier_or_fixture_change_runs_mac_ci(self):
        for path in (
            "scripts/verify-electron-lexical.swift",
            "scripts/fixtures/ElectronLexicalEditor/renderer.mjs",
            "scripts/fixtures/ElectronLexicalEditor/main.mjs",
            "scripts/fixtures/ElectronLexicalEditor/package-lock.json",
        ):
            for event in ("pull_request", "push"):
                result = MODULE.classify([path], event_name=event)
                self.assertTrue(result["run_ci"], f"{event}:{path}")

    def test_unknown_file_fails_safe_to_running_ci(self):
        pr = MODULE.classify(["some-new-config.json"], event_name="pull_request")
        self.assertTrue(pr["run_ci"])
        self.assertFalse(pr["run_release"])

    def test_missing_diff_or_dispatch_fails_closed(self):
        missing = MODULE.classify([], event_name="push", diff_available=False)
        self.assertTrue(missing["run_ci"])
        self.assertTrue(missing["run_release"])

        dispatch = MODULE.classify(
            [], event_name="workflow_dispatch", diff_available=True
        )
        self.assertTrue(dispatch["run_ci"])
        self.assertTrue(dispatch["run_release"])

    def test_gate_logic_rejects_failures_cancellations_and_unexpected_skips(self):
        self.assertTrue(MODULE.gate_passes("success", "false", "skipped")[0])
        self.assertTrue(MODULE.gate_passes("success", "true", "success")[0])

        self.assertFalse(MODULE.gate_passes("failure", "false", "skipped")[0])
        self.assertFalse(MODULE.gate_passes("cancelled", "false", "skipped")[0])
        self.assertFalse(MODULE.gate_passes("success", "true", "skipped")[0])
        self.assertFalse(MODULE.gate_passes("success", "true", "failure")[0])
        self.assertFalse(MODULE.gate_passes("success", "true", "cancelled")[0])
        self.assertFalse(MODULE.gate_passes("success", "false", "success")[0])
        self.assertFalse(MODULE.gate_passes("success", "", "skipped")[0])

    def test_rename_from_sources_to_docs_runs_ci(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)

            def git(*args: str) -> str:
                return subprocess.check_output(
                    ["git", *args], cwd=repo, text=True
                ).strip()

            git("init", "-b", "main")
            git("config", "user.name", "Test User")
            git("config", "user.email", "test@example.com")
            git("config", "diff.renames", "true")

            source_file = repo / "Sources" / "Moved.swift"
            source_file.parent.mkdir(parents=True)
            source_file.write_text(
                'public func greeting() -> String { "hello" }\n', encoding="utf-8"
            )
            git("add", "Sources/Moved.swift")
            git("commit", "-m", "add source file")
            base = git("rev-parse", "HEAD")

            doc_file = repo / "docs" / "Moved.swift"
            doc_file.parent.mkdir(parents=True)
            git("mv", "Sources/Moved.swift", "docs/Moved.swift")
            git("commit", "-m", "move source file into docs")
            head = git("rev-parse", "HEAD")

            previous_cwd = os.getcwd()
            try:
                os.chdir(repo)
                paths, available = MODULE.git_changed_files(base, head)
            finally:
                os.chdir(previous_cwd)

        pr = MODULE.classify(paths, event_name="pull_request", diff_available=available)
        self.assertTrue(available)
        self.assertTrue(pr["run_ci"], f"expected run_ci=True for paths={paths!r}")

        push = MODULE.classify(paths, event_name="push", diff_available=available)
        self.assertTrue(push["run_ci"], f"expected run_ci=True for paths={paths!r}")
        self.assertTrue(
            push["run_release"], f"expected run_release=True for paths={paths!r}"
        )


if __name__ == "__main__":
    unittest.main()
