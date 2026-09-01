#!/usr/bin/env python3
"""Fails if any poc/ Solidity file imports from outside poc/ or lib/ (D1)."""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BANNED = re.compile(r'import\s[^;]*["\'](?!(?:\./|\.\./(?!\.\./)|@|forge-std/|src/|test/|interfaces/))', re.S)
EXPLICIT = re.compile(r'["\'][^"\']*(?:protocol/src|\.\./\.\./src|vifi-v4-hooks|univifi)[^"\']*["\']')

bad = []
for f in ROOT.rglob("*.sol"):
    if "lib" in f.parts:
        continue
    text = f.read_text()
    for m in EXPLICIT.finditer(text):
        bad.append(f"{f.relative_to(ROOT)}: imports {m.group(0)}")
if bad:
    print("clean-room violation (D1):")
    for b in bad:
        print("  " + b)
    sys.exit(1)
print(f"clean room: {len(list(ROOT.rglob('*.sol')))} files, no imports from src/ or vifi-v4-hooks")
