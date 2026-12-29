"""Check that certora/munged/lib/OtcLib.sol is the reviewed patch of src/lib/OtcLib.sol.

Every scene on the fixed code that builds OtcLib compiles this copy instead of the source (certora/confs/
_base.conf remaps src/lib/OtcLib.sol to it). The copy differs from the source in lines 96 and 97 alone, each marked
// FV:: OTC_STORAGE_LOCATION, the client's ERC-7201 expression keccak256(abi.encode(uint256(keccak256(
"vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff)), is written as its value, because the prover's storage
analysis cannot place a slot the code computes at run time and then refuses every hooked rule that reaches the
observer word. The struct at that slot also holds the desk's per-currency totals, which every fill reads and writes.
Every other line keeps its text and its number.

The script reads both files, rebuilds the copy from the source in memory and compares. The literal is recomputed here
from the namespace in the source's own expression, by a Keccak-256 written in this file, whose control is the known
hash of the empty string. Four altered pairs must fail the same check: a byte changed elsewhere in the copy, a line
changed in the source, the literal off by one, the namespace changed. It writes nothing.
Exit 0: the source is the reviewed one, the copy equals its rebuild, and the four controls fail.
Exit 1: something moved, each FAIL line naming what. A moved source means the patch is reviewed again before the copy
is rebuilt; nothing is rebuilt here.
Run from anywhere: python3 certora/munged/check_otc_lib.py
"""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'src' / 'lib' / 'OtcLib.sol'
COPY = Path(__file__).resolve().parent / 'lib' / 'OtcLib.sol'  # beside this script, whatever the tree is named

# sha256 of src/lib/OtcLib.sol the patch was reviewed against (the client's main 09b858ed; the patch is unchanged
# from the c79c3891 file, its two lines moved from 84-85 to 96-97; the client's own re-pointed copy at 09b858ed,
# certora/munged/lib/OtcLib.sol, is this copy byte for byte)
SRC_SHA256 = 'b9450df6dc6744920c888ca0718fa977c530bee715559bc94f66538625e6d3f8'
# sha256 of the copy the reviewed patch yields
COPY_SHA256 = '304d31983dd6b6a665cf7440ec51b4b08b2b0eb29b5d5905f0991c0e892ae196'

SRC_LINE_COUNT = 929
NAMESPACE = 'vifi.storage.OtcLib'
HEAD = 96   # the constant's first line; the expression is on the next

# (line number, exact text) of the source lines the patch replaces or anchors on
ANCHORS = [
    (90, '    /// @custom:storage-location erc7201:vifi.storage.OtcLib'),
    (HEAD, '    bytes32 internal constant OTC_STORAGE_LOCATION ='),
    (HEAD + 1,
     '        keccak256(abi.encode(uint256(keccak256("vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff));'),
    (543, '        bytes32 location = OTC_STORAGE_LOCATION;'),
]
NEW_80 = ('    bytes32 internal constant OTC_STORAGE_LOCATION = '
          '// FV: the client\'s ERC-7201 expression written as its value')
NEW_81 = '        0x%064x; // FV: erc7201("vifi.storage.OtcLib")'
EMPTY = 'c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470'

RC = [0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000, 0x000000000000808B,
      0x0000000080000001, 0x8000000080008081, 0x8000000000008009, 0x000000000000008A, 0x0000000000000088,
      0x0000000080008009, 0x000000008000000A, 0x000000008000808B, 0x800000000000008B, 0x8000000000008089,
      0x8000000000008003, 0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
      0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008]
ROT = [[0, 36, 3, 41, 18], [1, 44, 10, 45, 2], [62, 6, 43, 15, 61], [28, 55, 25, 21, 56], [27, 20, 39, 8, 14]]
MASK = (1 << 64) - 1


def rol(v, n):
    return ((v << n) | (v >> (64 - n))) & MASK if n else v


def keccak_f(a):
    for rc in RC:
        c = [a[x][0] ^ a[x][1] ^ a[x][2] ^ a[x][3] ^ a[x][4] for x in range(5)]
        d = [c[(x - 1) % 5] ^ rol(c[(x + 1) % 5], 1) for x in range(5)]
        a = [[a[x][y] ^ d[x] for y in range(5)] for x in range(5)]
        b = [[0] * 5 for _ in range(5)]
        for x in range(5):
            for y in range(5):
                b[y][(2 * x + 3 * y) % 5] = rol(a[x][y], ROT[x][y])
        a = [[b[x][y] ^ ((~b[(x + 1) % 5][y]) & b[(x + 2) % 5][y]) for y in range(5)] for x in range(5)]
        a[0][0] ^= rc
    return a


def keccak256(data):
    rate = 136
    msg = bytearray(data) + b'\x01'
    while len(msg) % rate:
        msg += b'\x00'
    msg[-1] |= 0x80
    a = [[0] * 5 for _ in range(5)]
    for off in range(0, len(msg), rate):
        block = msg[off:off + rate]
        for i in range(rate // 8):
            a[i % 5][i // 5] ^= int.from_bytes(block[8 * i:8 * i + 8], 'little')
        a = keccak_f(a)
    return b''.join(a[i % 5][i // 5].to_bytes(8, 'little') for i in range(4))


def erc7201(namespace):
    inner = int.from_bytes(keccak256(namespace.encode()), 'big')
    outer = int.from_bytes(keccak256((inner - 1).to_bytes(32, 'big')), 'big')
    return outer & ~0xff


def lines_of(text):
    lines = text.split('\n')
    if lines and lines[-1] == '':
        lines = lines[:-1]
    return lines


def check(raw, copy):
    """The FAIL lines for one (source bytes, copy bytes) pair; empty when the copy is the reviewed patch."""
    fails = []
    text = raw.decode('utf-8', 'replace')
    if not text.endswith('\n') or '\r' in text:
        fails.append('the source line endings moved (LF only and a final newline expected)')
    lines = lines_of(text)
    if len(lines) != SRC_LINE_COUNT:
        fails.append('the source has %d lines, %d reviewed' % (len(lines), SRC_LINE_COUNT))
    for number, want in ANCHORS:
        got = lines[number - 1] if number <= len(lines) else '<missing>'
        if got != want:
            fails.append('source line %d moved: reviewed %r, found %r' % (number, want, got))
    src_sha = hashlib.sha256(raw).hexdigest()
    if src_sha != SRC_SHA256:
        fails.append('the source sha256 is %s, reviewed %s' % (src_sha, SRC_SHA256))
    marker = 'keccak256("' + NAMESPACE + '")'
    at = lines[HEAD].find(marker) if len(lines) > HEAD else -1
    namespace = NAMESPACE if at != -1 else None
    if namespace is None:
        fails.append('the source\'s expression no longer hashes %r' % NAMESPACE)
        slot = 0
    else:
        slot = erc7201(namespace)
    rebuilt = ('\n'.join(lines[:HEAD - 1] + [NEW_80, NEW_81 % slot] + lines[HEAD + 1:]) + '\n').encode('utf-8')
    rebuilt_sha = hashlib.sha256(rebuilt).hexdigest()
    if not fails and rebuilt_sha != COPY_SHA256:
        fails.append('the rebuild of the reviewed source has sha256 %s, reviewed %s' % (rebuilt_sha, COPY_SHA256))
    copy_sha = hashlib.sha256(copy).hexdigest()
    if copy_sha != COPY_SHA256:
        fails.append('the copy sha256 is %s, reviewed %s' % (copy_sha, COPY_SHA256))
    if copy != rebuilt:
        have = lines_of(copy.decode('utf-8', 'replace'))
        want = lines_of(rebuilt.decode('utf-8'))
        first = next((i for i in range(max(len(have), len(want)))
                      if i >= len(have) or i >= len(want) or have[i] != want[i]), None)
        fails.append('the copy differs from the rebuild of the source, first at copy line %s'
                     % ('?' if first is None else first + 1))
    return fails, slot


def main():
    try:
        raw, copy = SRC.read_bytes(), COPY.read_bytes()
    except OSError as e:
        print('FAIL cannot read the source or the copy: %s' % e)
        return 1
    fails = []
    if keccak256(b'').hex() != EMPTY:
        fails.append('this file\'s Keccak-256 does not give the known hash of the empty string')
    real, slot = check(raw, copy)
    fails += real
    text = copy.decode('utf-8', 'replace')
    mid = raw.index(b'\n', len(raw) // 2) + 1
    controls = [
        ('a byte changed elsewhere in the copy', raw, text.replace('function _store()', 'function _stoRe()', 1)),
        ('a line changed in the source', raw[:mid] + b'// moved\n' + raw[mid:], text),
        ('the literal off by one', raw, text.replace('0x%064x' % slot, '0x%064x' % (slot + 1), 1)),
        ('the namespace changed', raw.replace(b'"vifi.storage.OtcLib"', b'"vifi.storage.OtcLiB"'), text),
    ]
    for name, c_raw, c_text in controls:
        bad, _ = check(c_raw, c_text.encode('utf-8'))
        print('control %-40s %s' % (name, 'CAUGHT' if bad else 'MISSED'))
        if not bad:
            fails.append('the control «%s» passed the check' % name)
    if fails:
        for f in fails:
            print('FAIL ' + f)
        print('FAIL the copy is not the reviewed patch of today\'s source: review the patch again before any rebuild')
        return 1
    print('OK certora/munged/lib/OtcLib.sol sha256 %s is the reviewed patch of src/lib/OtcLib.sol sha256 %s, '
          'its slot 0x%064x' % (COPY_SHA256, SRC_SHA256, slot))
    return 0


if __name__ == '__main__':
    sys.exit(main())
