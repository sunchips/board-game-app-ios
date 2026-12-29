#!/usr/bin/env python3
"""Print a short list of compile errors and failing tests from xcodebuild.

    python3 scripts/ci/summarize_xcodebuild.py xcodebuild.log [Tests.xcresult]

Informational only: it always exits 0, and xcodebuild's own exit code decides
whether the job passes. On GitHub Actions each line is also an annotation.
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

LIMIT = 100
ERROR = re.compile(r"^(?:.*\s)?(?P<file>/[^:]+):(?P<line>\d+):(?:(?P<col>\d+):)? (?:fatal )?error: (?P<msg>.*)$")
OTHER_ERROR = re.compile(r"^(?:.*: )?(?:fatal )?error: .+|^Undefined symbols.*|.*Fatal error: .+|^\*\* .* FAILED \*\*")
SWIFT_TESTING = re.compile(r"\bTest .+ recorded an issue\b.*")


def relative(path: str) -> str:
    return os.path.relpath(path, os.getcwd()) if path.startswith(os.getcwd() + "/") else path


def from_log(lines: list[str]) -> list[tuple[str, str, str]]:
    """(annotation location, text, kind) per distinct problem, in log order."""
    found: dict[tuple[str, str, str], None] = {}
    for i, line in enumerate(lines):
        if match := ERROR.match(line):
            file = relative(match["file"])
            found[f"file={file},line={match['line']}", f"{file}:{match['line']}: {match['msg']}", "error"] = None
        elif match := SWIFT_TESTING.search(line):
            text = match.group()
            # Comments and expanded values follow on lines marked with an arrow.
            for extra in lines[i + 1:i + 4]:
                if "↳" not in extra:
                    break
                text += " | " + extra.split("↳", 1)[1].strip()
            found["", text, "test"] = None
        elif OTHER_ERROR.match(line):
            found["", line.strip(), "error"] = None
    return list(found)


def from_result(bundle: str) -> dict:
    command = ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle]
    try:
        output = subprocess.run(command, check=True, capture_output=True, text=True).stdout
        summary = json.loads(output)
        return summary if isinstance(summary, dict) else {}
    except (OSError, subprocess.CalledProcessError, ValueError) as e:
        print(f"(could not read {bundle}: {e})")
        return {}


def main() -> int:
    log = Path(sys.argv[1])
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines() if log.is_file() else []
    problems = from_log(lines)

    if len(sys.argv) > 2 and Path(sys.argv[2]).exists():
        summary = from_result(sys.argv[2])
        if summary:
            print("Tests: {} total, {} passed, {} failed, {} skipped".format(
                *(summary.get(k, "?") for k in ("totalTestCount", "passedTests", "failedTests", "skippedTests"))))
        failures = [
            ("", f"{f.get('testIdentifierString') or f.get('testName')}: {f.get('failureText', '')}", "test")
            for f in summary.get("testFailures") or []
        ]
        if failures:  # Named failures beat the same issues scraped from the log.
            problems = [p for p in problems if p[2] != "test"] + failures

    annotate = os.environ.get("GITHUB_ACTIONS") == "true"
    for location, text, _ in problems[:LIMIT]:
        if annotate:
            escaped = text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print(f"::error {location}::{escaped}" if location else f"::error::{escaped}")
        else:
            print(text)
    if len(problems) > LIMIT:
        print(f"... and {len(problems) - LIMIT} more; see the uploaded log")
    if "FAILED" in "\n".join(lines[-20:]) and not problems or not lines:
        print("\n".join(lines[-40:]) or "xcodebuild wrote no output")
    return 0


if __name__ == "__main__":
    sys.exit(main())
