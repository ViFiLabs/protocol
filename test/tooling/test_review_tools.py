"""Regression checks for the layout check, the event allowlist and the error surface."""

import io
import tempfile
from unittest.mock import patch
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
from check_contract_layout import violations
import check_errors_surface
import check_event_surface


class LayoutTest(unittest.TestCase):
    def test_lifecycle_order(self):
        self.assertFalse(violations('''contract X {
            struct State { uint256 a; }
            event Changed();
            uint256 constant LIMIT = 1;
            uint256 value;
            modifier gate() { _; }
            constructor() {}
            function deposit() external {}
            function helper() internal view returns (uint256) { return value; }
            function balance() public view returns (uint256) { return value; }
            receive() external payable {}
        }'''))

    def test_view_between_mutators_fails(self):
        self.assertTrue(violations('''contract X {
            function balance() public view returns (uint256) { return 0; }
            function deposit() external {}
        }'''))

    def test_struct_after_storage_fails(self):
        self.assertTrue(violations('contract X { uint256 value; struct State { uint256 a; } }'))

    def test_each_contract_starts_a_new_layout(self):
        self.assertFalse(violations('''contract X { function balance() public view {} }
            contract Y { uint256 value; function deposit() external {} }'''))

    def test_comments_and_strings_are_ignored(self):
        self.assertFalse(violations('''contract X {
            // function balance() public view { }
            constructor() { string memory text = "}"; }
            function deposit() external {}
        }'''))

    def _event_surface(self, files):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative, text in files.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            with patch.object(check_event_surface, "REPO_ROOT", root), \
                 patch.object(check_event_surface, "SRC_ROOT", root / "src"), \
                 patch("sys.stdout", new_callable=io.StringIO):
                return check_event_surface.main()

    def test_event_in_an_interface_slice_is_admitted(self):
        self.assertEqual(self._event_surface({
            "src/interfaces/core/IRent.sol": "interface IRent {\n event RentClaimed();\n}\n",
        }), 0)

    def test_event_outside_the_interfaces_is_rejected(self):
        self.assertEqual(self._event_surface({
            "src/MetaVifi.sol": "contract MetaVifi {\n event Forbidden();\n}\n",
        }), 1)

    def test_event_in_a_library_under_the_interfaces_is_rejected(self):
        self.assertEqual(self._event_surface({
            "src/interfaces/EventsLib.sol": "library EventsLib {\n event Stray();\n}\n",
        }), 1)

    def test_event_in_the_umbrella_interface_is_rejected(self):
        self.assertEqual(self._event_surface({
            "src/interfaces/IMetaVifi.sol": "interface IMetaVifi is IRent {\n event Unowned();\n}\n",
        }), 1)

    def test_event_in_an_interface_after_a_library_is_admitted(self):
        self.assertEqual(self._event_surface({
            "src/interfaces/IX.sol": "library L {}\ninterface IX {\n event Owned();\n}\n",
        }), 0)

    def test_event_in_a_mock_is_ignored(self):
        self.assertEqual(self._event_surface({
            "src/mocks/MockX.sol": "contract MockX {\n event Anything();\n}\n",
        }), 0)

    def _error_surface(self, files):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative, text in files.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            with patch.object(check_errors_surface, "REPO_ROOT", root),                  patch.object(check_errors_surface, "SRC_ROOT", root / "src"),                  patch("sys.stdout", new_callable=io.StringIO):
                return check_errors_surface.main()

    def test_error_in_the_errors_library_is_admitted(self):
        self.assertEqual(self._error_surface({
            "src/utils/Errors.sol": "library Errors {\n error Core__NotAuthorized(address caller);\n}\n",
        }), 0)

    def test_error_in_a_contract_is_rejected(self):
        self.assertEqual(self._error_surface({
            "src/MetaVifi.sol": "contract MetaVifi {\n error NotAuthorized();\n}\n",
        }), 1)

    def test_error_in_a_library_or_interface_is_rejected(self):
        self.assertEqual(self._error_surface({
            "src/lib/XLib.sol": "library XLib {\n error Stray(uint256 a);\n}\n",
        }), 1)
        self.assertEqual(self._error_surface({
            "src/interfaces/IX.sol": "interface IX {\n error Stray();\n}\n",
        }), 1)

    def test_error_declared_across_lines_is_rejected(self):
        self.assertEqual(self._error_surface({
            "src/ViFiFactory.sol": "contract ViFiFactory {\n error Stray(\n uint256 a\n );\n}\n",
        }), 1)

    def test_unscoped_error_in_the_errors_library_is_rejected(self):
        self.assertEqual(self._error_surface({
            "src/utils/Errors.sol": "library Errors {\n error NotAuthorized();\n}\n",
        }), 1)

    def test_error_in_a_mock_or_a_comment_is_ignored(self):
        self.assertEqual(self._error_surface({
            "src/mocks/MockX.sol": "contract MockX {\n error Anything();\n}\n",
            "src/MetaVifi.sol": "contract MetaVifi {\n // error Commented();\n}\n",
        }), 0)

if __name__ == "__main__":
    unittest.main()
