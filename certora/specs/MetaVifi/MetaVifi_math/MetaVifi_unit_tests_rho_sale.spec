// A token sale's pool price and the rho a termination's lock reads. Own file: it runs on the core library's rho harness alone.

methods {
    function rhoAt(uint160) external returns (uint256) envfree;
}

// The vpAMM pool's sqrt price range, TickMath's MIN_SQRT_PRICE and MAX_SQRT_PRICE, which slot0 never leaves.
definition RHO_SALE_MIN_SQRT_PRICE_MV_CVL() returns mathint = 4295128739;
definition RHO_SALE_MAX_SQRT_PRICE_MV_CVL() returns mathint = 1461446703485210103287273052203988822378723970342;

// Two slot0 prices in the pool's range, the second above the first, as RT sold into the pool leaves it with FT as
// currency0.
function requireAnRtSalesTwoPrices(uint160 before, uint160 after) {
    require(RHO_SALE_MIN_SQRT_PRICE_MV_CVL() <= to_mathint(before)
        && to_mathint(after) < RHO_SALE_MAX_SQRT_PRICE_MV_CVL(), "SCOPE: slot0's sqrt price stays in TickMath's range");
    require(before < after, "SCOPE: the price after an RT sale into the pool, FT as currency0, is the higher");
}

// --- unit_tests ---

// MV-UT-156: a pool price an RT sale moves to never lowers the rho a termination's lock reads.
rule utMvAPoolPriceAnRtSaleMovesToNeverLowersTheLocksRho(uint160 before, uint160 after) {
    requireAnRtSalesTwoPrices(before, after);

    mathint rhoBefore = rhoAt(before);
    mathint rhoAfter = rhoAt(after);

    assert(rhoAfter >= rhoBefore, "the rho the lock reads does not fall with the sale's price");
}

// --- reachability ---

// MV-RC-80: a pool price an RT sale moves to can lower the rho a termination's lock reads.
rule rcMvAPoolPriceAnRtSaleMovesToCanLowerTheLocksRho(uint160 before, uint160 after) {
    requireAnRtSalesTwoPrices(before, after);

    mathint rhoBefore = rhoAt(before);
    mathint rhoAfter = rhoAt(after);

    satisfy(rhoAfter < rhoBefore, "the sale's price can leave the lock a lower rho");
}
