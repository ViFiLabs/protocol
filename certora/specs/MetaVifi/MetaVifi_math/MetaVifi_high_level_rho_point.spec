import "../setup/math/MetaVifi_rho_point_definitions.spec";

methods {
    function rhoAt(uint160) external returns (uint256) envfree;
}

// --- high_level ---

// MV-HL-250d: at one pool price, rho reads at most one wei above the pool's own price.
// NOTE: The pool's price with one wei of tolerance: the code rounds rho up, so it can read one wei above it.
rule hlMvRhoReadsAtMostOneWeiAboveThePoolsPriceAtOnePoint() {
    uint160 sqrtPrice = require_uint160(RHO_POINT_SQRT_PRICE_MV_CVL());

    mathint rho = rhoAt(sqrtPrice);

    assert((rho - 1) * sqrtPrice * sqrtPrice <= 10^18 * 2^192, "rho reads at most one wei above the pool's price");
}
