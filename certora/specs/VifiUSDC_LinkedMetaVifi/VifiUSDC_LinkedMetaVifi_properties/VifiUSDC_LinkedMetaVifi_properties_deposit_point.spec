// In one chosen state, a deposit can move the core's cash through the core's own code. Own file: its own point, mulDiv bracketed.

import "VifiUSDC_LinkedMetaVifi_properties_deposit.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_deposit_point_definitions.spec";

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

// --- reachability ---

// UM-RC-05: in one chosen state, a deposit can move protocol cash through the protocol's own code.
// NOTE: Found at loop bound 1, the vault at one dollar a share; the point's books are a model's, not shown reachable.
// NOTE: The example's start is not real: epoch 1 closes at second 65,536 and the last fee stamp is 0. The code
// cannot hold it.
rule rcUmADepositReachesTheCoresFloatAtAPoint(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    address usdc = _VifiUSDC.asset();
    umPinDepositPoint(e, assets, receiver, usdc);
    mathint floatBefore = _MetaVifi.aU(e);

    _VifiUSDC.deposit(e, assets, receiver);

    satisfy(_MetaVifi.aU(e) != floatBefore, "a deposit can change the float the core itself stores");
}
