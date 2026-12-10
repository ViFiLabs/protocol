// The at-or-above headroom row's two sizing steps answered by their proved step rules; its spec imports it.

methods {
    // SAFE: lambda answered by any rate hlMvTheFundingRateAtOrAboveOracleRateIsAtLeastOne allows, the code's among them
    function CoreLib.lambda(DataTypes.Currency storage c, uint256 rate) internal returns (uint256)
        => lambdaAtOrAboveStepCVL(ghostMvCurrencyIdOne, rate);
    // SAFE: fundedR answered by any value hlMvTheFundedRedemptionAtLeastOneIsAtLeastTheDollars allows, the code's too
    function CoreLib.fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal returns (uint256)
        => fundedRAtOrAboveStepCVL(deltaU, lam);
}

function lambdaAtOrAboveStepCVL(bytes32 id, uint256 rate) returns uint256 {
    uint256 lam;
    require(id == ghostMvCurrencyIdOne && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        >= rate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt] => to_mathint(lam) >= WAD_MV_CVL(),
        "PROVED: hlMvTheFundingRateAtOrAboveOracleRateIsAtLeastOne");
    return lam;
}

function fundedRAtOrAboveStepCVL(uint256 deltaU, uint256 lam) returns uint256 {
    uint256 funded;
    require(to_mathint(lam) >= WAD_MV_CVL() => funded >= deltaU,
        "PROVED: hlMvTheFundedRedemptionAtLeastOneIsAtLeastTheDollars");
    return funded;
}
