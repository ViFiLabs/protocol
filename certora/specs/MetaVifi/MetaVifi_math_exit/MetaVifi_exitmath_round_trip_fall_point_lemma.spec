// ExitMath's real optimalR for the fiat a 50,500 USDC purchase buys after a 10% rate fall. Own file: one ground lemma.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16h: after a 50,500 USDC purchase, ExitMath sizes the buyer's whole exit at 50664.76 redemption tokens.
rule exitMathOptimalRAfterAPurchaseOf50500UsdcIsTheCodesSize() {
    assert(optimalR(62036854731582932305283387, 105954555555555555550332, 1567889168417067694738760,
        1196100000000000000062) == 50664761046271094954509,
        "the real library returns 50664761046271094954509 for the fiat the purchase gives");
}
