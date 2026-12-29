// ExitMath's real optimalR for the fiat a 1,000 USDC purchase buys after a 5% rate rise. Own file: one ground lemma.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16g: after a 1,000 USDC purchase, ExitMath sizes the buyer's whole exit at 1041.36 redemption tokens.
rule exitMathOptimalRAfterAPurchaseOf1000UsdcIsTheCodesSize() {
    assert(optimalR(1454640015174399042894059, 50950476190476190475573, 3260519084825600957128089,
        1331541217522150360785) == 1041356503606462439128,
        "the real library returns 1041356503606462439128 for the fiat the purchase gives");
}
