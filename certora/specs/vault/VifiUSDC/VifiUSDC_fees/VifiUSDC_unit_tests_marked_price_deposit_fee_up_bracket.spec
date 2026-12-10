// A deposit's mint at the marked book with the entry fee rounded up, mulDiv bracketed. Own file: those brackets.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// NOTE: The rule timed out with the fee as a ceiling division (75 min, peak 96 GB). Here the
// fee and every mulDiv are the same integers stated by products, with no / or %.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// PROVER: the same integer as mulDivRoundingCVL, bracketed by products instead of / and %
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
        "SAFE: the one integer the two products bracket");
    return result;
}

// --- unit_tests ---

// VU-UT-40a: a deposit mints at least the whole share units its net of the fee rounded up buys at its price.
rule utVuADepositMintsAtLeastTheWholeUnitsItsNetAssetsBuyWithTheFeeRoundedUp(env e, uint256 assets,
    address receiver)
{
    setupVifiUSDCValidState(e);

    mathint fee;
    require(fee * BPS_VU_CVL() >= assets * ghostVuEntryFeeBps16
        && (fee - 1) * BPS_VU_CVL() < assets * ghostVuEntryFeeBps16,
        "SAFE: the entry fee rounded up, the one integer the two products bracket");
    mathint netWad = (assets - fee) * USDC_TO_WAD_VU_CVL();

    mathint shares = deposit(e, assets, receiver);

    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    assert((shares + 1) * (navAfter - netWad + USDC_TO_WAD_VU_CVL())
        > netWad * (supplyAfter - shares + 10^DECIMALS_OFFSET_VU_CVL()),
        "one share unit more would pass what the net USDC buys");
}
