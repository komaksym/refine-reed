#!/usr/bin/env python3
"""Verify packaged activation and secure-field paste on a hosted macOS VM."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_APP = REPO_ROOT / "dist" / "Refine Reed.app"
DEFAULT_ARTIFACTS = REPO_ROOT / "artifacts" / "interaction-verification"
OPEN = "/usr/bin/open"
PGREP = shutil.which("pgrep") or "/usr/bin/pgrep"
LSAPPINFO = "/usr/bin/lsappinfo"
PBCOPY = "/usr/bin/pbcopy"


def is_hosted() -> bool:
    return (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
    )


def refine_pids() -> set[int]:
    result = subprocess.run(
        [PGREP, "-x", "RefineReed"],
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )
    if result.returncode not in (0, 1):
        return set()
    return {int(token) for token in result.stdout.split() if token.isdigit()}


def is_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def kill_pids(pids: set[int]) -> None:
    for pid in sorted(pids):
        if is_alive(pid):
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    deadline = time.monotonic() + 1.0
    while time.monotonic() < deadline and any(is_alive(pid) for pid in pids):
        time.sleep(0.05)
    for pid in sorted(pids):
        if is_alive(pid):
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


def launch_command(
    app: Path,
    environment: dict[str, str],
    stdout_path: Path,
    stderr_path: Path,
    arguments: tuple[str, ...] = (),
) -> list[str]:
    command = [OPEN, "-n"]
    for key in (
        "HOME",
        "CFFIXED_USER_HOME",
        "TMPDIR",
        "REED_SKIP_AX_PROMPT",
        "REED_SKIP_LOGIN_ITEM",
        "REED_PASTE_PROBE_EXPECTED",
    ):
        if key in environment:
            command.extend(["--env", f"{key}={environment[key]}"])
    command.extend(["--stdout", str(stdout_path), "--stderr", str(stderr_path), str(app)])
    if arguments:
        command.append("--args")
        command.extend(arguments)
    return command


def wait_new_pids(baseline: set[int], timeout: float = 6.0) -> set[int]:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        pids = refine_pids() - baseline
        if pids:
            return pids
        time.sleep(0.05)
    return set()


def wait_foreground(pid: int, timeout: float = 6.0) -> str:
    deadline = time.monotonic() + timeout
    last = ""
    while time.monotonic() < deadline:
        if not is_alive(pid):
            break
        result = subprocess.run(
            [LSAPPINFO, "info", "-only", "ApplicationType", "-app", str(pid)],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        match = re.search(r'type="([^"]+)"', result.stdout + result.stderr)
        last = match.group(1) if match else ""
        if last == "Foreground":
            return last
        time.sleep(0.1)
    return last


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return ""


def show_logs(label: str, path: Path) -> None:
    text = read_text(path)
    if text:
        print(f"{label} ({path}):\n{text}", file=sys.stderr)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=DEFAULT_APP)
    parser.add_argument("--artifacts", type=Path, default=DEFAULT_ARTIFACTS)
    args = parser.parse_args(argv)

    if not is_hosted():
        print(
            "packaged-interaction guard: refusing to run outside hosted CI; "
            "this probe uses the ephemeral VM pasteboard and requires a hosted runner",
            file=sys.stderr,
        )
        return 2

    app = args.app.expanduser().resolve()
    executable = app / "Contents" / "MacOS" / "RefineReed"
    if not app.is_dir() or not executable.is_file():
        print(
            f"packaged-interaction guard: packaged app is missing at {app}; run scripts/package.sh first",
            file=sys.stderr,
        )
        return 2
    if not os.access(PBCOPY, os.X_OK):
        print("packaged-interaction guard: /usr/bin/pbcopy is unavailable", file=sys.stderr)
        return 2

    artifacts = args.artifacts.expanduser().resolve()
    if artifacts.exists():
        shutil.rmtree(artifacts)
    home = artifacts / "home"
    tmp = artifacts / "tmp"
    artifacts.mkdir(parents=True)
    home.mkdir()
    tmp.mkdir()

    environment = {
        "HOME": str(home),
        "CFFIXED_USER_HOME": str(home),
        "TMPDIR": str(tmp),
        "REED_SKIP_AX_PROMPT": "1",
        "REED_SKIP_LOGIN_ITEM": "1",
    }
    subprocess_environment = {**os.environ, **environment}
    baseline = refine_pids()
    created: set[int] = set()
    failures: list[str] = []
    activation_type = ""
    probe_data: dict[str, object] = {}

    try:
        activation_stdout = artifacts / "activation.stdout.log"
        activation_stderr = artifacts / "activation.stderr.log"
        try:
            result = subprocess.run(
                launch_command(app, environment, activation_stdout, activation_stderr),
                env=subprocess_environment,
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )
            if result.returncode != 0:
                failures.append(f"LaunchServices open failed with exit {result.returncode}")
        except (OSError, subprocess.SubprocessError) as error:
            failures.append(f"LaunchServices open error: {error}")

        new_pids = wait_new_pids(baseline)
        if not new_pids:
            failures.append("normal packaged launch did not create a new RefineReed process")
        else:
            created.update(new_pids)
            activation_type = wait_foreground(sorted(new_pids)[0])
            if activation_type != "Foreground":
                failures.append(f"activation type {activation_type or 'unknown'} != Foreground")
        kill_pids(created)
        created.clear()

        marker = f"refinereed-paste-probe-{os.getpid()}-{time.time_ns()}"
        pasteboard_ready = True
        try:
            subprocess.run([PBCOPY], input=marker.encode(), timeout=5, check=True)
        except (OSError, subprocess.SubprocessError) as error:
            failures.append(f"ephemeral pasteboard write failed: {error}")
            pasteboard_ready = False

        if pasteboard_ready:
            probe_output = artifacts / "paste-probe.json"
            probe_stdout = artifacts / "paste.stdout.log"
            probe_stderr = artifacts / "paste.stderr.log"
            probe_environment = {**environment, "REED_PASTE_PROBE_EXPECTED": marker}
            try:
                result = subprocess.run(
                    launch_command(
                        app,
                        probe_environment,
                        probe_stdout,
                        probe_stderr,
                        ("--paste-probe", str(probe_output)),
                    ),
                    env={**os.environ, **probe_environment},
                    capture_output=True,
                    text=True,
                    timeout=20,
                    check=False,
                )
                if result.returncode != 0:
                    failures.append(f"paste probe launch exited with {result.returncode}")
            except (OSError, subprocess.SubprocessError) as error:
                failures.append(f"paste probe launch error: {error}")

            deadline = time.monotonic() + 10.0
            while time.monotonic() < deadline and not (
                probe_output.is_file() and probe_output.stat().st_size > 0
            ):
                time.sleep(0.05)
            created.update(refine_pids() - baseline)

            if not probe_output.is_file() or probe_output.stat().st_size == 0:
                failures.append("paste probe did not write JSON within 10 seconds")
            else:
                try:
                    loaded = json.loads(probe_output.read_text(encoding="utf-8"))
                    if isinstance(loaded, dict):
                        probe_data = loaded
                    else:
                        failures.append("paste probe JSON is not an object")
                except (OSError, ValueError) as error:
                    failures.append(f"paste probe JSON invalid: {error}")

            if probe_data:
                for key in (
                    "passed",
                    "paste_item_present",
                    "paste_target_is_first_responder",
                    "paste_action_dispatched",
                    "paste_modifiers_include_command",
                    "activation_policy_is_regular",
                ):
                    if probe_data.get(key) is not True:
                        failures.append(f"{key}={probe_data.get(key)!r}")
                if probe_data.get("pasted_text") != marker:
                    failures.append(
                        "secure field paste mismatch "
                        f"(expected {len(marker)} chars, got {probe_data.get('pasted_length')!r})"
                    )
                if probe_data.get("paste_title") != "Paste":
                    failures.append(f"paste_title={probe_data.get('paste_title')!r}")
                if probe_data.get("paste_action") != "paste:":
                    failures.append(f"paste_action={probe_data.get('paste_action')!r}")
                if probe_data.get("paste_key_equivalent") != "v":
                    failures.append(f"paste_key_equivalent={probe_data.get('paste_key_equivalent')!r}")
                if "NSSecureTextField" not in str(probe_data.get("secure_field_class", "")):
                    failures.append(f"secure_field_class={probe_data.get('secure_field_class')!r}")
                menu_titles = probe_data.get("menu_titles")
                expected_menus = {"Refine Reed", "File", "Edit", "Window"}
                if not isinstance(menu_titles, list) or not expected_menus.issubset(set(menu_titles)):
                    failures.append(f"menu_titles={menu_titles!r}")
    finally:
        kill_pids(created)
        try:
            subprocess.run([PBCOPY], input=b"", timeout=5, check=False)
        except (OSError, subprocess.SubprocessError):
            pass

    if failures:
        print("interaction: FAILED: " + "; ".join(failures), file=sys.stderr)
        show_logs("activation stdout", artifacts / "activation.stdout.log")
        show_logs("activation stderr", artifacts / "activation.stderr.log")
        show_logs("paste probe stdout", artifacts / "paste.stdout.log")
        show_logs("paste probe stderr", artifacts / "paste.stderr.log")
        if probe_data:
            print("paste probe JSON:\n" + json.dumps(probe_data, indent=2, sort_keys=True), file=sys.stderr)
        return 1

    menus = ",".join(str(title) for title in probe_data.get("menu_titles", []))
    print(
        "interaction: "
        f"activation={activation_type} paste=ok "
        f"secure_field={probe_data.get('secure_field_class')} "
        f"menus={menus} pasted_chars={probe_data.get('pasted_length')}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
