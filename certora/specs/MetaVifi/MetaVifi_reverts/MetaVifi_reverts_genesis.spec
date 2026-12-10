// When a currency registration is refused. Own file: its run file adds the genesis setup.

// --- reverts ---

// MV-RV-112: a currency registration is refused for any caller but the factory.
rule rvMvRegisterCurrencyRefusesACallerOtherThanTheFactory(env e, bytes32 id, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    address factoryBefore = ghostMvFactory;

    _MetaVifi.registerCurrency@withrevert(e, id, c, g, thetaMin);
    bool reverted = lastReverted;

    assert(e.msg.sender != factoryBefore => reverted, "only the factory registers a currency");
}

// MV-RV-113: a currency registration is refused while the protocol is paused.
rule rvMvRegisterCurrencyRefusesWhileTheProtocolIsPaused(env e, bytes32 id, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    bool paused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256;

    _MetaVifi.registerCurrency@withrevert(e, id, c, g, thetaMin);
    bool reverted = lastReverted;

    assert(paused => reverted, "no currency is registered during a protocol pause");
}

// MV-RV-114: a currency registration is refused for an id already registered.
rule rvMvRegisterCurrencyRefusesARegisteredId(env e, bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    bool registered = ghostMvCurrencyFt[id] != 0;

    _MetaVifi.registerCurrency@withrevert(e, id, c, g, thetaMin);
    bool reverted = lastReverted;

    assert(registered => reverted, "no id is registered twice");
}

// MV-RV-115: a currency registration is refused for a theta floor below the protocol's lowest admitted floor.
rule rvMvRegisterCurrencyRefusesAThetaFloorBelowTheCoreBound(env e, bytes32 id, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    bool belowBound = thetaMin < _MetaVifi.thetaMinFloor();

    _MetaVifi.registerCurrency@withrevert(e, id, c, g, thetaMin);
    bool reverted = lastReverted;

    assert(belowBound => reverted, "no currency is registered with a theta floor below the core's bound");
}
