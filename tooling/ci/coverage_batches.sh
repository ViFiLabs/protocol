#!/usr/bin/env bash
# Runs `forge coverage` over the suite in COVERAGE_BATCHES batches of test files, one after another, and leaves
# one lcov report per batch as lcov_<i>.info for tooling/ci/coverage_floor.py to merge. One run over the whole
# suite outgrows the coverage container's memory (killed, exit status 137, even at two threads). The batches are
# dealt by tooling/ci/shard_tests.py, so every test file runs in exactly one batch.
#
# Usage: coverage_batches.sh <no-match-test regex>
set -euo pipefail
exclude="${1:?coverage_batches: pass the --no-match-test regex}"
batches="${COVERAGE_BATCHES:-4}"
rm -f lcov.info lcov_*.info
for ((i = 0; i < batches; i++)); do
  glob=$(python3 tooling/ci/shard_tests.py --shards "$batches" --index "$i")
  echo "coverage_batches: batch $((i + 1)) of $batches"
  forge coverage --threads 2 --no-match-test "$exclude" --match-path "$glob" --report lcov --report summary
  mv lcov.info "lcov_$i.info"
done
