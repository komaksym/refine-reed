import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

EVAL_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(EVAL_DIR))

import score  # noqa: E402

POLISH_FIXTURES = EVAL_DIR / "fixtures" / "polish_correction_cases.json"
ENGLISH_FIXTURES = EVAL_DIR / "fixtures" / "english_correction_cases.json"


def write_json(directory, name, payload):
    path = Path(directory) / name
    path.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    return path


class ScoringTests(unittest.TestCase):
    def test_fixture_suites_validate_and_cover_core_categories(self):
        polish = score.load_fixtures(POLISH_FIXTURES)
        english = score.load_fixtures(ENGLISH_FIXTURES)
        self.assertGreaterEqual(len(polish), 15)
        self.assertGreaterEqual(len(english), 10)

        polish_categories = {case["category"] for case in polish}
        self.assertTrue(
            {
                "grammar_error",
                "stray_english",
                "stray_ukrainian",
                "valid_neutral_polish",
                "proper_names",
                "exclude_pure_english",
                "exclude_pure_ukrainian",
                "exclude_code",
            }.issubset(polish_categories)
        )
        english_categories = {case["category"] for case in english}
        self.assertTrue(
            {
                "grammar_error",
                "valid_natural_english",
                "proper_names",
                "exclude_pure_polish",
                "exclude_code",
            }.issubset(english_categories)
        )

        with self.assertRaises(ValueError):
            score.validate_fixtures({"schema_version": 1, "cases": [polish[0], dict(polish[0])]})

    def test_scoring_separates_misses_unwanted_edits_invalid_and_missing(self):
        fixtures = score.load_fixtures(POLISH_FIXTURES)
        outputs = {case["id"]: case["expected"] for case in fixtures}
        perfect = score.score(fixtures, outputs)
        self.assertEqual(perfect["summary"]["ok"], len(fixtures))
        self.assertEqual(perfect["summary"]["pass_rate"], 1.0)

        outputs["grammar-001"] = outputs["grammar-001"].replace("Poszedłem", "Poszłem")
        outputs["stray-english-003"] = outputs["stray-english-003"].replace("before deadline", "przed terminem")
        outputs["grammar-002"] = None
        outputs["grammar-003"] = "  \n"
        del outputs["valid-polish-001"]
        report = score.score(fixtures, outputs)

        summary = report["summary"]
        self.assertEqual(summary["misses"], 1)
        self.assertEqual(summary["unwanted_edits"], 1)
        self.assertEqual(summary["invalid"], 1)
        self.assertEqual(summary["missing"], 2)
        self.assertEqual(summary["ok"], len(fixtures) - 5)
        self.assertEqual(report["misses"][0]["case_id"], "grammar-001")
        self.assertEqual(report["unwanted_edits"][0]["case_id"], "stray-english-003")

    def test_cli_reports_json_human_output_and_exit_codes(self):
        fixtures = score.load_fixtures(POLISH_FIXTURES)
        outputs = {case["id"]: case["expected"] for case in fixtures}
        outputs["grammar-001"] = outputs["grammar-001"] + " To błąd."
        with tempfile.TemporaryDirectory() as tmp:
            bad_path = write_json(tmp, "bad.json", {"model": "test/model", "outputs": outputs})
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                code = score.main(
                    ["--fixtures", str(POLISH_FIXTURES), "--outputs", str(bad_path), "--json"]
                )
            self.assertEqual(code, 1)
            report = json.loads(stdout.getvalue())
            self.assertEqual(report["summary"]["misses"], 1)

            english = score.load_fixtures(ENGLISH_FIXTURES)
            good_path = write_json(
                tmp, "english.json", {case["id"]: case["expected"] for case in english}
            )
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                code = score.main(
                    ["--fixtures", str(ENGLISH_FIXTURES), "--outputs", str(good_path)]
                )
            self.assertEqual(code, 0)
            self.assertIn(
                f"English correction score: {len(english)}/{len(english)} ok (100.0%)",
                stdout.getvalue(),
            )

            malformed_path = write_json(tmp, "malformed.json", [])
            stderr = io.StringIO()
            with contextlib.redirect_stderr(stderr):
                code = score.main(
                    ["--fixtures", str(POLISH_FIXTURES), "--outputs", str(malformed_path)]
                )
            self.assertEqual(code, 2)
            self.assertIn("error:", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
