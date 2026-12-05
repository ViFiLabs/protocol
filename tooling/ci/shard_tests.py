#!/usr/bin/env python3
"""Prints the `forge test --match-path` glob for one shard of the test suite.

The whole suite compiled as one `via_ir` solc job needs more memory than a
CodeBuild LARGE container holds. `forge test --match-path` compiles only the
matched test files and what they import, so each shard of a batch build runs
one slice of the suite in its own container and stays under the limit.

Every `*.t.sol` file under `test/` lands in exactly one shard. Files are
dealt largest first onto the lightest shard, so shards stay close in size and
the split only moves when the files change. With a shard count of 1 (the
default, and what a non-batch build gets) the glob matches the whole suite.

Usage: shard_tests.py [--root DIR] [--shards N] [--index I]
N and I default to $SHARD_COUNT and $SHARD_INDEX, else 1 and 0.
"""

import argparse
import os
import re
import sys
from pathlib import Path

# A test or invariant function in a file forge would run but this tool would
# not deal into a shard. Each shard would silently skip it.
TEST_FN = re.compile(r"\bfunction\s+(test|invariant)\w*\s*\(")


def test_files(root):
    test_dir = root / "test"
    files = sorted(p.relative_to(root).as_posix() for p in test_dir.rglob("*.t.sol"))
    stray = sorted(
        p.relative_to(root).as_posix()
        for p in test_dir.rglob("*.sol")
        if not p.name.endswith(".t.sol") and TEST_FN.search(p.read_text(encoding="utf-8"))
    )
    if stray:
        raise SystemExit("shard_tests: tests outside a *.t.sol file would run in no shard: " + ", ".join(stray))
    if not files:
        raise SystemExit(f"shard_tests: no *.t.sol files under {test_dir}")
    return files


def shards(root, count):
    if count < 1:
        raise SystemExit(f"shard_tests: shard count must be at least 1, got {count}")
    bins = [[0, i, []] for i in range(count)]
    files = test_files(root)
    for f in sorted(files, key=lambda f: (-(root / f).stat().st_size, f)):
        lightest = min(bins, key=lambda b: (b[0], b[1]))
        lightest[0] += (root / f).stat().st_size
        lightest[2].append(f)
    return [sorted(b[2]) for b in bins]


def glob_for(files):
    return "{" + ",".join(files) + "}"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--shards", type=int, default=int(os.environ.get("SHARD_COUNT") or 1))
    parser.add_argument("--index", type=int, default=int(os.environ.get("SHARD_INDEX") or 0))
    args = parser.parse_args(argv)
    if not 0 <= args.index < args.shards:
        raise SystemExit(f"shard_tests: index {args.index} is outside 0..{args.shards - 1}")
    files = shards(args.root, args.shards)[args.index]
    if not files:
        # `{}` would match nothing, and the shard would pass without running a test.
        raise SystemExit(f"shard_tests: shard {args.index} of {args.shards} has no test files; use fewer shards")
    print(f"shard_tests: shard {args.index} of {args.shards} runs {len(files)} test files", file=sys.stderr)
    print(glob_for(files))


if __name__ == "__main__":
    main()
