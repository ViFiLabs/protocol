#!/usr/bin/env python3
"""Fails if any poc/ Solidity file imports from outside poc/ or lib/ (D1).

Threat model: accidental drift by a later task's implementer, not a
malicious actor able to edit this gate. Every import path and every
remapping target is resolved to a real filesystem path (never against the
process's working directory) and checked for containment inside one of the
two allowed roots: poc/ itself, and the repository's lib/. Containment by
real path resolution generalizes to any forbidden sibling checkout
(univifi/, oracle/, contracts/, frontend/, the parent protocol's src/, or
any future sibling) rather than a hardcoded list of names.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPO_ROOT = ROOT.parent
LIB_ROOT = REPO_ROOT / "lib"
SAFE_ROOTS = (ROOT, LIB_ROOT)

# A Solidity import statement is "import" ... ";" - the semicolon may be many
# lines away (a brace-list import can wrap), so this runs with DOTALL and is
# non-greedy up to the first terminating semicolon.
IMPORT_STMT = re.compile(r"\bimport\b.*?;", re.DOTALL)

# Every import form (bare, "as"-aliased, named `{A, B}`, `* as X`, default
# `X from`) carries exactly one quoted path literal somewhere in the
# statement; this grabs it regardless of quote style.
QUOTED_STRING = re.compile(r"([\"'])((?:(?!\1).)*)\1", re.DOTALL)

# Comments are stripped before the file is scanned for imports, so prose
# (NatSpec, //-line notes, a commented-out import) can never be mistaken for
# a real import statement.
BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.DOTALL)
LINE_COMMENT = re.compile(r"//[^\n]*")

# TOML string literal, either quote style. Double-quoted strings support
# backslash escapes; single-quoted (TOML "literal strings") do not.
TOML_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"|\'([^\']*)\'')


def _strip_comments(text: str) -> str:
    text = BLOCK_COMMENT.sub("", text)
    text = LINE_COMMENT.sub("", text)
    return text


def _is_safe(path: pathlib.Path) -> bool:
    return any(path.is_relative_to(root) for root in SAFE_ROOTS)


def _resolve_against_root(target: str) -> pathlib.Path:
    """Resolve a remapping target the way Foundry would - relative to the
    project root (poc/), never the process's current working directory."""
    target_path = pathlib.Path(target)
    if target_path.is_absolute():
        return target_path.resolve()
    return (ROOT / target_path).resolve()


def _toml_strings(block: str) -> list:
    """Every single- or double-quoted TOML string literal's contents, in order."""
    out = []
    for m in TOML_STRING.finditer(block):
        out.append(m.group(1) if m.group(1) is not None else m.group(2))
    return out


def _parse_foundry_toml_remappings(text: str) -> list:
    """(prefix, target) pairs from a `remappings = [ ... ]` array, either
    TOML string style."""
    entries = []
    array_match = re.search(r"remappings\s*=\s*\[(.*?)\]", text, re.DOTALL)
    if not array_match:
        return entries
    for raw in _toml_strings(array_match.group(1)):
        if "=" not in raw:
            continue
        prefix, target = raw.split("=", 1)
        entries.append((prefix, target))
    return entries


def _parse_remappings_txt(text: str) -> list:
    """(prefix, target) pairs from a remappings.txt file - one per line,
    unquoted, `#`-comments allowed."""
    entries = []
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        prefix, target = line.split("=", 1)
        entries.append((prefix.strip(), target.strip()))
    return entries


def load_remappings() -> list:
    """Every remapping Foundry actually reads: the `remappings` array in
    foundry.toml, plus poc/remappings.txt (Foundry consults both)."""
    entries = []
    toml_path = ROOT / "foundry.toml"
    if toml_path.exists():
        entries.extend(_parse_foundry_toml_remappings(toml_path.read_text()))
    txt_path = ROOT / "remappings.txt"
    if txt_path.exists():
        entries.extend(_parse_remappings_txt(txt_path.read_text()))
    return entries


def validate_remappings(entries: list) -> list:
    """Reject any remapping whose target resolves outside poc/ or the
    repository's lib/."""
    bad = []
    for prefix, target in entries:
        resolved = _resolve_against_root(target)
        if not _is_safe(resolved):
            bad.append(f"remapping '{prefix}={target}' resolves outside poc/ and lib/ ({resolved})")
    return bad


def _longest_prefix_match(import_path: str, entries: list):
    """Foundry remapping resolution picks the longest matching prefix."""
    best = None
    for prefix, target in entries:
        if import_path.startswith(prefix) and (best is None or len(prefix) > len(best[0])):
            best = (prefix, target)
    return best


def _resolve_import(sol_file: pathlib.Path, import_path: str, entries: list) -> pathlib.Path:
    """Resolve an import path to a real filesystem path, the way Foundry
    would: relative imports resolve against the importing file's own
    directory (never cwd); everything else resolves through the remapping
    table (already validated to stay within the safe roots)."""
    if import_path.startswith("./") or import_path.startswith("../"):
        return (sol_file.parent / import_path).resolve()
    if pathlib.Path(import_path).is_absolute():
        return pathlib.Path(import_path).resolve()
    match = _longest_prefix_match(import_path, entries)
    if match is None:
        return None
    prefix, target = match
    remainder = import_path[len(prefix):]
    return (_resolve_against_root(target) / remainder).resolve()


def check_solidity_imports(sol_file: pathlib.Path, entries: list) -> list:
    """Check one Solidity file: every import statement must resolve inside
    poc/ or the repository's lib/."""
    bad = []
    if not sol_file.is_file():
        return bad
    text = _strip_comments(sol_file.read_text())

    for stmt_match in IMPORT_STMT.finditer(text):
        stmt = stmt_match.group(0)
        path_match = QUOTED_STRING.search(stmt)
        if not path_match:
            bad.append(f"{sol_file.relative_to(ROOT)}: unparsable import statement {stmt!r}")
            continue
        import_path = path_match.group(2)

        resolved = _resolve_import(sol_file, import_path, entries)
        if resolved is None:
            bad.append(f"{sol_file.relative_to(ROOT)}: imports {import_path!r} (no remapping resolves this path)")
        elif not _is_safe(resolved):
            bad.append(f"{sol_file.relative_to(ROOT)}: imports {import_path!r} -> resolves outside poc/ and lib/ ({resolved})")

    return bad


def main():
    """Main: check remappings and all Solidity files."""
    bad = []

    entries = load_remappings()
    bad.extend(validate_remappings(entries))

    sol_files = [f for f in ROOT.rglob("*.sol") if f.is_file() and "lib" not in f.parts]
    for f in sol_files:
        bad.extend(check_solidity_imports(f, entries))

    if bad:
        print("clean-room violation (D1):")
        for b in bad:
            print("  " + b)
        sys.exit(1)

    print(f"clean room: {len(sol_files)} files, no imports outside poc/ or lib/, remappings safe")


if __name__ == "__main__":
    main()
