import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_upgrade_logic as tool
import test_verify_deployment as fixtures
import verify_deployment as vd

NEW = fixtures.addr(0x2000)
NEXT_TIMELOCK = fixtures.addr(0x2001)
# Where each value sits among the logic contract's immutable slots, as fixtures.immutable_words lays them out.
SLOTS = {"governance": 0, "usdc": 1, "poolManager": 2, "upgrader": 3}


class UpgradeCast(fixtures.FakeCast):
    """The deployment of the fixtures, plus a new logic contract that nothing points at yet."""

    def __init__(self):
        super().__init__()
        self.codes[NEW] = fixtures.onchain_code("MetaVifi", NEW)
        self.logic = {"governance": fixtures.NAMES["VifiGovernance"], "usdc": fixtures.USDC,
                      "poolManager": fixtures.PM, "upgrader": fixtures.TIMELOCK}
        self.next_delay = 3600

    def set_word(self, slot, word):
        """Writes one slot of the new logic's code."""
        code = bytearray.fromhex(self.codes[NEW][2:])
        code[17 + 32 * slot:49 + 32 * slot] = word.to_bytes(32, "big")
        self.codes[NEW] = "0x" + code.hex()

    def build_with(self, getter, value):
        """A logic contract whose constructor got `value`: the getter reports it and the code holds it."""
        self.logic[getter] = value
        for slot in fixtures.places("MetaVifi", SLOTS[getter]):
            self.set_word(slot, int(value, 16))

    def call(self, to, signature, *args):
        if to.lower() == NEW:
            return [self.logic[signature.split("(")[0]]]
        if to.lower() == NEXT_TIMELOCK and signature == "getMinDelay()(uint256)":
            return [f"{self.next_delay} [{self.next_delay:e}]"]
        return super().call(to, signature, *args)


class UpgradeLogicTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        (self.root / "config.toml").write_text(fixtures.CONFIG, encoding="utf-8")
        fixtures.write_governance_source(self.root)
        for name in vd.LIBRARIES + ("MetaVifi",):
            path = self.root / "out" / f"{name}.sol" / f"{name}.json"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(fixtures.artifact(name)), encoding="utf-8")
        self.cast = UpgradeCast()
        self.libraries = {name: fixtures.NAMES[name] for name in vd.LIBRARIES}
        self.notes = []

    def check(self, **kwargs):
        return tool.check_new_logic(self.root, fixtures.CHAIN, self.cast, kwargs.pop("proxy", fixtures.CORE), NEW,
                                    self.libraries, notes=self.notes, **kwargs)

    def assertRefused(self, errors, text):
        self.assertTrue(any(text in error for error in errors), f"{text!r} not in {errors}")

    def test_a_logic_contract_built_like_the_running_one_passes(self):
        self.assertEqual(self.check(), [])

    def test_a_logic_contract_with_another_upgrader_is_refused(self):
        for wrong in (fixtures.NAMES["VifiGovernance"], fixtures.USDC):
            self.cast.build_with("upgrader", wrong)
            self.assertRefused(self.check(), f"the new logic's upgrader() is {wrong}")

    def test_a_logic_contract_over_other_infrastructure_is_refused(self):
        for getter in ("governance", "usdc", "poolManager"):
            with self.subTest(getter):
                self.cast = UpgradeCast()
                self.cast.build_with(getter, fixtures.addr(0xBAD))
                self.assertRefused(self.check(), f"the new logic's {getter}() is {fixtures.addr(0xBAD)}")

    def test_a_logic_contract_with_another_limit_is_refused(self):
        self.cast.set_word(5 + list(fixtures.LIMITS).index("i_pauseMax"), 86_400)
        self.assertRefused(self.check(), f"MetaVifi {NEW}: code differs from the build at byte ")

    def test_one_place_of_the_governance_with_another_address_is_refused(self):
        self.cast.set_word(fixtures.places("MetaVifi", 0)[1], (1 << 160) | int(fixtures.addr(0xBAD), 16))
        self.assertRefused(self.check(), f"MetaVifi {NEW}: code differs from the build at byte ")

    def test_an_rpc_that_answers_with_the_deployed_code_does_not_pass_it(self):
        self.cast.codes[NEW] = "0x6001600201"
        self.cast.created_code = lambda where, initcode: self.cast.codes[where]
        self.assertRefused(self.check(), f"MetaVifi {NEW}: code is 5 bytes, the build is ")

    def test_a_logic_contract_that_is_not_this_build_is_refused(self):
        self.cast.codes[NEW] += "00"
        self.assertRefused(self.check(), "MetaVifi")

    def test_a_library_that_is_not_this_build_is_refused(self):
        self.cast.codes[fixtures.NAMES["OtcLib"]] += "00"
        self.assertRefused(self.check(), "OtcLib")

    def test_an_address_with_no_logic_is_refused(self):
        del self.cast.codes[NEW]
        self.assertRefused(self.check(), "has no code")

    def test_the_running_logic_is_refused(self):
        self.cast.implementation = NEW
        self.assertRefused(self.check(), "already runs")

    def test_an_address_that_is_not_a_proxy_is_refused(self):
        self.cast.implementation = "0x" + "0" * 40
        with self.assertRaisesRegex(ValueError, "pass the core proxy"):
            self.check()

    def test_another_chain_is_refused(self):
        self.cast.chain = 1
        with self.assertRaisesRegex(ValueError, "does not match"):
            self.check()

    def test_a_function_the_role_table_gained_is_refused_until_the_admin_maps_it(self):
        self.cast.unmapped.add((fixtures.CORE, "listAdapter"))
        self.assertRefused(self.check(), "setTargetFunctionRole")

    def test_a_declared_move_of_the_upgrader_passes(self):
        self.cast.build_with("upgrader", NEXT_TIMELOCK)
        self.assertEqual(self.check(upgrader=NEXT_TIMELOCK), [])
        self.assertTrue(any("moves the upgrader" in note for note in self.notes), self.notes)

    def test_a_declared_move_to_a_logic_that_keeps_the_upgrader_is_refused(self):
        self.assertRefused(self.check(upgrader=NEXT_TIMELOCK), "the new logic's upgrader() is still")

    def test_a_new_upgrader_with_a_shorter_delay_is_refused(self):
        self.cast.build_with("upgrader", NEXT_TIMELOCK)
        self.cast.next_delay = 60
        self.assertRefused(self.check(upgrader=NEXT_TIMELOCK), "the new upgrader's delay is 60 s")


class LibraryArgumentTest(unittest.TestCase):
    def pairs(self):
        return [f"{name}={fixtures.NAMES[name]}" for name in vd.LIBRARIES]

    def test_the_eight_libraries_are_read(self):
        self.assertEqual(tool.library_addresses(self.pairs()), {name: fixtures.NAMES[name] for name in vd.LIBRARIES})

    def test_a_missing_library_is_refused(self):
        with self.assertRaisesRegex(ValueError, "pass --library for MintLib"):
            tool.library_addresses(self.pairs()[:-1])

    def test_a_library_given_twice_or_unknown_is_refused(self):
        for extra in (self.pairs()[0], f"Other={NEW}", "AycLib"):
            with self.subTest(extra), self.assertRaisesRegex(ValueError, "--library takes each"):
                tool.library_addresses(self.pairs() + [extra])


if __name__ == "__main__":
    unittest.main()
