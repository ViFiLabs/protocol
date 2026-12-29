// A payout's minima cover the owner's whole slice, paid or held, if a token refuses a leg. Own file: its take model.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_refused_leg_definitions.spec";

// The PoolManager's take as the shared model answers it, with one refusal more: the take of a token that refuses its
// receiver reverts, as v4's CurrencyLibrary.transfer does when the token's transfer refuses.
override function takePoolManagerCVL(address pm, address caller, address currency, address to, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    require(currency != 0, "TRUSTED: every pool the protocol trades has two ERC20 legs, so no take pays native value");
    if (ghostMsLegRefusesTo[currency][to]) {
        revert("the token refuses the move to its receiver");
    }
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(transferERC20CVL(currency, pm, to, amount), "ASSERT: the PoolManager pays a take from its own balance");
}

// --- high_level ---

// MS-HL-36a: a completed payout, paid or held, meets its owner's FT and fiat minimums.
// NOTE: Each leg is paid whole or held whole in the hook's escrow, which a later claim pays (ssAMMHook._payOut).
// @withrevert keeps the refused leg in: after a plain call the prover drops every path with a refused take.
rule hlMsACompletedPayoutsSlicesPaidOrHeldMeetBothMinima(env e, bytes32 id, address owner, uint256 minFt,
    uint256 minFiat)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireMsHookPendingWithinTheTotal(owner);

    mathint ftHeldBefore = MS_FT_HELD(owner);
    mathint fiatHeldBefore = MS_FIAT_HELD(owner);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity@withrevert(e, id, owner, minFt, minFiat);
    bool reverted = lastReverted;
    mathint ftHeld = MS_FT_HELD(owner) - ftHeldBefore;
    mathint fiatHeld = MS_FIAT_HELD(owner) - fiatHeldBefore;

    assert(!reverted => ftOut + ftHeld >= to_mathint(minFt) && fiatOut + fiatHeld >= to_mathint(minFiat)
        && (ftOut == 0 || ftHeld == 0) && (fiatOut == 0 || fiatHeld == 0),
        "each leg, sent to the owner or kept in escrow for them, is no smaller than the least they asked for");
}

// --- reachability ---

// MS-RC-29: a payout can complete with its fiat held and none returned, despite a positive minimum.
// NOTE: In its example the block number is 1; the payout never reads it.
rule rcMsAPayoutCanCompleteWithItsFiatLegHeldUnderAPositiveMinimum(env e, bytes32 id, address owner, uint256 minFt,
    uint256 minFiat)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireMsHookEscrowBooks(owner);
    requireMsHookPendingBooks(owner);
    requireMsOwnerIsAGuarantorsAccount(e, owner);

    mathint fiatHeldBefore = MS_FIAT_HELD(owner);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity@withrevert(e, id, owner, minFt, minFiat);
    bool reverted = lastReverted;

    satisfy(!reverted && ftOut > 0 && minFiat > 0 && fiatOut == 0
        && MS_FIAT_HELD(owner) - fiatHeldBefore >= to_mathint(minFiat),
        "an owner whose rwaFiat refuses them still takes the FT, the other leg kept for them");
}
