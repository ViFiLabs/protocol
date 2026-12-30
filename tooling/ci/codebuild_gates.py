#!/usr/bin/env python3
"""Checks, and with `apply` sets, the CodeBuild settings the sharded gates need.

The `batch:` block in a gate's buildspec only takes effect in a batch build.
Whether a gate starts a batch build is set in AWS, not in this repo: a webhook
or schedule that starts a plain build runs the whole suite as one shard on the
project's default compute type (protocol#425).

For each gate (`pr`, `merge`, `nightly`) the settings are:

- the project has a batch configuration: as many builds as its buildspec lists
  shards, LARGE only, one aggregated commit status, the project's own timeout;
- what starts the gate starts a batch build: the GitHub webhook's build type
  for `pr` and `merge`, the EventBridge Scheduler target for `nightly`, whose
  role must be allowed `codebuild:StartBuildBatch`;
- the project's default compute type is LARGE, so a build started outside a
  batch cannot bill XLARGE minutes.

`check` reads the settings and exits 1 when any differs. `apply` prints each
AWS CLI command that closes a difference, runs it, then checks again; with
`--dry-run` it only prints. Both need AWS credentials that can read (and for
`apply`, update) the projects, the schedule and the schedule's role.

Usage: codebuild_gates.py {check,apply} [--gate pr|merge|nightly ...] [--dry-run]
"""

import argparse
import copy
import json
import re
import shlex
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REGION = "eu-west-1"
SHARD_COMPUTE = "BUILD_GENERAL1_LARGE"
START_BATCH_TARGET = "arn:aws:scheduler:::aws-sdk:codebuild:startBuildBatch"
START_BATCH_ACTION = "codebuild:StartBuildBatch"
START_BATCH_POLICY = "start-build-batch"
# `schedule` names the EventBridge Scheduler schedule that starts the gate; a
# gate without one is started by the project's GitHub webhook.
GATES = {
    "pr": {"project": "protocol-pr-gate", "buildspec": "buildspecs/pr.yml"},
    "merge": {"project": "protocol-merge-gate", "buildspec": "buildspecs/merge.yml"},
    "nightly": {
        "project": "protocol-nightly-fuzz",
        "buildspec": "buildspecs/nightly.yml",
        "schedule": "protocol-nightly-fuzz",
    },
}
# GetSchedule returns these and UpdateSchedule refuses them.
SCHEDULE_READ_ONLY = ("Arn", "CreationDate", "LastModificationDate")

SHARD = re.compile(r"^\s+- identifier:\s*\S+", re.MULTILINE)
SHARD_COUNT = re.compile(r"^\s+SHARD_COUNT:\s*\"?(\d+)\"?\s*$", re.MULTILINE)


def shard_count(buildspec_text):
    """The number of builds in the buildspec's batch, which each shard must also be told."""
    shards = len(SHARD.findall(buildspec_text))
    told = {int(n) for n in SHARD_COUNT.findall(buildspec_text)}
    if shards < 1:
        raise SystemExit("codebuild_gates: the buildspec lists no batch builds")
    if told != {shards}:
        raise SystemExit(f"codebuild_gates: the buildspec lists {shards} builds but sets SHARD_COUNT to {sorted(told)}")
    return shards


def batch_config(project, shards):
    return {
        "serviceRole": project["serviceRole"],
        "combineArtifacts": False,
        "restrictions": {"maximumBuildsAllowed": shards, "computeTypesAllowed": [SHARD_COMPUTE]},
        "timeoutInMins": project["timeoutInMinutes"],
        "batchReportMode": "REPORT_AGGREGATED_BATCH",
    }


def plan(gate, state):
    """What differs from the settings above, each with the AWS CLI call that closes it.

    `state` holds `project`, `shards`, and for a scheduled gate `schedule` and
    `role_can_start_batch`. Returns (difference, argv) pairs in the order to
    run them: a gate must be able to run a batch before anything starts one, and
    its default compute type drops last, once nothing starts a plain build.
    """
    project = state["project"]
    name = project["name"]
    steps = []

    want = batch_config(project, state["shards"])
    if project.get("buildBatchConfig") != want:
        steps.append((
            f"{name}: batch configuration is {json.dumps(project.get('buildBatchConfig'))}",
            ["codebuild", "update-project", "--name", name, "--build-batch-config", json.dumps(want)],
        ))

    if "schedule" in gate:
        schedule = state["schedule"]
        if not state["role_can_start_batch"]:
            role = schedule["Target"]["RoleArn"].rsplit("/", 1)[1]
            policy = {
                "Version": "2012-10-17",
                "Statement": [{"Effect": "Allow", "Action": START_BATCH_ACTION, "Resource": project["arn"]}],
            }
            steps.append((
                f"{name}: role {role} of schedule {schedule['Name']} is not allowed {START_BATCH_ACTION}",
                ["iam", "put-role-policy", "--role-name", role, "--policy-name", START_BATCH_POLICY,
                 "--policy-document", json.dumps(policy)],
            ))
        if schedule["Target"]["Arn"] != START_BATCH_TARGET:
            # UpdateSchedule resets every field left out, so the whole schedule goes back.
            update = {k: v for k, v in copy.deepcopy(schedule).items() if k not in SCHEDULE_READ_ONLY}
            update["Target"]["Arn"] = START_BATCH_TARGET
            steps.append((
                f"{name}: schedule {schedule['Name']} calls {schedule['Target']['Arn'].rsplit(':', 1)[1]}",
                ["scheduler", "update-schedule", "--cli-input-json", json.dumps(update)],
            ))
    else:
        webhook = project.get("webhook")
        if not webhook:
            raise SystemExit(f"codebuild_gates: {name} has no webhook to start it")
        if webhook.get("buildType", "BUILD") != "BUILD_BATCH":
            # The filter groups and the PR build policy go back as they are: they
            # say which events start the gate and whose PRs may start it.
            command = ["codebuild", "update-webhook", "--project-name", name, "--build-type", "BUILD_BATCH",
                       "--filter-groups", json.dumps(webhook["filterGroups"])]
            if webhook.get("pullRequestBuildPolicy"):
                command += ["--pull-request-build-policy", json.dumps(webhook["pullRequestBuildPolicy"])]
            steps.append((f"{name}: webhook starts a {webhook.get('buildType', 'BUILD')}", command))

    environment = project["environment"]
    if environment["computeType"] != SHARD_COMPUTE:
        steps.append((
            f"{name}: default compute type is {environment['computeType']}",
            ["codebuild", "update-project", "--name", name, "--environment",
             json.dumps({**environment, "computeType": SHARD_COMPUTE})],
        ))
    return steps


def aws(argv):
    try:
        out = subprocess.run(["aws", *argv, "--region", REGION, "--output", "json"],
                             capture_output=True, encoding="utf-8", errors="replace")
    except FileNotFoundError:
        raise SystemExit("codebuild_gates: the AWS CLI (`aws`) is not on PATH") from None
    if out.returncode != 0:
        raise SystemExit(f"codebuild_gates: aws {' '.join(argv[:2])} failed: {out.stderr.strip()}")
    return json.loads(out.stdout) if out.stdout.strip() else {}


def read_state(gate, run=aws, root=ROOT):
    project = run(["codebuild", "batch-get-projects", "--names", gate["project"]])["projects"]
    if not project:
        raise SystemExit(f"codebuild_gates: no CodeBuild project {gate['project']} in {REGION}")
    state = {
        "project": project[0],
        "shards": shard_count((root / gate["buildspec"]).read_text(encoding="utf-8")),
    }
    if "schedule" in gate:
        state["schedule"] = run(["scheduler", "get-schedule", "--name", gate["schedule"]])
        decision = run(["iam", "simulate-principal-policy",
                        "--policy-source-arn", state["schedule"]["Target"]["RoleArn"],
                        "--action-names", START_BATCH_ACTION, "--resource-arns", project[0]["arn"]])
        state["role_can_start_batch"] = decision["EvaluationResults"][0]["EvalDecision"] == "allowed"
    return state


def unchanged_by_apply(project):
    """What `apply` must leave as it found it: the events that start a gate and who may start one from a PR."""
    webhook = project.get("webhook") or {}
    return {k: webhook.get(k) for k in ("filterGroups", "pullRequestBuildPolicy")}


def main(argv=None, run=aws, root=ROOT):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mode", choices=("check", "apply"))
    parser.add_argument("--gate", action="append", choices=sorted(GATES), help="default: every gate")
    parser.add_argument("--dry-run", action="store_true", help="with apply: print the commands, run none")
    args = parser.parse_args(argv)

    differences = 0
    for key in args.gate or sorted(GATES):
        gate = GATES[key]
        state = read_state(gate, run, root)
        steps = plan(gate, state)
        if not steps:
            print(f"{gate['project']}: ok, starts a batch of {state['shards']} {SHARD_COMPUTE} builds")
            continue
        for difference, command in steps:
            print(difference)
            if args.mode == "apply":
                print("  " + shlex.join(["aws", *command]))
                if not args.dry_run:
                    run(command)
        if args.mode == "apply" and not args.dry_run:
            after = read_state(gate, run, root)
            if unchanged_by_apply(after["project"]) != unchanged_by_apply(state["project"]):
                raise SystemExit(f"codebuild_gates: {gate['project']}: the webhook's filters or PR build policy "
                                 "changed during apply; restore them before the next push")
            steps = plan(gate, after)
            for difference, _ in steps:
                print("still differs: " + difference)
        differences += len(steps)
    if differences and not (args.mode == "apply" and args.dry_run):
        sys.exit(1)


if __name__ == "__main__":
    main()
