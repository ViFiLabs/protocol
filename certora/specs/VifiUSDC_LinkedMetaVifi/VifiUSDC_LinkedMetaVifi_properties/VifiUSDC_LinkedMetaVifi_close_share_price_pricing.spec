// What pricing an epoch leaves in the vault and the core. Own file: the first half of the share price example.

import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_steps_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_steps_cuts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_point_stand_ins.spec";

// PROVER: both rules price the epoch alone, so the close leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifi.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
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

// UM-HL-19b: at genesis books, pricing an epoch leaves exactly the computed debt, fee and reserve.
// UNSAFE: one currency just after its registration, two equal shareholders, no venue; we lose other starts
rule hlUmPricingAnEpochAtGenesisLeavesExactlyTheComputedBooks(env ePrice, env eCosign, env eClose, bytes32 id) {
    setupCloseAfterPricing(ePrice, eCosign, eClose, id);

    _VifiUSDC.fulfillEpoch(ePrice);

    assert(umEpochsAfterThePricing(), "the first epoch holds the computed price and claim, the second is open");
    assert(umVaultAfterThePricing(), "the vault owes the claim and the fee, and the leaver's shares are gone");
    assert(umCoreAfterThePricing(), "the core reserves its whole float for the leaver and changes nothing else");
}

// --- reachability ---

// UM-RC-23: at genesis books, an epoch can be priced at 1.001163 USDC a share.
rule rcUmAnEpochIsPricedAtTheGenesisBooks(env ePrice, env eCosign, env eClose, bytes32 id) {
    setupCloseAfterPricing(ePrice, eCosign, eClose, id);
    uint64 epoch = 1;

    _VifiUSDC.fulfillEpoch(ePrice);

    satisfy(ghostVuEpochFulfilled[epoch] && ghostVuEpochPE256[epoch] == UM_PRICE_STRUCK_AT_GENESIS(),
        "the pricing returns, with the figure the code computes");
}
