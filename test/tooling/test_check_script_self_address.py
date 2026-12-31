import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_script_self_address as check

# PUSH1 0x30, PUSH2 0x3030, STOP, then INVALID and appended data that holds the byte 0x30.
CLEAN = "6030613030" + "00" + "fe30"
CLEAN_MAP = "0:1:0;;"
# ADDRESS, STOP
DIRTY = "3000"
DIRTY_MAP = "0:1:0;"


def code(object_, source_map):
    return {"object": "0x" + object_, "sourceMap": source_map}


class ReadsOwnAddressTest(unittest.TestCase):
    def test_push_data_and_appended_data_are_not_instructions(self):
        self.assertFalse(check.reads_own_address(code(CLEAN, CLEAN_MAP)))

    def test_the_opcode_is_found(self):
        self.assertTrue(check.reads_own_address(code(DIRTY, DIRTY_MAP)))

    def test_an_unlinked_library_address_is_push_data(self):
        placeholder = "__$" + "30" * 17 + "$__"
        self.assertFalse(check.reads_own_address(code("73" + placeholder + "00", "0:1:0;")))
        self.assertTrue(check.reads_own_address(code("73" + placeholder + "30", "0:1:0;")))

    def test_no_code_reads_nothing(self):
        self.assertFalse(check.reads_own_address({"object": "0x", "sourceMap": ""}))
        self.assertFalse(check.reads_own_address({}))


class CheckTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def script(self, name, creation=None, runtime=None, built=True):
        source = f"script/deploy/{name}.s.sol"
        (self.root / source).parent.mkdir(parents=True, exist_ok=True)
        (self.root / source).write_text("", encoding="utf-8")
        if built:
            self.artifact(source, name, [{"type": "function", "name": "IS_SCRIPT"}], creation, runtime)

    def artifact(self, source, name, abi, creation=None, runtime=None):
        artifact = {
            "abi": abi,
            "metadata": {"settings": {"compilationTarget": {source: name}}},
            "bytecode": creation or code(CLEAN, CLEAN_MAP),
            "deployedBytecode": runtime or code(CLEAN, CLEAN_MAP),
        }
        path = self.root / "out" / Path(source).name / f"{name}.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(artifact), encoding="utf-8")

    def run_check(self):
        output = io.StringIO()
        with mock.patch.object(check, "ROOT", self.root), contextlib.redirect_stdout(output):
            status = check.main()
        return status, output.getvalue()

    def test_clean_scripts_pass(self):
        self.script("DeployOne")
        status, output = self.run_check()
        self.assertEqual(status, 0)
        self.assertIn("1 scripts clean", output)

    def test_runtime_code_that_reads_its_address_fails(self):
        self.script("DeployOne")
        self.script("DeployTwo", runtime=code(DIRTY, DIRTY_MAP))
        status, output = self.run_check()
        self.assertEqual(status, 1)
        self.assertIn("script/deploy/DeployTwo.s.sol: DeployTwo reads its own address", output)
        self.assertNotIn("DeployOne", output)

    def test_creation_code_that_reads_its_address_fails(self):
        self.script("DeployOne", creation=code(DIRTY, DIRTY_MAP))
        status, output = self.run_check()
        self.assertEqual(status, 1)
        self.assertIn("DeployOne reads its own address", output)

    def test_a_helper_contract_in_a_script_file_may_read_its_address(self):
        self.script("DeployOne")
        self.artifact("script/deploy/DeployOne.s.sol", "Helper", [], runtime=code(DIRTY, DIRTY_MAP))
        status, output = self.run_check()
        self.assertEqual(status, 0, output)

    def test_a_removed_scripts_artifact_is_passed_over(self):
        self.script("DeployOne")
        self.artifact("script/deploy/Gone.s.sol", "Gone", [{"name": "IS_SCRIPT"}], runtime=code(DIRTY, DIRTY_MAP))
        status, output = self.run_check()
        self.assertEqual(status, 0, output)

    def test_a_script_with_no_artifact_fails(self):
        self.script("DeployOne", built=False)
        status, output = self.run_check()
        self.assertEqual(status, 1)
        self.assertIn("no compiled Script contract", output)

    def test_a_script_file_with_no_script_contract_fails(self):
        self.script("DeployOne", built=False)
        self.artifact("script/deploy/DeployOne.s.sol", "DeployOne", [])
        status, output = self.run_check()
        self.assertEqual(status, 1)
        self.assertIn("no compiled Script contract", output)


if __name__ == "__main__":
    unittest.main()
