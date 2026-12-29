// Whole announced claims go through; deposits and mints refuse a zero receiver or no equity. Own file: its own limit models.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../../vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_ghosts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec";

// The core runs as code behind the vault. The claim limits report a head request's claimable, and each claim is made
// at that amount. A deposit or a mint of any amount is refused in the two cases named here.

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

// UM-RV-06d: a deposit whose shares go to the zero address is refused.
// NOTE: No setup: every deposit that does not revert earlier mints its shares, and a mint to zero reverts.
rule rvUmDepositRefusesTheZeroReceiver(env e, uint256 assets, address receiver) {
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);

    _VifiUSDC.deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(!receiverNotZero => reverted, "a deposit to the zero address is refused");
}

// UM-RV-07d: a mint whose shares go to the zero address is refused.
// NOTE: No setup: every mint that does not revert earlier mints its shares, and a mint to zero reverts.
rule rvUmMintRefusesTheZeroReceiver(env e, uint256 shares, address receiver) {
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);

    _VifiUSDC.mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(!receiverNotZero => reverted, "a mint to the zero address is refused");
}

// UM-RV-11: with shares live, deposits and mints are refused if the time fee takes all equity.
// NOTE: No setup; the keeper's mark is a model that moves no value, so the fee is taken on the value before the call.
rule rvUmADepositOrMintRefusesWhenTheTimeFeeLeavesNoPrice(env e, bool byAssets, uint256 amount, address receiver) {
    bool feeLeavesPrice = umCapacityTimeFeeLeavesAPrice(e);

    if (byAssets) {
        _VifiUSDC.deposit@withrevert(e, amount, receiver);
    } else {
        _VifiUSDC.mint@withrevert(e, amount, receiver);
    }
    bool reverted = lastReverted;

    assert(!feeLeavesPrice => reverted, "no deposit or mint is priced once the time fee leaves no equity");
}

// UM-RV-08: if idle USDC suffices, a user can redeem their shown maximum to a valid receiver.
// NOTE: Checked at loop bound 1; a door path that needs a second pass of any loop is not covered.
// NOTE: A valid receiver is neither the vault nor the zero address.
rule rvUmARedeemOfTheWholeAnnouncedClaimGoesThrough(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);

    uint256 cap = _VifiUSDC.maxRedeem(e, controller);
    uint256 claimAssets = _VifiUSDC.maxWithdraw(e, controller);
    bool limitOpen = umClaimLimitReadsOpen(cap);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool byTheController = umClaimCallerIsTheController(e, controller);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool receiverNotVault = umCapacityReceiverIsNotTheVault(receiver);
    bool reservationCovers = umClaimReservationCoversTheOpenEpochs(e);
    bool idleCovers = umClaimCoveredByIdleUsdc(claimAssets);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(0);

    _VifiUSDC.redeem@withrevert(e, cap, receiver, controller);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && byTheController && receiverNotZero && receiverNotVault
        && reservationCovers && idleCovers && withinUsdcWidth => !reverted,
        "the vault pays out the whole claim its redemption view reports");
}

// UM-RV-09: if idle USDC suffices, a user can withdraw their shown maximum to a valid receiver.
// NOTE: Checked at loop bound 1; a door path that needs a second pass of any loop is not covered.
// NOTE: A valid receiver is neither the vault nor the zero address.
rule rvUmAWithdrawalOfTheWholeAnnouncedClaimGoesThrough(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);

    uint256 cap = _VifiUSDC.maxWithdraw(e, controller);
    bool limitOpen = umClaimLimitReadsOpen(cap);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool byTheController = umClaimCallerIsTheController(e, controller);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool receiverNotVault = umCapacityReceiverIsNotTheVault(receiver);
    bool reservationCovers = umClaimReservationCoversTheOpenEpochs(e);
    bool idleCovers = umClaimCoveredByIdleUsdc(cap);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(0);

    _VifiUSDC.withdraw@withrevert(e, cap, receiver, controller);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && byTheController && receiverNotZero && receiverNotVault
        && reservationCovers && idleCovers && withinUsdcWidth => !reverted,
        "the vault pays out the whole amount its withdrawal view reports");
}

// UM-RV-08a: in one chosen state, a user can redeem the full claim their redemption limit announces.
// NOTE: Only in that state, checked at loop bound 1: one user's paid, unclaimed request of epoch 1.
rule rvUmARedeemOfTheWholeAnnouncedClaimGoesThroughAtThePoint(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityClaimPoint(e, receiver, controller, usdc);

    uint256 cap = _VifiUSDC.maxRedeem(e, controller);
    uint256 claimAssets = _VifiUSDC.maxWithdraw(e, controller);
    bool limitOpen = umClaimLimitReadsOpen(cap);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool byTheController = umClaimCallerIsTheController(e, controller);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool reservationCovers = umClaimReservationCoversTheOpenEpochs(e);
    bool idleCovers = umClaimCoveredByIdleUsdc(claimAssets);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(0);

    _VifiUSDC.redeem@withrevert(e, cap, receiver, controller);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && byTheController && receiverNotZero && reservationCovers
        && idleCovers && withinUsdcWidth => !reverted,
        "at the point the vault pays out the whole reported claim");
}

// UM-RV-09a: in one chosen state, a user can withdraw the full amount their withdrawal limit announces.
// NOTE: Only in that state, checked at loop bound 1: one user's paid, unclaimed request of epoch 1.
rule rvUmAWithdrawalOfTheWholeAnnouncedClaimGoesThroughAtThePoint(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityClaimPoint(e, receiver, controller, usdc);

    uint256 cap = _VifiUSDC.maxWithdraw(e, controller);
    bool limitOpen = umClaimLimitReadsOpen(cap);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool byTheController = umClaimCallerIsTheController(e, controller);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool reservationCovers = umClaimReservationCoversTheOpenEpochs(e);
    bool idleCovers = umClaimCoveredByIdleUsdc(cap);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(0);

    _VifiUSDC.withdraw@withrevert(e, cap, receiver, controller);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && byTheController && receiverNotZero && reservationCovers
        && idleCovers && withinUsdcWidth => !reverted,
        "at the point the vault pays out the whole reported amount");
}
