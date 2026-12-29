"""Check that the core's storage layout only appends to the committed one.

The core runs behind a proxy, so an upgrade keeps every stored word. A new logic contract may add a variable after the
last one, and a member at the end of a struct that a mapping holds or that a library keeps at its own location. It must
never move, rename, retype, resize or remove one.

The baseline is tooling/storage_layout.json. It covers the core's linear layout, every type reached from it, and the
namespaced structs that the linked libraries keep outside it. forge does not print those for the core, so
test/utils/NamespacedLayout.sol declares each one as a variable. The slots of OpenZeppelin's own namespaced structs are
not covered: the dependency pin fixes them. A word that the code packs by hand, such as the one _pack in
src/lib/OtcLib.sol writes, shows as one uint256: compare its fields by hand.

Run with no argument to check the build against the baseline. Run with --write to record appended rows. --write refuses
any change that is not an append, and it needs a baseline: add --init to record the first one. Run with --against FILE to
check the build against the baseline of another release, the one the proxy runs: appended rows pass.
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
CORE = "src/MetaVifi.sol:MetaVifi"
HARNESS = "test/utils/NamespacedLayout.sol:NamespacedLayout"
ANNOTATION = re.compile(r"@custom:storage-location\s+erc7201:(\S+)\s+struct\s+(\w+)")
LOCATION = re.compile(r"bytes32\s+(?:\w+\s+)?constant\s+\w+_STORAGE_LOCATION\s*=\s*([^;]+);")


def inspect(root, forge, target):
    result = subprocess.run([forge, "inspect", target, "storageLayout", "--json"], cwd=root, capture_output=True,
                            text=True)
    if result.returncode != 0:
        raise ValueError(f"forge inspect {target} failed: {result.stderr.strip()}")
    return json.loads(result.stdout)


def described(layout, type_id):
    """A type without its AST ids, which differ from build to build."""
    kind = layout["types"][type_id]
    out = {"type": kind["label"], "encoding": kind["encoding"], "bytes": int(kind["numberOfBytes"])}
    if "members" in kind:
        out["members"] = rows(layout, kind["members"])
    for part in ("key", "value", "base"):
        if part in kind:
            out[part] = described(layout, kind[part])
    return out


def rows(layout, entries):
    return [{"label": entry["label"], "slot": int(entry["slot"]), "offset": int(entry["offset"]),
             "type": described(layout, entry["type"])} for entry in entries]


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


def snapshot(root, core, harness):
    """What the baseline holds, from the two inspected layouts and the sources under src/."""
    variables = {row["type"]["type"]: row["type"] for row in rows(harness, harness["storage"])}
    declared = namespaces(root)
    missing = sorted(struct for struct, _ in declared.values() if struct not in variables)
    if missing:
        raise ValueError(f"{HARNESS} declares no variable of {', '.join(missing)}: add one")
    return {
        "core": rows(core, core["storage"]),
        "namespaces": {identifier: {"location": location, "struct": variables[struct]}
                       for identifier, (struct, location) in declared.items()},
    }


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
    if "members" in old:
        compare_rows(old["members"], new["members"], where, errors)
    if "key" in old:
        compare_types(old["key"], new["key"], f"{where}[key]", False, errors)
    if "value" in old:
        compare_types(old["value"], new["value"], f"{where}[]", True, errors)
    if "base" in old:
        compare_types(old["base"], new["base"], f"{where}[i]", False, errors)


def compare(old, new):
    """The changes in new that are not appends to old."""
    errors = []
    compare_rows(old["core"], new["core"], "MetaVifi", errors)
    for identifier, entry in old["namespaces"].items():
        now = new["namespaces"].get(identifier)
        if now is None:
            errors.append(f"erc7201:{identifier}: removed")
            continue
        if now["location"] != entry["location"]:
            errors.append(f"erc7201:{identifier}: location changed from {entry['location']} to {now['location']}")
        compare_types(entry["struct"], now["struct"], f"erc7201:{identifier}", True, errors)
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--write", action="store_true", help="record appended rows in the baseline")
    parser.add_argument("--init", action="store_true", help="with --write, record the first baseline")
    parser.add_argument("--against", help="the baseline of the release the proxy runs")
    parser.add_argument("--forge", default="forge")
    args = parser.parse_args()
    if args.against and args.write:
        parser.error("--against only reads")
    if args.init and not args.write:
        parser.error("--init goes with --write")
    path = Path(args.against) if args.against else ROOT / BASELINE
    try:
        current = snapshot(ROOT, inspect(ROOT, args.forge, CORE), inspect(ROOT, args.forge, HARNESS))
        baseline = json.loads(path.read_text(encoding="utf-8")) if path.exists() else None
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    if baseline is None and not args.init:
        parser.exit(1, f"error: no {path}: restore it from git, or record the first one with --write --init\n")
    if baseline is not None:
        errors = compare(baseline, current)
        for error in errors:
            print(f"storage layout: {error}", file=sys.stderr)
        if errors:
            parser.exit(1, "error: an upgrade keeps the stored words, so only appended rows are allowed\n")
    if args.write:
        path.write_bytes((json.dumps(current, indent=1) + "\n").encode())
        print(f"storage layout: wrote {BASELINE}")
        return 0
    if args.against:
        print(f"storage layout: only appends to {args.against}")
        return 0
    if current != baseline:
        parser.exit(1, f"error: rows were appended: record them with --write and commit {BASELINE}\n")
    print("storage layout: matches the baseline")
    return 0


if __name__ == "__main__":
    sys.exit(main())
