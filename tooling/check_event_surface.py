"""Enforce the admitted protocol event declaration sites."""

from pathlib import Path
import re


REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = REPO_ROOT / "src"
ALLOWED_EVENT_SURFACES = {
    Path("src/interfaces/IViFiCore.sol"),
    Path("src/interfaces/IVifiUSDC.sol"),
    # This POC's core is `MetaVifi`, not `ViFiCore`, so its one admitted surface is named for
    # the contract it actually describes. The rule is unchanged: one declaration site under
    # `src/interfaces/`, and every first-party event in it.
    Path("src/interfaces/IMetaVifi.sol"),
    Path("src/interfaces/IOracleZk.sol"),
    Path("src/interfaces/IOracleGate.sol"),
}
EVENT_DECLARATION = re.compile(r"^[ \t]*event\s+([A-Za-z_]\w*)\s*\(", re.MULTILINE)


def strip_comments(source):
    """Replace comments with spaces while preserving source line numbers."""
    stripped = list(source)
    state = "code"
    quote = ""
    index = 0

    while index < len(source):
        char = source[index]
        following = source[index + 1] if index + 1 < len(source) else ""

        if state == "code":
            if char in {'"', "'"}:
                state = "string"
                quote = char
                index += 1
            elif char == "/" and following == "/":
                stripped[index] = " "
                stripped[index + 1] = " "
                state = "line-comment"
                index += 2
            elif char == "/" and following == "*":
                stripped[index] = " "
                stripped[index + 1] = " "
                state = "block-comment"
                index += 2
            else:
                index += 1
        elif state == "string":
            if char == "\\" and following:
                index += 2
            elif char == quote:
                state = "code"
                index += 1
            else:
                index += 1
        elif state == "line-comment":
            if char == "\n":
                state = "code"
            else:
                stripped[index] = " "
            index += 1
        else:
            if char == "*" and following == "/":
                stripped[index] = " "
                stripped[index + 1] = " "
                state = "code"
                index += 2
            else:
                if char != "\n":
                    stripped[index] = " "
                index += 1

    return "".join(stripped)


def main():
    declaration_count = 0
    offenders = []

    for solidity_file in sorted(SRC_ROOT.rglob("*.sol")):
        relative_path = solidity_file.relative_to(REPO_ROOT)
        if relative_path.parts[:2] == ("src", "mocks"):
            continue

        source = strip_comments(solidity_file.read_text(encoding="utf-8"))
        for match in EVENT_DECLARATION.finditer(source):
            declaration_count += 1
            line_number = source.count("\n", 0, match.start()) + 1
            if relative_path not in ALLOWED_EVENT_SURFACES:
                offenders.append((relative_path, line_number, match.group(1)))

    if offenders:
        for relative_path, line_number, event_name in offenders:
            print(f"{relative_path.as_posix()}:{line_number}: event {event_name}(")
        allowed = ", ".join(sorted(path.as_posix() for path in ALLOWED_EVENT_SURFACES))
        print(f"move protocol event declarations to one of: {allowed}")
        return 1

    print(
        f"event surface: {declaration_count} declarations, all in admitted "
        "contract interfaces"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
