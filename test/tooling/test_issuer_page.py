"""The Issuer page must decode and refuse the way the scripts' files require.

The page's checks sit between the PURE markers of tooling/issuer/index.html. These tests run that block under
node (skipped when node is missing) against fixtures in test/tooling/fixtures/issuer/. The fixture amounts and
the approve calldata are from a real Base Sepolia approvals file; the typed data follows the layout of
`Permit2Digest.typedDataJson` with made-up addresses and values. A wallet, the DOM and the chain are not covered.
"""

import copy
import json
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGE = (ROOT / "tooling/issuer/index.html").read_text(encoding="utf-8")
FIXTURES = ROOT / "test/tooling/fixtures/issuer"
NODE = shutil.which("node")
PURE = PAGE.split("/* BEGIN PURE", 1)[1].split("*/", 1)[1].split("/* END PURE */", 1)[0]
PERMIT2 = "0x000000000022D473030F116dDEE9F6B43aC78BA3"

RUNNER = """
const vm = require("vm");
const ctx = Object.assign({ TextDecoder }, %s);
vm.createContext(ctx);
vm.runInContext(%s, ctx);
const out = vm.runInContext("(" + %s + ")", ctx);
process.stdout.write(JSON.stringify(out === undefined ? null : out, (k, v) => (typeof v === "bigint" ? v.toString() : v)));
"""


def run(expr, **env):
    """Evaluate a JS expression after the PURE block. `env` values become variables. Return the JSON result."""
    script = RUNNER % (json.dumps(env), json.dumps(PURE), json.dumps(expr))
    done = subprocess.run([NODE, "-e", script], capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr.strip().splitlines()[-1] if done.stderr.strip() else "node failed")
    return json.loads(done.stdout)


def load(name):
    return json.loads((FIXTURES / name).read_text())


def mutated(doc, edit):
    doc = copy.deepcopy(doc)
    edit(doc)
    return doc


@unittest.skipUnless(NODE, "node is not installed")
class DecodeApprovalsTest(unittest.TestCase):
    def setUp(self):
        self.doc = load("approve-permit2.json")

    def decode(self, doc):
        return run("decodeApprovals(D)", D=doc)

    def refused(self, edit, needle):
        errors = self.decode(mutated(self.doc, edit))["errors"]
        self.assertTrue(any(needle in e for e in errors), errors)

    def test_real_file_decodes(self):
        out = self.decode(self.doc)
        self.assertEqual(out["errors"], [])
        self.assertEqual(out["chainId"], "84532")
        self.assertEqual([c["amount"] for c in out["calls"]], ["10000000000", "13954500000000"])
        self.assertEqual({c["spender"].lower() for c in out["calls"]}, {PERMIT2.lower()})

    def test_refuses_a_spender_other_than_permit2(self):
        def edit(d):
            data = d["transactions"][0]["data"]
            d["transactions"][0]["data"] = data[:34] + "1" + data[35:]

        self.refused(edit, "not Permit2")

    def test_refuses_a_call_that_is_not_approve(self):
        self.refused(lambda d: d["transactions"][0].update(data="0xa9059cbb" + d["transactions"][0]["data"][10:]), "not an ERC-20 approve")

    def test_refuses_eth_value(self):
        self.refused(lambda d: d["transactions"][1].update(value="1"), "value is not 0")

    def test_refuses_an_unlimited_amount(self):
        self.refused(lambda d: d["transactions"][1].update(data=d["transactions"][1]["data"][:74] + "f" * 64), "unlimited")

    def test_refuses_a_zero_amount(self):
        self.refused(lambda d: d["transactions"][1].update(data=d["transactions"][1]["data"][:74] + "0" * 64), "amount is 0")

    def test_refuses_extra_or_missing_calls(self):
        self.refused(lambda d: d["transactions"].append(d["transactions"][0]), "exactly two")
        self.refused(lambda d: d["transactions"].pop(), "exactly two")

    def test_refuses_the_same_token_twice(self):
        self.refused(lambda d: d["transactions"][1].update(to=d["transactions"][0]["to"]), "same token")

    def test_refuses_a_call_to_permit2_itself(self):
        self.refused(lambda d: d["transactions"][0].update(to=PERMIT2), "not a token address")

    def test_refuses_data_with_trailing_bytes(self):
        self.refused(lambda d: d["transactions"][0].update(data=d["transactions"][0]["data"] + "00"), "not an ERC-20 approve")

    def test_refuses_a_missing_issuer_or_chain(self):
        self.refused(lambda d: d.pop("issuer"), "issuer")
        self.refused(lambda d: d.pop("chainId"), "chainId")


@unittest.skipUnless(NODE, "node is not installed")
class CheckPermitTest(unittest.TestCase):
    def setUp(self):
        self.permit = load("permit.json")
        self.typed = load("typed-data.json")

    def check(self, permit=None, typed=None):
        return run("checkPermit(P, T)", P=permit or self.permit, T=typed or self.typed)

    def refused(self, needle, permit=None, typed=None):
        out = self.check(permit, typed)
        self.assertTrue(any(needle in e for e in out["errors"]), out["errors"])
        self.assertIsNone(out["facts"])

    def message(self, **fields):
        return mutated(self.typed, lambda t: t["message"].update(fields))

    def params(self, **fields):
        return mutated(self.typed, lambda t: t["message"]["witness"]["params"].update(fields))

    def test_fixture_passes_and_lists_every_message_field(self):
        out = self.check()
        self.assertEqual(out["errors"], [])
        facts = out["facts"]
        self.assertEqual(facts["chainId"], "84532")
        self.assertEqual(facts["currencyName"], "NGN")
        self.assertEqual(facts["spender"], self.permit["keeper"])
        self.assertEqual([t["cap"] for t in facts["tokens"]], [self.permit["usdcAmount"], self.permit["rwaAmount"]])
        # 2 tokens x 2 fields + spender, nonce, deadline + 16 params + genesisRate.
        self.assertEqual(len(out["rows"]), 4 + 3 + 16 + 1)
        self.assertEqual(len(out["domainRows"]), 3)

    def test_refuses_another_verifying_contract(self):
        self.refused("verifying contract", typed=mutated(self.typed, lambda t: t["domain"].update(verifyingContract="0x" + "1" * 40)))

    def test_refuses_another_domain_name(self):
        self.refused("domain name", typed=mutated(self.typed, lambda t: t["domain"].update(name="Other")))

    def test_refuses_another_primary_type(self):
        self.refused("primaryType", typed=mutated(self.typed, lambda t: t.update(primaryType="PermitTransferFrom")))

    def test_refuses_a_changed_type_table(self):
        self.refused("type table", typed=mutated(self.typed, lambda t: t["types"]["TokenPermissions"].append({"name": "extra", "type": "uint256"})))

    def test_refuses_an_extra_message_field(self):
        self.refused("not a field", typed=self.message(extra="1"))

    def test_refuses_a_missing_message_field(self):
        self.refused("is missing", typed=mutated(self.typed, lambda t: t["message"].pop("nonce")))

    def test_refuses_malformed_values(self):
        self.refused("not a valid uint256", typed=self.message(deadline="1.5"))
        self.refused("not a valid uint256", typed=self.message(deadline=4102444800))
        self.refused("not a valid uint256", typed=self.message(deadline=str(1 << 256)))
        self.refused("not a valid uint24", typed=self.params(vpammFee=str(1 << 24)))
        self.refused("not a valid int24", typed=self.params(vpammTickSpacing=str(1 << 23)))
        self.refused("not a valid address", typed=self.message(spender="0x1234"))

    def test_refuses_a_second_token_that_is_not_the_rwafiat(self):
        self.refused("not the currency's rwaFiat", typed=self.params(rwaFiat="0x" + "7" * 40))

    def test_refuses_a_zero_hook(self):
        self.refused("hook address is zero", typed=self.params(varqHook="0x" + "0" * 40))

    def test_refuses_a_permit_file_that_differs_from_the_typed_data(self):
        for key, value in [("keeper", "0x" + "9" * 40), ("usdcAmount", "1"), ("rwaAmount", "1"), ("nonce", "1"),
                           ("deadline", "5"), ("ssammHook", "0x" + "9" * 40), ("varqHook", "0x" + "9" * 40), ("currencyName", "COP")]:
            with self.subTest(key=key):
                self.refused(f"permit's {key} differs", permit=mutated(self.permit, lambda p: p.update({key: value})))

    def test_checks_the_two_files_together(self):
        def together(edit):
            approvals = mutated(load("approve-permit2.json"), edit)
            return run("checkTogether(decodeApprovals(A), checkPermit(P, T).facts)", A=approvals, P=self.permit, T=self.typed)

        self.assertEqual(together(lambda a: None), [])
        self.assertIn("different Issuers", " ".join(together(lambda a: a.update(issuer="0x" + "8" * 40))))
        self.assertIn("different token", " ".join(together(lambda a: a["transactions"][0].update(to="0x" + "8" * 40))))
        self.assertIn("chain", " ".join(together(lambda a: a.update(chainId="8453"))))
        # A cap below the approval is refused: raise the approval above the permit's cap (10000000000 -> 11000000000).
        self.assertIn("above the permit's cap", " ".join(together(lambda a: a["transactions"][0].update(data=a["transactions"][0]["data"][:-9] + "28fa6ae00"))))


@unittest.skipUnless(NODE, "node is not installed")
class HelpersTest(unittest.TestCase):
    def test_deadline_in_the_past_is_refused(self):
        self.assertIsNotNone(run("deadlineProblem(100n, 100n)"))
        self.assertIsNotNone(run("deadlineProblem(99n, 100n)"))
        self.assertIsNone(run("deadlineProblem(101n, 100n)"))

    def test_format_units(self):
        self.assertEqual(run("formatUnits(10000000000n, 6)"), "10000")
        self.assertEqual(run("formatUnits(1n, 6)"), "0.000001")
        self.assertEqual(run("formatUnits(1234500n, 6)"), "1.2345")
        self.assertEqual(run("formatUnits(0n, 18)"), "0")
        self.assertEqual(run("formatUnits(7n, 0)"), "7")

    def test_signature_is_normalised(self):
        body = "11" * 32 + "22" * 32
        self.assertEqual(run("normalizeSignature(S)", S="0x" + body + "1B"), "0x" + body + "1b")
        self.assertEqual(run("normalizeSignature(S)", S="0x" + body + "00"), "0x" + body + "1b")
        self.assertEqual(run("normalizeSignature(S)", S="0x" + body + "01"), "0x" + body + "1c")
        for bad in ("0x" + body + "02", "0x" + body, "0x", "nonsense"):
            with self.subTest(bad=bad), self.assertRaises(RuntimeError):
                run("normalizeSignature(S)", S=bad)

    def test_filled_permit_keeps_every_other_field(self):
        permit = load("permit.json")
        text = run("fillPermit(P, '0xabc')", P=permit)
        filled = json.loads(text)
        self.assertEqual(filled, {**permit, "signature": "0xabc"})
        self.assertEqual(list(filled), list(permit))
        self.assertTrue(text.endswith("}\n"))

    def test_string_answers(self):
        abi = "0x" + "20".rjust(64, "0") + "4".rjust(64, "0") + b"USDC".hex().ljust(64, "0")
        self.assertEqual(run("decodeString(H)", H=abi), "USDC")
        self.assertEqual(run("decodeString(H)", H="0x" + b"MKR".hex().ljust(64, "0")), "MKR")
        hostile = "0x" + "20".rjust(64, "0") + "3".rjust(64, "0") + b"A\x1b\xe2".hex().ljust(64, "0")
        self.assertEqual(run("decodeString(H)", H=hostile), "A??")
        with self.assertRaises(RuntimeError):
            run("decodeString('0x')")


class PageSourceTest(unittest.TestCase):
    @unittest.skipUnless(NODE, "node is not installed")
    def test_types_match_the_solidity_type_table(self):
        sol = (ROOT / "script/helpers/Permit2Digest.sol").read_text()
        block = sol.split("TYPED_DATA_TYPES = ", 1)[1].split(";", 1)[0]
        expected = json.loads("".join(re.findall(r"'([^']*)'", block)))
        self.assertEqual(run("TYPES"), expected)

    def test_permit2_address_matches_the_scripts(self):
        sol = (ROOT / "script/helpers/Addresses.sol").read_text()
        constant = re.search(r"PERMIT2 = (0x[0-9a-fA-F]{40})", sol).group(1)
        self.assertEqual(constant.lower(), PERMIT2.lower())
        self.assertIn(f'const PERMIT2 = "{constant.lower()}"', PAGE)

    def test_page_loads_nothing_and_sends_nothing(self):
        for banned in ("<script src", "<link", "@import", "url(", "fetch(", "XMLHttpRequest", "WebSocket", "sendBeacon", "import(", "eval(", "innerHTML", "localStorage"):
            self.assertNotIn(banned, PAGE)
        self.assertRegex(PAGE, r"Content-Security-Policy[^>]*default-src 'none'")
        self.assertRegex(PAGE, r"Content-Security-Policy[^>]*connect-src 'none'")


if __name__ == "__main__":
    unittest.main()
