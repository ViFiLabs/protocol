// The NAV reads at a terminated currency with no supply left. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- Definitions ---

// The read carries no ether.
definition NAV_READ_NO_ETHER_MV(env e) returns bool = e.msg.value == 0;

// The scene's one currency, registered and terminated with no redemption supply left, as a fully claimed one is, its
// vpAMM spacing one v4 initializes; the float's WAD value within 256 bits (its overflow refuses too).
function requireATerminatedCurrencyWithNoRedemptionSupply(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(ghostMvOneCurrencyFt != 0 && ghostMvOneCurrencyTerminated, "SCOPE: a registered currency, terminated");
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 >= 1 && ghostMvOneCurrencyVpammKeyTickSpacing24 <= 32767,
        "SCOPE: the vpAMM key as the factory writes it: a spacing v4 initializes");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 0, "SCOPE: no redemption supply left, fully claimed");
    require(ghostMvAU256 * USDC_TO_WAD_MV_CVL() <= max_uint256, "SCOPE: the float's WAD value fits 256 bits");
}

// --- reverts ---

// MV-RV-158: navL and navLP never revert at a terminated currency with no redemption supply.
rule rvMvNavLAndNavLPNeverRevertAtATerminatedCurrencyWithNoRedemptionSupply(env e, bytes32 id) {
    requireATerminatedCurrencyWithNoRedemptionSupply(e, id);
    require(NAV_READ_NO_ETHER_MV(e), "SCOPE: no ether sent, as the views are not payable");

    _MetaVifi.navL@withrevert(e);
    bool navLReverted = lastReverted;
    _MetaVifi.navLP@withrevert(e, id);
    bool navLPReverted = lastReverted;

    assert(!navLReverted && !navLPReverted, "both liquid value reads answer with the redemption supply gone");
}

// MV-RV-158a: a navL read that carries ether is refused.
// NOTE: No setup: navL is not payable, so the refusal holds in every state.
rule rvMvNavLRefusesACallWithEther(env e) {
    bool noEther = NAV_READ_NO_ETHER_MV(e);

    _MetaVifi.navL@withrevert(e);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "a navL read that carries ether is refused");
}

// MV-RV-158b: a navLP read that carries ether is refused.
// NOTE: No setup: navLP is not payable, so the refusal holds in every state, for any id.
rule rvMvNavLPRefusesACallWithEther(env e, bytes32 id) {
    bool noEther = NAV_READ_NO_ETHER_MV(e);

    _MetaVifi.navLP@withrevert(e, id);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "a navLP read that carries ether is refused");
}

// --- reachability ---

// MV-RC-85: navL and navLP can be read at a terminated currency with no redemption supply.
rule rcMvNavLAndNavLPCanBeReadAtATerminatedCurrencyWithNoRedemptionSupply(env e, bytes32 id) {
    requireATerminatedCurrencyWithNoRedemptionSupply(e, id);
    require(NAV_READ_NO_ETHER_MV(e), "SCOPE: no ether sent, as the views are not payable");

    _MetaVifi.navL(e);
    _MetaVifi.navLP(e, id);

    satisfy(true, "a fully claimed currency's books can still be valued");
}
