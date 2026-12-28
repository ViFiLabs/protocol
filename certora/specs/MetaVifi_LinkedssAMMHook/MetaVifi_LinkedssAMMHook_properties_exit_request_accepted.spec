// The core lets a Guarantor's exit request through, paused or not. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// --- reverts ---

// MS-RV-02f: the core refuses no exit request its keeper sends for shares the owner holds.
// NOTE: A pause is refused earlier, by the keeper's own door, before the core is called (VifiKeeper).
rule rvMsAKeepersExitRequestForHeldSharesGoesThrough(env e, bytes32 id, address owner, uint256 shares) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one registered currency, whose pool the request reaches");
    require(ghostSsShares256[owner] <= ghostSsTotalShares256,
        "PROVED: activeSharesSumToTheTotalWithTheRealCore (MetaVifi_LinkedssAMMHook)");
    mathint lock = _ssAMMHook.commitmentLock(e);
    // The rent checkpoint's quotient within 256 bits, where the dispatched hook call would lose mulDiv's revert.
    require(ghostSsShares256[owner] * ghostMvOneRentPerShare256 < 2^256 * WAD_SS_CVL()
        && msClaimableRentWad(owner) <= max_uint256 && ghostSsPendingShares256[owner] + shares <= max_uint256
        && ghostSsTotalPending256 + shares <= max_uint256 && e.block.timestamp + lock <= max_uint256,
        "SCOPE: the checkpoint, the claimable rent, the pending rows and the unlock time fit 256 bits");
    require msCalledByTheKeeper(e);
    require msNoEtherSent(e);
    require msSharesWithinTheOwnersRow(owner, shares);

    _MetaVifi.requestRemoveLiquidity@withrevert(e, id, owner, shares);

    assert(!lastReverted, "a Guarantor can always start to leave with what they own");
}
