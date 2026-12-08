"""The deployment verifier must accept the recorded, built contracts and refuse everything else."""

import copy
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import verify_deployment as vd

CHAIN = 84532


def addr(n):
    return "0x" + format(n, "040x")


DEPLOYER = addr(0xDE9)
USDC = addr(0xC0)
HOLDERS = {"admin": addr(0xA1), "owner": addr(0xA2), "curator": addr(0xA3), "allocator": addr(0xA4), "guardian": addr(0xA5)}
ROLE_IDS = {"ADMIN_ROLE": 0, "OWNER_ROLE": 4, "CURATOR_ROLE": 1, "ALLOCATOR_ROLE": 2, "GUARDIAN_ROLE": 3}
NAMES = {name: addr(0x1000 + i) for i, name in enumerate(vd.LIBRARIES + vd.CONTRACTS)}
VAULT_SLOT, VAULT_OFFSET = 7, 4
# Stand-ins for the pinned PSM3 and sUSDS, written into the checkout's Addresses.sol so the tool reads them there.
PSM3, SUSDS = addr(0x95), addr(0x5D5)
ADDRESSES_SOL = (
    "library Addresses {\n"
    f"    address internal constant PSM3 = {PSM3};\n"
    f"    address internal constant SUSDS = {SUSDS};\n"
    "}\n"
)
CONFIG = (
    f"[governance.{CHAIN}]\n"
    + "".join(f'{key} = "{value}"\n' for key, value in HOLDERS.items())
)


def git(cwd, *args):
    cmd = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", *args]
    return subprocess.run(cmd, cwd=cwd, check=True, capture_output=True, text=True, encoding="utf-8").stdout.strip()


def build_code(name):
    """Runtime code: a tag, a 32-byte immutable slot, a 20-byte link slot, a tail."""
    return bytes([len(name)]) + name.encode().ljust(16, b"\x00") + bytes(32) + bytes(20) + b"\xbb" * 8


def artifact(name):
    code = build_code(name)
    text = "0x" + code.hex()
    link = {}
    if name == "MetaVifi":
        start = 1 + 16 + 32
        placeholder = "__$" + "ab" * 17 + "$__"
        text = text[:2 + 2 * start] + placeholder + text[2 + 2 * (start + 20):]
        link = {"src/lib/AycLib.sol": {"AycLib": [{"start": start, "length": 20}]}}
    out = {"deployedBytecode": {"object": text, "linkReferences": link,
                                "immutableReferences": {"1": [{"start": 17, "length": 32}]}}}
    if name == "OracleGate":
        doors = vd.CURATED_GATE_DOORS + vd.GUARDIAN_GATE_DOORS
        out["methodIdentifiers"] = {f"{door}(bytes32)": format(0x1000 + i, "08x") for i, door in enumerate(doors)}
        out["methodIdentifiers"]["zk()"] = "deadbeef"
    if name == "MetaVifi":
        out["storageLayout"] = {"storage": [{"label": "x", "slot": "0", "offset": 0},
                                            {"label": "vault", "slot": str(VAULT_SLOT), "offset": VAULT_OFFSET}]}
    return out


def onchain_code(name, where):
    """What the deployed contract holds: the build with its immutable slot filled in and the link patched."""
    code = bytearray(build_code(name))
    code[17:49] = bytes(12) + bytes.fromhex(where[2:])
    if name == "MetaVifi":
        code[49:69] = bytes.fromhex(NAMES["AycLib"][2:])
    return "0x" + code.hex()


class FakeCast:
    def __init__(self):
        self.codes = {where: onchain_code(name, where) for name, where in NAMES.items()}
        self.members = {(role, HOLDERS[key]) for role, key in zip(ROLE_IDS.values(), HOLDERS)}
        self.pointers = {
            ("core", "factory()(address)"): NAMES["ViFiFactory"],
            ("core", "keeper()(address)"): NAMES["VifiKeeper"],
            ("core", "governance()(address)"): NAMES["VifiGovernance"],
            ("core", "usdc()(address)"): USDC,
            ("keeper", "metaVifi()(address)"): NAMES["MetaVifi"],
            ("keeper", "factory()(address)"): NAMES["ViFiFactory"],
            ("factory", "vpammHook()(address)"): NAMES["vpAMMHook"],
            ("gate", "zk()(address)"): NAMES["OracleZk"],
            ("vault", "asset()(address)"): USDC,
        }
        self.vault_word = int(NAMES["VifiUSDC"], 16) << (8 * VAULT_OFFSET)
        self.chain = CHAIN
        # None maps every gate door to the role it should hold; a number maps every door to that role.
        self.selector_role = None
        # The Curator role's execution delay as the governance reports it. The config holds none.
        self.curator_delay = 0
        self.guardian_door_role = ROLE_IDS["GUARDIAN_ROLE"]
        self.receipts = {}
        self.block = None
        # Genesis: the deploy key holds every role, then hands each one to its configured holder.
        self.events = [grant(role, DEPLOYER) for role in ROLE_IDS.values()]
        self.events += [grant(role, HOLDERS[key]) for role, key in zip(ROLE_IDS.values(), HOLDERS)]
        self.events += [revoke(role, DEPLOYER) for role in ROLE_IDS.values()]
        self.receipt_events = {}

    def chain_id(self):
        return self.chain

    def block_number(self):
        return 100

    def logs(self, where, from_block):
        assert where.lower() == NAMES["VifiGovernance"] and from_block == 7
        return self.events

    def receipt_logs(self, tx_hash):
        return self.receipt_events.get(tx_hash, [])

    def code(self, to):
        return self.codes.get(to.lower(), "0x")

    def receipt(self, tx_hash, field):
        if tx_hash not in self.receipts:
            raise ValueError("chain read failed: cast receipt")
        return self.receipts[tx_hash][field]

    def storage(self, to, slot):
        assert to.lower() == NAMES["MetaVifi"] and int(slot) == VAULT_SLOT
        return hex(self.vault_word)

    def call(self, to, signature, *args):
        to = to.lower()
        if signature.endswith("_ROLE()(uint64)"):
            return [str(ROLE_IDS[signature.split("(")[0]])]
        if signature == "hasRole(uint64,address)(bool,uint32)":
            delay = self.curator_delay if int(args[0]) == ROLE_IDS["CURATOR_ROLE"] else 0
            return ["true" if (int(args[0]), args[1].lower()) in self.members else "false", str(delay)]
        if signature == "getTargetFunctionRole(address,bytes4)(uint64)":
            if self.selector_role is not None:
                return [str(self.selector_role)]
            doors = vd.CURATED_GATE_DOORS + vd.GUARDIAN_GATE_DOORS
            door = doors[int(args[1], 16) - 0x1000]
            if door in vd.GUARDIAN_GATE_DOORS:
                return [str(self.guardian_door_role)]
            return [str(ROLE_IDS["CURATOR_ROLE"])]
        holder = {NAMES["MetaVifi"]: "core", NAMES["VifiKeeper"]: "keeper", NAMES["ViFiFactory"]: "factory",
                  NAMES["OracleGate"]: "gate", NAMES["VifiUSDC"]: "vault"}[to]
        return [self.pointers[(holder, signature)]]


def tx_hash(name):
    return "0x" + name.encode().hex().ljust(64, "0")


def event(topic, role, account, tx):
    return {"address": NAMES["VifiGovernance"], "topics": [topic, "0x" + format(role, "064x"), "0x" + account[2:].rjust(64, "0")],
            "data": "0x", "transactionHash": tx}


def grant(role, account, tx=tx_hash("VifiGovernance")):
    return event(vd.ROLE_GRANTED, role, account, tx)


def revoke(role, account, tx=tx_hash("VifiGovernance")):
    return event(vd.ROLE_REVOKED, role, account, tx)


def make_record(commit):
    chain = {"from": DEPLOYER, "chainId": "0x14a34"}
    txs = []
    for name in ("VifiGovernance", "MetaVifi", "vpAMMHook", "ViFiFactory", "VifiKeeper"):
        txs.append({"hash": tx_hash(name), "transactionType": "CREATE", "contractName": name,
                    "contractAddress": NAMES[name], "arguments": ["x"], "transaction": chain})
    txs.append({"hash": tx_hash("VifiUSDC"), "transactionType": "CREATE", "contractName": "VifiUSDC",
                "contractAddress": NAMES["VifiUSDC"],
                "arguments": [NAMES["MetaVifi"], USDC, NAMES["VifiGovernance"], "86400", "172800"],
                "transaction": chain})
    txs.append({"hash": tx_hash("OracleGate"), "transactionType": "CREATE", "contractName": "OracleGate",
                "contractAddress": NAMES["OracleGate"], "arguments": ["x"], "transaction": chain,
                "additionalContracts": [{"transactionType": "CREATE", "contractName": "OracleZk",
                                         "address": NAMES["OracleZk"]}]})
    libraries = [f"src/lib/{name}.sol:{name}:{NAMES[name]}" for name in vd.LIBRARIES]
    return {"commit": commit, "transactions": txs, "receipts": [{"status": "0x1"} for _ in txs], "pending": [],
            "libraries": libraries}


class DeploymentVerifierTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        git(self.root, "init", "-q")
        (self.root / "src").mkdir()
        (self.root / "src" / "A.sol").write_text("contract A {}", encoding="utf-8")
        (self.root / "config.toml").write_text(CONFIG, encoding="utf-8")
        (self.root / "script" / "helpers").mkdir(parents=True)
        (self.root / "script" / "helpers" / "Addresses.sol").write_text(ADDRESSES_SOL, encoding="utf-8")
        git(self.root, "add", ".")
        git(self.root, "commit", "-q", "-m", "tagged source")
        self.commit = git(self.root, "rev-parse", "--short", "HEAD")
        for name in NAMES:
            path = self.root / "out" / f"{name}.sol" / f"{name}.json"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(artifact(name)), encoding="utf-8")
        self.record = make_record(self.commit)
        self.cast = FakeCast()
        self.cast.receipts = {tx["hash"]: {"contractAddress": tx["contractAddress"], "status": "true", "blockNumber": "7"}
                              for tx in self.record["transactions"]}

    def write_record(self):
        path = self.root / "broadcast" / vd.GENESIS / str(CHAIN) / "run-latest.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(self.record), encoding="utf-8")

    def run_verify(self, **kwargs):
        self.write_record()
        kwargs.setdefault("replay_events", True)
        return vd.verify(self.root, CHAIN, self.cast, **kwargs)

    def assertRefused(self, errors, text):
        self.assertTrue(any(text in error for error in errors), f"{text!r} not in {errors}")

    def test_the_recorded_and_built_deployment_passes(self):
        errors, names = self.run_verify()
        self.assertEqual(errors, [])
        self.assertEqual(names["MetaVifi"], NAMES["MetaVifi"])

    def test_operator_inputs_that_match_the_record_pass(self):
        supplied = {"core": NAMES["MetaVifi"].upper().replace("0X", "0x"), "keeper": NAMES["VifiKeeper"],
                    "oracle_gate": NAMES["OracleGate"], "lp_vault": NAMES["VifiUSDC"], "governance": NAMES["VifiGovernance"]}
        self.assertEqual(self.run_verify(supplied=supplied)[0], [])

    def test_a_look_alike_input_is_refused_even_with_good_code(self):
        look_alike = addr(0xBAD)
        self.cast.codes[look_alike] = onchain_code("VifiKeeper", look_alike)
        errors, _ = self.run_verify(supplied={"keeper": look_alike})
        self.assertRefused(errors, "is not the VifiKeeper in the record")

    def test_wrong_lp_vault_is_refused(self):
        errors, _ = self.run_verify(supplied={"lp_vault": addr(0xBAD)})
        self.assertRefused(errors, "LP_VAULT")

    def test_one_changed_byte_in_a_library_is_refused(self):
        where = NAMES["AirlockLib"]
        code = bytearray.fromhex(self.cast.codes[where][2:])
        code[-1] ^= 1
        self.cast.codes[where] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], "AirlockLib")

    def test_extra_code_in_a_contract_is_refused(self):
        self.cast.codes[NAMES["VifiKeeper"]] += "60006000fd"
        self.assertRefused(self.run_verify()[0], "code is")

    def test_a_library_that_does_not_hold_its_own_address_is_refused(self):
        where = NAMES["OtcLib"]
        self.cast.codes[where] = onchain_code("OtcLib", addr(0xBAD))
        self.assertRefused(self.run_verify()[0], "own address")

    def test_a_contract_linked_to_the_wrong_library_is_refused(self):
        code = bytearray.fromhex(self.cast.codes[NAMES["MetaVifi"]][2:])
        code[49:69] = bytes.fromhex(addr(0xBAD)[2:])
        self.cast.codes[NAMES["MetaVifi"]] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], "MetaVifi")

    def test_a_recorded_contract_without_code_is_refused(self):
        del self.cast.codes[NAMES["OracleGate"]]
        self.assertRefused(self.run_verify()[0], "has no code")

    def test_immutable_values_may_differ(self):
        where = NAMES["VifiKeeper"]
        code = bytearray.fromhex(self.cast.codes[where][2:])
        code[17:49] = b"\x01" * 32
        self.cast.codes[where] = "0x" + code.hex()
        self.assertEqual(self.run_verify()[0], [])

    def test_wiring_to_another_keeper_is_refused(self):
        self.cast.pointers[("core", "keeper()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "core.keeper()")

    def test_core_bound_to_another_vault_is_refused(self):
        self.cast.vault_word = int(addr(0xBAD), 16) << (8 * VAULT_OFFSET)
        self.assertRefused(self.run_verify()[0], "core vault slot")

    def test_vault_asset_must_match_the_core_asset(self):
        self.cast.pointers[("vault", "asset()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "vault.asset()")

    def test_gate_doors_must_map_to_the_curator(self):
        self.cast.selector_role = 0
        self.assertRefused(self.run_verify()[0], "maps to role")

    def test_the_anchor_reset_approval_must_map_to_the_guardian(self):
        self.cast.guardian_door_role = ROLE_IDS["CURATOR_ROLE"]
        self.assertRefused(self.run_verify()[0], "OracleGate.approveAnchorReset maps to role")

    def test_a_metadata_hash_from_another_checkout_passes_and_an_opcode_does_not(self):
        def code(op, hash_byte):
            return "0x" + op + "a264697066735822" + hash_byte * 34 + "64736f6c634300081e0033"
        built = {"deployedBytecode": {"object": code("6001", "11")}}
        self.assertIsNone(vd.code_difference(code("6001", "22"), built, {}))
        self.assertIsNotNone(vd.code_difference(code("6002", "22"), built, {}))

    def test_the_input_checks_do_not_replay_the_events(self):
        self.cast.events.append(grant(ROLE_IDS["OWNER_ROLE"], addr(0xBAD)))
        self.cast.logs = None  # a call would raise
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    def test_no_run_compares_a_curator_delay_with_the_config(self):
        # The config holds no delay: the Owner sets it on the role after genesis. A role at any delay passes
        # in both the genesis run and the per-recipe run.
        self.cast.curator_delay = 86400
        self.assertEqual(self.run_verify()[0], [])
        self.cast.logs = None  # a call would raise
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    def test_the_input_checks_still_refuse_a_missing_curator(self):
        self.cast.members.discard((ROLE_IDS["CURATOR_ROLE"], HOLDERS["curator"]))
        self.assertRefused(self.run_verify(replay_events=False)[0], "does not hold CURATOR_ROLE")

    def test_an_extra_role_member_from_genesis_is_refused(self):
        self.cast.events.append(grant(ROLE_IDS["OWNER_ROLE"], addr(0xBAD)))
        self.assertRefused(self.run_verify()[0], f"{addr(0xBAD)} holds role 4")

    def test_a_grant_from_a_leaked_key_is_refused_even_when_revoked_again(self):
        leaked = "0x" + "be" * 32
        self.cast.events += [grant(ROLE_IDS["ADMIN_ROLE"], addr(0xBAD), leaked),
                             revoke(ROLE_IDS["ADMIN_ROLE"], addr(0xBAD), leaked)]
        self.assertRefused(self.run_verify()[0], f"governance changed in {leaked}")

    def test_a_change_a_configured_safe_executed_passes(self):
        executed = "0x" + "5a" * 32
        self.cast.events.append(revoke(ROLE_IDS["GUARDIAN_ROLE"], HOLDERS["guardian"], executed))
        self.cast.receipt_events[executed] = [{"address": HOLDERS["owner"], "topics": [vd.EXECUTION_SUCCESS]}]
        self.assertEqual(self.run_verify()[0], [])

    def test_an_execution_by_a_safe_the_config_does_not_name_is_refused(self):
        executed = "0x" + "5a" * 32
        self.cast.events.append(revoke(ROLE_IDS["GUARDIAN_ROLE"], HOLDERS["guardian"], executed))
        self.cast.receipt_events[executed] = [{"address": addr(0xBAD), "topics": [vd.EXECUTION_SUCCESS]}]
        self.assertRefused(self.run_verify()[0], f"governance changed in {executed}")

    def test_rpcs_that_disagree_are_refused(self):
        lying = FakeCast()
        lying.codes[NAMES["MetaVifi"]] = onchain_code("MetaVifi", NAMES["MetaVifi"]) + "00"
        self.cast = vd.CrossCheckedCast([self.cast, lying])
        self.assertRefused(self.run_verify()[0], "the RPCs disagree on code")

    def test_rpcs_that_agree_pass_and_read_one_block(self):
        honest = FakeCast()
        self.cast = vd.CrossCheckedCast([FakeCast(), honest])
        for fake in self.cast._casts:
            fake.receipts = {tx["hash"]: {"contractAddress": tx["contractAddress"], "status": "true", "blockNumber": "7"}
                             for tx in self.record["transactions"]}
        self.assertEqual(self.run_verify()[0], [])
        self.assertEqual(honest.block, 100)

    def test_base_mainnet_needs_two_different_rpcs(self):
        with self.assertRaisesRegex(ValueError, "two different RPCs"):
            vd.chain_reader(vd.MAINNET_CHAIN_ID, "cast", ["https://a.example", "https://a.example"])

    def test_a_missing_holder_is_refused(self):
        self.cast.members.discard((0, HOLDERS["admin"]))
        self.assertRefused(self.run_verify()[0], "does not hold ADMIN_ROLE")

    def test_a_deploy_key_that_kept_a_role_is_refused(self):
        self.cast.members.add((2, DEPLOYER))
        self.assertRefused(self.run_verify()[0], "deploy key")

    def test_old_genesis_record_is_refused(self):
        for tx in self.record["transactions"]:
            if tx.get("contractName") == "VifiUSDC":
                tx["contractName"] = "MetaVifiFloatStrategy"
        with self.assertRaisesRegex(ValueError, "lacks VifiUSDC"):
            self.run_verify()

    def test_one_contract_at_two_addresses_is_refused(self):
        self.record["transactions"].append(copy.deepcopy(self.record["transactions"][1]))
        self.record["transactions"][-1]["contractAddress"] = addr(0xBAD)
        self.record["receipts"].append({"status": "0x1"})
        with self.assertRaisesRegex(ValueError, "more than once"):
            self.run_verify()

    def test_record_for_another_chain_is_refused(self):
        self.record["transactions"][0]["transaction"]["chainId"] = "0x2105"
        with self.assertRaisesRegex(ValueError, "another chain"):
            self.run_verify()

    def test_wrong_rpc_chain_is_refused(self):
        self.cast.chain = 8453
        with self.assertRaisesRegex(ValueError, "RPC chain"):
            self.run_verify()

    def test_unfinished_broadcast_is_refused(self):
        self.record["pending"] = ["0xabc"]
        with self.assertRaisesRegex(ValueError, "did not finish"):
            self.run_verify()
        self.record["pending"] = []
        self.record["receipts"].pop()
        with self.assertRaisesRegex(ValueError, "without receipts"):
            self.run_verify()

    def test_failed_transaction_is_refused(self):
        self.record["receipts"][0]["status"] = "0x0"
        with self.assertRaisesRegex(ValueError, "failed transaction"):
            self.run_verify()

    def test_record_from_a_commit_this_checkout_lacks_is_refused(self):
        self.record["commit"] = "deadbee"
        with self.assertRaisesRegex(ValueError, "no commit"):
            self.run_verify()

    def test_a_later_release_still_verifies_against_the_live_genesis(self):
        (self.root / "src" / "A.sol").write_text("contract A { function f() external {} }", encoding="utf-8")
        git(self.root, "commit", "-q", "-am", "a later release changes source the genesis does not use")
        self.assertEqual(self.run_verify()[0], [])

    def test_a_later_release_that_changes_deployed_code_is_refused_by_the_code_check(self):
        path = self.root / "out" / "MetaVifi.sol" / "MetaVifi.json"
        changed = artifact("MetaVifi")
        changed["deployedBytecode"]["object"] = changed["deployedBytecode"]["object"][:-2] + "cc"
        path.write_text(json.dumps(changed), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "MetaVifi")

    def test_a_record_address_the_chain_did_not_create_is_refused(self):
        self.cast.receipts[tx_hash("VifiKeeper")]["contractAddress"] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "created")

    def test_a_record_transaction_that_failed_on_chain_is_refused(self):
        self.cast.receipts[tx_hash("MetaVifi")]["status"] = "false"
        self.assertRefused(self.run_verify()[0], "did not succeed")

    def test_a_record_transaction_the_chain_does_not_know_is_refused(self):
        del self.cast.receipts[tx_hash("ViFiFactory")]
        self.assertRefused(self.run_verify()[0], "receipts: chain read failed")

    def test_one_failed_chain_read_does_not_hide_the_other_findings(self):
        self.cast.receipts[tx_hash("VifiKeeper")]["contractAddress"] = addr(0xBAD)
        del self.cast.codes[NAMES["OracleGate"]]
        errors, _ = self.run_verify()
        self.assertRefused(errors, "created")
        self.assertRefused(errors, "has no code")

    def test_the_gate_door_policy_does_not_come_from_the_record(self):
        for tx in self.record["transactions"]:
            tx.pop("function", None)
        self.cast.selector_role = 0
        self.assertRefused(self.run_verify()[0], "OracleGate.registerCurrency maps to role")

    def test_committing_the_record_itself_does_not_count_as_a_source_change(self):
        self.write_record()
        git(self.root, "add", "broadcast")
        git(self.root, "commit", "-q", "-m", "record")
        self.assertEqual(vd.verify(self.root, CHAIN, self.cast)[0], [])

    def adapter_at(self, adapter):
        """Both adapter builds are in out/, and the adapter's pointers answer as an honest one's do."""
        for name in vd.ADAPTER_BUILDS:
            path = self.root / "out" / f"{name}.sol" / f"{name}.json"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(artifact(name)), encoding="utf-8")
        self.cast.pointers[("adapter", "metaVifi()(address)")] = NAMES["MetaVifi"]
        self.cast.pointers[("adapter", "usdc()(address)")] = USDC
        self.cast.pointers[("adapter", "psm()(address)")] = PSM3
        self.cast.pointers[("adapter", "susds()(address)")] = SUSDS
        original_call = self.cast.call
        self.cast.call = lambda to, sig, *a: [self.cast.pointers[("adapter", sig)]] if to.lower() == adapter else original_call(to, sig, *a)

    def test_an_adapter_is_proved_by_its_code(self):
        adapter = addr(0xADA)
        name = "ERC4626Adapter"
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        tampered = bytearray.fromhex(self.cast.codes[adapter][2:])
        tampered[-1] ^= 1
        self.cast.codes[adapter] = "0x" + tampered.hex()
        self.assertRefused(self.run_verify(adapter=adapter)[0], "ERC4626Adapter")
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.cast.pointers[("adapter", "usdc()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify(adapter=adapter)[0], "adapter.usdc()")

    def test_the_susds_adapter_is_proved_by_its_code_too(self):
        adapter = addr(0xADB)
        name = "SusdsAdapter"
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        tampered = bytearray.fromhex(self.cast.codes[adapter][2:])
        tampered[-1] ^= 1
        self.cast.codes[adapter] = "0x" + tampered.hex()
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, "SusdsAdapter")
        self.assertRefused(errors, "ERC4626Adapter")
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.cast.pointers[("adapter", "metaVifi()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify(adapter=adapter)[0], "adapter.metaVifi()")

    def susds_adapter(self, address_):
        self.adapter_at(address_)
        self.cast.codes[address_] = onchain_code("SusdsAdapter", address_)

    def test_the_susds_adapter_must_hold_the_pinned_psm3(self):
        adapter = addr(0xADC)
        self.susds_adapter(adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        self.cast.pointers[("adapter", "psm()(address)")] = addr(0xBAD)
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, f"adapter.psm() is {addr(0xBAD)}, the pinned PSM3 in script/helpers/Addresses.sol is {PSM3}")
        self.assertEqual(len(errors), 1)

    def test_the_susds_adapter_must_hold_the_pinned_susds(self):
        adapter = addr(0xADD)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "susds()(address)")] = addr(0xBAD)
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, f"adapter.susds() is {addr(0xBAD)}, the pinned SUSDS in script/helpers/Addresses.sol is {SUSDS}")
        self.assertEqual(len(errors), 1)

    def test_the_susds_adapter_over_the_two_pins_swapped_is_refused(self):
        adapter = addr(0xADE)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "psm()(address)")] = SUSDS
        self.cast.pointers[("adapter", "susds()(address)")] = PSM3
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, "adapter.psm()")
        self.assertRefused(errors, "adapter.susds()")

    def test_the_erc4626_adapter_is_not_asked_for_a_psm3(self):
        adapter = addr(0xADF)
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code("ERC4626Adapter", adapter)
        del self.cast.pointers[("adapter", "psm()(address)")]
        del self.cast.pointers[("adapter", "susds()(address)")]
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])

    def test_a_checkout_that_pins_no_psm3_is_an_error_not_a_pass(self):
        adapter = addr(0xAE0)
        self.susds_adapter(adapter)
        (self.root / "script" / "helpers" / "Addresses.sol").write_text("library Addresses {}\n", encoding="utf-8")
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")

    def write_addresses(self, text):
        (self.root / "script" / "helpers" / "Addresses.sol").write_text(text, encoding="utf-8")

    def test_a_checkout_that_pins_the_psm3_twice_is_an_error_not_a_pass(self):
        adapter = addr(0xAE1)
        self.susds_adapter(adapter)
        self.write_addresses(ADDRESSES_SOL + f"address internal constant PSM3 = {addr(0xBAD)};\n")
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")

    def test_a_commented_out_constant_is_not_a_pin(self):
        adapter = addr(0xAE2)
        self.susds_adapter(adapter)
        decoys = (f"// address internal constant PSM3 = {addr(0xDEAD)};\n"
                  f"/* address internal constant SUSDS = {addr(0xDEAD)};\n   more */\n")
        self.write_addresses(decoys + ADDRESSES_SOL)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])

    def test_a_commented_out_constant_does_not_stand_in_for_a_renamed_one(self):
        adapter = addr(0xAE3)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "psm()(address)")] = addr(0xDEAD)
        self.write_addresses(f"// address internal constant PSM3 = {addr(0xDEAD)};\n"
                             + ADDRESSES_SOL.replace("PSM3", "PSM3_REAL"))
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")


class FundFloatRecipeTest(unittest.TestCase):
    def test_the_record_check_runs_before_the_deposit_is_sent(self):
        result = subprocess.run([
            "make", "-n", "fund-float", "LP_PASSWORD=x", f"LP_SENDER={addr(2)}", f"LP_VAULT={addr(4)}",
            "CHAIN_ID=31337", "RPC_URL_31337=http://127.0.0.1:1",
        ], cwd=ROOT, capture_output=True, text=True)
        lines = result.stdout.splitlines()
        check = next(i for i, line in enumerate(lines) if "verify_deployment.py" in line and "--lp-vault" in line)
        send = next(i for i, line in enumerate(lines) if "FundFloat.s.sol" in line)
        self.assertLess(check, send)


if __name__ == "__main__":
    unittest.main()
