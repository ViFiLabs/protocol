// The vpAMM pool's own round trip on v4's swap step. Own file: the only rule on v4's step pricing.

methods {
    function computeSwapStep(uint160, uint160, uint128, int256, uint24) external
        returns (uint160, uint256, uint256, uint256) envfree;
}

// MV-HL-310: at fee zero, buying back the RT sold costs at least the sale's proceeds.
rule hlMvABuyBackOfTheRtASaleSoldCostsAtLeastItsProceeds(uint160 priceBefore, uint160 saleTarget,
    uint160 buyTarget, uint128 liquidity, uint256 sold, uint256 bought) {
    uint160 priceAfter; uint256 saleIn; uint256 proceeds; uint256 saleFee;
    priceAfter, saleIn, proceeds, saleFee = computeSwapStep(priceBefore, saleTarget, liquidity,
        require_int256(0 - sold), 0);
    require(saleIn == sold, "SCOPE: the sale fills within one step");
    require((priceBefore >= saleTarget) != (priceAfter >= buyTarget),
        "SCOPE: the buy-back runs the other way from the sale");
    uint160 priceBack; uint256 cost; uint256 got; uint256 buyFee;
    priceBack, cost, got, buyFee = computeSwapStep(priceAfter, buyTarget, liquidity, require_int256(bought), 0);
    require(got == bought, "SCOPE: the buy-back fills within one step");
    assert(bought >= sold => cost >= proceeds, "a buy-back of at least u RT costs the sale's FT");
}
