#!/usr/bin/env python3
"""Report one cargo-mutants run, and fail when the run tested nothing.

cargo-mutants exits 0 when its filters match no code, so its exit code alone cannot show that it tested anything.
A mutant that only times out counts as caught, because the tests did not pass with it.
Surviving mutants are listed but do not fail the run. In December 2026 about a third survived, and a nightly run
that fails every time would hide the failures of its other jobs.
"""
import argparse
import json
import sys
from pathlib import Path


def report(output: Path) -> tuple[list[str], list[str]]:
    """Return the Markdown report and the reasons to fail."""
    path = output / "mutants.out" / "outcomes.json"
    if not path.is_file():
        return [], [f"{path} is missing, so cargo-mutants tested nothing"]
    data = json.loads(path.read_text(encoding="utf-8"))
    counts = {name: data.get(name, 0) for name in ("caught", "timeout", "missed", "unviable")}
    lines = ["Mutants: " + ", ".join(f"{count} {name}" for name, count in counts.items()) + "."]
    missed = [outcome["scenario"]["Mutant"]["name"] for outcome in data["outcomes"]
              if outcome["summary"] == "MissedMutant"]
    problems = []
    # Unviable mutants do not compile, so no test ran against them.
    if counts["caught"] + counts["timeout"] + counts["missed"] == 0:
        problems.append("no mutant reached the tests: the filters match no code, or the unmutated tests failed")
    if missed:
        lines += ["", "No test fails when the engine changes like this:", ""] + [f"- `{name}`" for name in missed]
    return lines, problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="the directory passed to cargo mutants --output")
    parser.add_argument("--summary-md", type=Path, help="append the report to this Markdown file")
    args = parser.parse_args()
    lines, problems = report(args.output)
    print("\n".join(lines))
    if args.summary_md and lines:
        with args.summary_md.open("a", encoding="utf-8") as summary:
            summary.write("\n".join(lines) + "\n")
    if any(line.startswith("- `") for line in lines):
        print("::warning::Some mutants survived every test. The run summary lists them.")
    for problem in problems:
        print(f"::error::{problem}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
