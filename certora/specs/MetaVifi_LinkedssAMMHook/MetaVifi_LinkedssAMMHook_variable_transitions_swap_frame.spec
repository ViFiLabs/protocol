// The swaps' frame for the hook's allowances and share rows. Own file: rules with no setup, one swap per conf.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";

// --- variable_transitions ---

// MS-VT-03: no swap raises an allowance the core gives the stable pool's hook, over any token.
// NOTE: No setup and no premise: the core approves the hook only in a Guarantor deposit, never in a swap.
rule vtMsASwapNeverRaisesTheCoresAllowanceToTheHook(env e, method f, calldataarg args, address token)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    mathint allowanceBefore = ghostERC20Allowances256[token][_MetaVifi][_ssAMMHook];

    f(e, args);

    assert(ghostERC20Allowances256[token][_MetaVifi][_ssAMMHook] <= allowanceBefore,
        "no swap raises an allowance the core gives the hook");
}

// MS-VT-04: no swap moves the pool's active share total, locked minimum or sum of owners' shares.
// NOTE: No setup and no premise: from any state, the three share terms after the swap are the ones before it.
rule vtMsASwapNeverMovesTheHooksShareRows(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    mathint totalBefore = ghostSsTotalShares256;
    mathint lockedBefore = ghostSsShares256[0];
    mathint sumBefore = SS_SHARES_SUM();

    f(e, args);

    assert(ghostSsTotalShares256 == totalBefore && ghostSsShares256[0] == lockedBefore && SS_SHARES_SUM() == sumBefore,
        "no swap moves the hook's share total, locked row or share sum");
}
