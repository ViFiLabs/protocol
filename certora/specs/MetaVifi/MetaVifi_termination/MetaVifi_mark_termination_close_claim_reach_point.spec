import "MetaVifi_mark_termination_close_claim_parts.spec";
import "../setup/core/MetaVifi_deployment_bounds.spec";
import "../setup/termination/MetaVifi_close_claim_declare_point.spec";

// The clamp's reach at one declare point, in the clamp's own scene: its body as it stands with the assert replaced
// by satisfy true, and requires only for the call's scope and the point: the swap doors' full point with the
// co-sign one second before the call and the full-range prices at TickMath's values. Its BOOKS are a model's, not
// shown reachable from a registration. SAT shows the clamp's assert reached; UNSAT decides nothing.

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// MV-RC-278: at one point, a declared termination can complete.
rule hlMvDeclaredTerminationClampsTheEscrowAtTheClaimAtTheDeclarePoint(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the call terminates the registered currency");
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
    mvHl13PinDeclarePoint(e);

    mathint holdersFiat = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - _MetaVifi.poolFiatOf(id)
        - ghostMvOneCurrencyZF256;

    _MetaVifi.declareTermination(e, id);

    mathint lockedRate = ghostMvOneCurrencyLockedD256;
    satisfy(true, "the clamp's assert is reached");
}
