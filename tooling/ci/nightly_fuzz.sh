#!/usr/bin/env bash
# Runs the deep `nightly` fuzz/invariant profile for buildspecs/nightly.yml.
#
# Skips when main has not moved since the last green nightly: a build that
# changed nothing would only spend minutes. A red nightly does not count, so
# the next night re-runs the same commit on a new seed until it goes green.
#
# Each run takes a fresh seed, the build's Unix timestamp, so successive nights
# explore new inputs. FOUNDRY_FUZZ_SEED set on the build (a start-build env
# override) wins, which is how a failing night is reproduced in CI.
set -euo pipefail

project="${CODEBUILD_BUILD_ID%%:*}"
head="${CODEBUILD_RESOLVED_SOURCE_VERSION:?}"

# The newest green build of this project, if the lookup works. A failed lookup
# runs the suite rather than skip it.
ids=$(aws codebuild list-builds-for-project --project-name "$project" --sort-order DESCENDING \
    --no-paginate --query 'ids[:30]' --output text) || ids=""
last_green=""
if [[ -n "$ids" ]]; then
    # shellcheck disable=SC2086 # ids is a whitespace-separated list on purpose
    last_green=$(aws codebuild batch-get-builds --ids $ids --output text --query \
        "reverse(sort_by(builds[?buildStatus=='SUCCEEDED'], &buildNumber))[0].resolvedSourceVersion") || last_green=""
fi
if [[ "$last_green" == "$head" ]]; then
    echo "nightly: main is still $head, already green on a previous night; skipping"
    exit 0
fi

export FOUNDRY_FUZZ_SEED="${FOUNDRY_FUZZ_SEED:-$(date +%s)}"
echo "nightly: fuzzing $head with seed $FOUNDRY_FUZZ_SEED (last green: ${last_green:-none})"
trap 'echo "nightly: FAILED. Reproduce with FOUNDRY_PROFILE=nightly FOUNDRY_FUZZ_SEED=$FOUNDRY_FUZZ_SEED forge test --isolate at $head"' ERR

# GovernanceGatesTest reads out/MetaVifi.sol/MetaVifi.json over FFI, which
# only a src/ build writes; the pr and merge gates get it from their size step.
forge build --skip 'test/**'
forge test --isolate -vvv
