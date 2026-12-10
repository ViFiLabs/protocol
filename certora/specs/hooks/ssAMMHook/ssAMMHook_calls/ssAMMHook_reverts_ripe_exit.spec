// A valueless core payout to a ripe owner, deadline ahead and no minima, never fails within limits. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// --- reverts ---

// SS-RV-36: a valueless protocol payout to a ripe owner, deadline ahead, no minimums, never fails within limits.
// NOTE: A payout above 2^127 - 1 or a share supply over 256 bits reverts, as asserted.
rule rvSsRemoveLiquidityCompletesForARipeOwner(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    mathint pending = ghostSsPendingShares256[owner];
    mathint supply = SS_SHARE_SUPPLY();
    mathint pay0 = supply == 0 ? 0 : ghostSsReserveZero128 * pending / supply;
    mathint pay1 = supply == 0 ? 0 : ghostSsReserveOne128 * pending / supply;
    bool fromTheCore = e.msg.sender == ghostSsCore && e.msg.value == 0 && owner != 0
        && params.userInputSalt == to_bytes32(owner);
    bool ripe = fromTheCore && pending > 0 && e.block.timestamp >= ghostSsUnlockAt256[owner]
        && params.deadline >= e.block.timestamp && params.amount0Min == 0 && params.amount1Min == 0;
    bool fits = supply <= max_uint256 && pay0 <= 2^127 - 1 && pay1 <= 2^127 - 1;

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(ripe && fits => !reverted, "a ripe owner's payout within the code's widths completes");
    assert(ripe && !fits => reverted, "a payout past int128 or a share supply past 256 bits reverts");
}
