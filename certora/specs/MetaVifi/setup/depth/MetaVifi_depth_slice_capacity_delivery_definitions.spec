// The pool price range where the removal's balanced pull floors under one raw unit of USDC.

// The pool price keeps the pull's floor under 10^12 RT wei: FT first, under (sqrtP - lower) / 2^96 + 1; FT second,
// under 2^96 / sqrtP plus the liquidity intermediate's floor, below 300 wei for any ask under 2^128.
function mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(bytes32 id) {
    address manager = _AirlockDepth.poolManagerOf();
    bytes32 pid = ghostPoolManagerPoolId(_AirlockDepth.vpammCurrency0Of(id), _AirlockDepth.vpammCurrency1Of(id),
        _AirlockDepth.vpammFeeOf(id), _AirlockDepth.vpammTickSpacingOf(id), _AirlockDepth.vpammHooksOf(id));
    mathint sqrtP = ghostPoolManagerSqrtPriceX96[manager][pid];
    require(_AirlockDepth.ftIsCurrency0Of(id)
        ? sqrtP <= (10 ^ 12 - 2) * 2 ^ 96
        : sqrtP * (10 ^ 12 - 300) >= 2 ^ 96,
        "SCOPE: a pool price whose balanced pull floors under one raw unit of USDC, the range the fix holds in");
}
