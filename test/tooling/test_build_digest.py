"""The build digest must change with any deployed bytecode, and Base mainnet must refuse to run without one."""

import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import build_digest as bd
import verify_deployment as vd


class BuildDigestTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        for name in bd.DEPLOYED:
            self.write(name, "0x6080", "0x6001")

    def write(self, name, creation, runtime):
        path = self.root / "out" / f"{name}.sol" / f"{name}.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"bytecode": {"object": creation}, "deployedBytecode": {"object": runtime}}),
                        encoding="utf-8")

    def run_tool(self, *args):
        return subprocess.run([sys.executable, str(ROOT / "tooling" / "build_digest.py"), "--root", str(self.root), *args],
                              capture_output=True, text=True)

    def test_one_changed_byte_changes_the_digest(self):
        before = bd.digest(self.root)
        self.write("MetaVifi", "0x6080", "0x6002")
        self.assertNotEqual(bd.digest(self.root), before)

    def test_another_checkout_path_keeps_the_digest(self):
        # The metadata hash covers the absolute checkout path, which the merge gate never shares.
        def metadata(hash_byte):
            return "a264697066735822" + hash_byte * 34 + "64736f6c634300081e0033"
        self.write("MetaVifi", "0x6080" + metadata("11"), "0x6001" + metadata("11"))
        before = bd.digest(self.root)
        self.write("MetaVifi", "0x6080" + metadata("22"), "0x6001" + metadata("22"))
        self.assertEqual(bd.digest(self.root), before)

    def test_a_changed_susds_adapter_changes_the_digest(self):
        before = bd.digest(self.root)
        self.write("SusdsAdapter", "0x6080", "0x6002")
        self.assertNotEqual(bd.digest(self.root), before)

    def test_every_venue_adapter_the_verifier_accepts_is_in_the_digest(self):
        self.assertTrue(set(vd.ADAPTER_BUILDS) <= set(bd.DEPLOYED))
        self.assertIn("SusdsAdapter", bd.DEPLOYED)

    def test_every_contract_the_deploy_helper_creates_is_in_the_digest(self):
        deploy = (ROOT / "script" / "helpers" / "Deploy.sol").read_text(encoding="utf-8")
        # A logic contract is created into a variable or inside its proxy's arguments, so every creation counts. The
        # proxy is OpenZeppelin's, and verify_deployment compares each one with the build.
        created = set(re.findall(r"\bnew (\w+)[({]", deploy)) - {"ERC1967Proxy"}
        self.assertGreaterEqual(len(created), 10, created)
        self.assertEqual(sorted(created - set(bd.DEPLOYED)), [])

    def test_the_merge_gate_digest_passes(self):
        result = self.run_tool("--chain-id", "8453", "--expect", bd.digest(self.root))
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_another_digest_is_refused(self):
        result = self.run_tool("--chain-id", "84532", "--expect", "ab" * 32)
        self.assertEqual(result.returncode, 1)
        self.assertIn("the merge gate built", result.stderr)

    def test_base_mainnet_needs_a_digest(self):
        result = self.run_tool("--chain-id", "8453")
        self.assertEqual(result.returncode, 1)
        self.assertIn("needs BUILD_DIGEST", result.stderr)

    def test_a_testnet_prints_the_digest(self):
        result = self.run_tool("--chain-id", "84532")
        self.assertEqual(result.stdout.strip(), f"build digest: {bd.digest(self.root)}")


if __name__ == "__main__":
    unittest.main()
