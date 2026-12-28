"""Check that math/ExitMath.sol beside this script is the reviewed patch of src/math/ExitMath.sol, and that mutant
MetaVifi 2664 differs from that copy in one line.

The copy differs from the source in line 82 alone: `_shiftUp` is `internal` instead of `private`, marked
// FV: internal. A private function cannot be called from a harness; as internal, the harness
ExitMathShiftHarness calls the code's own body, and MV-HL-314 checks that body is value over 2^shift rounded up, the
summary the run files of MV-HL-285 and MV-HL-286 (the exit root's width) give it. Visibility changes no computation:
every line keeps its text and its number.

The script reads both files, rebuilds the copy from the source in memory and compares. The mutant, its leading
MUTATION comment removed, must differ from the copy in exactly one line. Four altered pairs must fail the same checks:
a byte changed elsewhere in the copy, a line changed in the source, the visibility edit missing, and a second changed
line in the mutant. It writes nothing.
Paths come from the script's own place: the copy beside it, the source two folders up, the mutant in the mutations
folder beside its own folder. Where the mutations folder is absent, as in a tree that does not ship mutants, the
script says «mutant not shipped, check skipped» and checks the source and the copy alone.
Exit 0: the source is the reviewed one, the copy equals its rebuild, the mutant (if present) is one line off, the
controls fail.
Exit 1: something moved, each FAIL line naming what. A moved source means the patch is reviewed again before the copy
is rebuilt; nothing is rebuilt here.
Run from anywhere: python3 <path to this script>
"""
import hashlib
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SRC = ROOT / 'src' / 'math' / 'ExitMath.sol'
COPY = HERE / 'math' / 'ExitMath.sol'
MUTATIONS = HERE.parent / 'mutations'
MUTANT = MUTATIONS / 'MetaVifi' / '2664.sol'

# sha256 of the source file the patch was reviewed against, and of the copy the reviewed patch yields
# (the client's main 09b858ed; its re-pointed copy certora/munged/math/ExitMath.sol there is this copy byte for byte)
SRC_SHA256 = '4af58d5be278f8dd54265562e359d68bdeabf43dca9e198555d98eb8d2423e47'
COPY_SHA256 = 'b4be2995017b5667949113fa49065aa0e4af9774c4b049ec8047b25f21fa9983'
SRC_LINE_COUNT = 85

LINE = 82
OLD = '    function _shiftUp(uint256 value, uint256 shift) private pure returns (uint256) {'
NEW = '    function _shiftUp(uint256 value, uint256 shift) internal pure returns (uint256) { // FV: internal'


def rebuild(src_text):
    lines = src_text.split('\n')
    if len(lines) < LINE or lines[LINE - 1] != OLD:
        return None
    lines[LINE - 1] = NEW
    return '\n'.join(lines)


def check(src_text, copy_text, mutant_text, pin=True):
    """FAIL lines for the pair; mutant_text None skips the mutant's check."""
    fails = []
    if pin and hashlib.sha256(src_text.encode()).hexdigest() != SRC_SHA256:
        fails.append('FAIL the source is not the reviewed file (sha256 %s)'
                     % hashlib.sha256(src_text.encode()).hexdigest())
    if pin and len(src_text.rstrip('\n').split('\n')) != SRC_LINE_COUNT:
        fails.append('FAIL the source has %d lines, not %d'
                     % (len(src_text.rstrip('\n').split('\n')), SRC_LINE_COUNT))
    if pin and hashlib.sha256(copy_text.encode()).hexdigest() != COPY_SHA256:
        fails.append('FAIL the copy is not the reviewed copy (sha256 %s)'
                     % hashlib.sha256(copy_text.encode()).hexdigest())
    built = rebuild(src_text)
    if built is None:
        fails.append('FAIL the source line %d is not the reviewed private _shiftUp' % LINE)
    elif built != copy_text:
        fails.append('FAIL the copy is not the source with line %d made internal' % LINE)
    if mutant_text is None:
        return fails
    body = mutant_text.split('*/\n', 1)
    if len(body) != 2 or not body[0].startswith('/* ── MUTATION MetaVifi #2664'):
        fails.append('FAIL the mutant has no leading MUTATION comment')
    else:
        a, b = copy_text.split('\n'), body[1].split('\n')
        diff = [i for i in range(max(len(a), len(b))) if (a[i] if i < len(a) else None) != (b[i] if i < len(b) else None)]
        if len(diff) != 1:
            fails.append('FAIL mutant 2664 differs from the copy in %d lines, not 1' % len(diff))
    return fails


def main():
    src_text, copy_text = SRC.read_text(), COPY.read_text()
    if MUTATIONS.is_dir():
        mutant_text = MUTANT.read_text()
    else:
        mutant_text = None
        print('mutant not shipped, check skipped')
    fails = check(src_text, copy_text, mutant_text)
    for f in fails:
        print(f)
    i = copy_text.find('pragma')
    controls = [
        ('a byte changed elsewhere in the copy', (src_text, copy_text[:i] + 'P' + copy_text[i + 1:], mutant_text)),
        ('a line changed in the source', (src_text.replace('library ExitMath', 'library ExitMathX', 1),
                                          copy_text, mutant_text)),
        ('the visibility edit missing', (src_text, src_text, mutant_text)),
    ]
    if mutant_text is not None:
        controls.append(('a second changed line in the mutant', (src_text, copy_text,
                                                                 mutant_text.replace('library ExitMath',
                                                                                     'library ExitMathX', 1))))
    for name, args in controls:
        if check(*args, pin=False):
            print('control %-36s FAILS AS IT MUST' % name)
        else:
            fails.append('FAIL control %s passed' % name)
            print('FAIL control %s passed' % name)
    print('RESULT OK' if not fails else 'NOT OK')
    sys.exit(1 if fails else 0)


main()
