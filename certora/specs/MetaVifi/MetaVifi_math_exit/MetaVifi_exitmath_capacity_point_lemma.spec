// ExitMath's real optimalR at the genesis capacity point, at rest and one RT on. Own file: two ground lemmas.

import "../setup/math/MetaVifi_exitmath_capacity_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-16a: at the genesis point, ExitMath sizes its circulating fiat's exit at 9884033678782713277022 RT wei.
rule exitMathSizesTheGenesisPointExitAtRest() {
    assert(optimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022,
        "the library sizes the genesis exit at 9884033678782713277022");
}

// MV-HL-16b: with one RT sold at the genesis point, ExitMath sizes that exit at 9884105752808818646872 RT wei.
rule exitMathSizesTheGenesisPointExitOneRtSold() {
    assert(optimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872,
        "the library sizes the exit one RT on at 9884105752808818646872");
}
