// Under named conditions, a deposit or mint at its limit, its fee rounded up, succeeds. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../../vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_fee_up_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_ghosts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec";

// The deposit and mint doors at their own limit views' amounts restated for the fixed code, the core running as code
// behind them: the deposit's shares and the mint's charge at the entry fee rounded up.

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

// UM-RV-06b: a valid funded deposit, fee rounded up, succeeds if the time fee leaves equity.
// NOTE: Checked at loop bound 1; a door path that needs a second pass of any loop is not covered.
// NOTE: Valid means in the open limit and minimum, buying a share, to neither the vault nor the zero address.
// NOTE: The valuation update must go through.
rule rvUmAFundedDepositInsideTheOpenLimitGoesThroughWithTheFeeRoundedUp(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    requireUmKeeperMarkGoesThrough();

    bool limitOpen = umDepositLimitReadsOpen(e, receiver);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool receiverNotVault = umCapacityReceiverIsNotTheVault(receiver);
    bool assetsPositive = umDepositAssetsArePositive(assets);
    bool firstDepositMinimum = umDepositMeetsTheFirstDepositMinimum(assets);
    bool buysAShare = umDepositBuysAShareFeeUp(e, assets);
    bool holds = umCapacityCallerHolds(e, assets);
    bool approved = umCapacityCallerApprovedTheVault(e, assets);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(assets);
    bool feeLeavesPrice = umCapacityTimeFeeLeavesAPrice(e);

    _VifiUSDC.deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && receiverNotZero && receiverNotVault && assetsPositive
        && firstDepositMinimum && buysAShare && holds && approved && withinUsdcWidth && feeLeavesPrice => !reverted,
        "the vault takes a deposit its open limit and the caller's funds allow");
}

// UM-RV-07b: a valid funded mint, charge rounded up, succeeds if the time fee leaves equity.
// NOTE: Checked at loop bound 1; a door path that needs a second pass of any loop is not covered.
// NOTE: Valid means in the open limit and minimum, to neither the vault nor the zero address.
// NOTE: The valuation update must go through.
rule rvUmAFundedMintInsideTheOpenLimitGoesThroughWithTheFeeRoundedUp(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant openEpochCutoffAtLeastOneDayPerEpoch(e);
    requireUmKeeperMarkGoesThrough();

    mathint gross = umMintGrossAtThePreStateFeeUp(e, shares);
    bool limitOpen = umMintLimitReadsOpen(e, receiver);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool receiverNotVault = umCapacityReceiverIsNotTheVault(receiver);
    bool sharesPositive = umMintSharesArePositive(shares);
    bool firstDepositMinimum = umMintMeetsTheFirstDepositMinimum(gross);
    bool holds = umCapacityCallerHolds(e, gross);
    bool approved = umCapacityCallerApprovedTheVault(e, gross);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(gross);
    bool feeLeavesPrice = umCapacityTimeFeeLeavesAPrice(e);

    _VifiUSDC.mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && receiverNotZero && receiverNotVault && sharesPositive
        && firstDepositMinimum && holds && approved && withinUsdcWidth && feeLeavesPrice => !reverted,
        "the vault mints the shares its open limit and the caller's funds allow");
}
