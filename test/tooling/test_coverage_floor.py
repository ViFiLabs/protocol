"""The merged floor counts a line once, hit if any batch hits it, over src/ without mocks."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling" / "ci"))
import coverage_floor as cf


def record(source, lines):
    body = "".join(f"DA:{n},{c}\n" for n, c in lines)
    return f"TN:\nSF:{source}\n{body}end_of_record\n"


class CoverageFloorTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = Path(self._tmp.name)

    def write(self, name, *records):
        path = self.dir / name
        path.write_text("".join(records), encoding="utf-8")
        return str(path)

    def run_tool(self, *args):
        return subprocess.run(
            [sys.executable, str(ROOT / "tooling" / "ci" / "coverage_floor.py"), *args], capture_output=True, text=True
        )

    def test_aLineHitByAnyBatchCountsAsHit(self):
        a = self.write("a.info", record("src/A.sol", [(1, 1), (2, 0), (3, 0)]))
        b = self.write("b.info", record("src/A.sol", [(1, 0), (2, 4), (3, 0)]))
        self.assertEqual(cf.totals(cf.merge([a, b])), (2, 3))

    def test_aLineIsCountedOnceAcrossBatches(self):
        a = self.write("a.info", record("src/A.sol", [(1, 1), (2, 1)]))
        b = self.write("b.info", record("src/A.sol", [(1, 1), (2, 1)]))
        self.assertEqual(cf.totals(cf.merge([a, b])), (2, 2))

    def test_testsScriptsAndMocksAreLeftOut(self):
        a = self.write(
            "a.info",
            record("src/A.sol", [(1, 1)]),
            record("test/T.t.sol", [(1, 0)]),
            record("script/S.s.sol", [(1, 0)]),
            record("src/mocks/M.sol", [(1, 0)]),
        )
        self.assertEqual(cf.totals(cf.merge([a])), (1, 1))

    def test_dependenciesUnderLibAreLeftOut(self):
        a = self.write("a.info", record("src/A.sol", [(1, 1)]), record("lib/forge-std/src/Test.sol", [(1, 0), (2, 0)]))
        self.assertEqual(cf.totals(cf.merge([a])), (1, 1))

    def test_passesAtTheFloorAndFailsBelowIt(self):
        lines = [(n, 1 if n <= 95 else 0) for n in range(1, 101)]
        a = self.write("a.info", record("src/A.sol", lines))
        self.assertEqual(self.run_tool("--floor", "95", a).returncode, 0)
        self.assertEqual(self.run_tool("--floor", "95.5", a).returncode, 1)

    def test_reportsWithNoFirstPartyLineFail(self):
        a = self.write("a.info", record("test/T.t.sol", [(1, 1)]))
        out = self.run_tool(a)
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("no first-party source line", out.stderr)


if __name__ == "__main__":
    unittest.main()
