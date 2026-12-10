// A deposit that zeroes a venue's watermark costs the float at least both. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// --- unit_tests ---

// MV-UT-171: a deposit that zeroes a venue's watermark costs the float at least the deposit plus that watermark.
rule utMvADepositThatZeroesAWatermarkCostsTheFloatTheDepositAndTheWatermark(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint floatBefore = ghostMvAU256;

    _MetaVifi.deployIdle(e, venue, amount);

    assert(ghostMvAycMarked256[venue] == 0 => floatBefore - ghostMvAU256 >= amount + markedBefore,
        "a deposit that floors its venue's watermark at zero books the old watermark and the deposit as friction");
}
