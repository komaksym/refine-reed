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

FIXTURES_PATH = EVAL_DIR / "fixtures" / "polish_correction_cases.json"
ENGLISH_FIXTURES_PATH = EVAL_DIR / "fixtures" / "english_correction_cases.json"
FAILURE_BUCKETS = ("misses", "unwanted_edits", "invalid", "missing")


def write_json(directory, name, payload):
    path = Path(directory) / name
    path.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    return path


def perfect_outputs(fixtures):
    return {case["id"]: case["expected"] for case in fixtures}


def failed_ids(entries):
    return {entry["case_id"] for entry in entries}


class FixtureSuiteTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixtures = score.load_fixtures(FIXTURES_PATH)
        cls.cases_by_id = {case["id"]: case for case in cls.fixtures}

    def test_suite_is_compact_and_covers_all_requested_categories(self):
        counts = {}
        for case in self.fixtures:
            counts[case["category"]] = counts.get(case["category"], 0) + 1

        self.assertEqual(
            set(counts),
            {
                "stray_english",
                "stray_ukrainian",
                "grammar_error",
                "valid_neutral_polish",
                "proper_names",
                "exclude_pure_english",
                "exclude_pure_ukrainian",
                "exclude_code",
            },
        )
        self.assertGreaterEqual(counts["stray_english"], 2)
        self.assertGreaterEqual(counts["stray_ukrainian"], 2)
        self.assertGreaterEqual(counts["grammar_error"], 3)
        self.assertGreaterEqual(counts["valid_neutral_polish"], 2)
        self.assertGreaterEqual(counts["proper_names"], 3)
        for exclusion in (
            "exclude_pure_english",
            "exclude_pure_ukrainian",
            "exclude_code",
        ):
            self.assertGreaterEqual(counts[exclusion], 1)
        self.assertLessEqual(len(self.fixtures), 30)

    def test_cases_are_well_formed_and_expectations_are_consistent(self):
        ids = [case["id"] for case in self.fixtures]
        self.assertEqual(len(ids), len(set(ids)))

        for case in self.fixtures:
            with self.subTest(case_id=case["id"]):
                if case["category"] in score.CORRECTED_CATEGORIES:
                    self.assertEqual(case["expectation"], "corrected")
                if case["category"] in score.UNCHANGED_CATEGORIES:
                    self.assertEqual(case["expectation"], "unchanged")
                if case["expectation"] == "unchanged":
                    self.assertEqual(case["expected"], case["input"])
                else:
                    self.assertNotEqual(case["expected"], case["input"])
                self.assertEqual(
                    case["excluded"], case["category"].startswith("exclude_")
                )
                for protected in case.get("must_preserve", []):
                    self.assertIn(protected, case["expected"])
                if case["category"] == "proper_names":
                    self.assertTrue(case.get("must_preserve"))

    def test_proper_name_fixtures_cover_unchanged_and_corrected_text(self):
        expectations = {
            case["expectation"]
            for case in self.fixtures
            if case["category"] == "proper_names"
        }
        self.assertEqual(expectations, {"unchanged", "corrected"})

    def test_exclusion_fixtures_are_pure_non_polish_inputs(self):
        for case in self.fixtures:
            if not case["excluded"]:
                continue
            with self.subTest(case_id=case["id"]):
                self.assertEqual(case["expectation"], "unchanged")
                self.assertEqual(case["expected"], case["input"])
                self.assertNotIn("must_preserve", case)

    def test_english_suite_is_valid_and_covers_english_categories(self):
        raw = json.loads(ENGLISH_FIXTURES_PATH.read_text(encoding="utf-8"))
        self.assertEqual(raw["suite"], "english_correction_quality")
        self.assertEqual(raw["language"], "en")
        fixtures = score.validate_fixtures(raw)
        counts = {}
        for case in fixtures:
            counts[case["category"]] = counts.get(case["category"], 0) + 1
        self.assertEqual(
            set(counts),
            {
                "grammar_error",
                "valid_natural_english",
                "proper_names",
                "exclude_pure_polish",
                "exclude_pure_ukrainian",
                "exclude_short_english",
                "exclude_code",
            },
        )
        self.assertGreaterEqual(counts["grammar_error"], 3)
        self.assertGreaterEqual(counts["valid_natural_english"], 2)
        self.assertGreaterEqual(counts["proper_names"], 1)
        self.assertLessEqual(len(fixtures), 30)
        for case in fixtures:
            with self.subTest(case_id=case["id"]):
                if case["category"] in score.CORRECTED_CATEGORIES:
                    self.assertEqual(case["expectation"], "corrected")
                if case["category"] in score.UNCHANGED_CATEGORIES:
                    self.assertEqual(case["expectation"], "unchanged")
                for protected in case.get("must_preserve", []):
                    self.assertIn(protected, case["expected"])

    def test_validation_rejects_duplicate_ids_and_inconsistent_expectations(self):
        valid_case = {
            "id": "grammar-001",
            "category": "grammar_error",
            "input": "Poszłem do sklepu.",
            "expected": "Poszedłem do sklepu.",
            "expectation": "corrected",
            "excluded": False,
        }
        with self.assertRaises(ValueError):
            score.validate_fixtures(
                {"schema_version": 1, "cases": [valid_case, dict(valid_case)]}
            )
        bad_case = dict(valid_case, expected=valid_case["input"])
        with self.assertRaises(ValueError):
            score.validate_fixtures({"schema_version": 1, "cases": [bad_case]})


class ScoringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixtures = score.load_fixtures(FIXTURES_PATH)
        cls.total = len(cls.fixtures)

    def setUp(self):
        self.outputs = perfect_outputs(self.fixtures)

    def test_perfect_recorded_outputs_score_all_ok(self):
        report = score.score(self.fixtures, self.outputs)
        self.assertEqual(report["summary"]["total"], self.total)
        self.assertEqual(report["summary"]["ok"], self.total)
        self.assertEqual(report["summary"]["pass_rate"], 1.0)
        self.assertEqual(report["summary"]["extra_output_ids"], 0)
        for bucket in FAILURE_BUCKETS:
            self.assertEqual(report[bucket], [])
            self.assertEqual(report["summary"][bucket], 0)
        self.assertTrue(
            all(
                stats["ok"] == stats["total"]
                for stats in report["by_category"].values()
            )
        )

    def test_correction_misses_and_preserved_foreign_words_report_failures(self):
        self.outputs["grammar-001"] = self.outputs["grammar-001"].replace(
            "Poszedłem", "Poszłem"
        )
        self.outputs["stray-english-003"] = self.outputs["stray-english-003"].replace(
            "before deadline", "przed terminem"
        )
        self.outputs["stray-ukrainian-002"] = self.outputs[
            "stray-ukrainian-002"
        ].replace("Дякую", "Dziękuję")
        report = score.score(self.fixtures, self.outputs)

        self.assertEqual(failed_ids(report["misses"]), {"grammar-001"})
        self.assertEqual(
            failed_ids(report["unwanted_edits"]),
            {"stray-english-003", "stray-ukrainian-002"},
        )
        self.assertEqual(report["summary"]["misses"], 1)
        self.assertEqual(report["summary"]["unwanted_edits"], 2)
        self.assertEqual(report["summary"]["invalid"], 0)
        self.assertEqual(report["summary"]["missing"], 0)
        self.assertEqual(report["summary"]["ok"], self.total - 3)
        self.assertEqual(
            report["summary"]["pass_rate"], round((self.total - 3) / self.total, 4)
        )
        self.assertEqual(report["by_category"]["grammar_error"]["failed"], 1)
        self.assertEqual(report["by_category"]["stray_english"]["failed"], 1)
        self.assertEqual(report["by_category"]["stray_ukrainian"]["failed"], 1)
        miss = next(
            entry for entry in report["misses"] if entry["case_id"] == "grammar-001"
        )
        self.assertIn("Poszedłem", miss["expected"])
        self.assertIn("Poszłem", miss["actual"])

    def test_unwanted_edits_report_valid_polish_proper_names_and_exclusions(self):
        self.outputs["valid-polish-001"] = self.outputs["valid-polish-001"].replace(
            "19:00", "19.00"
        )
        self.outputs["proper-names-001"] = self.outputs["proper-names-001"].replace(
            "Gdańsku", "Gdansku"
        )
        self.outputs["exclude-english-001"] = (
            "Proszę sprawdzić pull request przed jutrem."
        )
        self.outputs["exclude-ukrainian-001"] = (
            "Dzień dobry! Chcę zamówić bilet na jutro."
        )
        self.outputs["exclude-code-001"] = (
            "const total = items.reduce((sum, item) => sum + item.price, 0);"
        )
        report = score.score(self.fixtures, self.outputs)

        expected_ids = {
            "valid-polish-001",
            "proper-names-001",
            "exclude-english-001",
            "exclude-ukrainian-001",
            "exclude-code-001",
        }
        self.assertEqual(failed_ids(report["unwanted_edits"]), expected_ids)
        self.assertEqual(report["summary"]["unwanted_edits"], 5)
        self.assertEqual(report["summary"]["misses"], 0)
        self.assertEqual(report["summary"]["invalid"], 0)
        self.assertEqual(report["summary"]["missing"], 0)
        self.assertEqual(report["summary"]["ok"], self.total - 5)
        self.assertEqual(report["by_category"]["exclude_code"]["failed"], 1)
        self.assertEqual(report["by_category"]["exclude_pure_english"]["failed"], 1)
        self.assertEqual(report["by_category"]["exclude_pure_ukrainian"]["failed"], 1)
        entry = next(
            item
            for item in report["unwanted_edits"]
            if item["case_id"] == "proper-names-001"
        )
        self.assertEqual(
            entry["expected"],
            self.outputs["proper-names-001"].replace("Gdansku", "Gdańsku"),
        )
        self.assertIn("Gdansku", entry["actual"])

    def test_corrected_case_miss_tracks_missing_proper_names(self):
        self.outputs["proper-names-003"] = "Marek Kowal poszedł wczoraj do Gdańska."
        report = score.score(self.fixtures, self.outputs)

        self.assertEqual(failed_ids(report["misses"]), {"proper-names-003"})
        self.assertEqual(report["unwanted_edits"], [])
        self.assertEqual(report["misses"][0]["protected_missing"], ["Marek Kowalski"])

    def test_missing_responses_are_reported_for_absent_and_null_entries(self):
        del self.outputs["grammar-001"]
        self.outputs["grammar-002"] = None
        report = score.score(self.fixtures, self.outputs)

        self.assertEqual(failed_ids(report["missing"]), {"grammar-001", "grammar-002"})
        self.assertEqual(report["summary"]["missing"], 2)
        self.assertEqual(report["summary"]["invalid"], 0)
        self.assertEqual(report["summary"]["misses"], 0)
        self.assertEqual(report["summary"]["unwanted_edits"], 0)
        self.assertEqual(report["summary"]["ok"], self.total - 2)

    def test_invalid_responses_are_reported_for_empty_or_non_string_values(self):
        self.outputs["grammar-001"] = 42
        self.outputs["grammar-002"] = ""
        self.outputs["grammar-003"] = "   \n\t "
        self.outputs["stray-english-001"] = {"output": "Chcę zrobić spotkanie."}
        report = score.score(self.fixtures, self.outputs)

        self.assertEqual(
            failed_ids(report["invalid"]),
            {"grammar-001", "grammar-002", "grammar-003", "stray-english-001"},
        )
        self.assertEqual(report["summary"]["invalid"], 4)
        self.assertEqual(report["summary"]["missing"], 0)
        self.assertEqual(report["summary"]["misses"], 0)
        self.assertEqual(report["summary"]["unwanted_edits"], 0)
        self.assertEqual(report["summary"]["ok"], self.total - 4)

    def test_outer_whitespace_is_ignored_but_internal_changes_are_not(self):
        self.outputs["grammar-001"] = "  Poszedłem do sklepu po chleb.\r\n"
        self.outputs["valid-polish-002"] = self.outputs["valid-polish-002"] + "\n"
        self.outputs["valid-polish-003"] = self.outputs["valid-polish-003"].replace(
            "z peronu", "z  peronu"
        )
        report = score.score(self.fixtures, self.outputs)

        self.assertEqual(failed_ids(report["unwanted_edits"]), {"valid-polish-003"})
        self.assertEqual(report["summary"]["unwanted_edits"], 1)
        self.assertEqual(report["summary"]["misses"], 0)
        self.assertEqual(report["summary"]["ok"], self.total - 1)

    def test_wrapper_outputs_are_loaded_and_extra_case_ids_are_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            payload = {
                "model": "cheap/test-model",
                "outputs": {**perfect_outputs(self.fixtures), "unknown-001": "ignored"},
            }
            path = write_json(tmp, "recorded.json", payload)
            loaded = score.load_outputs(path)
        report = score.score(self.fixtures, loaded)

        self.assertEqual(report["summary"]["ok"], self.total)
        self.assertEqual(report["summary"]["extra_output_ids"], 1)
        self.assertEqual(report["extra_output_ids"], ["unknown-001"])

    def test_invalid_outputs_containers_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            list_path = write_json(tmp, "list.json", [])
            wrapper_path = write_json(tmp, "wrapper.json", {"outputs": []})
            with self.assertRaises(ValueError):
                score.load_outputs(list_path)
            with self.assertRaises(ValueError):
                score.load_outputs(wrapper_path)


class CliTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixtures = score.load_fixtures(FIXTURES_PATH)

    def test_cli_json_output_and_exit_codes(self):
        self.outputs = perfect_outputs(self.fixtures)
        self.outputs["grammar-001"] = self.outputs["grammar-001"] + " To błąd."
        with tempfile.TemporaryDirectory() as tmp:
            bad_path = write_json(tmp, "bad.json", self.outputs)
            good_path = write_json(tmp, "good.json", perfect_outputs(self.fixtures))

            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = score.main(
                    [
                        "--fixtures",
                        str(FIXTURES_PATH),
                        "--outputs",
                        str(bad_path),
                        "--json",
                    ]
                )
            self.assertEqual(code, 1)
            report = json.loads(buffer.getvalue())
            self.assertEqual(report["summary"]["misses"], 1)
            self.assertEqual(report["misses"][0]["case_id"], "grammar-001")

            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = score.main(
                    [
                        "--fixtures",
                        str(FIXTURES_PATH),
                        "--outputs",
                        str(good_path),
                        "--json",
                    ]
                )
            self.assertEqual(code, 0)
            self.assertEqual(
                json.loads(buffer.getvalue())["summary"]["ok"], len(self.fixtures)
            )

    def test_cli_human_output_lists_failure_buckets(self):
        outputs = perfect_outputs(self.fixtures)
        outputs["grammar-001"] = next(
            case["input"] for case in self.fixtures if case["id"] == "grammar-001"
        )
        del outputs["valid-polish-001"]
        with tempfile.TemporaryDirectory() as tmp:
            path = write_json(tmp, "mixed.json", outputs)
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = score.main(
                    ["--fixtures", str(FIXTURES_PATH), "--outputs", str(path)]
                )
            text = buffer.getvalue()
        self.assertEqual(code, 1)
        self.assertIn("MISS grammar-001", text)
        self.assertIn("MISSING valid-polish-001", text)
        self.assertIn("misses=1 unwanted_edits=0 invalid=0 missing=1", text)

    def test_english_fixture_scores_and_cli_uses_english_label(self):
        english_fixtures = score.load_fixtures(ENGLISH_FIXTURES_PATH)
        outputs = perfect_outputs(english_fixtures)
        report = score.score(english_fixtures, outputs)
        self.assertEqual(report["summary"]["ok"], len(english_fixtures))
        with tempfile.TemporaryDirectory() as tmp:
            path = write_json(tmp, "english.json", outputs)
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = score.main(
                    [
                        "--fixtures",
                        str(ENGLISH_FIXTURES_PATH),
                        "--outputs",
                        str(path),
                    ]
                )
            text = buffer.getvalue()
        self.assertEqual(code, 0)
        self.assertIn(
            f"English correction score: {len(english_fixtures)}/{len(english_fixtures)} ok (100.0%)",
            text,
        )

    def test_cli_reports_malformed_outputs_with_exit_code_two(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = write_json(tmp, "bad-shape.json", [])
            stderr = io.StringIO()
            with contextlib.redirect_stderr(stderr):
                code = score.main(
                    ["--fixtures", str(FIXTURES_PATH), "--outputs", str(path)]
                )
        self.assertEqual(code, 2)
        self.assertIn("error:", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
