// The share price after a close that follows an epoch's pricing. Own file: the example's second half, expected to fail.

import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_seed_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_steps_cuts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_point_stand_ins.spec";

// PROVER: both rules make the close alone, so the pricing leaves the scene with the calls the shared file cuts
methods {
    function VifiUSDCHarness.fulfillEpoch() external => NONDET DELETE;
    function _MetaVifi.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
}

// The PoolManager model's removal tie is off, as in the runs from the same start.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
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

// --- high_level ---

// UM-HL-19c: after an epoch is priced, a close never leaves the share price below it.
// UNSAFE: one currency just after its registration, two equal shareholders, no venue; we lose other starts
rule hlUmACloseAfterThePricedEpochKeepsTheSharePrice(env eCosign, env eClose, bytes32 id) {
    setupCloseAfterThePricedEpochFromTheSeed(eCosign, eClose, id);
    umPinTheWholeRealStart();

    _MetaVifi.cosignTermination(eCosign, id);
    _MetaVifi.declareTermination(eClose, id);

    assert(to_mathint(_VifiUSDC.sharePrice(eClose)) >= UM_PRICE_STRUCK_AT_GENESIS(),
        "those who stay hold shares worth at least what the leaver was priced at");
}

// --- reachability ---

// UM-RC-24: after an epoch is priced, a close can leave a share at 0.998837 USDC.
rule rcUmTheCurrencyClosesAfterThePricedEpoch(env eCosign, env eClose, bytes32 id) {
    setupCloseAfterThePricedEpochFromTheSeed(eCosign, eClose, id);
    umPinTheWholeRealStart();

    _MetaVifi.cosignTermination(eCosign, id);
    _MetaVifi.declareTermination(eClose, id);

    satisfy(ghostMvOneCurrencyTerminated
        && to_mathint(_VifiUSDC.sharePrice(eClose)) == UM_PRICE_AFTER_GENESIS_CLOSE(),
        "both calls return, with the share price the code computes");
}
