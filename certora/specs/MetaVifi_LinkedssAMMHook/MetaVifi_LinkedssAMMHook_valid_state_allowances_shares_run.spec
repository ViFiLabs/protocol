// Entry file for the allowance and share rows at the swap doors, with a reach at each door. Own file: those reaches.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";

// NOTE: The invariant as written.
use invariant coreLeavesTheHookNoFtAllowance;

// NOTE: The invariant as written.
use invariant coreLeavesTheHookNoFiatAllowance;

// NOTE: The invariant as written.
use invariant activeSharesSumToTheTotalWithTheRealCore;

// NOTE: The invariant as written.
use invariant lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore;

// --- reachability ---

// MS-RC-27: a nonzero expansion can complete where the four allowance and share invariants hold.
// NOTE: Asked at the loop bound of the conf that runs it, beside the four rows' expansion step.
rule rcMsAnExpansionReturnsFromTheAllowanceAndShareRowsState(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(amount != 0, "an expansion of some size returns from the four rows' state");
}

// MS-RC-28: a nonzero contraction can complete where the four allowance and share invariants hold.
// NOTE: Asked at the loop bound of the conf that runs it, beside the four rows' contraction step.
rule rcMsAContractionReturnsFromTheAllowanceAndShareRowsState(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    _MetaVifi.contraction(e, id, amount, recipient, data);

    satisfy(amount != 0, "a contraction of some size returns from the four rows' state");
}
