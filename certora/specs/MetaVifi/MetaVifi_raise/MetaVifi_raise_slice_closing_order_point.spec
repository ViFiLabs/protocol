// Which currency a raise closes, from one start the README walks to. Own file: the close reads pinned figures here.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_real_registration_definitions.spec";

// UNSAFE: the holders' FT and the locked rate of a close are given for the pinned books, not read off the pools
override function raiseSliceWritingCloseCVL(bytes32 id) returns uint256 {
    return mvClosingPointCloseCVL(id);
}

// --- high_level ---

// MV-HL-259b: from one real start, no raise closes a stronger currency and spares a weaker one.
// NOTE: the weaker one has the smaller vault fee book per RT. No pool can raise here, so both are past their share.
rule hlMvNoRaiseClosesAStrongerCurrencyAndSparesAWeakerOneFromOneStart(env e) {
    setupMvClosingPointFromARealRegistration(e);
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    mathint supplyA = ghostERC20TotalSupply256[ca.rt];
    mathint supplyB = ghostERC20TotalSupply256[cb.rt];

    _MetaVifiRaise.raise(e);

    bool closedA = ghostRaiseSliceClosedOf[a];
    bool closedB = ghostRaiseSliceClosedOf[b];
    assert((closedA && !closedB => cb.qU * supplyA >= ca.qU * supplyB)
        && (closedB && !closedA => ca.qU * supplyB >= cb.qU * supplyA),
        "no weaker currency is spared while a stronger one closes");
}

// --- reachability ---

// MV-RC-282: from one real start, a raise can meet a loss past the vault's books.
rule rcMvARaiseCanMeetALossPastTheVaultsBooksFromOneStart(env e) {
    setupMvClosingPointFromARealRegistration(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    mathint capacity = _MetaVifiRaise.liquidCapacityTotal();

    _MetaVifiRaise.raise(e);

    satisfy(residual > vaultClaim && capacity == 0,
        "a raise completes on a loss past the vault's books that no pool can raise");
}
