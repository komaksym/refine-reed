#!/usr/bin/env python3
"""Run the Polish benchmark helper behind hosted-only, timeout, and RSS guards."""

from __future__ import annotations

import argparse
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_HELPER = REPO_ROOT / ".build" / "debug" / "PolishBenchmark"
PS = shutil.which("ps") or "/bin/ps"


def parse_args(argv: list[str]) -> tuple[argparse.Namespace, list[str]]:
    parser = argparse.ArgumentParser(
        description=(
            "Run PolishBenchmark with a hosted-only default, a timeout, and an RSS cap. "
            "Unrecognized arguments are forwarded to the helper."
        )
    )
    parser.add_argument(
        "--local",
        action="store_true",
        help="Explicitly allow execution outside hosted CI.",
    )
    parser.add_argument(
        "--helper",
        type=Path,
        default=DEFAULT_HELPER,
        help=f"benchmark helper binary (default: {DEFAULT_HELPER})",
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=REPO_ROOT,
        help="explicit repository root passed to the helper (default: repository root)",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=30.0,
        help="seconds before the helper is killed (default: 30)",
    )
    parser.add_argument(
        "--rss-mb",
        type=float,
        default=256.0,
        help="maximum helper RSS in MiB before it is killed (default: 256)",
    )
    args, forwarded = parser.parse_known_args(argv)
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if args.rss_mb <= 0:
        parser.error("--rss-mb must be positive")
    return args, forwarded


def is_hosted() -> bool:
    return (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
    )


def read_rss_bytes(pid: int) -> int | None:
    try:
        completed = subprocess.run(
            [PS, "-o", "rss=", "-p", str(pid)],
            capture_output=True,
            text=True,
            timeout=1,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if completed.returncode != 0:
        return None
    fields = completed.stdout.split()
    if not fields:
        return None
    try:
        return int(fields[0]) * 1024
    except ValueError:
        return None


def kill_group(process: subprocess.Popen[bytes]) -> None:
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    try:
        process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()


def run_guarded(command: list[str], timeout_s: float, rss_mb: float) -> int:
    limit_bytes = int(rss_mb * 1024 * 1024)
    started = time.monotonic()
    deadline = started + timeout_s
    peak_rss = 0
    process = subprocess.Popen(command, cwd=REPO_ROOT, start_new_session=True)
    try:
        while True:
            code = process.poll()
            if code is not None:
                elapsed = time.monotonic() - started
                print(
                    "polish-benchmark guard: "
                    f"exit={code} elapsed={elapsed:.2f}s "
                    f"peak_rss={peak_rss / (1024 * 1024):.1f}MiB",
                    file=sys.stderr,
                )
                return code if code >= 0 else 128 + abs(code)

            rss = read_rss_bytes(process.pid)
            if rss is not None:
                peak_rss = max(peak_rss, rss)
                if rss > limit_bytes:
                    kill_group(process)
                    print(
                        "polish-benchmark guard: "
                        f"helper RSS {rss / (1024 * 1024):.1f}MiB exceeded cap {rss_mb:.1f}MiB",
                        file=sys.stderr,
                    )
                    return 125

            now = time.monotonic()
            if now >= deadline:
                kill_group(process)
                print(
                    "polish-benchmark guard: "
                    f"helper timeout after {timeout_s:.1f}s",
                    file=sys.stderr,
                )
                return 124
            time.sleep(min(0.1, max(0.0, deadline - now)))
    except BaseException:
        kill_group(process)
        raise


def main(argv: list[str] | None = None) -> int:
    args, forwarded = parse_args(sys.argv[1:] if argv is None else argv)
    if not args.local and not is_hosted():
        print(
            "polish-benchmark guard: refusing to run outside hosted CI; "
            "use a hosted runner or pass --local explicitly",
            file=sys.stderr,
        )
        return 2

    helper = args.helper.expanduser().resolve()
    if not helper.is_file() or not os.access(helper, os.X_OK):
        print(
            f"polish-benchmark guard: helper is not executable: {helper}",
            file=sys.stderr,
        )
        return 2

    command = [str(helper), *forwarded]
    if "--dry-run" not in forwarded and "--live" not in forwarded:
        command.append("--dry-run")
    if "--root" not in forwarded:
        command.extend(["--root", str(args.root.expanduser().resolve())])
    return run_guarded(command, args.timeout, args.rss_mb)


if __name__ == "__main__":
    raise SystemExit(main())
