#!/usr/bin/env python3
"""Offline scorer for the synthetic Polish and English correction fixture suites.

Standard library only. This script makes no network calls and never reads
environment variables or the macOS Keychain.

Fixture schema (Evaluation/fixtures/*_correction_cases.json):
  schema_version: 1
  cases: list of {id, category, input, expected, expectation, excluded, must_preserve?}
    expectation "corrected" -> output must equal expected.
    expectation "unchanged" -> output must equal input/expected.
    must_preserve            -> optional list of strings expected in a corrected output.

Recorded outputs JSON:
  Either a direct object mapping case IDs to response strings, or a wrapper
  {"model": "...", "outputs": {case_id: response}}. Extra top-level metadata is
  allowed only in wrapper form. A missing key or null value is "missing"; a
  non-string, empty, or whitespace-only value is "invalid".

Scoring:
  Trim outer whitespace and normalize newlines before comparing text.
  Corrected case mismatch                         -> "misses"
  Unchanged case modified (valid Polish, names,
  or pure English/Ukrainian/code exclusions)      -> "unwanted_edits"
  Non-string/empty response                       -> "invalid"
  Absent key or null response                     -> "missing"

Usage:
  python3 Evaluation/score.py --outputs recorded.json
  python3 Evaluation/score.py --fixtures path --outputs recorded.json --json
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

FIXTURE_SCHEMA_VERSION = 1
DEFAULT_FIXTURES = (
    Path(__file__).resolve().parent / "fixtures" / "polish_correction_cases.json"
)
CASE_ID_PATTERN = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
FAILURE_BUCKETS = ("misses", "unwanted_edits", "invalid", "missing")

CORRECTED_CATEGORIES = frozenset({"grammar_error"})
UNCHANGED_CATEGORIES = frozenset(
    {
        "stray_english",
        "stray_ukrainian",
        "valid_neutral_polish",
        "valid_natural_english",
        "exclude_pure_english",
        "exclude_pure_polish",
        "exclude_pure_ukrainian",
        "exclude_short_english",
        "exclude_code",
    }
)
ALLOWED_CATEGORIES = CORRECTED_CATEGORIES | UNCHANGED_CATEGORIES | {"proper_names"}


def normalize_text(text: str) -> str:
    """Normalize transport newlines and trim outer whitespace only."""
    return text.replace("\r\n", "\n").replace("\r", "\n").strip()


def validate_fixtures(data: Any) -> list[dict[str, Any]]:
    if not isinstance(data, dict):
        raise ValueError("fixture file must contain a JSON object")
    version = data.get("schema_version")
    if type(version) is not int or version != FIXTURE_SCHEMA_VERSION:
        raise ValueError(f"fixture schema_version must be {FIXTURE_SCHEMA_VERSION}")
    cases = data.get("cases")
    if not isinstance(cases, list) or not cases:
        raise ValueError("fixture file must contain a non-empty 'cases' list")

    seen_ids: set[str] = set()
    for index, case in enumerate(cases):
        where = f"cases[{index}]"
        if not isinstance(case, dict):
            raise ValueError(f"{where} must be an object")

        case_id = case.get("id")
        if not isinstance(case_id, str) or not CASE_ID_PATTERN.match(case_id):
            raise ValueError(f"{where}.id must be a lowercase kebab-case string")
        if case_id in seen_ids:
            raise ValueError(f"duplicate case id: {case_id}")
        seen_ids.add(case_id)

        category = case.get("category")
        if category not in ALLOWED_CATEGORIES:
            raise ValueError(f"{case_id}.category is not allowed: {category!r}")

        expectation = case.get("expectation")
        if expectation not in {"corrected", "unchanged"}:
            raise ValueError(f"{case_id}.expectation must be corrected or unchanged")

        excluded = case.get("excluded")
        if not isinstance(excluded, bool):
            raise ValueError(f"{case_id}.excluded must be a boolean")
        if category.startswith("exclude_") and not excluded:
            raise ValueError(f"{case_id} exclusion category must set excluded=true")
        if not category.startswith("exclude_") and excluded:
            raise ValueError(
                f"{case_id} non-exclusion category must set excluded=false"
            )

        text = case.get("input")
        expected = case.get("expected")
        if not isinstance(text, str) or not normalize_text(text):
            raise ValueError(f"{case_id}.input must be a non-empty string")
        if not isinstance(expected, str) or not normalize_text(expected):
            raise ValueError(f"{case_id}.expected must be a non-empty string")

        if category in CORRECTED_CATEGORIES and expectation != "corrected":
            raise ValueError(f"{case_id} must use expectation=corrected")
        if category in UNCHANGED_CATEGORIES and expectation != "unchanged":
            raise ValueError(f"{case_id} must use expectation=unchanged")
        if expectation == "unchanged" and expected != text:
            raise ValueError(f"{case_id} unchanged case must have expected == input")
        if expectation == "corrected" and expected == text:
            raise ValueError(f"{case_id} corrected case must change the input")

        protected = case.get("must_preserve", [])
        if not isinstance(protected, list) or not all(
            isinstance(token, str) and token.strip() for token in protected
        ):
            raise ValueError(
                f"{case_id}.must_preserve must be a list of non-empty strings"
            )
        for token in protected:
            if token not in expected:
                raise ValueError(
                    f"{case_id}.must_preserve missing from expected: {token!r}"
                )
        if category == "proper_names" and not protected:
            raise ValueError(f"{case_id} proper_names case needs must_preserve entries")

    return cases


def load_fixtures(path: str | Path) -> list[dict[str, Any]]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    return validate_fixtures(data)


def load_outputs(path: str | Path) -> dict[str, Any]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("recorded outputs must be a JSON object")
    if "outputs" in data:
        outputs = data["outputs"]
        if not isinstance(outputs, dict):
            raise ValueError("recorded outputs 'outputs' field must be a JSON object")
        return outputs
    return data


def _failure(case: dict[str, Any], detail: str, **extra: Any) -> dict[str, Any]:
    entry = {"case_id": case["id"], "category": case["category"], "detail": detail}
    entry.update(extra)
    return entry


def score(fixtures: list[dict[str, Any]], outputs: dict[str, Any]) -> dict[str, Any]:
    """Score recorded responses keyed by case ID against validated fixtures."""
    if not isinstance(outputs, dict):
        raise ValueError("recorded outputs must be a JSON object")

    misses: list[dict[str, Any]] = []
    unwanted_edits: list[dict[str, Any]] = []
    invalid: list[dict[str, Any]] = []
    missing: list[dict[str, Any]] = []
    by_category: dict[str, dict[str, int]] = {}
    known_ids: set[str] = set()
    ok_count = 0

    for case in fixtures:
        case_id = case["id"]
        category = case["category"]
        known_ids.add(case_id)
        stats = by_category.setdefault(category, {"total": 0, "ok": 0, "failed": 0})
        stats["total"] += 1

        if case_id not in outputs or outputs[case_id] is None:
            missing.append(_failure(case, "no recorded response"))
            stats["failed"] += 1
            continue

        raw = outputs[case_id]
        if not isinstance(raw, str) or not normalize_text(raw):
            invalid.append(_failure(case, "response must be a non-empty string"))
            stats["failed"] += 1
            continue

        actual = normalize_text(raw)
        expected = normalize_text(case["expected"])
        if case["expectation"] == "corrected":
            if actual == expected:
                ok_count += 1
                stats["ok"] += 1
                continue
            entry = _failure(
                case,
                "correction does not match expected text",
                expected=expected,
                actual=actual,
            )
            protected_missing = [
                token for token in case.get("must_preserve", []) if token not in actual
            ]
            if protected_missing:
                entry["protected_missing"] = protected_missing
            misses.append(entry)
            stats["failed"] += 1
        else:
            if actual == expected:
                ok_count += 1
                stats["ok"] += 1
                continue
            unwanted_edits.append(
                _failure(
                    case,
                    "unchanged text was modified",
                    expected=expected,
                    actual=actual,
                )
            )
            stats["failed"] += 1

    total = len(fixtures)
    extra_output_ids = sorted(str(key) for key in outputs if key not in known_ids)
    summary = {
        "total": total,
        "ok": ok_count,
        "misses": len(misses),
        "unwanted_edits": len(unwanted_edits),
        "invalid": len(invalid),
        "missing": len(missing),
        "extra_output_ids": len(extra_output_ids),
        "pass_rate": round(ok_count / total, 4) if total else 0.0,
    }
    return {
        "summary": summary,
        "misses": misses,
        "unwanted_edits": unwanted_edits,
        "invalid": invalid,
        "missing": missing,
        "extra_output_ids": extra_output_ids,
        "by_category": dict(sorted(by_category.items())),
    }


def format_report(report: dict[str, Any], label: str = "Polish") -> str:
    summary = report["summary"]
    lines = [
        f"{label} correction score: {summary['ok']}/{summary['total']} ok "
        f"({summary['pass_rate'] * 100:.1f}%)",
        (
            f"misses={summary['misses']} unwanted_edits={summary['unwanted_edits']} "
            f"invalid={summary['invalid']} missing={summary['missing']} "
            f"extra_output_ids={summary['extra_output_ids']}"
        ),
    ]
    labels = {
        "misses": "MISS",
        "unwanted_edits": "UNWANTED EDIT",
        "invalid": "INVALID",
        "missing": "MISSING",
    }
    for bucket, label in labels.items():
        for entry in report[bucket]:
            lines.append(
                f"{label} {entry['case_id']} [{entry['category']}]: {entry['detail']}"
            )
            if "expected" in entry:
                lines.append(f"  expected: {entry['expected']!r}")
                lines.append(f"  actual:   {entry['actual']!r}")
            if entry.get("protected_missing"):
                lines.append(
                    "  protected text missing: " + ", ".join(entry["protected_missing"])
                )
    if report["extra_output_ids"]:
        lines.append("extra output ids: " + ", ".join(report["extra_output_ids"]))
    lines.append(
        "categories: "
        + ", ".join(
            f"{category}={stats['ok']}/{stats['total']}"
            for category, stats in report["by_category"].items()
        )
    )
    return "\n".join(lines)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Offline scorer for synthetic Polish correction fixtures."
    )
    parser.add_argument(
        "--fixtures",
        type=Path,
        default=DEFAULT_FIXTURES,
        help="fixture JSON path (default: bundled fixture suite)",
    )
    parser.add_argument(
        "--outputs",
        type=Path,
        required=True,
        help="recorded outputs JSON keyed by case ID",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="print the machine-readable report as JSON",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        raw_fixtures = json.loads(args.fixtures.read_text(encoding="utf-8"))
        fixtures = validate_fixtures(raw_fixtures)
        outputs = load_outputs(args.outputs)
        report = score(fixtures, outputs)
    except (OSError, ValueError) as exc:
        print(f"score.py: error: {exc}", file=sys.stderr)
        return 2

    label = "English" if raw_fixtures.get("language") == "en" else "Polish"
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True))
    else:
        print(format_report(report, label=label))
    return 1 if any(report[bucket] for bucket in FAILURE_BUCKETS) else 0


if __name__ == "__main__":
    raise SystemExit(main())
