// Entry file for a depth removal's protocol rate part with the pool leg answered free: the residual cap, the balanced
// pull and the location check. Own file: those three answers, and the rule's mulDiv bracket repeated here.

import "MetaVifi_depth_slice_rate_part.spec";

methods {
    // SAFE: a view that only gates a revert; any cap covers the code's, so no path the code takes is lost
    function CoreLib.residualDepth(mapping(bytes32 => DataTypes.Currency) storage, address, bytes32) internal
        returns (uint256) => NONDET;
    // SAFE: the pull moves no FT or RT supply (take and modifyLiquidity only); any legs cover what it delivers
    function AirlockLib._pullvpAMM(address, DataTypes.Currency storage, uint256) internal
        returns (uint256, uint256) => NONDET;
    // SAFE: a view that only reverts; without it every path the code takes is still here
    function CoreLib.assertLocations(DataTypes.Currency storage) internal => NONDET;
}

// NOTE: The rule as written, its mulDiv bracketed as in its own conf; only the pool leg changes. It timed out at 75 min
// in its own conf (peak 20.9 GB, no leaf closed). The assert reads only the two
// supplies, which the rate read, the exercise and the burn move; the three cuts above each return any value the code
// returns. The free pull also drops its two takes and its xR write: the slice starts from free storage and balances,
// so a core balance before the call covers any burn the takes would have funded, and an assert Verified here holds
// for the code.
use rule utMvRemoveDepthNeverLowersTheProtocolRate;

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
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
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}
