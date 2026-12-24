#!/usr/bin/env python3
"""Run the hosted-only external AX/CGEvent packaged interaction verifier."""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path


def is_hosted() -> bool:
    return (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
    )


def main() -> int:
    if not is_hosted():
        print(
            "packaged-interaction guard: refusing to run outside hosted CI; "
            "this verifier drives the packaged app through macOS Accessibility and CGEvent "
            "and uses the ephemeral VM pasteboard",
            file=sys.stderr,
        )
        return 2

    script = Path(__file__).resolve().with_name("verify-packaged-interaction.swift")
    if not script.is_file():
        print(f"packaged-interaction guard: missing Swift verifier at {script}", file=sys.stderr)
        return 2

    xcrun = "/usr/bin/xcrun"
    if not os.access(xcrun, os.X_OK):
        print("packaged-interaction guard: /usr/bin/xcrun is unavailable", file=sys.stderr)
        return 2

    result = subprocess.run(
        [xcrun, "swift", str(script), "--repo-root", str(script.parents[1]), *sys.argv[1:]],
        check=False,
    )
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
