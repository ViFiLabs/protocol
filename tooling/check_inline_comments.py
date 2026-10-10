"""Keep spec provenance out of the inline `//` comments of the cleaned source files."""

from pathlib import Path
import re


REPO_ROOT = Path(__file__).resolve().parents[1]
# Files whose `//` comments are already clean. Each cleanup PR adds its files here.
# The last cleanup PR deletes this list, so the check then covers every file in `src/`.
CLEANED = (
    "src/MetaVifi.sol",
    "src/ViFiFactory.sol",
    "src/VifiGovernance.sol",
    "src/ayc/SusdsAdapter.sol",
    "src/hooks/VARQHook.sol",
    "src/hooks/ssAMMHook.sol",
    "src/lib/AirlockLib.sol",
    "src/lib/CoreLib.sol",
    "src/lib/OtcLib.sol",
    "src/lib/TerminationLib.sol",
    "src/lib/VARQLib.sol",
    "src/lib/WaterfallLib.sol",
    "src/math/GenesisMath.sol",
    "src/utils/Addresses.sol",
    "src/vault/VifiUSDC.sol",
    "src/vault/VifiUSDCStorage.sol",
)
# Comments that start with one of these are tool directives, not prose.
DIRECTIVES = ("SPDX", "forge-lint", "slither-disable")
BANNED = (
    ("spec word", re.compile(r"\bcanon\b", re.IGNORECASE)),
    ("markdown file", re.compile(r"\.md\b")),
    ("line cite", re.compile(r"\.(?:sol|md|py):\d+|\(:\d+\)|`:\d+`|\blines? \d+\b")),
    ("issue number", re.compile(r"#\d+")),
    ("date", re.compile(r"\b20\d\d-\d\d-\d\d\b")),
    ("spec id", re.compile(r"\b(?:G-\d+|E-\d+|OQ-\d+|[DIP]\d{1,3})\b")),
    ("spec definition", re.compile(r"\b(?:Definition|Proposition|Lemma|Theorem) \d+")),
    ("test name", re.compile(r"\b(?:test|testFuzz|testFail|invariant)_\w+|\.t\.sol\b")),
)


def inline_comments(source):
    """Yield (line, text) for each `//` comment. Skip `///`, block comments, and strings."""
    state = "code"
    quote = ""
    line = 1
    start = 0
    index = 0

    while index < len(source):
        char = source[index]
        pair = source[index : index + 2]

        if state == "code":
            if char in {'"', "'"}:
                state = "string"
                quote = char
            elif pair == "//":
                state = "doc" if source[index + 2 : index + 3] == "/" else "line"
                start = index + 2
                index += 1
            elif pair == "/*":
                state = "block"
                index += 1
        elif state == "string":
            if char == "\\":
                index += 1
            elif char == quote:
                state = "code"
        elif state in {"line", "doc"}:
            if char == "\n":
                if state == "line":
                    yield line, source[start:index].strip()
                state = "code"
        elif pair == "*/":
            state = "code"
            index += 1

        if char == "\n":
            line += 1
        index += 1

    if state == "line":
        yield line, source[start:].strip()


def main():
    offenders = []

    for name in CLEANED:
        source = (REPO_ROOT / name).read_text(encoding="utf-8")
        for line, text in inline_comments(source):
            if text.startswith(DIRECTIVES):
                continue
            for label, pattern in BANNED:
                if pattern.search(text):
                    offenders.append(f"{name}:{line}: {label}: {text}")

    if offenders:
        print("\n".join(offenders))
        print("remove spec provenance from these `//` comments; state the fact in plain words")
        return 1

    print(f"inline comments: {len(CLEANED)} cleaned file(s), no spec provenance")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
