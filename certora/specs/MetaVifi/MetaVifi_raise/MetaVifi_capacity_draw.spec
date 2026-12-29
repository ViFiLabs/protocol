// The vault's draw of the whole ceiling: it goes through while idle USDC covers it, it can complete, and ether is refused. Own file: by topic only.

import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
import "../setup/depth/MetaVifi_capacity_draw_definitions.spec";

// The vault's draw of the whole float the core's draw view announces, on the core's two currency floor, whose venue
// library runs as code.

// The venues' value the core's residual reads take, one answer for the whole rule.
persistent ghost uint128 ghostMvDrawVenueValue128;

// SAFE: the rule and its call read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostMvDrawVenueValue128;
}

// --- reachability ---

// MV-RC-86: the vault can draw the whole announced ceiling while the core's idle USDC covers it.
rule rcMvAVaultDrawOfTheWholeCeilingCanGoThrough(env e) {
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    uint256 cap = _MetaVifi.maxDraw(e);
    bool covered = mvDrawOfTheCeilingCovered(e, cap);

    _MetaVifi.drawFloat(e, cap);

    satisfy(covered, "a vault draw of its whole ceiling completes with idle USDC covering it");
}

// --- reverts ---

// MV-RV-159: the vault can draw its whole announced ceiling while the core's idle USDC covers it.
// UNSAFE: a draw while the protocol is paused is not checked
rule rvMvAVaultDrawOfTheWholeCeilingGoesThrough(env e) {
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    uint256 cap = _MetaVifi.maxDraw(e);
    bool positive = mvDrawIsPositive(cap);
    bool byTheVault = mvDrawCalledByTheVault(e);
    bool noEther = mvDrawSendsNoEther(e);
    bool notPaused = mvDrawWhileNotPaused(e);
    bool idleCovers = mvDrawCoveredByIdleUsdc(cap);

    _MetaVifi.drawFloat@withrevert(e, cap);
    bool reverted = lastReverted;

    assert(positive && byTheVault && noEther && notPaused && idleCovers => !reverted,
        "a draw of the announced ceiling goes through while idle USDC covers it");
}

// MV-RV-159a: a draw of the core's float that sends ether is refused.
// NOTE: No setup: drawFloat is not payable, so the refusal holds in every state.
rule rvMvDrawFloatRefusesACallWithEther(env e, uint256 amount) {
    bool noEther = mvDrawSendsNoEther(e);

    _MetaVifi.drawFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "a draw that sends ether is refused");
}
