// Which URL prefixes the check refuses: short, non-https, unclosed or unsafe; it admits some. Own file: by topic only.

import "setup/ReclaimProofUtils_definitions.spec";
import "setup/ReclaimProofUtils_properties_definitions.spec";

// A rule that reads a prefix's bytes takes it as a request's string field, a shape the Prover reads exactly; a rule
// that reads a length alone takes a plain string.

// --- high_level ---

// RP-HL-01: the check refuses a prefix shorter than ten bytes, without reverting.
rule hlRpValidUrlPrefixRefusesAPrefixShorterThanTenBytes(string prefix) {
    bool admitted = validUrlPrefix@withrevert(prefix);
    bool reverted = lastReverted;

    assert(prefix.length < 10 => (!reverted && !admitted), "a prefix under ten bytes is refused without a revert");
}

// RP-HL-02: the check refuses a prefix that does not start with https://.
// NOTE: Proved on a patched copy whose scheme test reads the prefix's first word, admitting the same prefixes.
rule hlRpValidUrlPrefixRefusesAPrefixNotStartingWithHttps(DataTypes.RateProofRequestParams request) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, 0);

    bool https = head == HTTPS_SCHEME_BYTES_RP_CVL();

    assert(!https => !admitted, "a prefix that does not start with https:// is refused");
}

// RP-HL-03: the check refuses a prefix whose last byte is not a slash.
rule hlRpValidUrlPrefixRefusesAPrefixNotEndingWithASlash(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool lastNotSlash = j + 1 == len && atJ != 0x2f;

    assert(lastNotSlash => !admitted, "a prefix that does not end with a slash is refused");
}

// RP-HL-04: the check refuses a prefix whose host would start with a slash.
rule hlRpValidUrlPrefixRefusesAPrefixWithoutAHost(DataTypes.RateProofRequestParams request) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, 8);

    bool noHost = len >= 9 && atJ == 0x2f;

    assert(noHost => !admitted, "a prefix whose host starts with a slash is refused");
}

// RP-HL-05: the check refuses a prefix with whitespace or a control byte after the scheme.
rule hlRpValidUrlPrefixRefusesAControlByte(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool controlByte = 8 <= j && j < len && atJ <= 0x20;

    assert(controlByte => !admitted, "a prefix with whitespace or a control byte is refused");
}

// RP-HL-06: the check refuses a prefix with a byte at or above 0x7f after the scheme.
rule hlRpValidUrlPrefixRefusesANonAsciiByte(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool highByte = 8 <= j && j < len && atJ >= 0x7f;

    assert(highByte => !admitted, "a prefix with a byte at or above 0x7f is refused");
}

// RP-HL-07: the check refuses a prefix carrying credentials, an at sign after the scheme.
rule hlRpValidUrlPrefixRefusesAnAtSign(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool atSign = 8 <= j && j < len && atJ == 0x40;

    assert(atSign => !admitted, "a prefix with an at sign is refused");
}

// RP-HL-08: the check refuses a prefix with a backslash after the scheme.
rule hlRpValidUrlPrefixRefusesABackslash(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool backslash = 8 <= j && j < len && atJ == 0x5c;

    assert(backslash => !admitted, "a prefix with a backslash is refused");
}

// RP-HL-09: the check refuses a prefix carrying a query, a question mark after the scheme.
rule hlRpValidUrlPrefixRefusesAQuestionMark(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool questionMark = 8 <= j && j < len && atJ == 0x3f;

    assert(questionMark => !admitted, "a prefix with a question mark is refused");
}

// RP-HL-10: the check refuses a prefix carrying a fragment, a hash sign after the scheme.
rule hlRpValidUrlPrefixRefusesAHashSign(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool hashSign = 8 <= j && j < len && atJ == 0x23;

    assert(hashSign => !admitted, "a prefix with a hash sign is refused");
}

// RP-HL-11: the check refuses a prefix carrying an escape, a percent sign after the scheme.
rule hlRpValidUrlPrefixRefusesAPercentSign(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool percentSign = 8 <= j && j < len && atJ == 0x25;

    assert(percentSign => !admitted, "a prefix with a percent sign is refused");
}

// RP-HL-21: the check refuses a prefix with any byte the URL grammar bans past the scheme.
// NOTE: Banned: control bytes and space, 0x7f and up, @, backslash, ?, # and %.
rule hlRpValidUrlPrefixRefusesEveryBannedByte(DataTypes.RateProofRequestParams request, uint256 j) {
    bool admitted; uint256 len; uint64 head; uint8 atJ;
    admitted, len, head, atJ = checkWithBytes(request.trustedUrlPrefix, j);

    bool banned = atJ <= 0x20 || atJ >= 0x7f || atJ == 0x40 || atJ == 0x5c || atJ == 0x3f || atJ == 0x23
        || atJ == 0x25;

    assert(8 <= j && j < len && banned => !admitted, "a prefix with a banned byte past the scheme is refused");
}

// --- reachability ---

// RP-RC-01: the check admits some prefix.
// NOTE: Reach shown under the Prover's precise byte maps, which tie a byte of memory to the word written over it.
rule rcRpValidUrlPrefixAdmitsAPrefix(string prefix) {
    satisfy(validUrlPrefix(prefix), "some URL prefix is admitted");
}

// RP-RC-02: the check refuses some prefix shorter than ten bytes, without reverting.
rule rcRpValidUrlPrefixRefusesAShortPrefixWithoutReverting(string prefix) {
    bool admitted = validUrlPrefix(prefix);

    satisfy(prefix.length < 10 && !admitted, "some prefix under ten bytes is refused without a revert");
}

// RP-RC-04: a prefix under 32 bytes, of a configured length, can pass the URL check.
// NOTE: Reach shown under the Prover's precise byte maps, which tie a byte of memory to the word written over it.
rule rcRpValidUrlPrefixAdmitsAConfiguredPrefixUnderThirtyTwoBytes(DataTypes.RateProofRequestParams request) {
    uint256 n = request.trustedUrlPrefix.length;
    require(n == 23 || n == 24 || n == 25 || n == 26 || n == 30, "SCOPE: a configured length under 32 bytes");

    satisfy(validUrlPrefix(request.trustedUrlPrefix), "a prefix of a configured length under 32 bytes is admitted");
}
