#!/usr/bin/env bash
# Stops this CodeBuild project's older in-progress builds of the same pull
# request. A push to a PR starts a fresh build without cancelling the one still
# running for the previous head, and that older result is stale before it lands.
# The newest build runs this first, so only the latest push keeps its minutes.
#
# Scoped to PR builds (`CODEBUILD_SOURCE_VERSION=pr/<n>`): every merge-gate run
# on `main` is the record for its own commit and is never stopped. Each project
# only touches its own builds, so pr-gate and coverage do not cancel each other.
#
# In a batch build (the sharded gates), the unit is the batch: it stops the
# project's older in-progress batches of the same PR, never a sibling shard of
# its own batch, and only shard 0 does it.
#
# Set DRY_RUN=1 to print the builds it would stop without stopping them.
set -euo pipefail

source_version="${CODEBUILD_SOURCE_VERSION:-}"
if [[ "$source_version" != pr/* ]]; then
    echo "stop-superseded: '$source_version' is not a PR build, nothing to stop"
    exit 0
fi

# CODEBUILD_BUILD_ID is `<project>:<uuid>`; build numbers rise per project.
project="${CODEBUILD_BUILD_ID%%:*}"

if [[ -n "${CODEBUILD_BATCH_BUILD_IDENTIFIER:-}" ]]; then
    if [[ "${SHARD_INDEX:-0}" != 0 ]]; then
        echo "stop-superseded: shard ${SHARD_INDEX} leaves this to shard 0"
        exit 0
    fi
    own_batch=$(aws codebuild batch-get-builds --ids "$CODEBUILD_BUILD_ID" --output text \
        --query 'builds[0].buildBatchArn')
    own_batch_number=$(aws codebuild batch-get-build-batches --ids "${own_batch##*:build-batch/}" \
        --output text --query 'buildBatches[0].buildBatchNumber')
    batch_ids=$(aws codebuild list-build-batches-for-project --project-name "$project" \
        --sort-order DESCENDING --no-paginate --query 'ids[:20]' --output text)
    [[ -z "$batch_ids" ]] && exit 0
    # shellcheck disable=SC2086 # batch_ids is a whitespace-separated list on purpose
    superseded=$(aws codebuild batch-get-build-batches --ids $batch_ids --output text --query \
        "buildBatches[?buildBatchStatus=='IN_PROGRESS' && sourceVersion=='$source_version' && buildBatchNumber < \`$own_batch_number\`].id")
    for id in $superseded; do
        echo "stop-superseded: stopping batch $id, superseded by batch #$own_batch_number of $source_version"
        if [[ "${DRY_RUN:-0}" != 1 ]]; then
            aws codebuild stop-build-batch --id "$id" --query 'buildBatch.buildBatchStatus' --output text
        fi
    done
    exit 0
fi
own_number="$CODEBUILD_BUILD_NUMBER"

# One page, newest first: 50 builds is far more than can be in flight for one
# PR at a time. --no-paginate keeps the CLI from appending a NextToken.
ids=$(aws codebuild list-builds-for-project --project-name "$project" --sort-order DESCENDING \
    --no-paginate --query 'ids[:50]' --output text)
[[ -z "$ids" ]] && exit 0

# shellcheck disable=SC2086 # ids is a whitespace-separated list on purpose
superseded=$(aws codebuild batch-get-builds --ids $ids --output text --query \
    "builds[?buildStatus=='IN_PROGRESS' && sourceVersion=='$source_version' && buildNumber < \`$own_number\`].id")

for id in $superseded; do
    echo "stop-superseded: stopping $id, superseded by build #$own_number of $source_version"
    if [[ "${DRY_RUN:-0}" != 1 ]]; then
        aws codebuild stop-build --id "$id" --query 'build.buildStatus' --output text
    fi
done
