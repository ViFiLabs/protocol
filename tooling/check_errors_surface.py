"""Enforce that every custom error under src/ is declared in src/utils/Errors.sol as Scope__Name."""

from pathlib import Path
import re

from check_event_surface import strip_comments


REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = REPO_ROOT / "src"
# Every first-party custom error lives in one library, grouped by the scope that raises it.
ERRORS_FILE = Path("src/utils/Errors.sol")
ERROR_DECLARATION = re.compile(r"^[ \t]*error\s+([A-Za-z_]\w*)\s*\(", re.MULTILINE)
# A scope, two underscores, then the error's own name: `Core__NotAuthorized`.
SCOPED_NAME = re.compile(r"^[A-Za-z][A-Za-z0-9]*__[A-Za-z][A-Za-z0-9]*$")


def main():
    declaration_count = 0
    misplaced = []
    misnamed = []

    for solidity_file in sorted(SRC_ROOT.rglob("*.sol")):
        relative_path = solidity_file.relative_to(REPO_ROOT)
        if relative_path.parts[:2] == ("src", "mocks"):
            continue

        source = strip_comments(solidity_file.read_text(encoding="utf-8"))
        for match in ERROR_DECLARATION.finditer(source):
            declaration_count += 1
            line_number = source.count("\n", 0, match.start()) + 1
            if relative_path != ERRORS_FILE:
                misplaced.append((relative_path, line_number, match.group(1)))
            elif not SCOPED_NAME.match(match.group(1)):
                misnamed.append((relative_path, line_number, match.group(1)))

    if misplaced or misnamed:
        for relative_path, line_number, error_name in misplaced:
            print(f"{relative_path.as_posix()}:{line_number}: error {error_name}(")
        for relative_path, line_number, error_name in misnamed:
            print(f"{relative_path.as_posix()}:{line_number}: error {error_name}( is not Scope__PascalCaseName")
        if misplaced:
            print(f"move custom error declarations into {ERRORS_FILE.as_posix()} as Scope__PascalCaseName")
        return 1

    print(f"error surface: {declaration_count} declarations, all in {ERRORS_FILE.as_posix()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
