"""Fail when a script under script/ reads its own address.

`forge script` refuses a script contract that reads `address(this)`, its own or through an internal
library function it compiles in. `forge test` does not apply that rule, so no test sees it. This reads the
compiled scripts, the contracts under script/ with forge-std's `IS_SCRIPT`, and reports each one whose code
holds the ADDRESS opcode. A helper contract that a script deploys may read its own address.

Run after `forge build`. It reads the script's own creation and runtime code only, so it does not see a
public library function that the script calls.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDRESS = 0x30
PUSH1, PUSH32 = 0x60, 0x7F
# An unlinked library's address in an artifact's hex: `__$<34 hex>$__`, 40 characters like the address.
PLACEHOLDER = re.compile(r"__\$[0-9a-f]{34}\$__")


def reads_own_address(bytecode):
    """Whether the code of bytecode, one of an artifact's `bytecode` or `deployedBytecode` objects, holds ADDRESS.

    The source map has one entry per instruction and none for the data appended after the code, so only that
    many instructions are read."""
    source_map = bytecode.get("sourceMap")
    if not source_map:
        return False
    code = bytes.fromhex(PLACEHOLDER.sub("0" * 40, bytecode["object"].removeprefix("0x")))
    position = 0
    for _ in range(source_map.count(";") + 1):
        if position >= len(code):
            break
        opcode = code[position]
        if opcode == ADDRESS:
            return True
        position += opcode - PUSH1 + 2 if PUSH1 <= opcode <= PUSH32 else 1
    return False


def script_sources(root):
    return sorted(path.relative_to(root).as_posix() for path in (root / "script").rglob("*.s.sol"))


def artifacts(root):
    """Each artifact under out/ compiled from a script, as (source path, contract name, artifact).

    An artifact whose source is gone is passed over: the compile cache keeps it."""
    for path in sorted((root / "out").rglob("*.s.sol/*.json")):
        artifact = json.loads(path.read_text(encoding="utf-8"))
        target = artifact.get("metadata", {}).get("settings", {}).get("compilationTarget", {})
        for source, contract in target.items():
            if source.startswith("script/") and (root / source).is_file():
                yield source, contract, artifact


def is_script(artifact):
    """Whether the contract of artifact is a forge-std `Script`."""
    return any(item.get("name") == "IS_SCRIPT" for item in artifact.get("abi", []))


def faults(root):
    found = []
    built = set()
    for source, contract, artifact in artifacts(root):
        if not is_script(artifact):
            continue
        built.add(source)
        if any(reads_own_address(artifact.get(key, {})) for key in ("bytecode", "deployedBytecode")):
            found.append(f"{source}: {contract} reads its own address, which `forge script` refuses")
    for source in script_sources(root):
        if source not in built:
            found.append(f"{source}: no compiled Script contract under out/, run `forge build` first")
    return found


def main():
    found = faults(ROOT)
    for fault in found:
        print(fault)
    if found:
        return 1
    print(f"script self-address check: {len(script_sources(ROOT))} scripts clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
