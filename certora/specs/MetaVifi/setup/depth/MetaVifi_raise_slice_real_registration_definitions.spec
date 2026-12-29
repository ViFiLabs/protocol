// The parts of a real registration a raise never reads, pinned so that the closing-order examples can happen.

import "./MetaVifi_raise_slice_closing_order_point_definitions.spec";

methods {
    function _MetaVifiRaise.poolManager() external returns (address) envfree;
    function _MetaVifiRaise.keeper() external returns (address) envfree;
    function _MetaVifiRaise.factory() external returns (address) envfree;
}

// The deployment's one rate source and one vpAMM hook, which the factory writes into every currency. The low fourteen
// bits of a hook's address are the permissions the factory demands of it: 0x28a8 vpAMM, 0x2a88 ssAMM, 0x2888 VARQ.
definition MV_REAL_RATE_SOURCE() returns address = 0xd0000001;
definition MV_REAL_VPAMM_HOOK() returns address = 0xd00028a8;

// One currency's registration at the client's config, its own hooks, Issuer and Issuer's token at given addresses.
function mvRaisePinTheRegistration(env e, bytes32 id, address rwaFiat, address issuer, address ssHook,
    address varqHook)
{
    DataTypes.Currency c = _MetaVifiRaise.currency(e, id);
    require(c.rateSource == MV_REAL_RATE_SOURCE() && c.rwaFiat == rwaFiat && c.issuer == issuer,
        "SCOPE: the rate source, the Issuer and the Issuer's token at given addresses, each its own");
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.tick_spacing, -)
    require(!c.ftIsCurrency0 && c.vpammKey.currency0 == c.rt && c.vpammKey.currency1 == c.ft && c.vpammKey.fee == 0
        && c.vpammKey.tickSpacing == 60 && c.vpammKey.hooks == MV_REAL_VPAMM_HOOK(),
        "SCOPE: the vpAMM key as the factory writes it, the RT sorted first");
    require(c.ssammKey.currency0 == c.ft && c.ssammKey.currency1 == rwaFiat && c.ssammKey.fee == 0
        && c.ssammKey.tickSpacing == 1 && c.ssammKey.hooks == ssHook,
        "SCOPE: the ssAMM key as the factory writes it, the FT sorted first");
    require(c.varqKey.currency0 == c.ft && c.varqKey.currency1 == _MetaVifiRaise.usdc() && c.varqKey.fee == 0
        && c.varqKey.tickSpacing == 1 && c.varqKey.hooks == varqHook,
        "SCOPE: the VARQ key as the factory writes it, the FT sorted first");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium)
    require(c.provision == 100000000000 && c.buffer == 500000000000000000 && c.premium == 66450000000000000000
        // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps, zk_oracle.genesis_rate)
        && c.gamma == 2000000000000000 && c.alphaBps == 10000 && c.genesisOr == 1329000000000000000000,
        "UNSAFE: only the client's 20 bps swap fee is checked, with the config's genesis fields");
}

// Both currencies' registrations, the core's roles, its venue's address and the keeper as the caller.
function mvRaisePinTheRealStart(env e) {
    mvRaisePinTheRegistration(e, _MetaVifiRaise.currencyAt(0), 0xa0000003, 0xa0000004, 0xa0002a88, 0xa0002888);
    mvRaisePinTheRegistration(e, _MetaVifiRaise.currencyAt(1), 0xb0000003, 0xb0000004, 0xb0002a88, 0xb0002888);
    require(_MetaVifiRaise.poolManager() == 0xd0000002 && _MetaVifiRaise.factory() == 0xd0000003
        && _MetaVifiRaise.keeper() == 0xd0000004 && _MetaVifiRaise.adapters(e, 0) == 0xd0000005,
        "SCOPE: the PoolManager, the factory, the keeper and the venue at given addresses, each its own");
    require(e.msg.sender == _MetaVifiRaise.keeper(), "SCOPE: the keeper calls, as realizeForLoss demands");
}

// The start before the first loss is raised: neither currency has a locked rate yet.
function setupMvClosingPointFromARealRegistration(env e) {
    setupMvClosingPoint(e);
    mvRaisePinTheRealStart(e);
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, _MetaVifiRaise.currencyAt(0));
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, _MetaVifiRaise.currencyAt(1));
    require(ca.lockedD == 0 && cb.lockedD == 0, "SCOPE: no locked rate, which only a close writes");
}

// What a close and its claim leave in the closed currency's token books, the live one's books as at the start, and the
// second raise one day after the first.
function mvRaisePinTheBooksBetweenTheLosses(env e) {
    mvRaisePinTheRealStart(e);
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, _MetaVifiRaise.currencyAt(0));
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, _MetaVifiRaise.currencyAt(1));
    require(ca.zR == 0 && ca.zF == 0 && ca.xR <= 10,
        "SCOPE: a close parks nothing and pools nothing but the raw units the pool's rounding keeps");
    require(cb.xR == 112592740681000000000001 && cb.zR == 0 && cb.zF == 363771051978986 && cb.lockedD == 0,
        "SCOPE: the live currency's token books as at the start, no locked rate");
    address venue = _MetaVifiRaise.adapters(e, 0);
    require(e.block.timestamp == 1795305601 && to_mathint(ghostWfVenuePriceTime[venue]) == to_mathint(e.block.timestamp)
        && ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)],
        "SCOPE: one day after the first raise, the venue answering at a price of this block");
}
