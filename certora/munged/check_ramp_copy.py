"""Check that the core harness's constructor writes the ramp as AycLib.initRamp does.

certora/harnesses/MetaVifiUpgradeableHarness.sol repeats the library's range check and write, with its four compiled
bounds, because the prover does not resolve the library call from a constructor. A bound or a condition that moves in
the source and not in the harness would leave the induction base proving the old ramp.

The script compares the bounds, the range check with its refusal and write, and initialize's one call to initRamp.
Comments and spacing do not count, and the source's _ramp is read as the harness's ramp_. Five altered inputs must fail
the same check. It writes nothing.
Exit 0: the two agree and the controls fail.
Exit 1: something moved, each FAIL line naming what.
Run from anywhere: python3 certora/munged/check_ramp_copy.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIB = ROOT / 'src' / 'lib' / 'AycLib.sol'
CORE = ROOT / 'src' / 'MetaVifi.sol'
HARNESS = ROOT / 'certora' / 'harnesses' / 'MetaVifiUpgradeableHarness.sol'

BOUNDS = ('RAMP_INITIAL_MAX_BPS', 'RAMP_STEP_MAX_BPS', 'RAMP_CEILING_MAX_BPS', 'RAMP_WINDOW_MIN')
CALL = 'AycLib.initRamp(ayc,_ramp);'


def code(text):
    """The text without its comments."""
    return re.sub(r'//[^\n]*|/\*.*?\*/', '', text, flags=re.S)


def squash(text):
    return re.sub(r'\s+', '', text)


def body(text, head):
    """The brace-matched block that follows head, squashed; None when head is absent."""
    at = text.find(head)
    if at < 0:
        return None
    start = text.find('{', at)
    depth = 0
    for i in range(start, len(text)):
        depth += text[i] == '{'
        depth -= text[i] == '}'
        if depth == 0:
            return squash(text[start:i + 1])
    return None


def bounds(text):
    found = {}
    for name in BOUNDS:
        values = re.findall(r'\bconstant\s+%s\s*=\s*([^;]+);' % name, text)
        found[name] = squash(values[0]) if len(values) == 1 else None
    return found


def check(lib, core, harness):
    """The FAIL lines for one (library, core, harness) triple; empty when the harness copy is today's."""
    lib, core, harness = code(lib), code(core), code(harness)
    fails = []
    want, got = bounds(lib), bounds(harness)
    for name in BOUNDS:
        if want[name] is None or want[name] != got[name]:
            fails.append('%s: the library has %s, the harness %s' % (name, want[name], got[name]))
    source = body(lib, 'function initRamp(')
    copy = body(harness, 'constructor(')
    if source is None or copy is None:
        fails.append('initRamp or the harness constructor is missing')
    elif source.replace('_ramp', 'ramp_') != copy:
        fails.append('the harness constructor\'s body differs from initRamp\'s body')
    calls = squash(core).count('initRamp(')
    if calls != 1 or CALL not in squash(core):
        fails.append('the core no longer hands its ramp argument to initRamp once, unchanged')
    return fails


def main():
    try:
        lib, core, harness = (p.read_text(encoding='utf-8') for p in (LIB, CORE, HARNESS))
    except OSError as e:
        print('FAIL cannot read a file: %s' % e)
        return 1
    fails = check(lib, core, harness)
    controls = [
        ('a bound raised in the library',
         lib.replace('RAMP_CEILING_MAX_BPS = 4_000', 'RAMP_CEILING_MAX_BPS = 5_000'), core, harness),
        ('a condition dropped in the library', lib.replace('|| _ramp.stepBps == 0', ''), core, harness),
        ('the write changed in the harness', lib, core, harness.replace('ayc.ramp = ramp_;', '')),
        ('the call dropped in the core', lib, core.replace('AycLib.initRamp(ayc, _ramp);', ''), harness),
        ('the ramp changed before the call', lib,
         core.replace('AycLib.initRamp(ayc, _ramp);', 'AycLib.initRamp(ayc, _other);'), harness),
    ]
    for name, c_lib, c_core, c_harness in controls:
        altered = (c_lib, c_core, c_harness) != (lib, core, harness)
        caught = altered and bool(check(c_lib, c_core, c_harness))
        print('control %-40s %s' % (name, 'CAUGHT' if caught else 'MISSED'))
        if not caught:
            fails.append('the control "%s" passed the check' % name)
    if fails:
        for f in fails:
            print('FAIL ' + f)
        return 1
    print('OK the core harness writes the ramp as AycLib.initRamp does')
    return 0


if __name__ == '__main__':
    sys.exit(main())
