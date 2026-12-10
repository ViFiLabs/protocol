import "../setup/math/MetaVifi_rho_point_definitions.spec";

methods {
    function rhoAt(uint160) external returns (uint256) envfree;
}

// --- unit_tests ---

// MV-UT-140: rho never reads above the pool's own price of FT per RT, at one pool price with FT as currency0.
rule utMvRhoNeverReadsAboveThePoolsPriceAtOnePoint() {
    uint160 sqrtPrice = require_uint160(RHO_POINT_SQRT_PRICE_MV_CVL());

    mathint rho = rhoAt(sqrtPrice);

    assert(rho * sqrtPrice * sqrtPrice <= 10^18 * 2^192, "rho never reads above the pool's own price");
}

// MV-UT-140d: rho reads at most one wei above the pool's own price, at one pool price with FT as currency0.
// NOTE: The rule above's bound with one wei of tolerance: the code rounds rho up, so it can read one wei above.
rule utMvRhoReadsAtMostOneWeiAboveThePoolsPriceAtOnePoint() {
    uint160 sqrtPrice = require_uint160(RHO_POINT_SQRT_PRICE_MV_CVL());

    mathint rho = rhoAt(sqrtPrice);

    assert((rho - 1) * sqrtPrice * sqrtPrice <= 10^18 * 2^192, "rho reads at most one wei above the pool's price");
}
