// ExitMath's real optimalR for all circulating fiat, before and after one purchase. Own file: two ground lemmas.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16i: after a registration, ExitMath sizes the exit of all circulating fiat at 9884.03 tokens.
rule exitMathSizesTheCirculatingExitAtRegistration() {
    assert(optimalR(13954500000000000000000001, 49999999999999999978179, 3322499999999999999999995,
        1329000000000000000000) == 9884033678782713277007,
        "the real library returns 9884033678782713277007 against the core's own pool position");
}

// MV-HL-16j: after a 1,000 USDC purchase, ExitMath sizes that exit at 10882.03 tokens.
rule exitMathSizesTheCirculatingExitAfterAPurchase() {
    assert(optimalR(15345861314482920898858788, 50997999999999999978179, 3257480685517079101141208,
        1329000000000000000000) == 10882033678782713276983,
        "the real library returns 10882033678782713276983 once the purchase has moved the pool");
}
