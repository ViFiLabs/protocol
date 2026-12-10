// The vault's draw of the whole announced ceiling can complete. Own file: by topic only; it could join capacity_draw.

import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";
import "../setup/depth/MetaVifi_capacity_draw_definitions.spec";

// The vault's draw of the whole announced ceiling can complete, on the same floor as the draw's revert rule.

// The venues' value the core's residual reads take, one answer for the whole rule.
persistent ghost uint128 ghostMvDrawReachVenueValue128;

// SCOPE: binds the venues' value to one answer for the run
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return ghostMvDrawReachVenueValue128;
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
