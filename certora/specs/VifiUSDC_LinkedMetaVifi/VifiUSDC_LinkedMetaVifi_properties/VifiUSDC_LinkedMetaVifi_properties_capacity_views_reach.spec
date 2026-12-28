// A deposit and a mint under open limits, and whole announced claims from idle USDC, can complete. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_deposit_point_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_mint_point_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec";

// Each vault door at the amount its own limit view announces can complete at one point (the deposit point or the
// claim point), on the same scene and conditions as the doors' revert rules.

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

// SCOPE: binds the venues' value to one answer for the run
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostUmCapacityReachVenueValue128;
}

// SCOPE: binds each currency's vpAMM position, parked books and exit value to one answer for the run
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    if (atExitValue) {
        mathint assets = (ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id])
            * USDC_TO_WAD_MV_CVL();
        return assets > to_mathint(ghostUmCapacityReachNavExitOwed256[id])
            ? assets - ghostUmCapacityReachNavExitOwed256[id] : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + ghostUmCapacityReachNavPosition128[id] + ghostUmCapacityReachNavParked128[id];
}

// --- reachability ---

// UM-RC-11: a funded deposit can complete while the vault's deposit limit reads open.
// NOTE: Found at loop bound 1, the vault at one dollar a share; the point's books are a model's, not shown reachable.
rule rcUmAFundedDepositInsideTheOpenLimitCanGoThrough(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinDepositPoint(e, assets, receiver, usdc);

    bool promised = umDepositPromised(e, assets, receiver);

    _VifiUSDC.deposit(e, assets, receiver);

    satisfy(promised, "a deposit inside the open limit completes");
}

// UM-RC-12: a funded mint can complete while the vault's mint limit reads open.
// NOTE: One second before epoch 1 closes, the vault as its first deposit of one dollar leaves it, no fee set yet.
rule rcUmAFundedMintInsideTheOpenLimitCanGoThrough(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    // the deposit point, the minter holding and allowing the vault one dollar
    umPinDepositPoint(e, 1000000, receiver, _VifiUSDC.asset());
    umPinTheVaultAfterItsFirstDeposit(e, receiver);

    bool promised = umMintPromised(e, shares, receiver);

    _VifiUSDC.mint(e, shares, receiver);

    satisfy(promised, "a mint inside the open limit completes");
}

// UM-RC-13: a user's redemption of their whole announced claim can complete from idle USDC.
// NOTE: Shown with epoch 1 priced and paid in full: the vault's first dollar, all of it asked back and held idle.
rule rcUmARedeemOfTheWholeAnnouncedClaimCanGoThrough(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityClaimPoint(e, receiver, controller, usdc);
    umPinTheClaimPointAsPriced(e, receiver);
    require(ghostUmCapacityReachVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");

    uint256 cap = _VifiUSDC.maxRedeem(e, controller);
    uint256 claimAssets = _VifiUSDC.maxWithdraw(e, controller);
    bool promised = cap > 0 && umClaimPromised(e, claimAssets, receiver, controller);

    _VifiUSDC.redeem(e, cap, receiver, controller);

    satisfy(promised, "the whole reported claim is paid");
}

// UM-RC-14: a user's withdrawal of their whole announced amount can complete from idle USDC.
// NOTE: Shown with epoch 1 priced and paid in full: the vault's first dollar, all of it asked back and held idle.
rule rcUmAWithdrawalOfTheWholeAnnouncedClaimCanGoThrough(env e, address receiver, address controller) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    address usdc = _VifiUSDC.asset();
    umPinCapacityClaimPoint(e, receiver, controller, usdc);
    umPinTheClaimPointAsPriced(e, receiver);
    require(ghostUmCapacityReachVenueValue128 == 0, "SAFE: with no venue listed AycLib.value returns 0");

    uint256 cap = _VifiUSDC.maxWithdraw(e, controller);
    bool promised = cap > 0 && umClaimPromised(e, cap, receiver, controller);

    _VifiUSDC.withdraw(e, cap, receiver, controller);

    satisfy(promised, "the whole reported amount is paid");
}
