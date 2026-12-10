// At the print pool, an exit lands within one wei of its exact root. Own file: its own print pool definitions file.

import "../setup/math/MetaVifi_exitmath_print_pool_lemmas_definitions.spec";

// --- high_level ---

// MV-HL-80: at the print point's pool, ExitMath sizes an exit under two wei short of its exact root.
// NOTE: On the math slice: ExitMath's own body, with OZ's mulDiv and sqrt at the slice's SAFE floor summaries. The
// pool's reserves and the rate stay at the print point's; the fiat is free. Two wei, not one: the root's rounded-up
// shifted denominator can land it one wei under the floor of the exact root (a recomputed case, exitF near 2.08e46).
rule exitMathSizesUnderTwoWeiShortOfTheRootAtThePrintPool(env e, uint256 exitF) {
    mathint x = _MetaVifiMath.optimalR(e, exitF, XR_AT_THE_PRINT_POOL(), YF_AT_THE_PRINT_POOL(),
        PR_AT_THE_PRINT_POOL());

    assert(EXIT_ROOT_SIDE_AT_THE_PRINT_POOL(x + 2, exitF) >= 0,
        "two more redemption token wei reach the exit's exact root");
}

// MV-HL-82: at the print point's pool, ExitMath sizes an exit under one wei past its exact root.
// NOTE: On the math slice: ExitMath's own body, with OZ's mulDiv and sqrt at the slice's SAFE floor summaries. The
// pool's reserves and the rate stay at the print point's; the fiat is free.
rule exitMathSizesUnderOneWeiPastTheRootAtThePrintPool(env e, uint256 exitF) {
    mathint x = _MetaVifiMath.optimalR(e, exitF, XR_AT_THE_PRINT_POOL(), YF_AT_THE_PRINT_POOL(),
        PR_AT_THE_PRINT_POOL());

    assert(EXIT_ROOT_SIDE_AT_THE_PRINT_POOL(x - 1, exitF) < 0,
        "one redemption token wei less sits below the exit's exact root");
}
