// In one chosen state, open deposit and mint limits take a funded deposit and a mint the minter can pay. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../../vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_ghosts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_deposit_point_definitions.spec";

// The deposit and mint doors at the amounts their own limit views announce, each at the deposit point where their
// reaches were found: the two open-limit rules of the capacity views with that point's pins before the call.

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

// SAFE: the rule and its door read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmCapacityVenueValue128;
}

// SAFE: the rule and its door read each currency's vpAMM position, parked books and exit value in one state
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    if (atExitValue) {
        mathint assets = (ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id])
            * USDC_TO_WAD_MV_CVL();
        return assets > to_mathint(ghostUmCapacityNavExitOwed256[id]) ? assets - ghostUmCapacityNavExitOwed256[id] : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + ghostUmCapacityNavPosition128[id] + ghostUmCapacityNavParked128[id];
}

// --- reverts ---

// UM-RV-06a: in one chosen state, an open deposit limit takes a funded deposit meeting the minimums.
// NOTE: Only in that state, checked at loop bound 1: a dollar deposited, the vault at one dollar a share.
// NOTE: The example's start is not real: epoch 1 closes at second 86,400 and the high-water mark is 0 after a deposit.
// The deposit pays no fee and the epoch is still open, so neither changes it.
rule rvUmAFundedDepositInsideTheOpenLimitGoesThroughAtThePoint(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    address usdc = _VifiUSDC.asset();
    umPinDepositPoint(e, assets, receiver, usdc);
    requireUmKeeperMarkGoesThrough();

    bool limitOpen = umDepositLimitReadsOpen(e, receiver);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool assetsPositive = umDepositAssetsArePositive(assets);
    bool firstDepositMinimum = umDepositMeetsTheFirstDepositMinimum(assets);
    bool buysAShare = umDepositBuysAShare(e, assets);
    bool holds = umCapacityCallerHolds(e, assets);
    bool approved = umCapacityCallerApprovedTheVault(e, assets);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(assets);

    _VifiUSDC.deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && receiverNotZero && assetsPositive && firstDepositMinimum
        && buysAShare && holds && approved && withinUsdcWidth => !reverted,
        "at the point the vault takes the deposit its limit allows");
}

// UM-RV-07a: in one chosen state, an open mint limit takes a mint the minter can afford.
// NOTE: Only in that state, checked at loop bound 1: a minter holding one dollar, the vault at one dollar a share.
rule rvUmAFundedMintInsideTheOpenLimitGoesThroughAtThePoint(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    address usdc = _VifiUSDC.asset();
    // the deposit point, the minter holding and allowing the vault one dollar
    uint256 funds = 1000000;
    umPinDepositPoint(e, funds, receiver, usdc);
    requireUmKeeperMarkGoesThrough();

    mathint gross = umMintGrossAtThePreState(e, shares);
    bool limitOpen = umMintLimitReadsOpen(e, receiver);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool sharesPositive = umMintSharesArePositive(shares);
    bool firstDepositMinimum = umMintMeetsTheFirstDepositMinimum(gross);
    bool holds = umCapacityCallerHolds(e, gross);
    bool approved = umCapacityCallerApprovedTheVault(e, gross);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(gross);

    _VifiUSDC.mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && receiverNotZero && sharesPositive && firstDepositMinimum
        && holds && approved && withinUsdcWidth => !reverted,
        "at the point the vault mints the shares its limit allows");
}
