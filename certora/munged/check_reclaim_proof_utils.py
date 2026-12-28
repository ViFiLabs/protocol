"""Check that certora/munged/lib/ReclaimProofUtils.sol is the reviewed patch of src/lib/ReclaimProofUtils.sol.

The URL prefix check's scheme lane (oracle/ReclaimProofUtils/properties_scheme.conf) compiles this copy instead of the
source. The copy differs from the source in one changed line and four added lines, each marked // FV:: validUrlPrefix's
scheme test calls a helper, _isHttps, that compares the prefix's first eight bytes as one masked word against the
constant "https://" instead of startsWith's byte loop over an in-memory literal, because the prover reads that
literal's bytes after its first freely and so admits prefixes no execution admits. Lines 1 to 412 keep their text and
their numbers except line 103; the helper sits before the closing brace.

The script reads both files, rebuilds the copy from the source in memory and compares. It writes nothing.
Exit 0: the source is the reviewed one and the copy equals its rebuild.
Exit 1: something moved, each FAIL line naming what (a source line, the source sha256, the copy's sha256). A moved
source means the patch is reviewed again before the copy is rebuilt; nothing is rebuilt here.
Run from anywhere: python3 certora/munged/check_reclaim_proof_utils.py
"""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'src' / 'lib' / 'ReclaimProofUtils.sol'
COPY = Path(__file__).resolve().parent / 'lib' / 'ReclaimProofUtils.sol'  # beside this script, whatever the tree is named

# sha256 of src/lib/ReclaimProofUtils.sol the patch was reviewed against (the client's main, 09b858ed; the patch is
# unchanged from the audit commit's file; the date parser added above and below moved the replaced line from 87 to
# 103 and the helper's anchor from 292 to 412)
SRC_SHA256 = 'beec3e40ed1150645f8d61618874226845fb2673ee3dafb58d68ef54b3fd0c65'
# sha256 of the copy the reviewed patch yields
COPY_SHA256 = '31db0eee5126327bcde9f0d408a8ec72f9b97ed110f4d92d5bf5aaaf1cb96264'

SRC_LINE_COUNT = 413

# (line number, exact text) of the source lines the patch replaces or anchors on
ANCHORS = [
    (101, '    function validUrlPrefix(string memory prefix) internal pure returns (bool) {'),
    (102, '        bytes memory url = bytes(prefix);'),
    (103, '        if (url.length < 10 || !startsWith(prefix, "https://") '
          '|| url[url.length - 1] != "/") return false;'),
    (412, '    }'),
    (413, '}'),
]

NEW_103 = ('        if (url.length < 10 || !_isHttps(url) || url[url.length - 1] != "/") return false; '
          '// FV: a word compare')
HELPER = [
    ('    // FV: helper added for the specification; '
     'it accepts exactly the prefixes startsWith(prefix, "https://") does'),
    '    function _isHttps(bytes memory url) internal pure returns (bool) { // FV: the scheme is "https://"',
    ('        return (bytes32(url) & bytes32(~(type(uint256).max >> 64))) == bytes32("https://"); '
     '// FV: one masked word'),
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
        print('FAIL cannot read src/lib/ReclaimProofUtils.sol: %s' % e)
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
    hits = text.count('startsWith(prefix, "https://")')
    if hits != 1:
        fails.append('startsWith(prefix, "https://") occurs %d times in the source, once reviewed' % hits)
    if '_isHttps' in text:
        fails.append('the source already names _isHttps')
    src_sha = hashlib.sha256(raw).hexdigest()
    if src_sha != SRC_SHA256:
        fails.append('the source sha256 is %s, reviewed %s' % (src_sha, SRC_SHA256))

    rebuilt = ('\n'.join(lines[:102] + [NEW_103] + lines[103:412] + HELPER + lines[412:]) + '\n').encode('utf-8')
    rebuilt_sha = hashlib.sha256(rebuilt).hexdigest()
    if not fails and rebuilt_sha != COPY_SHA256:
        fails.append('the rebuild of the reviewed source has sha256 %s, reviewed %s' % (rebuilt_sha, COPY_SHA256))
    try:
        copy = COPY.read_bytes()
    except OSError as e:
        fails.append('cannot read certora/munged/lib/ReclaimProofUtils.sol: %s' % e)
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
    print('OK certora/munged/lib/ReclaimProofUtils.sol sha256 %s is the reviewed patch of '
          'src/lib/ReclaimProofUtils.sol sha256 %s' % (COPY_SHA256, SRC_SHA256))
    return 0


if __name__ == '__main__':
    sys.exit(main())
