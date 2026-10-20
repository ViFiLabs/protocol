"""Keep spec provenance out of the inline `//` comments in `src/`."""

from pathlib import Path
import re


REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = REPO_ROOT / "src"
# Comments that start with one of these are tool directives, not prose.
DIRECTIVES = ("SPDX", "forge-lint", "slither-disable")
BANNED = (
    ("spec word", re.compile(r"\b(?:canon|spec|specs)\b", re.IGNORECASE)),
    ("markdown file", re.compile(r"\.md\b")),
    ("doc name", re.compile(r"\b(?:core-maths|vificore|architecture-map|tech-spec)\b")),
    ("doc name", re.compile(r"\b(?:product-design\b|DESIGN-[\w-]+)")),
    ("line cite", re.compile(r"\.(?:sol|md|py):\d+|\(:\d+\)|`:\d+`")),
    ("bare cite", re.compile(r"\b[A-Za-z][\w-]*:\d{2,}\b")),
    ("issue number", re.compile(r"#\d+")),
    ("date", re.compile(r"\b20\d\d-\d\d-\d\d\b")),
    ("spec id", re.compile(r"\b(?:G-\d+|E-\d+|OQ-\d+|[DIP]\d{1,3}|INV\d+)\b")),
    ("spec definition", re.compile(r"\b(?:Definition|Proposition|Lemma|Theorem|Remark) \d+")),
    ("spec section", re.compile(r"\b[Ss]ections? \d+")),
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
    files = sorted(SRC_ROOT.rglob("*.sol"))

    for solidity_file in files:
        name = solidity_file.relative_to(REPO_ROOT).as_posix()
        for line, text in inline_comments(solidity_file.read_text(encoding="utf-8")):
            if text.startswith(DIRECTIVES):
                continue
            for label, pattern in BANNED:
                if pattern.search(text):
                    offenders.append(f"{name}:{line}: {label}: {text}")

    if offenders:
        print("\n".join(offenders))
        print("remove spec provenance from these `//` comments; state the fact in plain words")
        return 1

    print(f"inline comments: {len(files)} files, no spec provenance")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
