// A declared termination and the escrow it keeps, the pool's removal running as written. Own file: its own runner.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// MV-HL-13: a declared termination leaves the escrow at most the holders' claim at the locked rate, rounded up.
// NOTE: Proved in two parts, the clamp and the claim's product within one rate, joined by script; reach at one point.
rule hlMvDeclaredTerminationKeepsAtMostTheHoldersClaimInTheEscrow(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint holdersFiat = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - _MetaVifi.poolFiatOf(id)
        - ghostMvOneCurrencyZF256;

    _MetaVifi.declareTermination(e, id);

    mathint lockedRate = ghostMvOneCurrencyLockedD256;
    assert(ghostMvOneCurrencySU256 * lockedRate <= holdersFiat * 1000000 + lockedRate - 1,
        "the escrow keeps no more than the holders' claim at the locked rate");
}
