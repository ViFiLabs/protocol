// The rate parser's grammar: tenths after a dot, and the dots and comma groups it refuses. Own file: by topic only.

import "ReclaimProofUtils_properties_parse_rate.spec";

// The rest of parseRate's grammar on the same harness entries: a fraction's exact value, the dot and the comma groups.

// --- high_level ---

// RP-HL-17: the rate parser accepts a nonzero digit-dot-digit text and reads it as tenths.
rule hlRpParseRateReadsADigitDotDigitAsItsTenths(DataTypes.RateProofRequestParams request) {
    uint256 len0; uint8 b0; len0, b0 = byteAt(request.trustedUrlPrefix, 0);
    uint256 len1; uint8 b1; len1, b1 = byteAt(request.trustedUrlPrefix, 1);
    uint256 len2; uint8 b2; len2, b2 = byteAt(request.trustedUrlPrefix, 2);
    bool digitDotDigit = len0 == 3 && IS_DIGIT_RP(b0) && b1 == 46 && IS_DIGIT_RP(b2);
    bool notTheZeroRate = b0 != 48 || b2 != 48;

    uint256 rate; uint256 textLen; uint8 c0; uint8 c1; uint8 c2;
    rate, textLen, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(digitDotDigit && notTheZeroRate => !reverted && to_mathint(rate) == (10 * (b0 - 48) + (b2 - 48)) * 10^17,
        "a digit, a dot and a digit that are not both zero parse to their tenths in WAD");
}

// --- reverts ---

// RP-RV-02: the rate parser refuses a text holding a second dot.
rule rvRpParseRateRefusesASecondDot(DataTypes.RateProofRequestParams request, uint256 j1, uint256 j2) {
    uint256 len1; uint8 b1; len1, b1 = byteAt(request.trustedUrlPrefix, j1);
    uint256 len2; uint8 b2; len2, b2 = byteAt(request.trustedUrlPrefix, j2);
    bool twoDots = j1 < j2 && j2 < len2 && b1 == 46 && b2 == 46;

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(twoDots => reverted, "a second dot refuses the text");
}

// RP-RV-03: the rate parser refuses a text whose last byte is a dot.
rule rvRpParseRateRefusesATrailingDot(DataTypes.RateProofRequestParams request, uint256 j) {
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, j);
    bool trailingDot = to_mathint(j) + 1 == to_mathint(textLen) && b == 46;

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(trailingDot => reverted, "a text that ends in a dot is refused");
}

// RP-RV-04: the rate parser refuses a leading comma and a comma right after another.
rule rvRpParseRateRefusesACommaWithNoDigitBeforeIt(DataTypes.RateProofRequestParams request, uint256 j) {
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, j);
    mathint prevIndex = j == 0 ? 0 : j - 1;
    uint256 prevLen; uint8 prev; prevLen, prev = byteAt(request.trustedUrlPrefix, require_uint256(prevIndex));
    bool loneComma = j < textLen && b == 44 && (j == 0 || prev == 44);

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(loneComma => reverted, "a comma with no digit before it refuses the text");
}

// RP-RV-05: the rate parser refuses four digits right before a comma.
rule rvRpParseRateRefusesFourDigitsBeforeAComma(DataTypes.RateProofRequestParams request, uint256 j) {
    mathint k = j >= 4 ? j - 4 : 0;
    uint256 l0; uint8 d0; l0, d0 = byteAt(request.trustedUrlPrefix, require_uint256(k));
    uint256 l1; uint8 d1; l1, d1 = byteAt(request.trustedUrlPrefix, require_uint256(k + 1));
    uint256 l2; uint8 d2; l2, d2 = byteAt(request.trustedUrlPrefix, require_uint256(k + 2));
    uint256 l3; uint8 d3; l3, d3 = byteAt(request.trustedUrlPrefix, require_uint256(k + 3));
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, j);
    bool fourThenComma = j >= 4 && j < textLen && b == 44 && IS_DIGIT_RP(d0) && IS_DIGIT_RP(d1) && IS_DIGIT_RP(d2)
        && IS_DIGIT_RP(d3);

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(fourThenComma => reverted, "four digits right before a comma refuse the text");
}

// RP-RV-06: the rate parser refuses a text that ends in a comma and two digits.
rule rvRpParseRateRefusesACommaFollowedByTwoDigitsAtTheEnd(DataTypes.RateProofRequestParams request, uint256 j) {
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, j);
    uint256 la; uint8 da; la, da = byteAt(request.trustedUrlPrefix, require_uint256(j + 1));
    uint256 lb; uint8 db; lb, db = byteAt(request.trustedUrlPrefix, require_uint256(j + 2));
    bool commaTwoDigitsEnd = to_mathint(j) + 3 == to_mathint(textLen) && b == 44 && IS_DIGIT_RP(da)
        && IS_DIGIT_RP(db);

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(commaTwoDigitsEnd => reverted, "a last group of two digits after a comma refuses the text");
}

// RP-RV-07: the rate parser refuses a text with nineteen or more bytes after a dot.
rule rvRpParseRateRefusesMoreThanEighteenDecimals(DataTypes.RateProofRequestParams request, uint256 p) {
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, p);
    bool longFraction = b == 46 && to_mathint(p) + 20 <= to_mathint(textLen);

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(longFraction => reverted, "more than eighteen places after the dot refuse the text");
}

// RP-RV-08: the rate parser refuses a text that opens with a dot.
rule rvRpParseRateRefusesALeadingDot(DataTypes.RateProofRequestParams request) {
    uint256 textLen; uint8 b; textLen, b = byteAt(request.trustedUrlPrefix, 0);
    bool leadingDot = textLen > 0 && b == 46;

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(leadingDot => reverted, "a text with no digit before its dot is refused");
}

// RP-RV-09: parseRate refuses a text with a comma after its dot.
rule rvRpParseRateRefusesACommaAfterTheDot(DataTypes.RateProofRequestParams request, uint256 j1, uint256 j2) {
    uint256 len1; uint8 b1; len1, b1 = byteAt(request.trustedUrlPrefix, j1);
    uint256 len2; uint8 b2; len2, b2 = byteAt(request.trustedUrlPrefix, j2);
    bool commaAfterDot = j1 < j2 && j2 < len2 && b1 == 46 && b2 == 44;

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(commaAfterDot => reverted, "a comma after the dot refuses the text");
}

// --- reachability ---

// The parse spec's reach, used here so this conf reads the grammar's rules beside a parse that returns.
use rule rcRpParseRateCanReturnARate;
