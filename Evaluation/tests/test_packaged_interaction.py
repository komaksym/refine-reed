import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
WRAPPER = REPO_ROOT / "scripts" / "verify-packaged-interaction.py"
SWIFT_SCRIPT = REPO_ROOT / "scripts" / "verify-packaged-interaction.swift"


class PackagedInteractionVerificationTest(unittest.TestCase):
    def run_guard(self, env_updates, app_path):
        environment = os.environ.copy()
        for key in ("GITHUB_ACTIONS", "RUNNER_ENVIRONMENT"):
            environment.pop(key, None)
        environment.update(env_updates)
        return subprocess.run(
            [sys.executable, str(WRAPPER), "--app", str(app_path)],
            env=environment,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )

    def test_refuses_outside_hosted_ci_before_starting_swift(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "missing.app"
            result = self.run_guard({}, app)
            self.assertEqual(result.returncode, 2)
            self.assertIn("refusing to run outside hosted CI", result.stderr)
            self.assertEqual(result.stdout, "")
            self.assertFalse(app.exists())

    def test_refuses_partial_hosted_environment(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "missing.app"
            result = self.run_guard({"GITHUB_ACTIONS": "true"}, app)
            self.assertEqual(result.returncode, 2)
            self.assertIn("refusing to run outside hosted CI", result.stderr)
            result = self.run_guard({"RUNNER_ENVIRONMENT": "github-hosted"}, app)
            self.assertEqual(result.returncode, 2)
            self.assertIn("refusing to run outside hosted CI", result.stderr)

    def test_production_paste_probe_is_removed(self):
        self.assertFalse((REPO_ROOT / "Sources" / "ReedReed" / "PasteProbe.swift").exists())
        main = (REPO_ROOT / "Sources" / "ReedReed" / "main.swift").read_text(encoding="utf-8")
        self.assertNotIn("--paste-probe", main)
        self.assertNotIn("PasteProbe", main)

    def test_external_verifier_drives_ax_and_cgevent_without_logging_secret(self):
        self.assertTrue(SWIFT_SCRIPT.is_file())
        source = SWIFT_SCRIPT.read_text(encoding="utf-8")
        for token in (
            "AXIsProcessTrusted",
            "AXUIElementCreateApplication",
            "AXUIElementCopyAttributeValue",
            "CGEvent(keyboardEventSource:",
            "postKey(0x09, flags: .maskCommand)",
            "postKey(0x00, flags: .maskCommand)",
            "postKey(0x33, flags: [])",
            "copyToPasteboard(marker)",
            "stdoutText.contains(marker)",
            "raw_secret_logged=false",
            "showsBlankKeyStatus(initialUI)",
            "showsBlankKeyStatus(afterPasteUI)",
            "showsBlankKeyStatus(afterClearUI)",
            "looksMasked(pastedValue, expectedLength: marker.count)",
            '"No API key saved"',
            "axTextCandidates",
            "probeEditPasteMenuItem",
            "settings.recheckAccessibilityButton",
            "settings.accessibilityFeedback",
            "Still not granted by macOS (checked ",
            "tccutil reset Accessibility com.refinereed.app",
            "settings.resetPromptButton",
            "settings.promptOverrideEditor",
            "settings.deleteHistoryButton",
            "settings.cancelDeleteHistoryButton",
            "insights.range.last30Days",
            "insights.range.allTime",
            "insights.range.last7Days",
            "insights.clearSearchButton",
            "coaching.generateReportEmptyButton",
            "titlebar.generateReportButton",
            "coaching.archiveRow.",
            "titlebar.backButton",
            "titlebar.forwardButton",
            "REED_FORCE_UNTRUSTED_FOR_TEST",
        ):
            self.assertIn(token, source)
        self.assertNotIn("REED_PASTE_PROBE_EXPECTED", source)
        self.assertNotIn("print(marker", source)
        self.assertNotIn('"\\(marker)"', source)


if __name__ == "__main__":
    unittest.main()
