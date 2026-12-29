// The escrow and claims books after an exit or escrow claim whose leg a token may refuse. Own file: own take model.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_high_level_definitions.spec";
import "../setup/ssAMMHook_high_level_refusing_fiat_definitions.spec";
import "../setup/ssAMMHook_high_level_refused_leg_doors_definitions.spec";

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

// NOTE: Each rule restates one invariant of the valid state. An invariant's step is a plain call, and after one the
// prover drops every path with a refused take, a caught one included; @withrevert keeps the refused leg in.

// --- high_level ---

// SS-HL-75: an exit or escrow claim leaves the first currency's reserve and escrow covered by claims.
rule hlSsClaimsCoverCurrencyZeroAfterALegMayBeRefused(env e, method f, calldataarg args)
filtered { f -> SS_PAYS_THROUGH_A_CATCH(f) } {
    setupssAMMHookValidState(e);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(!reverted => SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyZero)
            >= ghostSsReserveZero128 + ghostSsEscrowTotalZero128,
        "a leg kept in escrow keeps the claims behind it");
}

// SS-HL-76: an exit or escrow claim leaves the second currency's reserve and escrow covered by claims.
rule hlSsClaimsCoverCurrencyOneAfterALegMayBeRefused(env e, method f, calldataarg args)
filtered { f -> SS_PAYS_THROUGH_A_CATCH(f) } {
    setupssAMMHookValidState(e);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(!reverted => SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyOne)
            >= ghostSsReserveOne128 + ghostSsEscrowTotalOne128,
        "a leg kept in escrow keeps the claims behind it");
}

// SS-HL-77: an exit or escrow claim keeps the first currency's escrow total equal to owners' sum.
rule hlSsCurrencyZeroEscrowSumsAfterALegMayBeRefused(env e, method f, calldataarg args)
filtered { f -> SS_PAYS_THROUGH_A_CATCH(f) } {
    setupssAMMHookValidState(e);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(!reverted => ghostSsEscrowTotalZero128 == SS_ESCROW_ZERO_SUM(),
        "a leg kept or paid moves its owner's escrow and the total by the same amount");
}

// SS-HL-78: an exit or escrow claim keeps the second currency's escrow total equal to owners' sum.
rule hlSsCurrencyOneEscrowSumsAfterALegMayBeRefused(env e, method f, calldataarg args)
filtered { f -> SS_PAYS_THROUGH_A_CATCH(f) } {
    setupssAMMHookValidState(e);

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(!reverted => ghostSsEscrowTotalOne128 == SS_ESCROW_ONE_SUM(),
        "a leg kept or paid moves its owner's escrow and the total by the same amount");
}

// --- reachability ---

// SS-RC-72: an exit or escrow claim can pay one leg and escrow the refused one.
// NOTE: One example per entry. An exit adds the refused leg to the owner's escrow; an escrow claim puts it back.
rule rcSsAnExitCanPayOneLegAndKeepTheRefusedOne(env e, method f, calldataarg args, address owner)
filtered { f -> SS_PAYS_THROUGH_A_CATCH(f) } {
    setupssAMMHookValidState(e);

    address paid = ghostSsPoolKeyCurrencyZero;
    address refused = ghostSsPoolKeyCurrencyOne;
    bool escrowClaim = f.selector == sig:claimEscrow(address).selector;
    bool oneLegRefuses = ssAnAccountOutsideTheScene(e, owner)
        && ghostSsLegRefusesTo[refused][owner] && !ghostSsLegRefusesTo[paid][owner];
    mathint paidBefore = ghostERC20Balances128[paid][owner];
    mathint heldBefore = ghostSsEscrowOneOf256[owner];

    f@withrevert(e, args);
    bool reverted = lastReverted;

    satisfy(!reverted && oneLegRefuses && ghostERC20Balances128[paid][owner] > paidBefore
        && ghostSsEscrowOneOf256[owner] > 0
        && (escrowClaim ? ghostSsEscrowOneOf256[owner] == heldBefore : ghostSsEscrowOneOf256[owner] > heldBefore),
        "the owner takes one leg while the hook keeps the other for them");
}
