"""Regression checks for the funding guard, layout check, and event allowlist."""

import copy
import io
import subprocess
import tempfile
from unittest.mock import patch
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
from verify_lp_vault import deployment, verify
from check_contract_layout import violations
import check_event_surface

VAULT = "0x" + "1" * 40
CORE = "0x" + "2" * 40
ASSET = "0x" + "3" * 40
OTHER = "0x" + "4" * 40


def record():
    return {"transactions": [
        {"contractName": "VifiUSDC", "contractAddress": VAULT, "transactionType": "CREATE",
         "arguments": [CORE, ASSET, "86400", "172800"], "transaction": {"chainId": "0x14a34"}},
        {"contractName": "MetaVifi", "contractAddress": CORE, "transactionType": "CREATE"},
    ]}


def chain_call(*args):
    values = {("chain-id",): "84532", ("call", CORE, "vault()(address)"): VAULT,
              ("call", VAULT, "asset()(address)"): ASSET, ("call", CORE, "usdc()(address)"): ASSET}
    return "0x6000" if args[0] == "code" else values[args]


class FundingGuardTest(unittest.TestCase):
    def test_correct_record_and_binding(self):
        self.assertEqual(verify(record(), VAULT.upper().replace("0X", "0x"), 84532, chain_call), VAULT)

    def test_wrong_vault_refused_before_chain_calls(self):
        def no_calls(*_):
            self.fail("wrong input must fail before chain calls")
        with self.assertRaisesRegex(ValueError, "LP_VAULT does not match"):
            verify(record(), OTHER, 84532, no_calls)

    def test_old_deployment_refused(self):
        old = record()
        old["transactions"][0]["contractName"] = "MetaVifiFloatStrategy"
        with self.assertRaisesRegex(ValueError, "deploy the new vault first"):
            deployment(old, VAULT, 84532)

    def test_ambiguous_deployment_refused(self):
        ambiguous = record()
        ambiguous["transactions"].append(copy.deepcopy(ambiguous["transactions"][0]))
        with self.assertRaisesRegex(ValueError, "exactly one"):
            deployment(ambiguous, VAULT, 84532)

    def test_wrong_record_chain_refused(self):
        with self.assertRaisesRegex(ValueError, "another chain"):
            deployment(record(), VAULT, 8453)

    def test_constructor_core_must_match_record(self):
        wrong = record()
        wrong["transactions"][0]["arguments"][0] = OTHER
        with self.assertRaisesRegex(ValueError, "recorded MetaVifi"):
            deployment(wrong, VAULT, 84532)

    def test_wrong_rpc_chain_binding_asset_and_code(self):
        cases = [(('chain-id',), "8453", "RPC chain"),
                 (("call", CORE, "vault()(address)"), OTHER, "another LP vault"),
                 (("call", VAULT, "asset()(address)"), OTHER, "asset does not match"),
                 (("call", CORE, "usdc()(address)"), OTHER, "core asset"),
                 (("code", VAULT), "0x", "no code")]
        for key, value, message in cases:
            with self.subTest(message=message):
                def call(*args):
                    return value if args == key else chain_call(*args)
                with self.assertRaisesRegex(ValueError, message):
                    verify(record(), VAULT, 84532, call)

    def test_funding_command_refuses_wrong_record_before_any_send(self):
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "cast"
            trace = Path(directory) / "trace"
            script.write_text("#!/bin/sh\necho \"$*\" >> \"" + str(trace) + "\"\nexit 1\n")
            script.chmod(0o755)
            result = subprocess.run([
                "make", "fund-float", "PASSWORD=test", f"VIFI_SENDER={CORE}",
                f"LP_VAULT={OTHER}", "CHAIN_ID=84532", f"CAST={script}",
                "RPC_URL_84532=http://127.0.0.1:1",
            ], cwd=ROOT, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(trace.exists(), "no cast call or transaction should precede record validation")


class LayoutTest(unittest.TestCase):
    def test_lifecycle_order(self):
        self.assertFalse(violations('''contract X {
            struct State { uint256 a; }
            event Changed();
            uint256 constant LIMIT = 1;
            uint256 value;
            modifier gate() { _; }
            constructor() {}
            function deposit() external {}
            function helper() internal view returns (uint256) { return value; }
            function balance() public view returns (uint256) { return value; }
            receive() external payable {}
        }'''))

    def test_view_between_mutators_fails(self):
        self.assertTrue(violations('''contract X {
            function balance() public view returns (uint256) { return 0; }
            function deposit() external {}
        }'''))

    def test_struct_after_storage_fails(self):
        self.assertTrue(violations('contract X { uint256 value; struct State { uint256 a; } }'))

    def test_each_contract_starts_a_new_layout(self):
        self.assertFalse(violations('''contract X { function balance() public view {} }
            contract Y { uint256 value; function deposit() external {} }'''))

    def test_comments_and_strings_are_ignored(self):
        self.assertFalse(violations('''contract X {
            // function balance() public view { }
            constructor() { string memory text = "}"; }
            function deposit() external {}
        }'''))

    def _event_surface(self, files):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative, text in files.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            with patch.object(check_event_surface, "REPO_ROOT", root), \
                 patch.object(check_event_surface, "SRC_ROOT", root / "src"), \
                 patch("sys.stdout", new_callable=io.StringIO):
                return check_event_surface.main()

    def test_event_in_an_interface_slice_is_admitted(self):
        self.assertEqual(self._event_surface({
            "src/interfaces/core/IRent.sol": "interface IRent {\n event RentClaimed();\n}\n",
        }), 0)

    def test_event_outside_the_interfaces_is_rejected(self):
        self.assertEqual(self._event_surface({
            "src/MetaVifi.sol": "contract MetaVifi {\n event Forbidden();\n}\n",
        }), 1)

    def test_event_in_a_mock_is_ignored(self):
        self.assertEqual(self._event_surface({
            "src/mocks/MockX.sol": "contract MockX {\n event Anything();\n}\n",
        }), 0)

if __name__ == "__main__":
    unittest.main()
