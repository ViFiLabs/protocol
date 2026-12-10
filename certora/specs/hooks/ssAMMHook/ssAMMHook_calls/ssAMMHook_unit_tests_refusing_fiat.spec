// A payout or book claim pays the FT leg if the rwaFiat refuses the owner, and can pay both legs if both pay. Own file: its own take model.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_high_level_definitions.spec";
import "../setup/ssAMMHook_unit_tests_refusing_fiat_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The PoolManager's take as the shared model answers it, with one refusal more: the take of a token that refuses its
// receiver reverts, as v4's CurrencyLibrary.transfer does when the token's transfer refuses.
override function takePoolManagerCVL(address pm, address caller, address currency, address to, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    require(currency != 0, "TRUSTED: every pool the protocol trades has two ERC20 legs, so no take pays native value");
    if (ghostSsLegRefusesTo[currency][to]) {
        revert("the token refuses the move to its receiver");
    }
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(transferERC20CVL(currency, pm, to, amount), "ASSERT: the PoolManager pays a take from its own balance");
}

// SS-UT-23: a ripe owner's payout pays the FT leg even when the rwaFiat refuses to pay that owner.
// NOTE: The ripe exit's revert rule proves this payout completes when both legs pay, so the refusal is the one left.
rule utSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses(env e, address owner, bool fiatIsZero,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsPendingShares256[owner]);
    bool inScope = ssRipePayout(e, owner, params) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(inScope => !reverted && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice,
        "the FT slice reaches the owner whose rwaFiat refuses them");
}

// SS-UT-24: a book claim pays the owner's FT leg even when the rwaFiat refuses to pay that owner.
// NOTE: The scope keeps claimBook's other revert sites within the code's widths, so the refusal is the one left.
rule utSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses(env e, address owner, bool fiatIsZero) {
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsShares256[owner] + ghostSsPendingShares256[owner]);
    bool inScope = ssBookClaimFits(e, owner) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(inScope => !reverted && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice,
        "a closed book's FT slice reaches the owner whose rwaFiat refuses them");
}

// SS-RC-19: with both tokens paying, the protocol can pay a ripe owner each token's slice, the FT's included.
rule rcSsARipeOwnerIsPaidBothLegsWhenNeitherRefuses(env e, address owner, bool fiatIsZero,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsPendingShares256[owner]);
    bool inScope = ssRipePayout(e, owner, params) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && !ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];
    mathint fiatBefore = ghostERC20Balances128[fiat][owner];

    _ssAMMHook.removeLiquidity(e, params);

    satisfy(inScope && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice
        && ghostERC20Balances128[fiat][owner] == fiatBefore + fiatSlice,
        "a payout can credit the owner both slices when neither token refuses");
}

// SS-RC-20: with both tokens paying, the protocol can close an owner's book, paying each token's slice.
rule rcSsABookClaimPaysBothLegsWhenNeitherRefuses(env e, address owner, bool fiatIsZero) {
    setupssAMMHookValidState(e);

    address ft = ssFtLeg(fiatIsZero);
    address fiat = ssFiatLeg(fiatIsZero);
    mathint ftSlice;
    mathint fiatSlice;
    ftSlice, fiatSlice = ssLegSlices(fiatIsZero, ghostSsShares256[owner] + ghostSsPendingShares256[owner]);
    bool inScope = ssBookClaimFits(e, owner) && ssAGuarantorsOwnAccount(owner)
        && SS_BOTH_SLICES_MOVE(ftSlice, fiatSlice)
        && !ghostSsLegRefusesTo[fiat][owner] && !ghostSsLegRefusesTo[ft][owner];
    mathint ftBefore = ghostERC20Balances128[ft][owner];
    mathint fiatBefore = ghostERC20Balances128[fiat][owner];

    _ssAMMHook.claimBook(e, owner);

    satisfy(inScope && ghostERC20Balances128[ft][owner] == ftBefore + ftSlice
        && ghostERC20Balances128[fiat][owner] == fiatBefore + fiatSlice,
        "a book claim can credit the owner both slices when neither token refuses");
}
