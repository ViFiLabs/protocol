// ExitMath's real optimalR for all the fiat a new currency has in circulation. Own file: one ground lemma.

import "../setup/math/MetaVifi_exitmath_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16f: at the genesis books, ExitMath sizes the whole circulating fiat's exit at 9884.03 tokens.
rule exitMathOptimalRAtTheGenesisBooksIsTheCodesSize() {
    assert(optimalR(13954500000000000000000001, 50000000000000000000333, 3322500000000000000022149,
        1329000000000000000000) == 9884033678782713277319,
        "the real library returns 9884033678782713277319 for the fiat the Issuer holds after a registration");
}
