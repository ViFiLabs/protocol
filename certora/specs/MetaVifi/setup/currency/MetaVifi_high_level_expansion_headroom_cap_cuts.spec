// The expansion headroom floor's sizing steps: lambda free, fundedR within its proved cap; its spec imports it.

methods {
    // SAFE: lambda answered by any value, the code's among them
    function CoreLib.lambda(DataTypes.Currency storage c, uint256 rate) internal returns (uint256)
        => lambdaAnyCVL();
    // SAFE: fundedR answered by any value hlMvMintRedemptionLegCappedByHeadroom allows, the code's among them
    function CoreLib.fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal returns (uint256)
        => fundedRCapCVL(deltaU, lam);
}

function lambdaAnyCVL() returns uint256 {
    uint256 lam;
    return lam;
}

function fundedRCapCVL(uint256 deltaU, uint256 lam) returns uint256 {
    uint256 funded;
    require(funded <= deltaU + (to_mathint(lam) > WAD_MV_CVL() ? MV_HEADROOM() * USDC_TO_WAD_MV_CVL() : 0),
        "PROVED: hlMvMintRedemptionLegCappedByHeadroom");
    return funded;
}
