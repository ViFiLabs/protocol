// The currency's own vpAMM pool, for the depth slice's pull for the rest: its key's mirrors and the starting premise.

import "MetaVifi_depth_slice_definitions.spec";

methods {
    function _AirlockDepth.poolManagerOf() external returns (address) envfree;
    function _AirlockDepth.vpammCurrency0Of(bytes32) external returns (address) envfree;
    function _AirlockDepth.vpammCurrency1Of(bytes32) external returns (address) envfree;
    function _AirlockDepth.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
}

// The vpAMM key's fee, tick spacing and hook, per currency.
persistent ghost mapping(bytes32 => uint24) ghostDepthPullFee24 {
    init_state axiom forall bytes32 id. ghostDepthPullFee24[id] == 0;
}

hook Sload uint24 val _AirlockDepth.currencies[KEY bytes32 id].vpammKey.fee {
    require(ghostDepthPullFee24[id] == val, "SAFE: binds the read to the vpAMM key's fee");
}

hook Sstore _AirlockDepth.currencies[KEY bytes32 id].vpammKey.fee uint24 val {
    ghostDepthPullFee24[id] = val;
}

persistent ghost mapping(bytes32 => int24) ghostDepthPullTickSpacing24 {
    init_state axiom forall bytes32 id. ghostDepthPullTickSpacing24[id] == 0;
}

hook Sload int24 val _AirlockDepth.currencies[KEY bytes32 id].vpammKey.tickSpacing {
    require(ghostDepthPullTickSpacing24[id] == val, "SAFE: binds the read to the vpAMM key's tick spacing");
}

hook Sstore _AirlockDepth.currencies[KEY bytes32 id].vpammKey.tickSpacing int24 val {
    ghostDepthPullTickSpacing24[id] = val;
}

persistent ghost mapping(bytes32 => address) ghostDepthPullHook {
    init_state axiom forall bytes32 id. ghostDepthPullHook[id] == 0;
}

hook Sload address val _AirlockDepth.currencies[KEY bytes32 id].vpammKey.hooks {
    require(ghostDepthPullHook[id] == val, "SAFE: binds the read to the vpAMM key's hook");
}

hook Sstore _AirlockDepth.currencies[KEY bytes32 id].vpammKey.hooks address val {
    ghostDepthPullHook[id] = val;
}

// The currency's own vpAMM pool: FT and RT as its key, and a removal paid its own legs with no fee on top.
function mvPullRestPoolOfTheCurrency(bytes32 id) {
    address ft = _AirlockDepth.fiatTokenOf(id);
    address rt = _AirlockDepth.redemptionTokenOf(id);
    address currency0 = _AirlockDepth.vpammCurrency0Of(id);
    address currency1 = _AirlockDepth.vpammCurrency1Of(id);
    require(currency0 < currency1 && (_AirlockDepth.ftIsCurrency0Of(id)
        ? currency0 == ft && currency1 == rt
        : currency0 == rt && currency1 == ft),
        "SCOPE: FT and RT as the vpAMM key's two currencies, sorted as registration demands");
    setupPoolManagerVpammPool(_AirlockDepth.poolManagerOf(), currency0, currency1,
        ghostDepthPullFee24[id], ghostDepthPullTickSpacing24[id], ghostDepthPullHook[id]);
}
