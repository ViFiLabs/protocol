// Entry file for the four hook invariants that read an escrow, on tokens that may refuse. Own file: own take model.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_high_level_definitions.spec";
import "../setup/ssAMMHook_high_level_refusing_fiat_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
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

// NOTE: An invariant's step is a plain call, and after one the prover drops every path with a refused take, a caught
// one included. So this run says nothing of a payout or claim that keeps a refused leg; the refused leg rules do.
// TRUSTED: conf cuts afterInitialize from every property
// TRUSTED: conf cuts beforeRemoveLiquidity from every property
// TRUSTED: conf cuts afterRemoveLiquidity, afterSwap from each property
// TRUSTED: conf cuts beforeAddLiquidity, afterDonate from each property
// TRUSTED: conf cuts afterAddLiquidity, beforeDonate from each property
// TRUSTED: conf cuts beforeInitialize, bindCurrency from each property
use invariant currencyZeroReserveIsBackedByTheHooksClaims;
use invariant currencyOneReserveIsBackedByTheHooksClaims;
use invariant currencyZeroEscrowSumsToTheTotal;
use invariant currencyOneEscrowSumsToTheTotal;
