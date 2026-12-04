"""Every test file must run in exactly one shard, and nothing forge would run may be left out."""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling" / "ci"))
import shard_tests as st


class ShardTestsTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def write(self, rel, size=10, body="contract T { function test_x() public {} }"):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body + " " * size, encoding="utf-8")

    def run_tool(self, *args):
        return subprocess.run(
            [sys.executable, str(ROOT / "tooling" / "ci" / "shard_tests.py"), "--root", str(self.root), *args],
            capture_output=True, text=True,
            env={k: v for k, v in os.environ.items() if k not in ("SHARD_COUNT", "SHARD_INDEX")})

    def test_everyFileLandsInExactlyOneShard(self):
        for i in range(17):
            self.write(f"test/{'sub/' if i % 3 == 0 else ''}F{i}.t.sol", size=i * 37 % 200)
        all_files = st.test_files(self.root)
        for count in (1, 2, 3, 5):
            dealt = [f for shard in st.shards(self.root, count) for f in shard]
            self.assertEqual(sorted(dealt), all_files, f"count={count}")

    def test_shardsStayBalancedBySize(self):
        for i in range(12):
            self.write(f"test/F{i}.t.sol", size=1000)
        sizes = [len(s) for s in st.shards(self.root, 3)]
        self.assertEqual(sizes, [4, 4, 4])

    def test_theSplitIsDeterministic(self):
        for i in range(9):
            self.write(f"test/F{i}.t.sol", size=50)
        self.assertEqual(st.shards(self.root, 3), st.shards(self.root, 3))

    def test_oneShardIsTheWholeSuite(self):
        self.write("test/A.t.sol")
        self.write("test/b/B.t.sol")
        out = self.run_tool("--shards", "1", "--index", "0")
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip(), "{test/A.t.sol,test/b/B.t.sol}")

    def test_aTestOutsideATSolFileFails(self):
        self.write("test/A.t.sol")
        self.write("test/Helper.sol", body="contract H { function invariant_held() public {} }")
        out = self.run_tool("--shards", "2", "--index", "0")
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("test/Helper.sol", out.stderr)

    def test_aHelperWithoutTestsIsLeftOut(self):
        self.write("test/A.t.sol")
        self.write("test/utils/Deployers.sol", body="contract D { function deploy() public {} }")
        out = self.run_tool()
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip(), "{test/A.t.sol}")

    def test_anEmptyShardFails(self):
        self.write("test/A.t.sol")
        out = self.run_tool("--shards", "2", "--index", "1")
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("no test files", out.stderr)

    def test_theShardComesFromTheEnvironment(self):
        for name in ("A", "B"):
            self.write(f"test/{name}.t.sol")
        env = dict(os.environ, SHARD_COUNT="2", SHARD_INDEX="1")
        out = subprocess.run(
            [sys.executable, str(ROOT / "tooling" / "ci" / "shard_tests.py"), "--root", str(self.root)],
            capture_output=True, text=True, env=env)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip(), "{test/B.t.sol}")

    def test_anIndexOutsideTheShardsFails(self):
        self.write("test/A.t.sol")
        self.assertNotEqual(self.run_tool("--shards", "3", "--index", "3").returncode, 0)

    def test_theRealSuiteSplitsCleanly(self):
        files = st.test_files(ROOT)
        dealt = [f for shard in st.shards(ROOT, 3) for f in shard]
        self.assertEqual(sorted(dealt), files)


if __name__ == "__main__":
    unittest.main()
