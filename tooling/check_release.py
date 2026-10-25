"""Refuse a broadcast that does not run the tagged, reviewed source with the pinned toolchain."""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

TAG = re.compile(r"v\d+\.\d+\.\d+\Z")
ANVIL_CHAIN_ID = 31337
MAINNET_CHAIN_ID = 8453
# On a testnet, a deploy from a branch is useful, so where the source came from is a warning there. Whatever can
# re-point the linked libraries stays an error on every chain.
TESTNET_CHAIN_IDS = {84532}
# Paths a deploy writes as its own record. They change between steps, so they do not count as dirt.
RECORD_PATHS = ("broadcast", "deployments", "output")
# The only FOUNDRY_ and DAPP_ names a release run may set. Every other one can change the build or the linking.
ALLOWED_ENV = {"FOUNDRY_FUZZ_SEED"}
FORBIDDEN_TOML_KEYS = ("libraries", "create2_deployer")
ENV_LINE = re.compile(r"(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*[:?]?=(.*)\Z")
# A remapping into a nested submodule, such as solmate/=lib/v4-core/lib/solmate/, puts that code in the build.
NESTED_REMAPPING = re.compile(r'=\s*(lib/[^/"\s]+/lib/[^/"\s]+)/')


def git(root, *args):
    # Line endings and exec bits are not content: a status check must not trip on a Windows or WSL checkout.
    cmd = ["git", "-c", "core.autocrlf=true", "-c", "core.filemode=false", *args]
    if not Path(root).is_dir():
        return 1, ""  # a submodule that is not checked out; check_clean_tree reports it
    result = subprocess.run(cmd, cwd=root, capture_output=True, text=True, encoding="utf-8")
    return result.returncode, result.stdout.rstrip()


def record_excludes():
    return [f":(exclude){path}" for path in RECORD_PATHS]


def check_tag(root, errors):
    """The nearest vX.Y.Z tag, which HEAD must equal or follow with changes to the deploy records only."""
    code, tag = git(root, "describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "HEAD")
    if code != 0 or not TAG.match(tag):
        errors.append("no vX.Y.Z release tag is reachable from HEAD")
        return None, None
    _, commit = git(root, "rev-parse", f"{tag}^{{commit}}")
    # The record commit that follows a deploy is allowed, so a later step (a new currency) still runs.
    if git(root, "diff", "--quiet", commit, "HEAD", "--", ".", *record_excludes())[0] != 0:
        errors.append(f"HEAD differs from {tag} outside the deploy records")
    code, main = git(root, "rev-parse", "--verify", "--quiet", "origin/main")
    if code != 0:
        errors.append("origin/main is not available to check the tag against: run `git fetch origin --tags`")
    elif git(root, "merge-base", "--is-ancestor", commit, main)[0] != 0:
        errors.append(f"{tag} is not on origin/main")
    return tag, commit


def submodule_paths(root):
    code, listed = git(root, "config", "-f", ".gitmodules", "--get-regexp", r"^submodule\..*\.path$")
    return [line.split(None, 1)[1] for line in listed.splitlines()] if code == 0 else []


def build_repos(root):
    """(parent repo, path) for each submodule the build reads: the top-level ones, and any nested one a remapping names."""
    pairs = [(root, path) for path in submodule_paths(root)]
    for nested in sorted(set(NESTED_REMAPPING.findall((root / "foundry.toml").read_text(encoding="utf-8")))):
        top, _, rest = nested.partition("/lib/")
        # Only a submodule of its parent puts code in the build; forge-std's ds-test remapping names none.
        if f"lib/{rest}" in submodule_paths(root / top):
            pairs.append((root / top, f"lib/{rest}"))
    return pairs


def label(root, parent, path):
    return (parent / path).relative_to(root).as_posix()


def check_clean_tree(root, errors):
    # Submodules are checked one by one below; letting status scan them as well is slow on WSL.
    _, dirty = git(root, "status", "--porcelain", "--ignore-submodules=all", "--", ".", *record_excludes())
    if dirty:
        errors.append("working tree is not clean (tracked edits or untracked files outside the record paths)")
    for parent, path in build_repos(root):
        name = label(root, parent, path)
        if not (parent / path).is_dir():
            errors.append(f"submodule {name} is not checked out: run git submodule update --init --recursive")
            continue
        _, status = git(parent, "submodule", "status", "--", path)
        if not status or status[0] != " ":
            errors.append(f"submodule {name} is not at its pinned commit")
        # Run inside the submodule: `ignore = dirty` hides its edits from the parent's status.
        code, inner = git(parent / path, "status", "--porcelain", "--ignore-submodules=all")
        if code != 0 or inner:
            errors.append(f"submodule {name} has local changes")


def check_line_endings(root, errors):
    # The compiler hashes each source file's bytes into the contract metadata, which is part of the
    # bytecode. A CRLF checkout therefore builds different bytecode and different CREATE2 addresses.
    for where, repo in [("the repository", root)] + [(label(root, p, q), p / q) for p, q in build_repos(root)]:
        _, listing = git(repo, "ls-files", "--eol", "--", "*.sol")
        crlf = [line.split("\t")[-1] for line in listing.splitlines() if re.search(r"\bw/(crlf|mixed)\b", line)]
        if crlf:
            errors.append(
                f"{len(crlf)} .sol files in {where} are CRLF in the working tree (first: {crlf[0]}); "
                "the build then differs from a clean checkout. Run `git config core.autocrlf input` and re-checkout them"
            )


def pinned_forge_version(root):
    text = (root / "buildspecs" / "merge.yml").read_text(encoding="utf-8")
    match = re.search(r"^\s*FOUNDRY_VERSION:\s*v?([0-9][0-9.]*)", text, re.M)
    if not match:
        raise ValueError("no FOUNDRY_VERSION in buildspecs/merge.yml")
    return match.group(1)


def forge_output(forge):
    return subprocess.run([forge, "--version"], capture_output=True, text=True, encoding="utf-8").stdout


def check_forge(root, forge, errors):
    expected = pinned_forge_version(root)
    try:
        out = forge_output(forge)
    except OSError:
        errors.append(f"cannot run {forge}")
        return
    match = re.search(r"Version:\s*v?([0-9][0-9.]*)", out)
    if not match or match.group(1) != expected:
        errors.append(f"forge is {match.group(1) if match else 'unreadable'}, buildspecs pin {expected}")


def check_environment(env, errors):
    for name in sorted(env):
        if re.match(r"(FOUNDRY|DAPP)_", name) and name not in ALLOWED_ENV:
            if name == "FOUNDRY_PROFILE" and env[name] in ("", "default"):
                continue
            errors.append(f"environment variable {name} can change the build or the linking; unset it")


def check_env_file(root, errors):
    """make has already read this file as code by the time this runs, so it catches mistakes and later
    tampering. It cannot undo what a hostile file ran at parse time."""
    path = root / ".env"
    if not path.exists():
        return
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        match = ENV_LINE.match(text)
        # Report the line number only: the value may be a secret.
        if not match or "$" in match.group(2) or "`" in match.group(2) or match.group(2).endswith("\\"):
            errors.append(f".env line {number} is not a plain NAME=value line (make reads this file as code)")
        elif re.match(r"(FOUNDRY|DAPP)_", match.group(1)) and match.group(1) not in ALLOWED_ENV:
            errors.append(f".env line {number} sets {match.group(1)}, which can change the build or the linking")


def check_foundry_toml(root, home, errors):
    # Foundry also reads a global config, which a repo-only check would miss.
    for label_, path in (("foundry.toml", root / "foundry.toml"), ("~/.foundry/foundry.toml", home / ".foundry" / "foundry.toml")):
        if not path.exists():
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("#", 1)[0]
            for key in FORBIDDEN_TOML_KEYS:
                # Matches the bare, quoted, dotted and inline-table forms of the key.
                if re.search(rf'\b{key}"?\s*=', code):
                    errors.append(f"{label_} line {number} sets {key}, which pins unchecked addresses")


def check_commit(chain_id, expect, tag_commit, errors):
    if chain_id == MAINNET_CHAIN_ID and not expect:
        errors.append("Base mainnet needs RELEASE_COMMIT=<40-hex commit from the release PR>")
    if expect and tag_commit and expect.lower() != tag_commit.lower():
        errors.append(f"the release commit is {tag_commit}, not the expected {expect}")


def run_checks(root, chain_id, forge, expect, env, home=None):
    """(errors, warnings, tag, tag commit). The source checks are warnings on a testnet only."""
    errors, source = [], []
    tag, tag_commit = check_tag(root, source)
    check_clean_tree(root, source)
    check_line_endings(root, source)
    check_forge(root, forge, source)
    check_environment(env, errors)
    check_env_file(root, errors)
    check_foundry_toml(root, home or Path.home(), errors)
    check_commit(chain_id, expect, tag_commit, errors)
    if chain_id in TESTNET_CHAIN_IDS:
        return errors, source, tag, tag_commit
    return errors + source, [], tag, tag_commit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chain-id", type=int, required=True)
    parser.add_argument("--forge", default="forge")
    parser.add_argument("--expect-commit", default="")
    args = parser.parse_args()
    if args.chain_id == ANVIL_CHAIN_ID:
        return 0
    root = Path(__file__).resolve().parents[1]
    errors, warnings, tag, commit = run_checks(root, args.chain_id, args.forge, args.expect_commit, dict(os.environ))
    for warning in warnings:
        print(f"warning: {warning}", file=sys.stderr)
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if errors:
        return 1
    if warnings:
        print(f"release check passed for testnet chain {args.chain_id} with {len(warnings)} source warning(s)")
        return 0
    print(f"release check passed: {tag} at {commit}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
