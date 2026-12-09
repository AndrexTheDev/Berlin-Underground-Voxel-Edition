#!/usr/bin/env python3
"""Expose GdUnit4's JUnit results in GitHub check annotations and step summaries."""
from __future__ import annotations

import os
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class TestFailure:
    suite: str
    test: str
    kind: str
    message: str
    details: str


def _find_reports(root: Path) -> list[Path]:
    if root.is_file() and root.name == "results.xml":
        return [root]
    if not root.is_dir():
        return []
    return sorted(root.rglob("results.xml"))


def _read_failures(paths: list[Path]) -> tuple[list[TestFailure], int]:
    failures: list[TestFailure] = []
    test_count = 0
    for path in paths:
        document = ET.parse(path).getroot()
        for testcase in document.iter("testcase"):
            test_count += 1
            for report in testcase:
                if report.tag not in {"failure", "error"}:
                    continue
                failures.append(
                    TestFailure(
                        suite=testcase.get("classname", "unknown suite"),
                        test=testcase.get("name", "unknown test"),
                        kind=report.tag,
                        message=report.get("message", ""),
                        details=(report.text or "").strip(),
                    )
                )
    return failures, test_count


def _escape_command_data(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def _format_failure(failure: TestFailure) -> str:
    lines = [
        f"{failure.suite}.{failure.test} ({failure.kind})",
        failure.message,
        failure.details,
    ]
    return "\n".join(line for line in lines if line)


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    root = Path(args[0]) if args else Path("reports")
    paths = _find_reports(root)
    summary_lines = ["## GdUnit4 test diagnostics", ""]

    if not paths:
        message = f"No GdUnit4 results.xml report was found under `{root}`."
        print(message)
        summary_lines.append(message)
    else:
        failures, test_count = _read_failures(paths)
        summary_lines.append(f"Discovered **{test_count}** test cases in {len(paths)} report(s).")
        if failures:
            summary_lines.extend(("", f"**{len(failures)} failure/error(s):**", ""))
            for failure in failures:
                detail = _format_failure(failure)
                summary_lines.append(f"- `{failure.suite}.{failure.test}` ({failure.kind})")
                if failure.message:
                    summary_lines.append(f"  - {failure.message}")
                if failure.details:
                    summary_lines.extend(("", "  ```text", *[f"  {line}" for line in failure.details.splitlines()], "  ```"))
                print(f"::error title=GdUnit4 {failure.kind}::{_escape_command_data(detail)}")
        else:
            summary_lines.append("All reported test cases passed.")
            print(f"GdUnit4 reports show {test_count} passing test case(s).")

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with Path(summary_path).open("a", encoding="utf-8") as summary:
            summary.write("\n".join(summary_lines) + "\n")
    # This is a diagnostics-only step. The GdUnit test step owns the pass/fail status.
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
