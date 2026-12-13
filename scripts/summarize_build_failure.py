#!/usr/bin/env python3
"""Publish the tail of a failed custom Godot build as GitHub diagnostics."""
from __future__ import annotations

import os
import sys
from pathlib import Path

MAX_TAIL_LINES = 80
MAX_TAIL_CHARS = 12_000
MAX_ANNOTATION_CHARS = 2_400


def _escape_command_data(value: str) -> str:
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def _read_tail(path: Path) -> tuple[str, int] | None:
    if not path.is_file():
        return None
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    tail_lines = lines[-MAX_TAIL_LINES:]
    detail = "\n".join(tail_lines)
    if len(detail) > MAX_TAIL_CHARS:
        detail = detail[-MAX_TAIL_CHARS:]
    return detail, len(lines)


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    path = Path(args[0]) if args else Path("godot-voxel-build.log")
    result = _read_tail(path)
    summary_lines = ["## Custom Godot + Voxel Tools build diagnostics", ""]

    if result is None:
        message = f"No build log was captured at `{path}`."
        print(f"::warning title=Custom-engine build diagnostics::{_escape_command_data(message)}")
        summary_lines.append(message)
    else:
        detail, line_count = result
        heading = f"Captured the final {min(line_count, MAX_TAIL_LINES)} of {line_count} build-log lines."
        print(heading)
        if detail:
            annotation_detail = detail[-MAX_ANNOTATION_CHARS:]
            if len(annotation_detail) < len(detail):
                print(
                    "The check annotation shows the final "
                    f"{len(annotation_detail)} of {len(detail)} characters; "
                    "the full tail is in the job summary."
                )
            print(
                "::error title=Custom-engine build log tail::"
                f"{_escape_command_data(annotation_detail)}"
            )
            summary_lines.extend((heading, "", "```text", detail, "```"))
        else:
            summary_lines.append("The captured build log was empty.")

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with Path(summary_path).open("a", encoding="utf-8") as summary:
            summary.write("\n".join(summary_lines) + "\n")
    # Diagnostics must not hide the original build step's failure status.
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
