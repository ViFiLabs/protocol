import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The close's escrow bound in two parts, in its own scene: the same four imports and, restated here because an
// imported override binds nowhere, the same removal tie off. The clamp the close's last lines make, and the product of
// a ceiling; times the locked rate they give the bound. On every path of the clamp the close divides by the locked
// rate and subtracts to get the holders' FT, so the rate is above zero and the count at least zero there (a zero rate
// or a negative count reverts in the close); the clamp gives sU <= C, so sU * rate <= C * rate, and the product gives
// C * rate <= holdersFiat * 1e6 + rate - 1: MV-HL-13's assert, on the same paths.

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The clamp: a declared termination leaves the escrow at most the holders' claim at the locked rate, rounded up as the
// close rounds it (the scene answers its Math.mulDiv Ceil with this same function).
rule hlMvDeclaredTerminationClampsTheEscrowAtTheClaim(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint holdersFiat = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - _MetaVifi.poolFiatOf(id)
        - ghostMvOneCurrencyZF256;

    _MetaVifi.declareTermination(e, id);

    mathint lockedRate = ghostMvOneCurrencyLockedD256;
    assert(ghostMvOneCurrencySU256 <= mulDivRoundingCVL(holdersFiat, 1000000, lockedRate, true),
        "the escrow keeps no more than the holders' claim at the locked rate, rounded up as the close rounds it");
}

// The ceiling's product: a claim rounded up, times its rate, exceeds the exact product by less than one rate.
rule hlMvACeilingClaimTimesItsRateStaysWithinOneRate(mathint holdersFiat, mathint lockedRate) {
    require(holdersFiat >= 0 && lockedRate > 0, "SCOPE: the close's operands, a token amount and a nonzero rate");
    mathint claim = mulDivRoundingCVL(holdersFiat, 1000000, lockedRate, true);
    assert(claim * lockedRate <= holdersFiat * 1000000 + lockedRate - 1,
        "a claim rounded up, times its rate, stays within one rate of the exact product");
}
