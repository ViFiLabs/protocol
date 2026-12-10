// A fulfilment keeps the share price at its strike, up only by rounding. Own file: a light probe.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The fulfilment door on the fixed code: the price the burn leaves against the strike the call stores, in the
// products of the price lemma; queuing the exit fee and funding the epoch move no holders' book.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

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

// --- unit_tests ---

// VU-UT-26b: a fulfilment leaves the share price at or above its strike, raised only by rounding.
// NOTE: The strike is the price after the call's own mark and time fees; the rise is under one wei plus the batch
// and two raw USDC units in wei spread over the supply after, as the lemma states.
rule utVuAFulfilmentKeepsThePriceAtItsStrikeUpOnlyByRounding(env e) {
    setupVifiUSDCValidState(e);
    mathint ep = ghostVuSettlementEpoch64;

    fulfillEpoch(e);

    uint64 priced = assert_uint64(ep);
    mathint strike = ghostVuEpochPE256[priced];
    mathint batch = ghostVuEpochSharesRequested256[priced];

    mathint w = USDC_TO_WAD_VU_CVL();
    mathint wad = WAD_VU_CVL();
    mathint s1 = ghostERC20TotalSupply256[_VifiUSDC] + 10^DECIMALS_OFFSET_VU_CVL();
    mathint navSide = (liveNav(e) + w) * wad;
    assert(navSide >= strike * s1 && navSide < (strike + 1) * s1 + batch + 2 * w * wad,
        "the fulfilment keeps its strike, up only by rounding");
}
