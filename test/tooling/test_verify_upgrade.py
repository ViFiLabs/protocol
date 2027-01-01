"""With --upgrade the verifier checks the planned logic in place of the live one, and what stands in the way of it."""

import json
import re
import shutil
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_storage_layout
import test_verify_deployment as fixtures
import verify_deployment as vd

addr = fixtures.addr
NAMES, CORE, VAULT, TIMELOCK = fixtures.NAMES, fixtures.CORE, fixtures.VAULT, fixtures.TIMELOCK
NEW = {name: addr(0x5000 + i) for i, name in enumerate(vd.UPGRADEABLE)}
NEW_AYC = addr(0x5100)
SCHEDULED = "0x" + "ab" * 32


class UpgradeCheckTest(unittest.TestCase):
    use_fixture = fixtures.DeploymentVerifierTest.setUp
    set_pins = fixtures.DeploymentVerifierTest.set_pins
    use_mainnet = fixtures.DeploymentVerifierTest.use_mainnet
    write_record = fixtures.DeploymentVerifierTest.write_record
    run_verify = fixtures.DeploymentVerifierTest.run_verify
    assertNoted = fixtures.DeploymentVerifierTest.assertNoted
    assertRefused = fixtures.DeploymentVerifierTest.assertRefused

    def setUp(self):
        self.use_fixture()
        for name, where in NEW.items():
            self.deploy(name, where)
        build = mock.patch.object(vd.layout, "build", lambda root, forge: fixtures.layout_of("a"))
        build.start()
        self.addCleanup(build.stop)

    def deploy(self, name, where):
        """A correct logic contract of `name` at `where`, which nothing points at yet."""
        self.cast.codes[where] = fixtures.onchain_code(name, where)

    def check(self, upgrade, **kwargs):
        return self.run_verify(upgrade=upgrade, **kwargs)[0]

    def planned(self, upgrade, salt=0):
        """The id the fake timelock gives the batch of `upgrade`."""
        calls, targets = [], []
        holders = {"MetaVifi": CORE, "OracleGate": fixtures.GATE, "OracleZk": fixtures.ZK, "VifiUSDC": VAULT,
                   "ssAMMHook": fixtures.SSAMM_BEACON, "VARQHook": fixtures.VARQ_BEACON,
                   "vpAMMHook": fixtures.VPAMM_BEACON}
        for name, (logic, data) in vd.parse_upgrades(upgrade).items():
            targets.append(holders[name])
            calls.append(self.cast.calldata("upgradeTo(address)", logic) if name in vd.HOOKS
                         else self.cast.calldata("upgradeToAndCall(address,bytes)", logic, data))
        return self.cast.operation(f"[{','.join(targets)}]", f"[{','.join('0' for _ in targets)}]",
                                   f"[{','.join(calls)}]", vd.ZERO_WORD, "0x" + format(salt, "064x"))

    def noted(self, upgrade, state, salt=0):
        self.assertNoted(f"planned operation {self.planned(upgrade, salt)}, salt 0x{salt:064x}: {state}")

    def schedule(self, operation, target, state="waiting"):
        self.cast.operations[operation] = state
        self.cast.timelock_events.append({
            "address": TIMELOCK, "topics": [vd.CALL_SCHEDULED, operation, "0x" + "0" * 64],
            "data": "0x" + target[2:].rjust(64, "0") + "0" * 64, "transactionHash": fixtures.tx_hash("schedule")})
        self.cast.receipt_events[fixtures.tx_hash("schedule")] = [
            {"address": fixtures.HOLDERS["owner"], "topics": [vd.EXECUTION_SUCCESS]}]

    def both(self):
        return f"MetaVifi:{NEW['MetaVifi']},ssAMMHook:{NEW['ssAMMHook']}"

    # The planned logic in place of the live one ---------------------------------------------------------------

    def test_a_planned_upgrade_of_every_contract_passes_and_names_its_operation(self):
        upgrade = ",".join(f"{name}:{where}" for name, where in NEW.items())
        self.assertEqual(self.check(upgrade), [])
        self.noted(upgrade, "not queued")

    def test_the_planned_logic_is_what_gets_checked(self):
        for name, where in NEW.items():
            with self.subTest(name):
                code = self.cast.codes.pop(where)
                self.assertRefused(self.check(f"{name}:{where}"), f"{name} {where} has no code")
                self.cast.codes[where] = code

    def test_planned_logic_with_other_code_is_refused(self):
        where = NEW["ssAMMHook"]
        self.cast.codes[where] += "00"
        self.assertRefused(self.check(f"ssAMMHook:{where}"), f"ssAMMHook {where}: code is")

    def test_a_contract_that_already_runs_the_planned_logic_is_refused(self):
        for name in ("MetaVifi", "VARQHook"):
            with self.subTest(name):
                self.assertRefused(self.check(f"{name}:{NAMES[name]}"), f"{name} already runs {NAMES[name]}")

    def test_live_logic_that_genesis_did_not_create_passes_with_a_note(self):
        self.cast.implementation = NEW["MetaVifi"]
        self.cast.oracle_logic[VAULT] = NEW["VifiUSDC"]
        self.cast.beacon_logic[fixtures.SSAMM_BEACON] = NEW["ssAMMHook"]
        self.assertEqual(self.run_verify()[0], [])
        for name in ("MetaVifi", "VifiUSDC", "ssAMMHook"):
            self.assertNoted(f"{name} runs {NEW[name]}, which genesis did not create")
        self.assertFalse(any(note.startswith("OracleGate runs") for note in self.notes))

    def test_the_live_logic_of_each_hook_is_checked(self):
        for beacon, name in fixtures.BEACON_HOOKS.items():
            with self.subTest(name):
                self.cast.beacon_logic[beacon] = addr(0xBAD)
                self.assertRefused(self.run_verify()[0], f"{name} {addr(0xBAD)} has no code")
                self.cast.beacon_logic[beacon] = NAMES[name]

    def link(self, logic, library):
        code = bytearray.fromhex(self.cast.codes[logic][2:])
        start = 17 + 32 * fixtures.slots("MetaVifi")
        code[start:start + 20] = bytes.fromhex(library[2:])
        self.cast.codes[logic] = "0x" + code.hex()

    def test_the_libraries_are_the_ones_the_logic_links(self):
        where = NEW["MetaVifi"]
        self.cast.codes[NEW_AYC] = fixtures.onchain_code("AycLib", NEW_AYC)
        self.link(where, NEW_AYC)
        self.assertEqual(self.check(f"MetaVifi:{where}"), [])
        self.cast.codes[NEW_AYC] += "00"
        self.assertRefused(self.check(f"MetaVifi:{where}"), f"AycLib {NEW_AYC}: code is")

    def test_the_contracts_are_the_ones_the_layout_check_compares(self):
        self.assertEqual(vd.UPGRADEABLE, tuple(check_storage_layout.CONTRACTS))

    def test_hook_logic_over_another_address_is_refused(self):
        # The PoolManager of each hook, and the USDC of the VARQ hook.
        for name, slot in (("ssAMMHook", 0), ("VARQHook", 0), ("VARQHook", 2), ("vpAMMHook", 0)):
            with self.subTest(name, slot=slot):
                where = NEW[name]
                code = bytearray.fromhex(self.cast.codes[where][2:])
                code[17 + 32 * slot:49 + 32 * slot] = int(addr(0xBAD), 16).to_bytes(32, "big")
                self.cast.codes[where] = "0x" + code.hex()
                self.assertRefused(self.check(f"{name}:{where}"), f"{name} {where}: code differs from the build")
                self.deploy(name, where)

    def test_each_beacon_is_checked(self):
        for beacon, name in fixtures.BEACON_HOOKS.items():
            with self.subTest(name):
                good = self.cast.codes[beacon]
                self.cast.codes[beacon] = good + "00"
                self.assertRefused(self.run_verify()[0], f"HookBeacon {beacon}: code is")
                code = bytearray.fromhex(good[2:])
                code[17:49] = int(addr(0xBAD), 16).to_bytes(32, "big")
                self.cast.codes[beacon] = "0x" + code.hex()
                self.assertRefused(self.run_verify()[0], f"HookBeacon {beacon} holds {addr(0xBAD)} as an immutable")
                self.cast.codes[beacon] = good

    def test_a_proxy_past_its_first_initialized_version_is_noted(self):
        # A migration raises the version, and it stays raised when an upgrade returns to the genesis logic.
        self.cast.initialized = 2
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted("the proxy's initialized version is 2")
        self.cast.initialized = 0
        self.assertRefused(self.run_verify()[0], "the proxy's initialized version is 0, expected 1")

    # The timelock -----------------------------------------------------------------------------------------------

    def test_another_waiting_operation_on_a_contract_of_the_upgrade_is_refused(self):
        for target in (CORE, fixtures.SSAMM_BEACON, TIMELOCK):
            for state in ("waiting", "ready"):
                with self.subTest(target=target, state=state):
                    self.use_fixture()
                    self.setUp()
                    self.schedule(SCHEDULED, target, state)
                    self.assertRefused(self.check(self.both()),
                                       f"operation {SCHEDULED} waits on the timelock and calls {target}")

    def test_operations_that_cannot_touch_the_upgrade_are_left_alone(self):
        self.schedule(SCHEDULED, VAULT)
        self.schedule("0x" + "cd" * 32, CORE, "done")
        self.schedule("0x" + "ef" * 32, CORE, "cancelled")
        self.assertEqual(self.check(self.both()), [])
        self.assertEqual([note for note in self.notes if "also waits" in note],
                         [f"operation {SCHEDULED} also waits on the timelock and calls {VAULT}"])

    def test_another_operation_on_a_named_contract_is_refused_while_the_plan_waits_too(self):
        self.schedule(self.planned(self.both()), CORE)
        self.schedule(SCHEDULED, CORE)
        self.assertRefused(self.check(self.both()), f"operation {SCHEDULED} waits on the timelock and calls {CORE}")

    def test_a_queued_plan_whose_schedule_the_rpc_does_not_return_is_refused(self):
        self.cast.operations[self.planned(self.both())] = "waiting"
        self.assertRefused(self.check(self.both()), "the RPC gave no CallScheduled of it")

    def test_an_empty_answer_for_the_events_is_refused(self):
        self.cast.timelock_events, self.cast.events = [], []
        errors = self.check(self.both())
        for label, name in (("planned operation", "TimelockController"), ("timelock events", "TimelockController"),
                            ("governance events", "VifiGovernance")):
            self.assertRefused(errors, f"{label}: the RPC gave no role grant of {name} since genesis")

    def test_events_without_a_role_grant_are_refused(self):
        self.cast.timelock_events = [fixtures.timelock_revoke(fixtures.TIMELOCK_IDS["PROPOSER_ROLE"], fixtures.USDC)]
        self.cast.events = [fixtures.revoke(0, fixtures.USDC)]
        errors = self.check(self.both())
        for label, name in (("planned operation", "TimelockController"), ("timelock events", "TimelockController"),
                            ("governance events", "VifiGovernance")):
            self.assertRefused(errors, f"{label}: the RPC gave no role grant of {name} since genesis")

    def test_each_call_of_the_plan_is_noted_with_its_data_decoded(self):
        gate, hook = NEW["OracleGate"], NEW["ssAMMHook"]
        self.check(f"OracleGate:{gate}:0x00001000ab,ssAMMHook:{hook}")
        self.assertNoted(f"call on the OracleGate proxy {fixtures.GATE}: upgradeToAndCall({gate}, 0x00001000ab), and "
                         "the data calls registerCurrency(bytes32) with (ab)")
        self.assertNoted(f"call on the ssAMMHook beacon {fixtures.SSAMM_BEACON}: upgradeTo({hook})")
        self.check(f"OracleGate:{gate}:0xffffffff")
        self.assertNoted("and the data names no function of the OracleGate build")
        self.check(f"OracleGate:{gate}")
        self.assertNoted(f"call on the OracleGate proxy {fixtures.GATE}: upgradeToAndCall({gate}, 0x)")
        self.assertFalse(any("the data" in note for note in self.notes), self.notes)

    def test_the_output_names_the_checkout(self):
        self.check(self.both())
        self.assertNoted(f"checkout: {self.commit}")
        (self.root / "src" / "A.sol").write_text("contract A { uint256 x; }", encoding="utf-8")
        self.check(self.both())
        self.assertNoted(f"checkout: {self.commit}-dirty")

    def test_the_planned_operation_itself_may_wait(self):
        operation = self.planned(self.both())
        self.schedule(operation, CORE)
        self.assertEqual(self.check(self.both()), [])
        self.noted(self.both(), "queued, ready at unix time 1700000000")

    def test_the_same_logic_with_other_data_is_another_operation(self):
        core = f"MetaVifi:{NEW['MetaVifi']}"
        queued = self.planned(core + ":0x12345678")
        self.schedule(queued, CORE)
        self.assertRefused(self.check(core), f"operation {queued} waits on the timelock")
        self.assertEqual(self.check(core + ":0x12345678"), [])

    def test_the_order_of_the_upgrades_is_part_of_the_operation(self):
        reversed_ = ",".join(reversed(self.both().split(",")))
        self.assertNotEqual(self.planned(reversed_), self.planned(self.both()))
        self.check(reversed_)
        self.noted(reversed_, "not queued")

    def test_an_operation_that_ran_leaves_the_next_salt(self):
        self.cast.operations[self.planned(self.both())] = "done"
        self.cast.operations[self.planned(self.both(), 1)] = "done"
        self.assertEqual(self.check(self.both()), [])
        self.noted(self.both(), "not queued", 2)

    # The role rows ------------------------------------------------------------------------------------------------

    def test_a_missing_role_row_is_refused_only_once_the_operation_is_ready(self):
        self.cast.unmapped = {(CORE, "listAdapter")}
        core = f"MetaVifi:{NEW['MetaVifi']}"
        operation = self.planned(core)
        for state in (None, "waiting"):
            if state:
                self.schedule(operation, CORE, state)
            self.assertEqual(self.check(core), [])
            self.assertNoted("governance maps MetaVifi.listAdapter")
        self.cast.operations[operation] = "ready"
        self.assertRefused(self.check(core), "governance maps MetaVifi.listAdapter")
        self.noted(core, "ready to execute")
        self.assertRefused(self.run_verify()[0], "governance maps MetaVifi.listAdapter")

    def test_a_missing_gate_door_waits_like_any_other_row(self):
        self.cast.guardian_door_role = 0
        self.assertEqual(self.check(f"OracleGate:{NEW['OracleGate']}"), [])
        self.assertNoted("OracleGate.approveAnchorReset maps to role 0")
        self.assertRefused(self.run_verify()[0], "OracleGate.approveAnchorReset maps to role 0")

    def test_a_row_that_maps_to_the_wrong_role_is_refused_at_once(self):
        self.cast.selector_role = fixtures.ROLE_IDS["OWNER_ROLE"]
        errors = self.check(f"MetaVifi:{NEW['MetaVifi']}")
        self.assertRefused(errors, "governance maps MetaVifi.listAdapter")
        self.assertRefused(errors, "OracleGate.approveAnchorReset maps to role 4")

    # The storage layout -------------------------------------------------------------------------------------------

    def release(self, tag, *labels):
        (self.root / vd.layout.BASELINE).write_text(json.dumps(fixtures.layout_of(*labels)), encoding="utf-8")
        fixtures.git(self.root, "commit", "-q", "-am", tag)
        fixtures.git(self.root, "tag", tag)

    def with_build(self, *labels):
        return mock.patch.object(vd.layout, "build", lambda root, forge: fixtures.layout_of(*labels))

    def test_the_layout_appends_to_the_genesis_release(self):
        core = f"MetaVifi:{NEW['MetaVifi']}"
        with self.with_build("a", "b"):
            self.assertEqual(self.check(core), [])
        with self.with_build("b"):
            self.assertRefused(self.check(core), f"storage layout against {self.commit}: MetaVifi.a")

    def test_the_layout_appends_to_every_later_release(self):
        self.release("v1.0.0", "a", "b")
        self.release("v1.1.0", "a", "b", "c")
        core = f"MetaVifi:{NEW['MetaVifi']}"
        with self.with_build("a", "b", "c"):
            self.assertEqual(self.check(core), [])
        with self.with_build("a"):
            errors = self.check(core)
        self.assertRefused(errors, "storage layout against v1.0.0: MetaVifi.b: removed")
        self.assertRefused(errors, "storage layout against v1.1.0: MetaVifi.c: removed")
        self.assertFalse(any(self.commit in error for error in errors))

    def test_a_release_candidate_is_not_compared_and_the_output_says_so(self):
        fixtures.git(self.root, "checkout", "-q", "-b", "candidate")
        self.release("v1.0.0-rc.1", "z")
        fixtures.git(self.root, "checkout", "-q", "-")
        self.assertEqual(self.check(f"MetaVifi:{NEW['MetaVifi']}"), [])
        self.assertNoted(f"storage layout compared with {self.commit}: logic deployed from another commit, such as a "
                         "release candidate, is not covered")

    def test_a_checkout_with_no_release_tag_says_to_fetch_them(self):
        core = f"MetaVifi:{NEW['MetaVifi']}"
        self.assertEqual(self.check(core), [])
        self.assertNoted("run git fetch --tags first")
        fixtures.git(self.root, "tag", "v1.0.0")
        self.assertEqual(self.check(core), [])
        self.assertFalse(any("git fetch" in note for note in self.notes), self.notes)

    def test_a_release_without_a_layout_file_is_refused(self):
        fixtures.git(self.root, "rm", "-q", vd.layout.BASELINE)
        fixtures.git(self.root, "commit", "-q", "-m", "no layout")
        fixtures.git(self.root, "tag", "v1.0.0")
        self.assertRefused(self.check(f"MetaVifi:{NEW['MetaVifi']}"), "v1.0.0 has no tooling/storage_layout.json")

    def test_without_an_upgrade_the_timelock_batch_and_the_layout_are_not_read(self):
        self.schedule(SCHEDULED, CORE)
        with mock.patch.object(vd.layout, "build", mock.Mock(side_effect=AssertionError("built"))):
            self.assertEqual(self.run_verify()[0], [])
        self.assertFalse(any("planned operation" in note for note in self.notes))

    # CREATE2 receipts ---------------------------------------------------------------------------------------------

    def test_a_create2_transaction_is_proved_from_what_it_sent(self):
        sent = fixtures.tx_hash("ssAMMHook")
        self.cast.sent[sent]["input"] = "0x" + "22" * 32 + self.cast.sent[sent]["input"][66:]
        self.assertRefused(self.run_verify()[0], "ssAMMHook: the receipt of")

    def test_a_create2_transaction_sent_elsewhere_is_refused(self):
        self.cast.sent[fixtures.tx_hash("VARQHook")]["to"] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], f"was not sent to {vd.CREATE2_DEPLOYER}")

    def test_a_create2_transaction_that_failed_is_refused(self):
        self.cast.receipts[fixtures.tx_hash("ssAMMHook")]["status"] = "false"
        self.assertRefused(self.run_verify()[0], "did not succeed")

    def test_a_record_without_a_hook_logic_contract_is_refused(self):
        for name in fixtures.HOOK_CREATE2:
            with self.subTest(name):
                self.use_fixture()
                keep = [tx for tx in self.record["transactions"] if tx.get("contractName") != name]
                self.record["receipts"] = self.record["receipts"][:len(keep)]
                self.record["transactions"] = keep
                with self.assertRaisesRegex(ValueError, f"record lacks {name}"):
                    self.run_verify()

    # UPGRADE ------------------------------------------------------------------------------------------------------

    def test_data_that_calls_another_upgrade_is_refused(self):
        for selector in ("0x4f1ef286", "0x3659CFE6"):
            with self.subTest(selector), self.assertRaisesRegex(ValueError, "data of OracleGate calls another upgrade"):
                vd.parse_upgrades(f"OracleGate:{addr(0x77)}:{selector}00")

    def test_the_refused_selectors_are_the_two_upgrade_functions(self):
        cast = shutil.which("cast")
        if not cast:
            self.skipTest("cast is not on PATH")
        found = tuple(subprocess.run([cast, "sig", signature], capture_output=True, text=True, check=True).stdout.strip()
                      for signature in ("upgradeToAndCall(address,bytes)", "upgradeTo(address)"))
        self.assertEqual(found, vd.UPGRADE_SELECTORS)

    def test_upgrade_is_read_in_order(self):
        where = addr(0x77)
        self.assertEqual(vd.parse_upgrades(f"VifiUSDC:{where}:0xAB,ssAMMHook:{where}"),
                         {"VifiUSDC": (where, "0xab"), "ssAMMHook": (where, "0x")})
        self.assertEqual(list(vd.parse_upgrades(f"ssAMMHook:{where},MetaVifi:{where}")), ["ssAMMHook", "MetaVifi"])
        self.assertEqual(vd.parse_upgrades(""), {})

    def test_an_upgrade_that_is_not_the_shape_it_claims_is_refused(self):
        where = addr(0x77)
        for text, message in ((f"ViFiFactory:{where}", "UPGRADE names 'ViFiFactory'"),
                              (f"MetaVifi:{where},MetaVifi:{where}", "names MetaVifi twice"),
                              ("MetaVifi", "UPGRADE takes MetaVifi"),
                              (f"MetaVifi:{where}:0x:0x", "UPGRADE takes MetaVifi"),
                              (f"ssAMMHook:{where}:0x12", "UPGRADE takes ssAMMHook"),
                              (f"MetaVifi:{where}:0x1", "not 0x and whole bytes"),
                              (f"MetaVifi:{where}:12", "not 0x and whole bytes"),
                              ("MetaVifi:0x" + "0" * 40, "zero deployment address"),
                              ("MetaVifi:0x12", "zero deployment address"),
                              (f"MetaVifi:{where},", "UPGRADE names ''")):
            with self.subTest(text):
                with self.assertRaisesRegex(ValueError, message):
                    vd.parse_upgrades(text)


class LocalCastTest(unittest.TestCase):
    def test_keccak_and_calldata_ask_for_no_chain(self):
        calls = []

        def run(args, **_):
            calls.append(args)
            return subprocess.CompletedProcess(args, 0, stdout="0x12\n")

        with mock.patch.object(vd.subprocess, "run", run):
            cast = vd.Cast("cast", "https://rpc.example/key")
            cast.keccak("0x00")
            cast.calldata("upgradeTo(address)", addr(1))
            cast.transaction("0x12", "input")
        self.assertEqual(calls[0], ["cast", "keccak", "0x00"])
        self.assertEqual(calls[1], ["cast", "calldata", "upgradeTo(address)", addr(1)])
        self.assertEqual(calls[2], ["cast", "tx", "0x12", "input", "--rpc-url", "https://rpc.example/key"])

    def test_the_call_scheduled_topic_is_the_events_signature(self):
        cast = shutil.which("cast")
        if not cast:
            self.skipTest("cast is not on PATH")
        signature = "CallScheduled(bytes32,uint256,address,uint256,bytes,bytes32,uint256)"
        result = subprocess.run([cast, "sig-event", signature], capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), vd.CALL_SCHEDULED)


if __name__ == "__main__":
    unittest.main()
