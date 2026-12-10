// ExitMath's real optimalR at the single contraction point, one FT out. Own file: one ground lemma.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16: at the contraction point, ExitMath sizes one FT's exit at 716614711610956 redemption tokens.
rule exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize() {
    assert(optimalR(1000000000000000000, 49999999999999999999999, 3322499999999999999999992, 1329000000000000000000)
        == 716614711610956, "the real library sizes one FT's exit at the point at 716614711610956 redemption tokens");
}
