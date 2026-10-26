"""The release preflight must refuse anything but the tagged source with the pinned toolchain."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_release

FORGE_OK = "forge Version: 1.8.1-stable\nCommit SHA: abc\n"
# A chain with the full release rule and no RELEASE_COMMIT requirement.
STRICT_CHAIN = 10


def run(cwd, *args):
    cmd = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false",
           "-c", "protocol.file.allow=always", *args]
    return subprocess.run(cmd, cwd=cwd, check=True, capture_output=True, text=True, encoding="utf-8").stdout.strip()


class ReleaseCheckTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name) / "repo"
        self.root.mkdir()
        self.home = Path(self._tmp.name) / "home"
        self.home.mkdir()
        run(self.root, "init", "-q")
        (self.root / "buildspecs").mkdir()
        (self.root / "buildspecs" / "merge.yml").write_text("  FOUNDRY_VERSION: v1.8.1\n", encoding="utf-8")
        (self.root / "foundry.toml").write_text("[profile.default]\nsrc = \"src\"\n", encoding="utf-8")
        (self.root / ".gitignore").write_text(".env\n", encoding="utf-8")
        (self.root / "broadcast").mkdir()
        (self.root / "broadcast" / "run-latest.json").write_text("{}", encoding="utf-8")
        run(self.root, "add", ".")
        run(self.root, "commit", "-q", "-m", "init")
        self.release_here()

    def release_here(self):
        """Tag HEAD and put origin/main on it, as a fetched release looks."""
        run(self.root, "tag", "-f", "v0.1.0")
        run(self.root, "update-ref", "refs/remotes/origin/main", "HEAD")

    def check(self, chain_id=STRICT_CHAIN, expect="", env=None, forge_text=FORGE_OK, warnings=False):
        with patch.object(check_release, "forge_output", return_value=forge_text):
            errors, found, _, _ = check_release.run_checks(self.root, chain_id, "forge", expect, env or {}, home=self.home)
        return found if warnings else errors

    def assertRefused(self, errors, text):
        self.assertTrue(any(text in error for error in errors), f"{text!r} not in {errors}")

    def test_tagged_clean_tree_passes(self):
        self.assertEqual(self.check(), [])

    def test_base_sepolia_turns_the_source_checks_into_warnings(self):
        (self.root / "draft.sol").write_text("contract D {}", encoding="utf-8")
        run(self.root, "add", ".")
        run(self.root, "commit", "-q", "-m", "branch work")
        (self.root / "scratch.txt").write_text("x", encoding="utf-8")
        self.assertEqual(self.check(84532), [])
        warnings = self.check(84532, warnings=True)
        self.assertRefused(warnings, "HEAD differs from v0.1.0")
        self.assertRefused(warnings, "working tree is not clean")

    def test_base_sepolia_still_refuses_what_re_points_the_libraries(self):
        (self.root / "foundry.toml").write_text('[profile.default]\nlibraries = ["x"]\n', encoding="utf-8")
        self.assertRefused(self.check(84532), "sets libraries")
        self.assertRefused(self.check(84532, env={"FOUNDRY_LIBRARIES": "x"}), "FOUNDRY_LIBRARIES")

    def test_untagged_head_is_refused(self):
        (self.root / "a.txt").write_text("a", encoding="utf-8")
        run(self.root, "add", "a.txt")
        run(self.root, "commit", "-q", "-m", "next")
        self.assertRefused(self.check(), "HEAD differs from v0.1.0 outside the deploy records")

    def test_no_release_tag_is_refused(self):
        run(self.root, "tag", "-d", "v0.1.0")
        self.assertRefused(self.check(), "no vX.Y.Z release tag")

    def test_a_missing_origin_main_is_refused(self):
        run(self.root, "update-ref", "-d", "refs/remotes/origin/main")
        self.assertRefused(self.check(), "origin/main is not available")

    def test_a_tag_that_origin_main_does_not_contain_is_refused(self):
        other = run(self.root, "commit-tree", "HEAD^{tree}", "-m", "elsewhere")
        run(self.root, "update-ref", "refs/remotes/origin/main", other)
        self.assertRefused(self.check(), "is not on origin/main")

    def test_a_deploy_record_commit_after_the_tag_still_passes(self):
        (self.root / "broadcast" / "run-latest.json").write_text('{"recorded": 1}', encoding="utf-8")
        run(self.root, "commit", "-q", "-am", "record the deployment")
        self.assertEqual(self.check(), [])

    def test_a_source_change_hidden_beside_a_record_commit_is_refused(self):
        (self.root / "broadcast" / "run-latest.json").write_text('{"recorded": 1}', encoding="utf-8")
        (self.root / "foundry.toml").write_text("[profile.default]\nsrc = \"other\"\n", encoding="utf-8")
        run(self.root, "commit", "-q", "-am", "record, and one more thing")
        self.assertRefused(self.check(), "outside the deploy records")

    def test_edited_tracked_file_is_refused(self):
        (self.root / "foundry.toml").write_text("changed", encoding="utf-8")
        self.assertRefused(self.check(), "not clean")

    def test_untracked_file_is_refused(self):
        (self.root / "stray.sol").write_text("x", encoding="utf-8")
        self.assertRefused(self.check(), "not clean")

    def test_deploy_records_do_not_count_as_dirt(self):
        (self.root / "broadcast" / "run-latest.json").write_text('{"new": 1}', encoding="utf-8")
        (self.root / "broadcast" / "fresh.json").write_text("{}", encoding="utf-8")
        self.assertEqual(self.check(), [])

    def test_dirty_submodule_is_refused_even_when_the_parent_ignores_it(self):
        dep = Path(self._tmp.name) / "dep"
        dep.mkdir()
        run(dep, "init", "-q")
        (dep / "lib.sol").write_text("v1", encoding="utf-8")
        run(dep, "add", ".")
        run(dep, "commit", "-q", "-m", "dep")
        run(self.root, "submodule", "add", "-q", str(dep), "lib/dep")
        run(self.root, "config", "-f", ".gitmodules", "submodule.lib/dep.ignore", "dirty")
        run(self.root, "add", ".")
        run(self.root, "commit", "-q", "-m", "add dep")
        self.release_here()
        self.assertEqual(self.check(), [])
        (self.root / "lib" / "dep" / "lib.sol").write_text("tampered", encoding="utf-8")
        self.assertRefused(self.check(), "lib/dep has local changes")

    def test_crlf_solidity_file_is_refused(self):
        (self.root / "a.sol").write_bytes(b"line1\r\nline2\r\n")
        run(self.root, "-c", "core.autocrlf=false", "add", "a.sol")
        run(self.root, "commit", "-q", "-m", "crlf source")
        self.release_here()
        self.assertRefused(self.check(), "are CRLF in the working tree")

    def test_crlf_checkout_is_reported_once_and_not_as_a_change(self):
        run(self.root, "config", "core.autocrlf", "true")
        (self.root / "a.sol").write_bytes(b"line1\nline2\n")
        run(self.root, "add", "a.sol")
        run(self.root, "commit", "-q", "-m", "lf source")
        self.release_here()
        (self.root / "a.sol").unlink()
        run(self.root, "checkout", "--", "a.sol")
        errors = self.check()
        self.assertRefused(errors, "are CRLF in the working tree")
        self.assertFalse(any("not clean" in error for error in errors), errors)

    def test_wrong_forge_version_is_refused(self):
        self.assertRefused(self.check(forge_text="forge Version: 1.5.1-stable"), "buildspecs pin 1.8.1")

    def test_foundry_environment_is_refused(self):
        self.assertRefused(self.check(env={"FOUNDRY_LIBRARIES": "x"}), "FOUNDRY_LIBRARIES")
        self.assertRefused(self.check(env={"FOUNDRY_PROFILE": "debug"}), "FOUNDRY_PROFILE")

    def test_harmless_environment_passes(self):
        self.assertEqual(self.check(env={"FOUNDRY_FUZZ_SEED": "0x5649", "FOUNDRY_PROFILE": "default", "PATH": "x"}), [])

    def test_make_code_in_env_file_is_refused_without_echoing_it(self):
        (self.root / ".env").write_text("RPC_BASE=https://host/key\nPASSWORD=$(shell id)\n", encoding="utf-8")
        errors = self.check()
        self.assertRefused(errors, ".env line 2")
        self.assertFalse(any("shell id" in error or "host/key" in error for error in errors))

    def test_foundry_name_in_env_file_is_refused(self):
        (self.root / ".env").write_text("FOUNDRY_LIBRARIES=x\n", encoding="utf-8")
        self.assertRefused(self.check(), "sets FOUNDRY_LIBRARIES")

    def test_plain_env_file_passes(self):
        (self.root / ".env").write_text("# note\nRPC_BASE=https://host/v2/key?a=1&b=2\nexport PASSWORD=abc\n", encoding="utf-8")
        self.assertEqual(self.check(), [])

    def test_pinned_libraries_in_foundry_toml_are_refused(self):
        (self.root / "foundry.toml").write_text("[profile.default]\nlibraries = [\"a:B:0x1\"]\n", encoding="utf-8")
        run(self.root, "commit", "-q", "-am", "pin")
        self.release_here()
        self.assertRefused(self.check(), "sets libraries")

    def test_every_toml_spelling_of_the_forbidden_keys_is_refused(self):
        spellings = ('"libraries" = ["a:B:0x1"]', 'profile.default.libraries = ["a:B:0x1"]',
                     'default = { libraries = ["a:B:0x1"] }', "create2_deployer = '0x1'", '"create2_deployer"="0x1"')
        for spelling in spellings:
            with self.subTest(spelling=spelling):
                (self.root / "foundry.toml").write_text(f"[profile]\n{spelling}\n", encoding="utf-8")
                self.assertRefused(self.check(), "pins unchecked addresses")

    def test_a_commented_out_key_is_not_a_setting(self):
        (self.root / "foundry.toml").write_text(
            '[profile.default]\n# libraries = ["a:B:0x1"]\nsrc = "src"\n', encoding="utf-8"
        )
        run(self.root, "commit", "-q", "-am", "comment")
        self.release_here()
        self.assertEqual(self.check(), [])

    def test_a_nested_submodule_the_build_remaps_into_is_checked(self):
        self.add_dep_with_nested()
        self.assertEqual(self.check(), [])
        (self.root / "lib" / "dep" / "lib" / "solmate" / "solmate.sol").write_text("tampered", encoding="utf-8")
        self.assertRefused(self.check(), "submodule lib/dep/lib/solmate has local changes")

    def test_a_nested_submodule_that_is_not_checked_out_is_refused_without_a_crash(self):
        self.add_dep_with_nested(init_nested=False)
        self.assertRefused(self.check(), "submodule lib/dep/lib/solmate is not at its pinned commit")
        # A checkout can also lack the folder itself, which used to crash the check.
        (self.root / "lib" / "dep" / "lib" / "solmate").rmdir()
        self.assertRefused(self.check(), "submodule lib/dep/lib/solmate is not checked out")

    def test_a_remapping_into_a_folder_the_submodule_does_not_pin_is_ignored(self):
        self.add_dep_with_nested()
        (self.root / "foundry.toml").write_text(
            '[profile.default]\nremappings = ["solmate/=lib/dep/lib/solmate/", "ds-test/=lib/dep/lib/ds-test/src/"]\n',
            encoding="utf-8",
        )
        run(self.root, "commit", "-q", "-am", "dead remapping")
        self.release_here()
        self.assertEqual(self.check(), [])

    def add_dep_with_nested(self, init_nested=True):
        nested = Path(self._tmp.name) / "nested"
        nested.mkdir()
        run(nested, "init", "-q")
        (nested / "solmate.sol").write_text("v1", encoding="utf-8")
        run(nested, "add", ".")
        run(nested, "commit", "-q", "-m", "nested")
        dep = Path(self._tmp.name) / "dep"
        dep.mkdir()
        run(dep, "init", "-q")
        (dep / "lib.sol").write_text("v1", encoding="utf-8")
        run(dep, "add", ".")
        run(dep, "commit", "-q", "-m", "dep")
        run(dep, "submodule", "add", "-q", str(nested), "lib/solmate")
        run(dep, "commit", "-q", "-am", "dep with nested")
        run(self.root, "submodule", "add", "-q", str(dep), "lib/dep")
        if init_nested:
            run(self.root / "lib" / "dep", "submodule", "update", "--init")
        (self.root / "foundry.toml").write_text(
            '[profile.default]\nremappings = ["solmate/=lib/dep/lib/solmate/"]\n', encoding="utf-8"
        )
        run(self.root, "add", ".")
        run(self.root, "commit", "-q", "-m", "add dep")
        self.release_here()

    def test_pinned_libraries_in_the_global_foundry_config_are_refused(self):
        (self.home / ".foundry").mkdir()
        (self.home / ".foundry" / "foundry.toml").write_text(
            '[profile.default]\nlibraries = ["a:B:0x1"]\n', encoding="utf-8"
        )
        self.assertRefused(self.check(), "~/.foundry/foundry.toml line 2 sets libraries")

    def test_mainnet_needs_the_expected_commit(self):
        head = run(self.root, "rev-parse", "HEAD")
        self.assertRefused(self.check(chain_id=8453), "RELEASE_COMMIT")
        self.assertRefused(self.check(chain_id=8453, expect="0" * 40), "not the expected")
        self.assertEqual(self.check(chain_id=8453, expect=head), [])
        # The anchor is the tag's commit, so it still holds after the record commit that follows a deploy.
        (self.root / "broadcast" / "run-latest.json").write_text('{"recorded": 1}', encoding="utf-8")
        run(self.root, "commit", "-q", "-am", "record the deployment")
        self.assertEqual(self.check(chain_id=8453, expect=head), [])


class RepoRemappingTest(unittest.TestCase):
    """The tests above use fixture repos. This one reads the repo's own foundry.toml, where the dead ds-test
    remapping once made check-release refuse every clean checkout."""

    @unittest.skipUnless((ROOT / "lib" / "forge-std" / "src").is_dir(), "submodules are not checked out")
    def test_every_folder_the_release_check_requires_exists(self):
        pairs = check_release.build_repos(ROOT)
        missing = [check_release.label(ROOT, parent, path) for parent, path in pairs if not (parent / path).is_dir()]
        self.assertEqual(missing, [])


if __name__ == "__main__":
    unittest.main()
