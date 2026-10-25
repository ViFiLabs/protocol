"""Enforce that protocol events are declared in interface slices under src/interfaces/."""

from pathlib import Path
import re


REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = REPO_ROOT / "src"
# Every first-party event is declared in an interface, in the slice whose functions emit it, as
# v4-core does (`IProtocolFees` declares the fee events, `IERC6909Claims` the claim events).
EVENT_SURFACE_ROOT = Path("src/interfaces")
EVENT_DECLARATION = re.compile(r"^[ \t]*event\s+([A-Za-z_]\w*)\s*\(", re.MULTILINE)
UNIT_DECLARATION = re.compile(r"\b(interface|library|contract)\s+[A-Za-z_]\w*")
# The core's umbrella interface only assembles the slices, so it declares no event of its own.
UMBRELLA = Path("src/interfaces/IMetaVifi.sol")


def enclosing_unit(source, offset):
    """The kind of the last interface, library or contract declared before offset."""
    kinds = [match.group(1) for match in UNIT_DECLARATION.finditer(source, 0, offset)]
    return kinds[-1] if kinds else None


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
            if (
                not relative_path.is_relative_to(EVENT_SURFACE_ROOT)
                or relative_path == UMBRELLA
                or enclosing_unit(source, match.start()) != "interface"
            ):
                offenders.append((relative_path, line_number, match.group(1)))

    if offenders:
        for relative_path, line_number, event_name in offenders:
            print(f"{relative_path.as_posix()}:{line_number}: event {event_name}(")
        print(
            f"move protocol event declarations into the interface slice under "
            f"{EVENT_SURFACE_ROOT.as_posix()}/ that owns them"
        )
        return 1

    print(
        f"event surface: {declaration_count} declarations, all under "
        f"{EVENT_SURFACE_ROOT.as_posix()}/"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
