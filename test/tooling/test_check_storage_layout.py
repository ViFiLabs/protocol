import contextlib
import copy
import io
import json
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_storage_layout as layout
from check_event_surface import strip_comments

DECLARATION = re.compile(r"(abstract\s+)?\bcontract\s+(\w+)\s+is\s+([^{]*)\{")
# The tests here read base names, so none of these may be imported under another name.
ALIASED_BASE = re.compile(r"\b(UUPSUpgradeable|Initializable|LogicId|UUPSLogic)\s+as\s+\w+")
# The contracts that may define upgradeToAndCall: the core, and the zk verifier, which guards it against reentry.
UPGRADE_ENTRY_OWNERS = {"MetaVifi", "OracleZk", "VifiUSDC"}


def upgrade_faults(files):
    """What in files could replace or lose the upgrade entry or the closed initializer of an upgradeable contract.
    files maps a path under src/ to its text."""
    faults = []
    for path, text in files.items():
        code = strip_comments(text)
        for alias in ALIASED_BASE.findall(code):
            faults.append(f"{path}: imports {alias} under another name")
        if "ERC1967Utils" in code:
            faults.append(f"{path}: names ERC1967Utils, which sets an implementation with no check")
        for function in ("_disableInitializers", "_checkProxy"):
            if re.search(rf"\bfunction\s+{function}\b", code):
                faults.append(f"{path}: replaces {function}")
        if not path.startswith("interfaces/") and re.search(r"\bfunction\s+upgradeToAndCall\b", code):
            if Path(path).stem not in UPGRADE_ENTRY_OWNERS:
                faults.append(f"{path}: defines upgradeToAndCall")
            elif "super.upgradeToAndCall(" not in code:
                faults.append(f"{path}: replaces upgradeToAndCall without calling the base one")
    return faults


def declarations(sources):
    """Each contract in sources that names a base: whether it can be deployed, and the names in its base list."""
    declared = {}
    for source in sources:
        for abstract, name, bases in DECLARATION.findall(strip_comments(source)):
            declared[name] = (not abstract, set(re.findall(r"\w+", bases)))
    return declared


def proxied_contracts(sources):
    """The deployable contracts in sources that take OpenZeppelin's initializer or a logic identity, themselves or
    through a base declared in sources. Each of them runs behind a proxy."""
    declared = declarations(sources)
    marked = {"Initializable", "UUPSUpgradeable", "LogicId"}
    while True:
        more = {name for name, (_, bases) in declared.items() if bases & marked} - marked
        if not more:
            return {name for name, (deployable, _) in declared.items() if deployable and name in marked}
        marked |= more


def src_files():
    """The text of every first-party source, by its path under src/."""
    src = ROOT / "src"
    return {source.relative_to(src).as_posix(): source.read_text(encoding="utf-8") for source in src.rglob("*.sol")
            if "mocks" not in source.parts}


def sources():
    """The text of every first-party source."""
    return list(src_files().values())


def word(label="uint256"):
    return {"type": label, "encoding": "inplace", "bytes": 32}


def struct(*members, name="struct S"):
    return {"type": name, "encoding": "inplace", "bytes": 32 * len(members),
            "members": [row(label, slot, kind) for slot, (label, kind) in enumerate(members)]}


def mapping(value):
    return {"type": f"mapping(bytes32 => {value['type']})", "encoding": "mapping", "bytes": 32,
            "key": word("bytes32"), "value": value}


def array(base):
    return {"type": f"{base['type']}[]", "encoding": "dynamic_array", "bytes": 32, "base": base}


def row(label, slot, kind):
    return {"label": label, "slot": slot, "offset": 0, "type": kind}


def entry(*kinds, namespace=None):
    """One contract's part of a snapshot."""
    storage = [row(label, slot, kind) for slot, (label, kind) in enumerate(kinds)]
    namespaces = {}
    if namespace is not None:
        namespaces["vifi.storage.S"] = {"location": "0x01", "struct": namespace}
    return {"storage": storage, "namespaces": namespaces}


def snapshot(*kinds, namespace=None):
    """A snapshot of the core alone."""
    return {"MetaVifi": entry(*kinds, namespace=namespace)}


def swap_rows(rows, first, second):
    """The rows a build gives after the two declarations trade places: each slot holds the other's name and type."""
    at = {entry["label"]: index for index, entry in enumerate(rows)}
    one, two = rows[at[first]], rows[at[second]]
    for part in ("label", "type"):
        one[part], two[part] = two[part], one[part]


class BaselineTest(unittest.TestCase):
    def setUp(self):
        self.baseline = json.loads((ROOT / layout.BASELINE).read_text(encoding="utf-8"))

    def changed(self):
        return copy.deepcopy(self.baseline)

    def core(self, snapshot_, label):
        return next(item for item in snapshot_["MetaVifi"]["storage"] if item["label"] == label)

    def test_the_baseline_matches_itself(self):
        self.assertEqual(layout.compare(self.baseline, self.changed()), [])

    def test_the_baseline_records_the_members_of_the_stored_date_format(self):
        requests = next(item for item in self.baseline["OracleZk"]["storage"] if item["label"] == "s_proofRequests")
        members = {item["label"]: item["type"] for item in requests["type"]["value"]["members"]}
        self.assertEqual(members["dateFormat"]["values"], ["MonthNameDayYear", "IsoDate"])

    def test_the_baseline_holds_one_entry_for_each_named_contract(self):
        self.assertEqual(sorted(self.baseline), sorted(layout.CONTRACTS))

    def test_every_registry_target_ends_with_its_key(self):
        for name, (target, _) in layout.CONTRACTS.items():
            self.assertTrue(target.endswith(f".sol:{name}"), f"{name} is checked against {target}")

    def test_every_initializable_contract_under_src_is_named(self):
        found = proxied_contracts(sources())
        self.assertIn("MetaVifi", found)
        self.assertEqual(sorted(found - set(layout.CONTRACTS)), [])

    def test_the_baseline_covers_every_namespaced_struct_under_src(self):
        declared = layout.namespaces(ROOT)
        self.assertEqual(sorted(declared), ["vifi.storage.AycLib", "vifi.storage.OtcLib"])
        recorded = {}
        for contract in self.baseline.values():
            recorded.update(contract["namespaces"])
        for identifier, (name, location) in declared.items():
            found = recorded[identifier]
            self.assertEqual((found["struct"]["type"], found["location"]), (name, location))

    def test_two_swapped_core_variables_are_refused(self):
        new = self.changed()
        swap_rows(new["MetaVifi"]["storage"], "defendWindowStartOf", "rentPerShare")
        errors = layout.compare(self.baseline, new)
        self.assertTrue(any("MetaVifi.defendWindowStartOf: slot 13 offset 0 now holds rentPerShare" in error
                            for error in errors), errors)
        self.assertTrue(any("MetaVifi.rentPerShare: slot 15 offset 0 now holds defendWindowStartOf" in error
                            for error in errors), errors)

    def test_two_swapped_fields_of_a_stored_struct_are_refused(self):
        new = self.changed()
        members = self.core(new, "currencies")["type"]["value"]["members"]
        swap_rows(members, "rwaFiat", "issuer")
        errors = layout.compare(self.baseline, new)
        self.assertTrue(any("MetaVifi.currencies[].rwaFiat" in error for error in errors), errors)

    def test_a_field_added_at_the_end_of_a_currency_passes(self):
        new = self.changed()
        kind = self.core(new, "currencies")["type"]["value"]
        last = kind["members"][-1]
        kind["members"].append(row("added", last["slot"] + 1, word()))
        kind["bytes"] += 32
        self.assertEqual(layout.compare(self.baseline, new), [])

    def test_a_variable_added_after_the_last_one_passes(self):
        new = self.changed()
        storage = new["MetaVifi"]["storage"]
        storage.append(row("added", storage[-1]["slot"] + 1, word()))
        self.assertEqual(layout.compare(self.baseline, new), [])


class UpgradeBaseTest(unittest.TestCase):
    def test_only_the_core_and_the_shared_base_take_uups_upgrades_directly(self):
        direct = {name for name, (_, bases) in declarations(sources()).items() if "UUPSUpgradeable" in bases}
        self.assertEqual(sorted(direct), ["MetaVifi", "UUPSLogic"])

    def test_no_source_can_replace_the_upgrade_entry_or_open_an_initializer(self):
        self.assertEqual(upgrade_faults(src_files()), [])

    def test_a_contract_that_defines_the_upgrade_entry_is_refused(self):
        entry = "function upgradeToAndCall(address a, bytes memory d) public payable override "
        good = entry + "{ super.upgradeToAndCall(a, d); }"
        self.assertEqual(upgrade_faults({"oracle/OracleZk.sol": good, "MetaVifi.sol": good}), [])
        self.assertEqual(upgrade_faults({"VifiKeeper.sol": good}), ["VifiKeeper.sol: defines upgradeToAndCall"])
        self.assertEqual(upgrade_faults({"oracle/OracleZk.sol": entry + "{}"}),
                         ["oracle/OracleZk.sol: replaces upgradeToAndCall without calling the base one"])
        self.assertEqual(upgrade_faults({"interfaces/IUpgrade.sol": entry + ";", "A.sol": "// " + good}), [])

    def test_the_other_ways_around_the_base_are_refused(self):
        self.assertEqual(upgrade_faults({"A.sol": 'import {ERC1967Utils} from "x.sol";'}),
                         ["A.sol: names ERC1967Utils, which sets an implementation with no check"])
        for function in ("_disableInitializers", "_checkProxy"):
            self.assertEqual(upgrade_faults({"A.sol": f"function {function}() internal override {{}}"}),
                             [f"A.sol: replaces {function}"])
        for name in ("UUPSUpgradeable", "Initializable", "LogicId", "UUPSLogic"):
            self.assertEqual(upgrade_faults({"A.sol": f'import {{{name} as Base}} from "x.sol";'}),
                             [f"A.sol: imports {name} under another name"])


class ProxiedContractsTest(unittest.TestCase):
    def test_a_contract_that_inherits_the_initializer_through_a_base_is_found(self):
        base = "abstract contract GateStorage is IGate, Initializable {}"
        middle = "abstract contract GateBase is GateStorage {}"
        leaves = "contract Gate is GateBase {} contract Plain is IGate {} // contract Note is Initializable {}"
        self.assertEqual(proxied_contracts([leaves, middle, base]), {"Gate"})

    def test_a_contract_with_a_logic_identity_is_found(self):
        self.assertEqual(proxied_contracts(["contract Hook is BaseHook, LogicId {}"]), {"Hook"})


class CompareTest(unittest.TestCase):
    def assertRefused(self, old, new, text):
        errors = layout.compare(old, new)
        self.assertTrue(any(text in error for error in errors), f"{text!r} not in {errors}")

    def test_a_retyped_variable_is_refused(self):
        self.assertRefused(snapshot(("a", word())), snapshot(("a", word("address"))), "MetaVifi.a: retyped")

    def test_a_removed_variable_is_refused(self):
        self.assertRefused(snapshot(("a", word()), ("b", word())), snapshot(("a", word())), "MetaVifi.b: removed")

    def test_a_renamed_variable_is_refused(self):
        self.assertRefused(snapshot(("a", word())), snapshot(("b", word())), "now holds b")

    def test_a_variable_that_moves_within_its_slot_is_refused(self):
        new = snapshot(("a", word()))
        new["MetaVifi"]["storage"][0]["offset"] = 1
        self.assertRefused(snapshot(("a", word())), new, "moved from slot 0 offset 0 to slot 0 offset 1")

    def test_a_struct_held_inline_must_not_grow(self):
        old = snapshot(("s", struct(("x", word()))), ("a", word()))
        new = snapshot(("s", struct(("x", word()), ("y", word()))), ("a", word()))
        new["MetaVifi"]["storage"][1]["slot"] = 1
        self.assertRefused(old, new, "MetaVifi.s: resized from 32 to 64 bytes")

    def test_a_struct_held_in_an_array_must_not_grow(self):
        old = snapshot(("list", array(struct(("x", word())))))
        new = snapshot(("list", array(struct(("x", word()), ("y", word())))))
        self.assertRefused(old, new, "MetaVifi.list[i]: resized")

    def test_a_struct_behind_a_mapping_may_grow_but_not_shrink(self):
        short = snapshot(("m", mapping(struct(("x", word())))))
        long = snapshot(("m", mapping(struct(("x", word()), ("y", word())))))
        self.assertEqual(layout.compare(short, long), [])
        self.assertRefused(long, short, "MetaVifi.m[].y: removed")

    def test_a_namespaced_struct_may_grow(self):
        short = snapshot(namespace=struct(("x", word())))
        long = snapshot(namespace=struct(("x", word()), ("y", word())))
        self.assertEqual(layout.compare(short, long), [])

    def test_a_struct_inline_in_a_namespaced_struct_must_not_grow(self):
        inner = struct(("x", word()), name="struct T")
        grown = struct(("x", word()), ("y", word()), name="struct T")
        self.assertRefused(snapshot(namespace=struct(("t", inner))), snapshot(namespace=struct(("t", grown))),
                           "erc7201:vifi.storage.S.t: resized")

    def test_a_member_added_at_the_end_of_a_stored_enum_passes(self):
        self.assertEqual(self.enum_changes(["Long", "Iso"], ["Long", "Iso", "Unix"]), [])

    def test_a_stored_enum_whose_members_are_reordered_renamed_or_removed_is_refused(self):
        for after in (["Iso", "Long"], ["Long", "Unix"], ["Long"], ["Unix", "Long", "Iso"]):
            with self.subTest(after=after):
                errors = self.enum_changes(["Long", "Iso"], after)
                self.assertEqual(errors, ["MetaVifi.f: a member of enum Types.Format moved, was renamed or removed"])

    def enum_changes(self, before, after):
        def stored(values):
            return {"type": "enum Types.Format", "encoding": "inplace", "bytes": 1, "values": values}

        return layout.compare(snapshot(("f", stored(before))), snapshot(("f", stored(after))))

    def test_a_moved_namespace_is_refused(self):
        new = snapshot(namespace=struct(("x", word())))
        new["MetaVifi"]["namespaces"]["vifi.storage.S"]["location"] = "0x02"
        self.assertRefused(snapshot(namespace=struct(("x", word()))), new, "location changed from 0x01 to 0x02")

    def test_a_removed_namespace_is_refused(self):
        self.assertRefused(snapshot(namespace=struct(("x", word()))), snapshot(), "erc7201:vifi.storage.S: removed")

    def test_each_contract_is_compared_with_its_own_entry(self):
        old = {"A": entry(("a", word())), "B": entry(("b", word()))}
        new = {"A": entry(("a", word())), "B": entry(("b", word("address")))}
        self.assertEqual(layout.compare(old, new), ["B.b: retyped from uint256 to address"])

    def test_a_contract_that_is_no_longer_checked_is_refused(self):
        old = {"A": entry(("a", word())), "B": entry()}
        self.assertRefused(old, {"A": entry(("a", word()))}, "B: in the baseline and not in CONTRACTS")

    def test_a_newly_named_contract_has_no_rows_to_keep(self):
        self.assertEqual(layout.compare({"A": entry()}, {"A": entry(), "B": entry(("b", word()))}), [])


class ReadTest(unittest.TestCase):
    def forge_layout(self, ast_id):
        kind = f"t_struct(S){ast_id}_storage"
        return {"storage": [{"label": "s", "slot": "0", "offset": 0, "type": kind, "astId": ast_id}],
                "types": {kind: {"label": "struct S", "encoding": "inplace", "numberOfBytes": "32",
                                 "members": [{"label": "x", "slot": "0", "offset": 0, "type": "t_uint256"}]},
                          "t_uint256": {"label": "uint256", "encoding": "inplace", "numberOfBytes": "32"}}}

    def test_ast_ids_do_not_reach_the_rows(self):
        one, two = self.forge_layout(7), self.forge_layout(8)
        self.assertEqual(layout.rows(one, one["storage"], {}), layout.rows(two, two["storage"], {}))

    def enum_layout(self):
        kind = "t_enum(Format)9"
        return {"storage": [{"label": "f", "slot": "0", "offset": 0, "type": kind}],
                "types": {kind: {"label": "enum Types.Format", "encoding": "inplace", "numberOfBytes": "1"}}}

    def declared(self, **files):
        """The enum members read from a src/ that holds these files."""
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "src").mkdir()
            for name, text in files.items():
                (Path(tmp) / "src" / f"{name}.sol").write_text(text, encoding="utf-8")
            return layout.enum_members(tmp)

    def test_the_members_of_a_stored_enum_are_read_from_src_in_order(self):
        enums = self.declared(Types="library Types {\n    enum Format {\n        Long, // the first\n        /* two */ Iso\n    }\n}\n")
        source = self.enum_layout()
        self.assertEqual(layout.rows(source, source["storage"], enums)[0]["type"]["values"], ["Long", "Iso"])

    def test_a_stored_enum_that_src_does_not_declare_once_is_refused(self):
        source = self.enum_layout()
        twice = {"A": "library A { enum Format { Long } }", "B": "library B { enum Format { Iso } }"}
        for files in ({}, twice):
            with self.subTest(files=sorted(files)):
                with self.assertRaisesRegex(ValueError, "no single declaration of enum Types.Format"):
                    layout.rows(source, source["storage"], self.declared(**files))

    def test_a_location_constant_with_no_annotated_struct_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "src" / "NewLib.sol"
            source.parent.mkdir()
            source.write_text("library NewLib {\n    bytes32 private constant NEW_STORAGE_LOCATION = 0x01;\n}\n",
                              encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "NewLib.sol: expected one namespaced struct"):
                layout.namespaces(tmp)

    def test_a_namespaced_struct_with_no_variable_in_any_harness_is_refused(self):
        empty = {"storage": [], "types": {}}
        with self.assertRaisesRegex(ValueError, "declares a variable of struct AycLib.AycStorage"):
            layout.snapshot(ROOT, {"A": (empty, empty), "B": (empty, None)})

    def test_a_contract_holds_the_namespaces_its_own_harness_declares(self):
        harness = {"storage": [], "types": {}}
        for index, name in enumerate(("AycLib.AycStorage", "OtcLib.OtcStorage")):
            harness["storage"].append({"label": f"s{index}", "slot": str(index), "offset": 0, "type": f"t{index}"})
            harness["types"][f"t{index}"] = {"label": f"struct {name}", "encoding": "inplace", "numberOfBytes": "32"}
        # forge prints no types for a contract with no storage.
        no_storage = {"storage": [], "types": None}
        found = layout.snapshot(ROOT, {"A": (no_storage, harness), "B": (no_storage, None)})
        self.assertEqual(sorted(found["A"]["namespaces"]), ["vifi.storage.AycLib", "vifi.storage.OtcLib"])
        self.assertEqual(found["B"], {"storage": [], "namespaces": {}})

    def test_every_named_contract_and_harness_is_inspected(self):
        contracts = {"A": ("src/A.sol:A", "test/H.sol:H"), "B": ("src/B.sol:B", None)}
        with mock.patch.object(layout, "CONTRACTS", contracts), \
                mock.patch.object(layout, "inspect", side_effect=lambda root, forge, target: target), \
                mock.patch.object(layout, "snapshot", side_effect=lambda root, inspected: inspected):
            self.assertEqual(layout.build(ROOT, "forge"),
                             {"A": ("src/A.sol:A", "test/H.sol:H"), "B": ("src/B.sol:B", None)})


class MainTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        (self.root / "tooling").mkdir()
        self.path = self.root / layout.BASELINE
        self.old = snapshot(("a", word()), ("b", word("address")))
        self.path.write_text(json.dumps(self.old), encoding="utf-8")

    def run_main(self, current, *args):
        """The exit code of main() over a build that gives `current`."""
        output = io.StringIO()
        with mock.patch.object(layout, "ROOT", self.root), mock.patch.object(layout, "build", return_value=current), \
                mock.patch.object(sys, "argv", ["check_storage_layout.py", *args]), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            try:
                return layout.main(), output.getvalue()
            except SystemExit as stop:
                return stop.code, output.getvalue()

    def test_an_unchanged_layout_passes(self):
        self.assertEqual(self.run_main(self.old)[0], 0)

    def test_an_append_fails_until_it_is_recorded(self):
        grown = snapshot(("a", word()), ("b", word("address")), ("c", word()))
        code, output = self.run_main(grown)
        self.assertEqual(code, 1)
        self.assertIn("record them with --write", output)
        self.assertEqual(self.run_main(grown, "--write")[0], 0)
        self.assertEqual(self.run_main(grown)[0], 0)

    def test_write_refuses_a_change_that_is_not_an_append(self):
        before = self.path.read_bytes()
        code, output = self.run_main(snapshot(("b", word("address")), ("a", word())), "--write")
        self.assertEqual(code, 1)
        self.assertIn("only appended rows are allowed", output)
        self.assertEqual(self.path.read_bytes(), before)

    def test_against_the_baseline_of_the_live_release_only_appends_pass(self):
        live = self.root / "live.json"
        live.write_text(json.dumps(snapshot(("a", word()))), encoding="utf-8")
        self.assertEqual(self.run_main(self.old, "--against", str(live))[0], 0)
        code, output = self.run_main(snapshot(("b", word("address"))), "--against", str(live))
        self.assertEqual(code, 1)
        self.assertIn("MetaVifi.a", output)
        self.assertEqual(self.run_main(self.old, "--against", str(self.root / "gone.json"))[0], 1)
        self.assertEqual(self.run_main(self.old, "--against", str(live), "--write")[0], 2)

    def test_a_missing_baseline_fails(self):
        self.path.unlink()
        self.assertEqual(self.run_main(self.old)[0], 1)

    def test_write_records_a_first_baseline_only_with_init(self):
        self.path.unlink()
        self.assertEqual(self.run_main(self.old, "--write")[0], 1)
        self.assertFalse(self.path.exists())
        self.assertEqual(self.run_main(self.old, "--init")[0], 2)
        self.assertEqual(self.run_main(self.old, "--write", "--init")[0], 0)
        self.assertEqual(self.run_main(self.old)[0], 0)

    def test_a_newly_named_contract_records_its_first_baseline_only_with_init(self):
        both = {**self.old, "Proxied": entry(("c", word()))}
        before = self.path.read_bytes()
        for args in ([], ["--write"]):
            code, output = self.run_main(both, *args)
            self.assertEqual(code, 1)
            self.assertIn("no baseline of Proxied", output)
            self.assertEqual(self.path.read_bytes(), before)
        self.assertEqual(self.run_main(both, "--write", "--init")[0], 0)
        self.assertEqual(json.loads(self.path.read_text(encoding="utf-8")), both)
        self.assertEqual(self.run_main(both)[0], 0)

    def test_init_does_not_let_a_recorded_contract_change(self):
        reordered = {**snapshot(("b", word("address")), ("a", word())), "Proxied": entry()}
        before = self.path.read_bytes()
        code, output = self.run_main(reordered, "--write", "--init")
        self.assertEqual(code, 1)
        self.assertIn("only appended rows are allowed", output)
        self.assertEqual(self.path.read_bytes(), before)

    def test_init_does_not_drop_a_recorded_contract(self):
        before = self.path.read_bytes()
        code, output = self.run_main({"Proxied": entry()}, "--write", "--init")
        self.assertEqual(code, 1)
        self.assertIn("MetaVifi: in the baseline and not in CONTRACTS", output)
        self.assertEqual(self.path.read_bytes(), before)

    def test_a_variable_in_a_contract_with_no_storage_is_an_append(self):
        self.path.write_text(json.dumps({"Proxied": entry()}), encoding="utf-8")
        grown = {"Proxied": entry(("a", word()))}
        code, output = self.run_main(grown)
        self.assertEqual(code, 1)
        self.assertIn("record them with --write", output)
        self.assertEqual(self.run_main(grown, "--write")[0], 0)
        self.assertEqual(self.run_main(grown)[0], 0)

    def test_against_reports_a_contract_the_live_release_does_not_hold(self):
        live = self.root / "live.json"
        live.write_text(json.dumps(self.old), encoding="utf-8")
        code, output = self.run_main({**self.old, "Proxied": entry()}, "--against", str(live))
        self.assertEqual(code, 0)
        self.assertIn("holds no Proxied: not checked", output)


if __name__ == "__main__":
    unittest.main()
