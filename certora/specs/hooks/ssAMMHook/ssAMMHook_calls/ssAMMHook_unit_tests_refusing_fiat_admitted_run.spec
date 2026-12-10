// Entry file for the refusing-fiat payout rules, the hook as written. Own file: the hook's admitted start.

import "ssAMMHook_unit_tests_refusing_fiat.spec";
import "../setup/ssAMMHook_admitted_start_definitions.spec";
import "../setup/ssAMMHook_rent_book_admitted_definitions.spec";

// The scene's contracts, which the hook's start refuses as its PoolManager or a leg.
definition SS_START_SCENE_CONTRACT(address a) returns bool = a == _ssAMMHook || a == _HelperCVL;

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The PoolManager's take as the shared model answers it, with one refusal more: the take of a token that refuses its
// receiver reverts, as v4's CurrencyLibrary.transfer does when the token's transfer refuses.
override function takePoolManagerCVL(address pm, address caller, address currency, address to,
    uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    require(currency != 0, "TRUSTED: every pool the protocol trades has two ERC20 legs, so no take pays native value");
    if (ghostSsLegRefusesTo[currency][to]) {
        revert("the token refuses the move to its receiver");
    }
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(transferERC20CVL(currency, pm, to, amount), "ASSERT: the PoolManager pays a take from its own balance");
}

// The scene's valid-state setup word for word, then the hook's admitted start, the rent bound and the call's
// premises, so a counterexample does not start from a hook no writer leaves.
override function setupssAMMHookValidState(env e) {
    setupssAMMHook(e);
    requiressAMMHookInvariants(e);
    requireSsAMMHookAdmittedStart();
    requireSsRentBookWithinSupply();
    requireSsAMMHookAdmittedCall(e);
}

// NOTE: The rules as written, over the setup above: the book claim's, and the ripe payout's as its control.
use rule utSsABookClaimPaysTheFtLegWhenTheRwaFiatRefuses;
use rule utSsARipePayoutPaysTheFtLegWhenTheRwaFiatRefuses;
