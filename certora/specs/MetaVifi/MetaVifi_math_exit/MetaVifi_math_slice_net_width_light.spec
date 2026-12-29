// Whether the exact-output net is computed at any admitted rate, its width facts proved apart. Own file: free answers.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_root_width_definitions.spec";
import "../setup/math/MetaVifi_math_slice_net_width_facts_definitions.spec";

// PROVER: mulDiv's refusals as the library has them, then any quotient within the proved widths, so nothing is divided
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    require(MV_NET_PRODUCT_FITS(numerator, multiplier), "PROVED: hlMvANetProductFitsItsWidth");
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(result * denominator < product + denominator, "SAFE: floored or rounded up, under one unit past the exact");
    require(product >= denominator => result >= 1, "SAFE: a product of the divisor or more gives one or more");
    require(MV_NET_QUOTIENT_FITS(numerator, multiplier, denominator, result),
        "PROVED: hlMvANetQuotientIsAtMostItsProductAndFactor");
    require(denominator == 10^18 => MV_NET_WAD_QUOTIENT_FITS(numerator, multiplier, result),
        "PROVED: hlMvANetWadQuotientFitsItsWidth");
    return result;
}

// PROVER: any floor root below 2^128, one or more for a nonzero number, as every 256-bit number's floor root is
override function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    uint256 root;
    require(root < 2^128 && (a >= 1 => root >= 1), "SAFE: a nonzero 256-bit number's floor root is 1 to 2^128 - 1");
    return root;
}

// --- high_level ---

// MV-HL-286a: within real widths, the exact-output net is computed for every target at an admitted rate.
// NOTE: MV-HL-286 as written. The gate admits a rate r only with 1e18 < r < 100000e18 (OracleGate._admitted).
// NOTE: The last two scopes keep the root's divisors above zero, its leading coefficient and the reserve at a crossing.
rule hlMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidthsByItsWidths(env e, uint256 ftOut, uint256 oR,
    uint256 lam, uint256 budget, uint256 sR, uint256 xR, uint256 yF)
{
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(ftOut <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && budget <= MV_ROOT_DOLLAR_WIDTH()
        && sR <= MV_ROOT_DOLLAR_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the target and the fiat reserve within the fiat width, the headroom, supply and reserve the dollar's");
    require(lam <= MV_ROOT_FUNDING_WIDTH(), "SCOPE: the funding rate within its width, about 74 times par");
    require(oR > 10^18 && oR < 100000 * 10^18, "SCOPE: the reference rate in the gate's admitted range");
    require(oR * lam >= 10^18, "SCOPE: the reference and funding rates leave the leading coefficient above zero");
    require(xR > 0, "SCOPE: the vpAMM holds redemption tokens");

    _MetaVifiMath.netForFtOut@withrevert(e, ftOut, oR, lam, budget, sR, xR, yF);

    assert(!lastReverted, "the exact-output net is computed");
}
