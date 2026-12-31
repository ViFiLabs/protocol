"""Check that the storage layout of each proxied contract only appends to the committed one.

A contract that runs behind a proxy keeps every stored word across an upgrade. A new logic contract may add a variable
after the last one, a member at the end of a struct that a mapping holds or that a library keeps at its own location,
and a member at the end of a stored enum. It must never move, rename, retype, resize or remove one.

CONTRACTS names the contracts the check covers, and tooling/storage_layout.json holds one entry under each name: the
contract's linear layout, every type reached from it, and the namespaced structs that its linked libraries keep outside
it. forge does not print those structs for the contract, so the contract's harness declares each one as a variable. The
harness of the core is test/utils/NamespacedLayout.sol. The slots of OpenZeppelin's own namespaced structs are not
covered: the dependency pin fixes them. A word that the code packs by hand, such as the one _pack in src/lib/OtcLib.sol
writes, shows as one uint256: compare its fields by hand.

A new proxied contract adds its entry to CONTRACTS and records its first baseline with --write --init.

Run with no argument to check the build against the baseline. Run with --write to record appended rows. --write refuses
any change that is not an append, and it needs a baseline: add --init to record the first one, of the whole file or of a
contract that CONTRACTS newly names. --init lets no other kind of change through, and rows appended to a recorded
contract are recorded in the same run. Run with --against FILE to check the build against the baseline of another
release, the one the proxies run: appended rows pass, and a contract that FILE does not hold is reported and not
checked.
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

from check_event_surface import strip_comments

ROOT = Path(__file__).resolve().parents[1]
BASELINE = "tooling/storage_layout.json"
# Each contract behind a proxy: its forge target, and the harness that declares the namespaced structs its libraries
# keep, or None when they keep none.
CONTRACTS = {
    "MetaVifi": ("src/MetaVifi.sol:MetaVifi", "test/utils/NamespacedLayout.sol:NamespacedLayout"),
    "ssAMMHook": ("src/hooks/ssAMMHook.sol:ssAMMHook", None),
    "VARQHook": ("src/hooks/VARQHook.sol:VARQHook", None),
    "vpAMMHook": ("src/hooks/vpAMMHook.sol:vpAMMHook", None),
    "OracleGate": ("src/oracle/OracleGate.sol:OracleGate", None),
    "OracleZk": ("src/oracle/OracleZk.sol:OracleZk", None),
    "VifiUSDC": ("src/vault/VifiUSDC.sol:VifiUSDC", None),
}
ENUM = re.compile(r"\benum\s+(\w+)\s*\{([^}]*)\}")
ANNOTATION = re.compile(r"@custom:storage-location\s+erc7201:(\S+)\s+struct\s+(\w+)")
LOCATION = re.compile(r"bytes32\s+(?:\w+\s+)?constant\s+\w+_STORAGE_LOCATION\s*=\s*([^;]+);")


def inspect(root, forge, target):
    result = subprocess.run([forge, "inspect", target, "storageLayout", "--json"], cwd=root, capture_output=True,
                            text=True)
    if result.returncode != 0:
        raise ValueError(f"forge inspect {target} failed: {result.stderr.strip()}")
    return json.loads(result.stdout)


def enum_members(root):
    """Enum name to its members in order, from the sources under src/, and None for a name declared twice. forge does
    not print them, and a stored number means the member at that place."""
    found = {}
    for path in sorted((Path(root) / "src").rglob("*.sol")):
        for name, body in ENUM.findall(strip_comments(path.read_text(encoding="utf-8"))):
            found[name] = None if name in found else re.findall(r"\w+", body)
    return found


def described(layout, type_id, enums):
    """A type without its AST ids, which differ from build to build."""
    kind = layout["types"][type_id]
    out = {"type": kind["label"], "encoding": kind["encoding"], "bytes": int(kind["numberOfBytes"])}
    if kind["label"].startswith("enum "):
        out["values"] = enums.get(kind["label"].split()[1].split(".")[-1])
        if not out["values"]:
            raise ValueError(f"src/ has no single declaration of {kind['label']}, so its members cannot be recorded")
    if "members" in kind:
        out["members"] = rows(layout, kind["members"], enums)
    for part in ("key", "value", "base"):
        if part in kind:
            out[part] = described(layout, kind[part], enums)
    return out


def rows(layout, entries, enums):
    return [{"label": entry["label"], "slot": int(entry["slot"]), "offset": int(entry["offset"]),
             "type": described(layout, entry["type"], enums)} for entry in entries]


def namespaces(root):
    """erc7201 id to the struct that declares it and the source text of its location constant."""
    found = {}
    for path in sorted((Path(root) / "src").rglob("*.sol")):
        text = path.read_text(encoding="utf-8")
        hits = ANNOTATION.findall(text)
        locations = LOCATION.findall(strip_comments(text))
        if not hits and not locations:
            continue
        if len(hits) != 1 or len(locations) != 1:
            raise ValueError(f"{path.name}: expected one namespaced struct and one *_STORAGE_LOCATION constant")
        identifier, struct = hits[0]
        found[identifier] = (f"struct {path.stem}.{struct}", " ".join(locations[0].split()))
    return found


def snapshot(root, inspected):
    """What the baseline holds, from the sources under src/ and the inspected layouts: inspected maps a contract name to
    its layout and the layout of its harness, or None."""
    declared = namespaces(root)
    enums = enum_members(root)
    contracts = {}
    covered = set()
    for name, (layout, harness) in inspected.items():
        variables = {}
        if harness is not None:
            variables = {row["type"]["type"]: row["type"] for row in rows(harness, harness["storage"], enums)}
        covered.update(variables)
        contracts[name] = {
            "storage": rows(layout, layout["storage"], enums),
            "namespaces": {identifier: {"location": location, "struct": variables[struct]}
                           for identifier, (struct, location) in declared.items() if struct in variables},
        }
    missing = sorted(struct for struct, _ in declared.values() if struct not in covered)
    if missing:
        raise ValueError(f"no harness declares a variable of {', '.join(missing)}: add one")
    return contracts


def compare_rows(old, new, where, errors):
    """Every old row must stand unchanged at its place. Rows after the last old one are appends."""
    for index, row in enumerate(old):
        name = f"{where}.{row['label']}"
        if index >= len(new):
            errors.append(f"{name}: removed")
            continue
        now = new[index]
        if now["label"] != row["label"]:
            errors.append(f"{name}: slot {row['slot']} offset {row['offset']} now holds {now['label']} "
                          "(moved, renamed or removed)")
            continue
        if (now["slot"], now["offset"]) != (row["slot"], row["offset"]):
            errors.append(f"{name}: moved from slot {row['slot']} offset {row['offset']} to slot {now['slot']} "
                          f"offset {now['offset']}")
        compare_types(row["type"], now["type"], name, False, errors)


def compare_types(old, new, where, growable, errors):
    """growable: nothing is stored after a value of this type, so it may get longer. That holds for the value of a
    mapping and for a struct at its own location, not for an inline struct or an array element."""
    if (old["type"], old["encoding"]) != (new["type"], new["encoding"]):
        errors.append(f"{where}: retyped from {old['type']} to {new['type']}")
        return
    if new["bytes"] != old["bytes"] and not (growable and "members" in old and new["bytes"] > old["bytes"]):
        errors.append(f"{where}: resized from {old['bytes']} to {new['bytes']} bytes")
    if "values" in old and new["values"][: len(old["values"])] != old["values"]:
        errors.append(f"{where}: a member of {old['type']} moved, was renamed or removed")
    if "members" in old:
        compare_rows(old["members"], new["members"], where, errors)
    if "key" in old:
        compare_types(old["key"], new["key"], f"{where}[key]", False, errors)
    if "value" in old:
        compare_types(old["value"], new["value"], f"{where}[]", True, errors)
    if "base" in old:
        compare_types(old["base"], new["base"], f"{where}[i]", False, errors)


def compare(old, new):
    """The changes in new that are not appends to old. A contract that only new holds has no rows to keep."""
    errors = []
    for name, contract in old.items():
        now = new.get(name)
        if now is None:
            errors.append(f"{name}: in the baseline and not in CONTRACTS, so no longer checked")
            continue
        compare_rows(contract["storage"], now["storage"], name, errors)
        for identifier, entry in contract["namespaces"].items():
            where = f"{name} erc7201:{identifier}"
            found = now["namespaces"].get(identifier)
            if found is None:
                errors.append(f"{where}: removed")
                continue
            if found["location"] != entry["location"]:
                errors.append(f"{where}: location changed from {entry['location']} to {found['location']}")
            compare_types(entry["struct"], found["struct"], where, True, errors)
    return errors


def build(root, forge):
    """The snapshot of the current build."""
    inspected = {}
    for name, (target, harness) in CONTRACTS.items():
        inspected[name] = (inspect(root, forge, target), None if harness is None else inspect(root, forge, harness))
    return snapshot(root, inspected)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--write", action="store_true", help="record appended rows in the baseline")
    parser.add_argument("--init", action="store_true", help="with --write, record a first baseline")
    parser.add_argument("--against", help="the baseline of the release the proxies run")
    parser.add_argument("--forge", default="forge")
    args = parser.parse_args()
    if args.against and args.write:
        parser.error("--against only reads")
    if args.init and not args.write:
        parser.error("--init goes with --write")
    path = Path(args.against) if args.against else ROOT / BASELINE
    try:
        current = build(ROOT, args.forge)
        baseline = json.loads(path.read_text(encoding="utf-8")) if path.exists() else None
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    if baseline is None and not args.init:
        parser.exit(1, f"error: no {path}: restore it from git, or record the first one with --write --init\n")
    added = []
    if baseline is not None:
        errors = compare(baseline, current)
        for error in errors:
            print(f"storage layout: {error}", file=sys.stderr)
        if errors:
            parser.exit(1, "error: an upgrade keeps the stored words, so only appended rows are allowed\n")
        added = [name for name in current if name not in baseline]
    if args.against:
        for name in added:
            print(f"storage layout: {args.against} holds no {name}: not checked")
        print(f"storage layout: only appends to {args.against}")
        return 0
    if added and not args.init:
        parser.exit(1, f"error: no baseline of {', '.join(added)}: record the first one with --write --init\n")
    if args.write:
        path.write_bytes((json.dumps(current, indent=1) + "\n").encode())
        print(f"storage layout: wrote {BASELINE}")
        return 0
    if current != baseline:
        parser.exit(1, f"error: rows were appended: record them with --write and commit {BASELINE}\n")
    print("storage layout: matches the baseline")
    return 0


if __name__ == "__main__":
    sys.exit(main())
