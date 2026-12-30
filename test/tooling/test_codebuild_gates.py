"""A gate that starts a plain build runs unsharded on the project's default compute; the tool must see it and close it."""

import copy
import io
import json
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling" / "ci"))
import codebuild_gates as cg

ROLE = "arn:aws:iam::111122223333:role/codebuild-protocol-ci"
FILTERS = [[{"type": "EVENT", "pattern": "PULL_REQUEST_CREATED", "excludeMatchedPattern": False}]]
PR_POLICY = {"requiresCommentApproval": "ALL_PULL_REQUESTS", "approverRoles": ["GITHUB_WRITE"]}
BATCH = {
    "serviceRole": ROLE,
    "combineArtifacts": False,
    "restrictions": {"maximumBuildsAllowed": 3, "computeTypesAllowed": ["BUILD_GENERAL1_LARGE"]},
    "timeoutInMins": 60,
    "batchReportMode": "REPORT_AGGREGATED_BATCH",
}


def project(name, webhook=True, timeout=60):
    """A gate as the three stood before this tool: no batch, a plain-build webhook, XLARGE."""
    p = {
        "name": name,
        "arn": f"arn:aws:codebuild:eu-west-1:111122223333:project/{name}",
        "serviceRole": ROLE,
        "timeoutInMinutes": timeout,
        "environment": {"type": "LINUX_CONTAINER", "image": "aws/codebuild/standard:7.0",
                        "computeType": "BUILD_GENERAL1_XLARGE", "environmentVariables": [],
                        "privilegedMode": False, "imagePullCredentialsType": "CODEBUILD"},
    }
    if webhook:
        p["webhook"] = {"url": "https://example.invalid/hook", "filterGroups": copy.deepcopy(FILTERS),
                        "pullRequestBuildPolicy": copy.deepcopy(PR_POLICY)}
    return p


def schedule():
    return {
        "Arn": "arn:aws:scheduler:eu-west-1:111122223333:schedule/default/protocol-nightly-fuzz",
        "CreationDate": "2026-10-19T16:28:17-04:00",
        "LastModificationDate": "2026-12-04T14:49:22-04:00",
        "Name": "protocol-nightly-fuzz",
        "GroupName": "default",
        "Description": "Starts protocol-nightly-fuzz against main at 02:00 UTC.",
        "ScheduleExpression": "cron(0 2 * * ? *)",
        "ScheduleExpressionTimezone": "UTC",
        "State": "ENABLED",
        "FlexibleTimeWindow": {"Mode": "OFF"},
        "ActionAfterCompletion": "NONE",
        "Target": {"Arn": "arn:aws:scheduler:::aws-sdk:codebuild:startBuild",
                   "RoleArn": "arn:aws:iam::111122223333:role/scheduler-protocol-nightly-fuzz",
                   "RetryPolicy": {"MaximumEventAgeInSeconds": 3600, "MaximumRetryAttempts": 2},
                   "Input": '{"ProjectName":"protocol-nightly-fuzz"}'},
    }


class FakeAws:
    """Answers the tool's reads from memory and applies its updates there, as AWS would."""

    def __init__(self, drop_filters_on_webhook_update=False):
        self.projects = {
            "protocol-pr-gate": project("protocol-pr-gate"),
            "protocol-merge-gate": project("protocol-merge-gate"),
            "protocol-nightly-fuzz": project("protocol-nightly-fuzz", webhook=False, timeout=240),
        }
        self.schedule = schedule()
        self.role_actions = {"codebuild:StartBuild"}
        self.updates = []
        self.drop_filters = drop_filters_on_webhook_update

    def __call__(self, argv):
        call, opts = " ".join(argv[:2]), dict(zip(argv[2::2], argv[3::2]))
        if call == "codebuild batch-get-projects":
            return {"projects": [copy.deepcopy(self.projects[opts["--names"]])]}
        if call == "scheduler get-schedule":
            return copy.deepcopy(self.schedule)
        if call == "iam simulate-principal-policy":
            allowed = opts["--action-names"] in self.role_actions
            return {"EvaluationResults": [{"EvalDecision": "allowed" if allowed else "implicitDeny"}]}
        self.updates.append(argv)
        if call == "codebuild update-project":
            p = self.projects[opts["--name"]]
            if "--build-batch-config" in opts:
                p["buildBatchConfig"] = json.loads(opts["--build-batch-config"])
            if "--environment" in opts:
                p["environment"] = json.loads(opts["--environment"])
        elif call == "codebuild update-webhook":
            webhook = self.projects[opts["--project-name"]]["webhook"]
            webhook["buildType"] = opts["--build-type"]
            webhook["filterGroups"] = [] if self.drop_filters else json.loads(opts["--filter-groups"])
            webhook["pullRequestBuildPolicy"] = json.loads(opts["--pull-request-build-policy"])
        elif call == "iam put-role-policy":
            self.role_actions.add(json.loads(opts["--policy-document"])["Statement"][0]["Action"])
        elif call == "scheduler update-schedule":
            self.schedule = {**self.schedule, **json.loads(opts["--cli-input-json"])}
        else:
            raise AssertionError(f"unexpected aws call: {call}")
        return {}


def run_main(fake, *argv):
    out = io.StringIO()
    try:
        with redirect_stdout(out):
            cg.main(list(argv), run=fake, root=ROOT)
        code = 0
    except SystemExit as exit_:
        code = exit_.code
    return code, out.getvalue()


def kinds(steps):
    return [" ".join(command[:2]) + (" " + command[4] if command[1] == "update-project" else "")
            for _, command in steps]


class PlanTest(unittest.TestCase):
    def test_aPlainBuildWebhookOnXlargeDiffersInThreeWays(self):
        steps = cg.plan(cg.GATES["merge"], {"project": project("protocol-merge-gate"), "shards": 3})
        self.assertEqual(kinds(steps), ["codebuild update-project --build-batch-config",
                                        "codebuild update-webhook",
                                        "codebuild update-project --environment"])

    def test_aGateThatStartsALargeBatchHasNoDifferences(self):
        p = project("protocol-pr-gate")
        p["buildBatchConfig"] = copy.deepcopy(BATCH)
        p["webhook"]["buildType"] = "BUILD_BATCH"
        p["environment"]["computeType"] = "BUILD_GENERAL1_LARGE"
        self.assertEqual(cg.plan(cg.GATES["pr"], {"project": p, "shards": 3}), [])

    def test_theBatchAllowsOneLargeBuildPerShardForTheProjectsTimeout(self):
        steps = cg.plan(cg.GATES["nightly"], {"project": project("protocol-nightly-fuzz", webhook=False, timeout=240),
                                              "shards": 4, "schedule": schedule(), "role_can_start_batch": True})
        config = json.loads(steps[0][1][-1])
        self.assertEqual(config["restrictions"],
                         {"maximumBuildsAllowed": 4, "computeTypesAllowed": ["BUILD_GENERAL1_LARGE"]})
        self.assertEqual(config["timeoutInMins"], 240)
        self.assertEqual(config["batchReportMode"], "REPORT_AGGREGATED_BATCH")

    def test_theWebhookUpdateSendsBackItsFiltersAndPrPolicy(self):
        steps = cg.plan(cg.GATES["pr"], {"project": project("protocol-pr-gate"), "shards": 3})
        command = next(c for _, c in steps if c[1] == "update-webhook")
        opts = dict(zip(command[2::2], command[3::2]))
        self.assertEqual(opts["--build-type"], "BUILD_BATCH")
        self.assertEqual(json.loads(opts["--filter-groups"]), FILTERS)
        self.assertEqual(json.loads(opts["--pull-request-build-policy"]), PR_POLICY)

    def test_theScheduleRoleIsAllowedBatchesBeforeTheScheduleStartsOne(self):
        steps = cg.plan(cg.GATES["nightly"], {"project": project("protocol-nightly-fuzz", webhook=False),
                                              "shards": 3, "schedule": schedule(), "role_can_start_batch": False})
        self.assertEqual(kinds(steps), ["codebuild update-project --build-batch-config",
                                        "iam put-role-policy",
                                        "scheduler update-schedule",
                                        "codebuild update-project --environment"])
        policy = json.loads(steps[1][1][-1])["Statement"][0]
        self.assertEqual(policy["Action"], "codebuild:StartBuildBatch")
        self.assertEqual(policy["Resource"], "arn:aws:codebuild:eu-west-1:111122223333:project/protocol-nightly-fuzz")

    def test_theScheduleUpdateKeepsEveryFieldButTheTargetCall(self):
        before = schedule()
        steps = cg.plan(cg.GATES["nightly"], {"project": project("protocol-nightly-fuzz", webhook=False),
                                              "shards": 3, "schedule": before, "role_can_start_batch": True})
        update = json.loads(next(c for _, c in steps if c[1] == "update-schedule")[-1])
        expected = {k: v for k, v in schedule().items() if k not in ("Arn", "CreationDate", "LastModificationDate")}
        expected["Target"]["Arn"] = "arn:aws:scheduler:::aws-sdk:codebuild:startBuildBatch"
        self.assertEqual(update, expected)
        self.assertEqual(before, schedule(), "the state read from AWS must not be edited in place")

    def test_aGateWithNeitherWebhookNorScheduleFails(self):
        with self.assertRaises(SystemExit):
            cg.plan(cg.GATES["pr"], {"project": project("protocol-pr-gate", webhook=False), "shards": 3})


class ShardCountTest(unittest.TestCase):
    def test_everyGateBuildspecListsAsManyBuildsAsItTellsEachShard(self):
        for gate in cg.GATES.values():
            self.assertGreaterEqual(cg.shard_count((ROOT / gate["buildspec"]).read_text(encoding="utf-8")), 2)

    def test_aShardToldTheWrongCountFails(self):
        text = (ROOT / "buildspecs" / "pr.yml").read_text(encoding="utf-8")
        with self.assertRaises(SystemExit):
            cg.shard_count(text.replace('SHARD_COUNT: "3"', 'SHARD_COUNT: "4"', 1))

    def test_aBuildspecWithoutABatchFails(self):
        with self.assertRaises(SystemExit):
            cg.shard_count("version: 0.2\nphases:\n  build:\n    commands:\n      - forge test\n")


class MainTest(unittest.TestCase):
    def test_checkReportsEveryDifferenceAndUpdatesNothing(self):
        fake = FakeAws()
        code, out = run_main(fake, "check")
        self.assertEqual(code, 1)
        self.assertEqual(fake.updates, [])
        for expected in ("protocol-pr-gate: webhook starts a BUILD",
                         "protocol-merge-gate: default compute type is BUILD_GENERAL1_XLARGE",
                         "protocol-nightly-fuzz: schedule protocol-nightly-fuzz calls startBuild",
                         "is not allowed codebuild:StartBuildBatch"):
            self.assertIn(expected, out)

    def test_applyClosesEveryDifference(self):
        fake = FakeAws()
        code, out = run_main(fake, "apply")
        self.assertEqual(code, 0, out)
        self.assertEqual(run_main(fake, "check")[0], 0)
        self.assertEqual(fake.schedule["Target"]["Arn"], "arn:aws:scheduler:::aws-sdk:codebuild:startBuildBatch")
        for p in fake.projects.values():
            self.assertEqual(p["environment"]["computeType"], "BUILD_GENERAL1_LARGE")
            self.assertEqual(p["buildBatchConfig"]["timeoutInMins"], p["timeoutInMinutes"])
        self.assertEqual(fake.projects["protocol-pr-gate"]["webhook"]["filterGroups"], FILTERS)

    def test_applyToOneGateLeavesTheOthers(self):
        fake = FakeAws()
        code, _ = run_main(fake, "apply", "--gate", "pr")
        self.assertEqual(code, 0)
        self.assertEqual({next(v for k, v in zip(u[2::2], u[3::2]) if k in ("--name", "--project-name")) for u in fake.updates},
                         {"protocol-pr-gate"})
        self.assertEqual(run_main(fake, "check", "--gate", "merge")[0], 1)

    def test_aDryRunPrintsTheCommandsAndRunsNone(self):
        fake = FakeAws()
        code, out = run_main(fake, "apply", "--dry-run")
        self.assertEqual(code, 0)
        self.assertEqual(fake.updates, [])
        self.assertIn("aws codebuild update-webhook --project-name protocol-pr-gate --build-type BUILD_BATCH", out)

    def test_applyFailsWhenTheWebhookLosesItsFilters(self):
        code, _ = run_main(FakeAws(drop_filters_on_webhook_update=True), "apply", "--gate", "pr")
        self.assertIn("filters or PR build policy changed", str(code))


if __name__ == "__main__":
    unittest.main()
