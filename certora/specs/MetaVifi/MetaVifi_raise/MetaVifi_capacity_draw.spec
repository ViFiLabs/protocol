// The vault can draw the whole ceiling while idle USDC covers it. Own file: by topic only; it could join capacity_draw_reach.

import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
import "../setup/depth/MetaVifi_capacity_draw_definitions.spec";

// The vault's draw of the whole ceiling the core's draw view announces, on the core's two currency floor, whose venue
// library runs as code.

// The venues' value the core's residual reads take, one answer for the whole rule.
persistent ghost uint128 ghostMvDrawVenueValue128;

// SAFE: the rule and its call read the venues' value in one state
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostMvDrawVenueValue128;
}

// --- reverts ---

// MV-RV-159: the vault can draw the whole float the draw ceiling announces while the core's idle USDC covers it.
rule rvMvAVaultDrawOfTheWholeCeilingGoesThrough(env e) {
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    uint256 cap = _MetaVifi.maxDraw(e);
    bool covered = mvDrawOfTheCeilingCovered(e, cap);

    _MetaVifi.drawFloat@withrevert(e, cap);
    bool reverted = lastReverted;

    assert(covered => !reverted, "a draw of the announced ceiling goes through while idle USDC covers it");
}
