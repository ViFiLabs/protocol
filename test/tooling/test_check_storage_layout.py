import contextlib
import copy
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_storage_layout as layout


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


def snapshot(*kinds, namespace=None):
    core = [row(label, slot, kind) for slot, (label, kind) in enumerate(kinds)]
    namespaces = {}
    if namespace is not None:
        namespaces["vifi.storage.S"] = {"location": "0x01", "struct": namespace}
    return {"core": core, "namespaces": namespaces}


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
        return next(entry for entry in snapshot_["core"] if entry["label"] == label)

    def test_the_baseline_matches_itself(self):
        self.assertEqual(layout.compare(self.baseline, self.changed()), [])

    def test_the_baseline_covers_every_namespaced_struct_under_src(self):
        declared = layout.namespaces(ROOT)
        self.assertEqual(sorted(declared), ["vifi.storage.AycLib", "vifi.storage.OtcLib"])
        for identifier, (name, location) in declared.items():
            entry = self.baseline["namespaces"][identifier]
            self.assertEqual((entry["struct"]["type"], entry["location"]), (name, location))

    def test_two_swapped_core_variables_are_refused(self):
        new = self.changed()
        swap_rows(new["core"], "defendWindowStartOf", "rentPerShare")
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
        new["core"].append(row("added", new["core"][-1]["slot"] + 1, word()))
        self.assertEqual(layout.compare(self.baseline, new), [])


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
        new["core"][0]["offset"] = 1
        self.assertRefused(snapshot(("a", word())), new, "moved from slot 0 offset 0 to slot 0 offset 1")

    def test_a_struct_held_inline_must_not_grow(self):
        old = snapshot(("s", struct(("x", word()))), ("a", word()))
        new = snapshot(("s", struct(("x", word()), ("y", word()))), ("a", word()))
        new["core"][1]["slot"] = 1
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

    def test_a_moved_namespace_is_refused(self):
        new = snapshot(namespace=struct(("x", word())))
        new["namespaces"]["vifi.storage.S"]["location"] = "0x02"
        self.assertRefused(snapshot(namespace=struct(("x", word()))), new, "location changed from 0x01 to 0x02")

    def test_a_removed_namespace_is_refused(self):
        self.assertRefused(snapshot(namespace=struct(("x", word()))), snapshot(), "erc7201:vifi.storage.S: removed")


class ReadTest(unittest.TestCase):
    def forge_layout(self, ast_id):
        kind = f"t_struct(S){ast_id}_storage"
        return {"storage": [{"label": "s", "slot": "0", "offset": 0, "type": kind, "astId": ast_id}],
                "types": {kind: {"label": "struct S", "encoding": "inplace", "numberOfBytes": "32",
                                 "members": [{"label": "x", "slot": "0", "offset": 0, "type": "t_uint256"}]},
                          "t_uint256": {"label": "uint256", "encoding": "inplace", "numberOfBytes": "32"}}}

    def test_ast_ids_do_not_reach_the_rows(self):
        one, two = self.forge_layout(7), self.forge_layout(8)
        self.assertEqual(layout.rows(one, one["storage"]), layout.rows(two, two["storage"]))

    def test_a_location_constant_with_no_annotated_struct_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "src" / "NewLib.sol"
            source.parent.mkdir()
            source.write_text("library NewLib {\n    bytes32 private constant NEW_STORAGE_LOCATION = 0x01;\n}\n",
                              encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "NewLib.sol: expected one namespaced struct"):
                layout.namespaces(tmp)

    def test_a_namespaced_struct_with_no_variable_in_the_harness_is_refused(self):
        with self.assertRaisesRegex(ValueError, "declares no variable of struct AycLib.AycStorage"):
            layout.snapshot(ROOT, {"storage": [], "types": {}}, {"storage": [], "types": {}})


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
        with mock.patch.object(layout, "ROOT", self.root), mock.patch.object(layout, "inspect"), \
                mock.patch.object(layout, "snapshot", return_value=current), \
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


if __name__ == "__main__":
    unittest.main()
