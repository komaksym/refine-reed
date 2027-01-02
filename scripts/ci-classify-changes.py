#!/usr/bin/env python3
"""Classify changed files to decide whether macOS CI and release packaging run."""

from __future__ import annotations

import argparse
import os
import subprocess

PACKAGING_FILES = {
    "scripts/package.sh",
    "scripts/local-signing-identity.sh",
    "scripts/verify-installed.sh",
    "scripts/verify-packaged-interaction.py",
    "scripts/verify-packaged-interaction.swift",
    "scripts/window-probe.py",
}

PACKAGED_CODE_PREFIXES = (
    "Sources/",
    "assets/",
)

PACKAGED_CODE_FILES = {
    "Package.swift",
    "Package.resolved",
}


def is_doc_only(path: str) -> bool:
    if path.startswith(".github/workflows/"):
        return False
    if path.endswith(".md"):
        return True
    if path.startswith("docs/"):
        return True
    return False


def is_workflow_file(path: str) -> bool:
    return path.startswith(".github/workflows/")


def is_packaging_script(path: str) -> bool:
    return path in PACKAGING_FILES


def is_packaged_code(path: str) -> bool:
    if path in PACKAGED_CODE_FILES:
        return True
    return any(path.startswith(prefix) for prefix in PACKAGED_CODE_PREFIXES)


def classify(
    paths: list[str], event_name: str, diff_available: bool = True
) -> dict[str, object]:
    """Return CI routing flags for the given changed paths and event."""
    if not diff_available or event_name == "workflow_dispatch":
        return {
            "run_ci": True,
            "run_release": True,
            "reason": f"fail-closed ({'workflow_dispatch' if event_name == 'workflow_dispatch' else 'diff unavailable'})",
            "changed_count": len(paths),
        }

    normalized = [p.strip() for p in paths if p.strip()]
    if not normalized:
        return {
            "run_ci": False,
            "run_release": False,
            "reason": "no changed files",
            "changed_count": 0,
        }

    relevant = [p for p in normalized if not is_doc_only(p)]
    if not relevant:
        return {
            "run_ci": False,
            "run_release": False,
            "reason": "docs-only change",
            "changed_count": len(normalized),
        }

    workflow_changed = any(is_workflow_file(p) for p in relevant)
    packaging_changed = any(is_packaging_script(p) for p in relevant)
    packaged_code_changed = any(is_packaged_code(p) for p in relevant)

    if event_name == "pull_request":
        run_release = workflow_changed or packaging_changed
        if run_release:
            reason = "workflow or packaging script changed on PR"
        else:
            reason = "relevant non-packaging change on PR (debug build once)"
    else:
        run_release = workflow_changed or packaging_changed or packaged_code_changed
        if run_release:
            reason = "packaged code, packaging script, or workflow changed on push"
        else:
            reason = "non-packaged relevant change on push"

    return {
        "run_ci": True,
        "run_release": run_release,
        "reason": reason,
        "changed_count": len(normalized),
    }


def git_changed_files(base: str, head: str) -> tuple[list[str], bool]:
    zero = "0" * 40
    if not base or not head or base == zero:
        return [], False
    result = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", f"{base}..{head}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        return [], False
    return result.stdout.splitlines(), True


def gate_passes(
    changes_result: str,
    run_ci: str,
    mac_verify_result: str,
) -> tuple[bool, str]:
    """Evaluate the always-running aggregate Verify gate."""
    if changes_result != "success":
        return False, f"changes job did not succeed (result={changes_result!r})"
    if run_ci == "false":
        if mac_verify_result == "skipped":
            return True, "mac-verify skipped as expected (no relevant files changed)"
        return (
            False,
            f"expected mac-verify=skipped when run_ci=false, got {mac_verify_result!r}",
        )
    if run_ci == "true":
        if mac_verify_result == "success":
            return True, "mac-verify succeeded"
        return (
            False,
            f"mac-verify did not succeed when run_ci=true (result={mac_verify_result!r})",
        )
    return False, f"invalid run_ci output: {run_ci!r}"


def write_github_output(path: str, values: dict[str, object]) -> None:
    with open(path, "a", encoding="utf-8") as handle:
        for key, value in values.items():
            rendered = (
                "true" if value is True else "false" if value is False else str(value)
            )
            handle.write(f"{key}={rendered}\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    diff_cmd = sub.add_parser(
        "classify", help="Classify git diff between base and head."
    )
    diff_cmd.add_argument("--event", required=True)
    diff_cmd.add_argument("--base", default="")
    diff_cmd.add_argument("--head", default="")
    diff_cmd.add_argument(
        "--github-output", default=os.environ.get("GITHUB_OUTPUT", "")
    )
    diff_cmd.add_argument(
        "--summary-file", default=os.environ.get("GITHUB_STEP_SUMMARY", "")
    )

    gate_cmd = sub.add_parser("gate", help="Evaluate aggregate CI gate.")
    gate_cmd.add_argument("--changes-result", required=True)
    gate_cmd.add_argument("--run-ci", required=True)
    gate_cmd.add_argument("--mac-verify-result", required=True)

    args = parser.parse_args(argv)

    if args.command == "gate":
        ok, message = gate_passes(
            args.changes_result, args.run_ci, args.mac_verify_result
        )
        prefix = "PASS" if ok else "FAIL"
        print(f"ci-gate: {prefix}: {message}")
        return 0 if ok else 1

    if args.event == "workflow_dispatch":
        paths, available = [], True
    else:
        paths, available = git_changed_files(args.base, args.head)
    decision = classify(paths, args.event, diff_available=available)
    print(f"changed_count={decision['changed_count']}")
    print(f"run_ci={str(decision['run_ci']).lower()}")
    print(f"run_release={str(decision['run_release']).lower()}")
    print(f"reason={decision['reason']}")
    if paths:
        for path in paths[:50]:
            print(f"  {path}")

    if args.github_output:
        write_github_output(
            args.github_output,
            {
                "run_ci": decision["run_ci"],
                "run_release": decision["run_release"],
                "reason": decision["reason"],
            },
        )
    if args.summary_file:
        with open(args.summary_file, "a", encoding="utf-8") as handle:
            handle.write(
                f"### Change filter\n\n"
                f"- **run_ci:** `{str(decision['run_ci']).lower()}`\n"
                f"- **run_release:** `{str(decision['run_release']).lower()}`\n"
                f"- **reason:** {decision['reason']}\n"
                f"- **changed files:** {decision['changed_count']}\n"
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
