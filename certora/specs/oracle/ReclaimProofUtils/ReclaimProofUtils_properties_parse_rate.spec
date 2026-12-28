// The rate parser returns rates above zero within uint128, reads up to three digits exactly, refuses stray bytes. Own file: by topic only.

import "setup/ReclaimProofUtils_properties_parse_rate_definitions.spec";

// Every rule takes its text as a request's string field, a shape the Prover reads exactly; the field carries a rate
// text here, not a URL.

// --- high_level ---

// RP-HL-15: an accepted rate text reads as a nonzero rate within the uint128 maximum.
rule hlRpParseRateReturnsANonzeroRateWithinUint128(DataTypes.RateProofRequestParams request) {
    uint256 rate; uint256 textLen; uint8 c0; uint8 c1; uint8 c2;
    rate, textLen, c0, c1, c2 = parseRateHead(request.trustedUrlPrefix);

    assert(rate > 0 && to_mathint(rate) <= max_uint128, "an accepted rate is nonzero and fits 128 bits");
}

// RP-HL-16: an accepted rate text of one to three digits reads as its value times 10^18.
rule hlRpParseRateReadsDigitsAsTheirWholeWad(DataTypes.RateProofRequestParams request) {
    uint256 rate; uint256 textLen; uint8 c0; uint8 c1; uint8 c2;
    rate, textLen, c0, c1, c2 = parseRateHead(request.trustedUrlPrefix);

    bool digitsOnly = textLen >= 1 && textLen <= 3 && IS_DIGIT_RP(c0) && (textLen < 2 || IS_DIGIT_RP(c1))
        && (textLen < 3 || IS_DIGIT_RP(c2));
    mathint whole = textLen == 1 ? c0 - 48
        : (textLen == 2 ? 10 * (c0 - 48) + (c1 - 48) : 100 * (c0 - 48) + 10 * (c1 - 48) + (c2 - 48));

    assert(digitsOnly => to_mathint(rate) == whole * 10^18, "a text of digits reads as its whole value in WAD");
}

// --- reverts ---

// RP-RV-01: the rate parser refuses any byte but a digit, a comma or a dot.
rule rvRpParseRateRefusesAByteThatIsNoDigitCommaOrDot(DataTypes.RateProofRequestParams request, uint256 j) {
    uint256 textLen; uint8 textAtJ;
    textLen, textAtJ = byteAt(request.trustedUrlPrefix, j);
    bool stray = j < textLen && !IS_DIGIT_RP(textAtJ) && textAtJ != 44 && textAtJ != 46;

    uint256 rate; uint256 len; uint8 c0; uint8 c1; uint8 c2;
    rate, len, c0, c1, c2 = parseRateHead@withrevert(request.trustedUrlPrefix);
    bool reverted = lastReverted;

    assert(stray => reverted, "a byte that is no digit, comma or dot refuses the text");
}

// --- reachability ---

// RP-RC-03: the rate parser returns a rate for some text.
rule rcRpParseRateCanReturnARate(DataTypes.RateProofRequestParams request) {
    uint256 rate; uint256 textLen; uint8 c0; uint8 c1; uint8 c2;
    rate, textLen, c0, c1, c2 = parseRateHead(request.trustedUrlPrefix);

    satisfy(rate > 0, "some text parses to a rate above zero");
}
