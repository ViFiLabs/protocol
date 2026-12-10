// While a pause holds, a stable swap can pay out and a Guarantor deposit can credit new shares. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// A pause leaves the stable swap and a Guarantor's deposit open: no pause gate on either path or the theta sync.

// --- reachability ---

// MS-RC-19: a stable swap can pay out of the Guarantors' reserves while a pause holds.
rule rcMsAStableSwapCanRunWhilePaused(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(ghostMvPausedUntil256 == ghostMvPausedUntilOfZero256, "SCOPE: the global pause and its clock copy agree");

    bool paused = e.block.timestamp < ghostMvPausedUntil256
        || (ghostSsCurrencyId == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);
    uint256 reserveZeroBefore;
    uint256 reserveOneBefore;
    reserveZeroBefore, reserveOneBefore = _ssAMMHook.reserves(e);

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    uint256 reserveZeroAfter;
    uint256 reserveOneAfter;
    reserveZeroAfter, reserveOneAfter = _ssAMMHook.reserves(e);
    satisfy(paused && (reserveZeroAfter < reserveZeroBefore || reserveOneAfter < reserveOneBefore),
        "under a pause a swap still draws down a Guarantor reserve");
}

// MS-RC-20: a Guarantor deposit through the protocol can credit new shares while a pause holds.
rule rcMsAGuarantorDepositCanCompleteWhilePaused(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    require(ghostMvPausedUntil256 == ghostMvPausedUntilOfZero256, "SCOPE: the global pause and its clock copy agree");

    bool paused = e.block.timestamp < ghostMvPausedUntil256
        || (id == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);
    mathint rowBefore = ghostSsShares256[owner];

    uint256 shares = _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);

    satisfy(paused && shares > 0 && ghostSsShares256[owner] > rowBefore,
        "under a pause a Guarantor deposit still mints shares");
}
