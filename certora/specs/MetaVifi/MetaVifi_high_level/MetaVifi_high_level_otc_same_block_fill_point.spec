// The desk's fill after a sale in the same block, from one real start. Own file: its first rule is expected to fail.

import "../setup/otc/MetaVifi_fresh_desk_definitions.spec";
import "../setup/otc/MetaVifi_same_block_desk_fill_cuts.spec";

// PROVER: only a purchase the desk leaves unfilled mints and swaps, and both rules here count whole fills only
methods {
    function MintLib.mintLegs(DataTypes.Currency storage, bytes32, uint256) internal returns (uint256, uint256)
        => NONDET;
    function VARQLib.swapRForF(address, DataTypes.Currency storage, uint256) external returns (uint256) => NONDET;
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

// MV-HL-56c: after a sale in its block, a desk fill gives no fewer tokens than minting.
// UNSAFE: one currency after one sale in the same block, and one purchase of 100 USDC the desk fills whole.
// UNSAFE: a purchase the desk fills in part or not at all is dropped; we lose such purchases
rule hlMvADeskFillAfterASaleInItsBlockGivesNoFewerTokensThanMinting(env e, bytes32 id, bytes data) {
    setupMvSameBlockPurchase(e, id, MV_SAME_BLOCK_DESK_PRICE(), data);
    mvDeskNeverFilled(e, id);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, -100000000, e.msg.sender, data);
    require(ghostMvOneCurrencyHU256 == MV_SAME_BLOCK_HUB_AFTER_FILL(),
        "UNSAFE: drops a purchase the desk fills in part or not at all; the start leaves none");

    assert(to_mathint(ftOut) >= MV_SAME_BLOCK_FIAT_WITHOUT_DESK(),
        "a purchase gives at least the fiat tokens it gives with the desk shut");
}

// --- reachability ---

// MV-RC-56c: after a sale in its block, the desk can fill a whole 100 USDC purchase.
// UNSAFE: one currency after one sale in the same block, and one purchase of 100 USDC; we lose other starts
rule rcMvTheDeskCanFillAWholePurchaseAfterASaleInItsBlock(env e, bytes32 id, bytes data) {
    setupMvSameBlockPurchase(e, id, MV_SAME_BLOCK_DESK_PRICE(), data);
    mvDeskNeverFilled(e, id);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, -100000000, e.msg.sender, data);

    satisfy(to_mathint(usdcIn) == MV_SAME_BLOCK_USDC_IN() && to_mathint(ftOut) == MV_SAME_BLOCK_FIAT_FROM_DESK()
        && ghostMvOneCurrencyHU256 == MV_SAME_BLOCK_HUB_AFTER_FILL()
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 - MV_SAME_BLOCK_FIAT_FROM_DESK(),
        "the desk sells 139,135.50 parked fiat tokens for the whole 100 USDC");
}
