// Whether the exit root is computed for real amounts at any rate, its shift fact proved apart. Own file: free answers.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_root_width_definitions.spec";
import "../setup/math/MetaVifi_math_slice_root_shift_fact_definitions.spec";

methods {
    // SAFE: any root up to 2^128, as every floor or rounded-up root of a 256-bit number is; the library never reverts
    function Math.sqrt(uint256 a, Math.Rounding rounding) internal returns (uint256) => sqrtUpToWidthCVL(a, rounding);

    // SAFE: the floor of the base-2 log, zero for zero, exactly; the library never reverts
    function Math.log2(uint256 x) internal returns (uint256) => log2RecordedCVL(x);

    // SAFE: value over 2^shift rounded up, as MV-HL-314 proves the code's own function
    function ExitMath._shiftUp(uint256 value, uint256 shift) internal returns (uint256)
        => shiftUpByRecordedPowerCVL(value, shift);
}

// The last log's argument, and the greatest power of two not above it.
ghost mathint ghostMvShiftTop;
ghost mathint ghostMvShiftHalf;

// Math.log2(x): zero for zero, else the one exponent r with 2^r <= x < 2^(r + 1).
function log2RecordedCVL(uint256 x) returns uint256 {
    if (x == 0) {
        return 0;
    }
    uint256 r;
    require(r < 255, "SAFE: the code asks for the log of a number below 2^136 only (largest >> 120)");
    mathint half = 2^r;
    require(half <= to_mathint(x) && to_mathint(x) < 2 * half, "SAFE: the one integer the two powers bracket");
    require(2^(r + 1) == 2 * half, "SAFE: the next power of two is twice this one");
    ghostMvShiftTop = x;
    ghostMvShiftHalf = half;
    return r;
}

// ExitMath._shiftUp: the value itself at a shift of zero, else the value over 2^shift, rounded up. The fact speaks of
// twice the recorded power, which 2^shift is where the shift is the log plus one, as the code has it.
function shiftUpByRecordedPowerCVL(uint256 value, uint256 shift) returns uint256 {
    if (shift == 0) {
        return value;
    }
    // From shift 256 on, 1 << shift is 0 and the checked (1 << shift) - 1 reverts.
    if (shift >= 256) {
        revert("_shiftUp's mask underflows");
    }
    mathint power = 2^shift;
    uint256 up;
    require(up * power >= to_mathint(value) && (up - 1) * power < to_mathint(value),
        "SAFE: the one integer the two products bracket");
    require(MV_SHIFTED_TERM_FITS(value, ghostMvShiftTop, ghostMvShiftHalf, up),
        "PROVED: hlMvAShiftedTermFitsItsWidth");
    return up;
}

// Math.sqrt(a, rounding): any floor root below 2^128, one up on Ceil (1) or Expand (3) or not.
function sqrtUpToWidthCVL(uint256 a, Math.Rounding rounding) returns uint256 {
    uint256 root;
    require(root <= 2^128, "SAFE: a 256-bit number's root is below 2^128, so at most 2^128 rounded up");
    return root;
}

// PROVER: mulDiv's refusals as the library has them, a zero denominator and a quotient past 256 bits, then any quotient
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    return result;
}

// --- high_level ---

// MV-HL-285a: for realistic amounts and a nonzero 128-bit rate, the exit root is computed.
// NOTE: MV-HL-285 without its real-root condition, which this code does not need, so this says more.
rule hlMvTheExitRootSizesEveryExitOfTheAdmittedWidthsByItsShift(env e, uint256 exitF, uint256 xR, uint256 yF,
    uint256 pR)
{
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(exitF <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the exit and the fiat reserve within the fiat width, the redemption-token reserve within the dollar's");
    require(pR != 0 && pR <= MAX_INPUT_MATH_SLICE(), "SCOPE: a nonzero protocol rate within 128 bits");

    _MetaVifiMath.optimalR@withrevert(e, exitF, xR, yF, pR);

    assert(!lastReverted, "the exit is sized");
}
