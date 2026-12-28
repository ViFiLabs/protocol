// ExitMath at one genesis point, before and after a parity expansion. Own file: one point, not the general claim.

import "../setup/math/MetaVifi_exitmath_capacity_point_lemma_definitions.spec";

// --- high_level ---

// MV-HL-104: right after registration, a parity expansion raises the exit size by exactly its RT.
// NOTE: After-states worked out by hand, no expansion run: 1000 and 1e6 dollars net, FT at pR, RT sold on the curve.
rule exitMathAParityExpansionAtTheGenesisPointRaisesTheExitByItsRt() {
    uint256 before = optimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000);
    uint256 afterSmall = optimalR(15348647058823529411814731, 50999999999999999977846, 3257352941176470588185269,
        1329000000000000000000);
    uint256 afterLarge = optimalR(1346118785714285714285782104, 1049999999999999999977846,
        158214285714285714217896, 1329000000000000000000);
    assert(afterSmall == before + 10^21, "1000 dollars raise the exit sizing by its 1000 RT");
    assert(afterLarge == before + 10^24, "1e6 dollars raise the exit sizing by its 1e6 RT");
}
