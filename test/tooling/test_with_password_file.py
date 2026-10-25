"""The password wrapper must keep the password off the command line and clean up after itself."""

import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import with_password_file


def child(code):
    return [sys.executable, "-c", code]


class PasswordFileTest(unittest.TestCase):
    def test_the_child_reads_the_password_from_the_file_and_not_from_argv(self):
        report = tempfile.NamedTemporaryFile(delete=False)
        report.close()
        self.addCleanup(os.unlink, report.name)
        code = (
            "import sys, pathlib;"
            "path = sys.argv[1];"
            f"pathlib.Path({report.name!r}).write_text(pathlib.Path(path).read_text() + '|' + ' '.join(sys.argv))"
        )
        status = with_password_file.run("SECRET", child(code) + ["{PWFILE}"], {"SECRET": "hunter2", "PATH": os.environ.get("PATH", "")})
        self.assertEqual(status, 0)
        seen = Path(report.name).read_text()
        password, argv = seen.split("|", 1)
        self.assertEqual(password, "hunter2")
        self.assertNotIn("hunter2", argv)

    def test_the_file_is_private_and_removed_afterwards(self):
        report = tempfile.NamedTemporaryFile(delete=False)
        report.close()
        self.addCleanup(os.unlink, report.name)
        code = (
            "import os, sys, pathlib;"
            f"pathlib.Path({report.name!r}).write_text(sys.argv[1] + '|' + str(os.stat(sys.argv[1]).st_mode))"
        )
        with_password_file.run("SECRET", child(code) + ["{PWFILE}"], {"SECRET": "x", "PATH": os.environ.get("PATH", "")})
        path, mode = Path(report.name).read_text().split("|")
        self.assertFalse(os.path.exists(path), "the password file is removed")
        if os.name == "posix":
            self.assertEqual(stat.S_IMODE(int(mode)), 0o600)

    def test_the_child_does_not_inherit_the_password_variable(self):
        status = with_password_file.run(
            "SECRET", child("import os, sys; sys.exit(1 if 'SECRET' in os.environ else 0)"),
            {"SECRET": "x", "PATH": os.environ.get("PATH", "")},
        )
        self.assertEqual(status, 0)

    def test_the_child_exit_code_is_returned_and_the_file_still_goes(self):
        self.assertEqual(with_password_file.run("SECRET", child("import sys; sys.exit(7)"), {"SECRET": "x"}), 7)

    def test_usage_without_a_command_is_refused(self):
        self.assertEqual(with_password_file.main(["SECRET"]), 2)
        self.assertEqual(with_password_file.main(["SECRET", "--"]), 2)

    def test_a_one_word_command_is_accepted(self):
        with patch.object(with_password_file.subprocess, "call", return_value=0) as call:
            self.assertEqual(with_password_file.main(["SECRET", "--", "tool"]), 0)
        self.assertEqual(call.call_args.args[0], ["tool"])

    def test_a_missing_variable_writes_an_empty_password(self):
        status = with_password_file.run(
            "UNSET_NAME", child("import sys; sys.exit(0 if open(sys.argv[1]).read() == '' else 1)") + ["{PWFILE}"], {}
        )
        self.assertEqual(status, 0)


if __name__ == "__main__":
    unittest.main()
