"""Check the AGENTS.md lifecycle layout. Defaults cover the PR's vault contracts.

Pass other source paths to extend the check. Existing storage declarations must also
be compared with the base revision; this check does not authorize a storage reorder.
"""

import re
import sys
from pathlib import Path
from check_event_surface import strip_comments

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_PATHS = ["src/vault/VifiUSDC.sol", "src/vault/VifiUSDCStorage.sol"]


def members(source):
    """Yield complete members directly inside each contract, without nested declarations."""
    source = strip_comments(source)
    # Blank string contents so braces inside a string cannot change structural depth.
    source = re.sub(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', lambda m: " " * len(m[0]), source)
    for contract in re.finditer(r"\b(?:abstract\s+)?contract\s+\w+[^{}]*\{", source):
        start = contract.end()
        depth = 1
        index = start
        while depth and index < len(source):
            char = source[index]
            if char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 1:
                    yield source[start:index + 1].strip(), source.count("\n", 0, start) + 1, contract.start()
                    start = index + 1
            elif char == ";" and depth == 1:
                yield source[start:index + 1].strip(), source.count("\n", 0, start) + 1, contract.start()
                start = index + 1
            index += 1


def group(member):
    signature = member.split("{", 1)[0]
    kind = signature.split()[0].split("(", 1)[0]
    if kind == "using":
        return 0
    if kind in {"struct", "enum"}:
        return 1
    if kind in {"event", "error"}:
        return 2
    if kind == "modifier":
        return 5
    if kind == "constructor":
        return 6
    if kind in {"receive", "fallback"}:
        return 10
    if kind == "function":
        if re.search(r"\b(?:internal|private)\b", signature):
            return 8
        if re.search(r"\b(?:view|pure)\b", signature):
            return 9
        return 7
    return 3 if re.search(r"\bconstant\b", signature) else 4


def violations(source):
    previous = -1
    previous_contract = None
    result = []
    for member, line, contract in members(source):
        if contract != previous_contract:
            previous = -1
            previous_contract = contract
        current = group(member)
        if current < previous:
            result.append((line, member.splitlines()[0]))
        previous = max(previous, current)
    return result


def main():
    failed = False
    for path in sys.argv[1:] or DEFAULT_PATHS:
        for line, member in violations((ROOT / path).read_text()):
            print(f"{path}:{line}: lifecycle layout: {member}")
            failed = True
    if not failed:
        print("contract layout: lifecycle order passed")
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
