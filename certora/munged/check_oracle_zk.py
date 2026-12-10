"""Check that certora/munged/oracle/OracleZk.sol is the reviewed patch of src/oracle/OracleZk.sol.

The OracleZk and OracleGate_LinkedOracleZk scenes compile this copy instead of the source. The copy differs from the
source in one changed line and five added lines, each marked // FV:: the provider check of publishRate calls a
helper, _isHttp, that compares the provider's bytes with "http" instead of comparing keccak256 hashes, because the
prover's hash of the provider bytes never equals the constant the compiler folds for keccak256("http"). Lines 1 to
140 keep their text and their numbers except line 63; the helper sits before the closing brace.

The script reads both files, rebuilds the copy from the source in memory and compares. It writes nothing.
Exit 0: the source is the reviewed one and the copy equals its rebuild.
Exit 1: something moved, each FAIL line naming what (a source line, the source sha256, the copy's sha256). A moved
source means the patch is reviewed again before the copy is rebuilt; nothing is rebuilt here.
Run from anywhere: python3 certora/munged/check_oracle_zk.py
"""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'src' / 'oracle' / 'OracleZk.sol'
COPY = Path(__file__).resolve().parent / 'oracle' / 'OracleZk.sol'  # beside this script, whatever the tree is named

# sha256 of src/oracle/OracleZk.sol the patch was reviewed against (the client's final file, audit-fixes c79c3891;
# the patch is unchanged from the earlier file; the helper's anchor moved from line 136 to 140 under latestPrint's
# epoch read)
SRC_SHA256 = 'ce4593cac2007617b2add63e9be6742c0a280bf99cc52300aad221991f813267'
# sha256 of the copy the reviewed patch yields
COPY_SHA256 = '71a07ada678e38fa486f197d4963df40491c83090ff829467d78f916d1d1de98'

SRC_LINE_COUNT = 141
LAST = SRC_LINE_COUNT - 1   # the last function's closing brace; the helper goes after it

# (line number, exact text) of the source lines the patch replaces or anchors on
ANCHORS = [
    (62, '        require('),
    (63, '            keccak256(bytes(proof.claimInfo.provider)) == keccak256("http")'),
    (64, '                && keccak256(bytes(proof.claimInfo.parameters)) == request.parametersHash,'),
    (LAST, '    }'),
    (SRC_LINE_COUNT, '}'),
]

NEW_63 = ('            _isHttp(proof.claimInfo.provider) '
          '// FV: the provider check calls a helper that compares bytes, not hashes')
HELPER = [
    ('    // FV: helper added for the specification; '
     'it accepts exactly the providers the hash compare of publishRate does'),
    '    function _isHttp(string memory p) internal pure returns (bool) { // FV: the provider is "http"',
    '        bytes memory b = bytes(p); // FV: the provider\'s bytes',
    '        return b.length == 4 && b[0] == "h" && b[1] == "t" && b[2] == "t" && b[3] == "p"; // FV: byte compare',
    '    } // FV: end of the helper',
]


def lines_of(text):
    lines = text.split('\n')
    if lines and lines[-1] == '':
        lines = lines[:-1]
    return lines


def main():
    fails = []
    try:
        raw = SRC.read_bytes()
    except OSError as e:
        print('FAIL cannot read src/oracle/OracleZk.sol: %s' % e)
        return 1
    text = raw.decode('utf-8')
    if not text.endswith('\n') or '\r' in text:
        fails.append('the source line endings moved (LF only and a final newline expected)')
    lines = lines_of(text)
    if len(lines) != SRC_LINE_COUNT:
        fails.append('the source has %d lines, %d reviewed' % (len(lines), SRC_LINE_COUNT))
    for number, want in ANCHORS:
        got = lines[number - 1] if number <= len(lines) else '<missing>'
        if got != want:
            fails.append('source line %d moved: reviewed %r, found %r' % (number, want, got))
    hits = text.count('keccak256("http")')
    if hits != 1:
        fails.append('keccak256("http") occurs %d times in the source, once reviewed' % hits)
    if '_isHttp' in text:
        fails.append('the source already names _isHttp')
    src_sha = hashlib.sha256(raw).hexdigest()
    if src_sha != SRC_SHA256:
        fails.append('the source sha256 is %s, reviewed %s' % (src_sha, SRC_SHA256))

    rebuilt = ('\n'.join(lines[:62] + [NEW_63] + lines[63:LAST] + HELPER + lines[LAST:]) + '\n').encode('utf-8')
    rebuilt_sha = hashlib.sha256(rebuilt).hexdigest()
    if not fails and rebuilt_sha != COPY_SHA256:
        fails.append('the rebuild of the reviewed source has sha256 %s, reviewed %s' % (rebuilt_sha, COPY_SHA256))
    try:
        copy = COPY.read_bytes()
    except OSError as e:
        fails.append('cannot read certora/munged/oracle/OracleZk.sol: %s' % e)
        copy = None
    if copy is not None:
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

    if fails:
        for f in fails:
            print('FAIL ' + f)
        print('FAIL the copy is not the reviewed patch of today\'s source: review the patch again before any rebuild')
        return 1
    print('OK certora/munged/oracle/OracleZk.sol sha256 %s is the reviewed patch of src/oracle/OracleZk.sol '
          'sha256 %s' % (COPY_SHA256, SRC_SHA256))
    return 0


if __name__ == '__main__':
    sys.exit(main())
