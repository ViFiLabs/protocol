"""Emit a contract's state-changing external signatures, semicolon-separated.

Consumed over FFI by `test/GovernanceGates.t.sol`, which turns each signature into
a selector and asserts that governance has classified it. The point is that the
LIST comes from the compiled ABI rather than from a hand-kept array: adding a new
external to `MetaVifi` makes that test fail until the new door is either mapped to
a role or named as deliberately ungated, which is #39's stated acceptance
criterion and the one thing a hand-kept list cannot do.

Views and pure functions are filtered out. They carry no authority, so a new one
is not a governance change and must not fail a governance test.

The signature is rebuilt from `inputs` rather than read from `methodIdentifiers`,
because the latter is keyed by that same string and gives no mutability. Tuples
are expanded to their component list, which is what the ABI encoder hashes -- a
`(bytes32,(address,address))` rather than the struct's name.

Usage: state_changing_abi.py <artifact.json>
"""

import json
import sys


def canonical_type(component):
    """The ABI type of one input, with structs expanded to their tuple form."""
    kind = component["type"]
    if not kind.startswith("tuple"):
        return kind
    inner = ",".join(canonical_type(c) for c in component.get("components", []))
    # Preserves any array suffix the tuple carries: `tuple[]` -> `(...)[]`.
    return "({}){}".format(inner, kind[len("tuple"):])


def signature(entry):
    return "{}({})".format(entry["name"], ",".join(canonical_type(i) for i in entry.get("inputs", [])))


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: state_changing_abi.py <artifact.json>")

    with open(sys.argv[1], encoding="utf-8") as handle:
        abi = json.load(handle)["abi"]

    signatures = sorted(
        signature(entry)
        for entry in abi
        if entry.get("type") == "function" and entry.get("stateMutability") not in ("view", "pure")
    )
    # SEMICOLON, NOT COMMA: a signature contains commas between its own argument
    # types, so a comma-separated list splits inside `expansion(bytes32,uint256,...)`
    # and yields fragments rather than signatures.
    #
    # No trailing newline either: `vm.ffi` hands the raw bytes to `vm.split`, and a
    # trailing delimiter would produce one final empty signature.
    sys.stdout.write(";".join(signatures))


if __name__ == "__main__":
    main()
