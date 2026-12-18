#!/usr/bin/env python3
"""Merges the lcov reports of the coverage batches and fails below the line-coverage floor.

One `forge coverage` run over the whole suite needs more memory than the coverage
build container holds, so buildspecs/coverage.yml runs it in batches of test files
(tooling/ci/coverage_batches.sh), each writing its own report. Every batch
instruments every source, so each report lists every source line; a line counts
as hit when any batch hits it. The floor covers src/ without src/mocks/. The
reports also list the dependencies under lib/, which the floor leaves out.

Usage: coverage_floor.py [--floor PCT] REPORT [REPORT ...]
PCT defaults to $COVERAGE_FLOOR, else 95.
"""

import argparse
import os
import sys

COVERED = "src/"
EXCLUDED = "src/mocks/"


def merge(paths):
    """Maps each source file to {line number: hit by any report}."""
    hits = {}
    for path in paths:
        source = None
        with open(path, encoding="utf-8") as f:
            for raw in f:
                line = raw.strip()
                if line.startswith("SF:"):
                    source = line[3:]
                    hits.setdefault(source, {})
                elif line.startswith("DA:") and source is not None:
                    number, count = line[3:].split(",")[:2]
                    lines = hits[source]
                    lines[int(number)] = lines.get(int(number), False) or int(count) > 0
                elif line == "end_of_record":
                    source = None
    return hits


def totals(hits):
    """Lines hit and lines found over the first-party sources the floor covers."""
    hit = found = 0
    for source, lines in hits.items():
        if not source.startswith(COVERED) or source.startswith(EXCLUDED):
            continue
        found += len(lines)
        hit += sum(1 for h in lines.values() if h)
    return hit, found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--floor", type=float, default=float(os.environ.get("COVERAGE_FLOOR") or 95))
    parser.add_argument("reports", nargs="+")
    args = parser.parse_args(argv)
    hit, found = totals(merge(args.reports))
    if found == 0:
        raise SystemExit("coverage_floor: the reports hold no first-party source line")
    pct = 100.0 * hit / found
    print(
        f"filtered line coverage (src/ without mocks): {pct:.2f}% ({hit}/{found}), floor {args.floor}%,"
        f" {len(args.reports)} reports"
    )
    return 0 if pct >= args.floor else 1


if __name__ == "__main__":
    sys.exit(main())
