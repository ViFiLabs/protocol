// The whole announced claim while the reserved dollar sits in a venue that cannot pay now. Own file: its first rule is
// expected to fail, at its own point and models.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../../vault/VifiUSDC/VifiUSDC_state/VifiUSDC_valid_state_epoch_bound.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_ghosts.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_venue_point_definitions.spec";

// A redemption of the claim the vault's limit view announces, the core running as code behind it, at a point where
// 0.99 of the reserved dollar sits in a listed venue and 0.01 is idle.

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

// UM-RV-10: while the venue refuses to pay, a holder can redeem the whole announced claim.
// NOTE: The venue still values what it holds, so maxRedeem counts it.
// UNSAFE: one 1 USDC claim, 0.99 of it in a venue that refuses to pay; we lose other starts
rule rvUmARedeemOfTheWholeAnnouncedClaimGoesThroughAtTheVenuePoint(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityVenuePoint(e, receiver, controller, usdc);

    uint256 cap = _VifiUSDC.maxRedeem(e, controller);
    bool limitOpen = umClaimLimitReadsOpen(cap);
    bool noEther = umCapacitySendsNoEther(e);
    bool outsiderAfterAccrual = umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
    bool byTheController = umClaimCallerIsTheController(e, controller);
    bool receiverNotZero = umCapacityReceiverIsNotZero(receiver);
    bool reservationCovers = umClaimReservationCoversTheOpenEpochs(e);
    bool withinUsdcWidth = umCapacityBooksWithinUsdcWidth(0);

    _VifiUSDC.redeem@withrevert(e, cap, receiver, controller);
    bool reverted = lastReverted;

    assert(limitOpen && noEther && outsiderAfterAccrual && byTheController && receiverNotZero && reservationCovers
        && withinUsdcWidth => !reverted,
        "at the venue point the vault pays out the whole reported claim");
}

// --- reachability ---

// UM-RC-16: in one chosen state, the vault can refuse to redeem the whole claim it announced.
// NOTE: At one point only, checked at loop bound 1: the venue values its 0.99 USDC and refuses to pay it now.
rule rcUmARedeemOfTheWholeAnnouncedClaimCanRevertAtTheVenuePoint(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityVenuePoint(e, receiver, controller, usdc);

    uint256 cap = _VifiUSDC.maxRedeem(e, controller);
    bool promised = cap > 0 && umVenueClaimPromised(e, receiver, controller);

    _VifiUSDC.redeem@withrevert(e, cap, receiver, controller);

    satisfy(promised && lastReverted, "at the venue point a redemption of the whole announced claim reverts");
}
