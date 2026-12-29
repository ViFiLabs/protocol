// A registered currency's vpAMM key, and the pool prices where the removal's balanced pull floors under one USDC unit.

// The currency's vpAMM key: its FT and RT, sorted, in the order ftIsCurrency0 names, the tick spacing whose full range
// ends at the two ticks the rules price, and a hook that takes no part of a removal's legs.
function mvRequireTheCurrencysOwnVpammKey(bytes32 id) {
    setupPoolManager(_AirlockDepth.poolManagerOf());
    address ft = _AirlockDepth.fiatTokenOf(id);
    address rt = _AirlockDepth.redemptionTokenOf(id);
    address currency0 = _AirlockDepth.vpammCurrency0Of(id);
    address currency1 = _AirlockDepth.vpammCurrency1Of(id);
    require(currency0 < currency1 && (_AirlockDepth.ftIsCurrency0Of(id)
        ? currency0 == ft && currency1 == rt
        : currency0 == rt && currency1 == ft),
        "SCOPE: FT and RT as the vpAMM key's two currencies, sorted as registration demands");
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(_AirlockDepth.vpammTickSpacingOf(id) == 60
        && !PM_HOOK_RETURNS_LIQUIDITY_DELTA(_AirlockDepth.vpammHooksOf(id)),
        "SCOPE: the config's tick spacing, and a hook that returns no liquidity delta");
}

// The currency's vpAMM pool as the deployment runs it, so a removal is paid its own legs and no fee on top.
function mvRequireTheCurrencysVpammPoolPaysNoFee(bytes32 id) {
    setupPoolManagerVpammPool(_AirlockDepth.poolManagerOf(), _AirlockDepth.vpammCurrency0Of(id),
        _AirlockDepth.vpammCurrency1Of(id), _AirlockDepth.vpammFeeOf(id), _AirlockDepth.vpammTickSpacingOf(id),
        _AirlockDepth.vpammHooksOf(id));
}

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
