// The expansion headroom row's two sizing steps answered by their proved step rules; its over-steps runner imports it.

// UNSAFE: expansion swaps with an OTC desk forward fill are unchecked; no path of this row runs the fill's booking
methods {
    // SAFE: lambda answered by any rate hlMvTheFundingRateAtOrBelowOracleRateIsAtMostOne allows, the code's among them
    function CoreLib.lambda(DataTypes.Currency storage c, uint256 rate) internal returns (uint256)
        => lambdaStepCVL(ghostMvCurrencyIdOne, rate);
    // SAFE: fundedR answered by any value hlMvTheFundedRedemptionAtMostOneFundsNoSubsidy allows, the code's among them
    function CoreLib.fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal returns (uint256)
        => fundedRStepCVL(deltaU, lam);
}

function lambdaStepCVL(bytes32 id, uint256 rate) returns uint256 {
    uint256 lam;
    require(id == ghostMvCurrencyIdOne && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        <= rate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt] => to_mathint(lam) <= WAD_MV_CVL(),
        "PROVED: hlMvTheFundingRateAtOrBelowOracleRateIsAtMostOne");
    return lam;
}

function fundedRStepCVL(uint256 deltaU, uint256 lam) returns uint256 {
    uint256 funded;
    require(to_mathint(lam) <= WAD_MV_CVL() => funded <= deltaU,
        "PROVED: hlMvTheFundedRedemptionAtMostOneFundsNoSubsidy");
    return funded;
}
