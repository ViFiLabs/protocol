// When the mark and termination calls refuse. Own file: its run file adds the mark scene's setup.

import "../setup/core/MetaVifi_reverts_definitions.spec";

// --- reverts ---

// MV-RV-51: a yield mark is refused for any caller but the keeper.
rule rvMvMarkYieldRefusesACallerOtherThanTheKeeper(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.markYield@withrevert(e);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper marks the yield");
}

// MV-RV-52: a loss realization is refused for any caller but the keeper.
rule rvMvRealizeForLossRefusesACallerOtherThanTheKeeper(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.realizeForLoss@withrevert(e);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper realizes a loss");
}

// MV-RV-53: a declared termination is refused for any caller but the keeper.
rule rvMvDeclareTerminationRefusesACallerOtherThanTheKeeper(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper declares a termination");
}

// MV-RV-54: an enforced termination is refused for any caller but the keeper.
rule rvMvEnforceTerminationRefusesACallerOtherThanTheKeeper(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.enforceTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper enforces a termination");
}

// MV-RV-55: an enforced termination is refused while the protocol or that currency is paused.
rule rvMvEnforceTerminationRefusesWhilePaused(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.enforceTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(paused => reverted, "no termination is enforced during a pause");
}

// MV-RV-56: a declared termination is refused for a currency already terminated.
rule rvMvDeclareTerminationRefusesATerminatedCurrency(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency is not declared closed again");
}

// MV-RV-57: an enforced termination is refused for a currency already terminated.
rule rvMvEnforceTerminationRefusesATerminatedCurrency(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.enforceTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's termination is not enforced again");
}

// MV-RV-70: a declared termination is refused for a currency the Guardian has not co-signed.
rule rvMvDeclareTerminationRefusesAnUncosignedCurrency(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool uncosigned = VALID_CURRENCY(id) && ghostMvOneCosignedAtOf256 == 0;

    _MetaVifi.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(uncosigned => reverted, "only a co-signed currency is declared terminated");
}

// MV-RV-108: a yield mark is refused while a protocol function is running.
rule rvMvMarkYieldRefusesInsideACoreDoor(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.markYield@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no yield is marked while a core door is still running");
}

// MV-RV-109: a loss realization is refused while a protocol function is running.
rule rvMvRealizeForLossRefusesInsideACoreDoor(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.realizeForLoss@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no loss is realized while a core door is still running");
}

// MV-RV-110: a declared termination is refused while a protocol function is running.
rule rvMvDeclareTerminationRefusesInsideACoreDoor(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted, "no currency is declared closed while a core door is still running");
}

// MV-RV-111: an enforced termination is refused while a protocol function is running.
rule rvMvEnforceTerminationRefusesInsideACoreDoor(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.enforceTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted, "no termination is enforced while a core door is still running");
}
