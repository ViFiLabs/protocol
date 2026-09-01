#!/usr/bin/env python3
"""Fails if any poc/ Solidity file imports from outside poc/ or lib/ (D1)."""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPO_ROOT = ROOT.parent

# Allowlist-based import check: import statement must start with an approved prefix.
# Approved: ./ (local), ../ (parent, but not ../..+), @ (remapped), known deps.
IMPORT_PATTERN = re.compile(r'import\s+(?:.*?\s+)?from\s+["\']([^"\']+)["\']')
APPROVED_PREFIXES = (
    "./",
    "../",  # parent directory relative imports
    "@",    # remapped imports
    "forge-std/",
    "src/",
    "test/",
    "interfaces/",
)

# Explicit forbidden patterns (substrings that should never appear in import paths).
EXPLICIT = re.compile(r'["\'][^"\']*(?:protocol/src|\.\./\.\./src|vifi-v4-hooks|univifi)[^"\']*["\']')


def validate_remappings(toml_path: pathlib.Path) -> list:
    """Parse foundry.toml and validate remapping targets stay within allowed boundaries."""
    bad = []
    if not toml_path.exists():
        return bad

    toml_text = toml_path.read_text()
    # Extract remappings array with regex: look for `remappings = [ ... ]`
    remappings_match = re.search(r'remappings\s*=\s*\[(.*?)\]', toml_text, re.DOTALL)
    if not remappings_match:
        return bad

    remappings_block = remappings_match.group(1)
    # Extract individual remapping lines: "prefix=target"
    remapping_lines = re.findall(r'"([^"=]+)=([^"]+)"', remappings_block)

    for prefix, target in remapping_lines:
        # Resolve the target path relative to poc/
        if target.startswith("../"):
            # Relative path: resolve it
            resolved = (ROOT / target).resolve()
        else:
            # Absolute path (unlikely) or other form
            resolved = pathlib.Path(target).resolve()

        # Check if resolved path is within poc/ or lib/ (at repository level or below)
        try:
            # It's allowed if it's under poc/ (same as ROOT) or under REPO_ROOT/lib/
            if resolved.is_relative_to(ROOT) or resolved.is_relative_to(REPO_ROOT / "lib"):
                continue
        except ValueError:
            # is_relative_to raises ValueError if paths are on different drives (Windows)
            pass

        bad.append(f"foundry.toml: remapping '{prefix}' target '{target}' resolves outside poc/ and lib/")

    return bad


def check_solidity_imports(sol_file: pathlib.Path) -> list:
    """Check a Solidity file for forbidden imports."""
    bad = []
    if not sol_file.is_file():
        return bad
    text = sol_file.read_text()

    # First, check explicit forbidden substrings in any context (as a safety net).
    for m in EXPLICIT.finditer(text):
        bad.append(f"{sol_file.relative_to(ROOT)}: forbidden substring in {m.group(0)}")

    # Then, check each import statement against the allowlist.
    for import_match in IMPORT_PATTERN.finditer(text):
        import_path = import_match.group(1)

        # Reject if path contains forbidden substrings (defensive).
        if any(forbidden in import_path for forbidden in ("protocol/src", "vifi-v4-hooks", "univifi")):
            bad.append(f"{sol_file.relative_to(ROOT)}: imports {import_path!r}")
            continue

        # Reject if path goes more than one level up (../../..).
        if "../" in import_path and import_path.count("../") > 1:
            bad.append(f"{sol_file.relative_to(ROOT)}: imports {import_path!r} (too many levels up)")
            continue

        # Accept if path starts with an approved prefix.
        if not any(import_path.startswith(prefix) for prefix in APPROVED_PREFIXES):
            bad.append(f"{sol_file.relative_to(ROOT)}: imports {import_path!r} (not approved)")

    return bad


def main():
    """Main: check remappings and all Solidity files."""
    bad = []

    # Check foundry.toml remappings.
    bad.extend(validate_remappings(ROOT / "foundry.toml"))

    # Check all Solidity files outside lib/.
    for f in ROOT.rglob("*.sol"):
        if "lib" in f.parts:
            continue
        bad.extend(check_solidity_imports(f))

    if bad:
        print("clean-room violation (D1):")
        for b in bad:
            print("  " + b)
        sys.exit(1)

    sol_count = len([f for f in ROOT.rglob("*.sol") if "lib" not in f.parts])
    print(f"clean room: {sol_count} files, no imports from src/ or vifi-v4-hooks, remappings safe")


if __name__ == "__main__":
    main()
