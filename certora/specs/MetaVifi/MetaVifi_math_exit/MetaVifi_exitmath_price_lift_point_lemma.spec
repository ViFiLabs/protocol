// ExitMath's real optimalR for 1,000,000 fiat tokens after one caller's price lift. Own file: one ground lemma.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16k: after a price lift, ExitMath sizes a 1,000,000 fiat token exit at 716.10 redemption tokens.
rule exitMathOptimalRForAMillionFiatTokensIsTheCodesSize() {
    assert(optimalR(1000000000000000000000000, 49984592373000000000333, 3323524152409316277952856,
        1329000000000000000000) == 716097752616270150419,
        "the real library returns 716097752616270150419 at the pool those trades leave");
}
