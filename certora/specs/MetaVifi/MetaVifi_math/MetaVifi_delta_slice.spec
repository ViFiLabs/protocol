// Each vpAMM position move leaves the protocol's open pool balances. Own file: it runs on the airlock delta harness alone.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/math/MetaVifi_delta_slice_definitions.spec";

// MV-HL-161: opening the vpAMM pool leaves both of the protocol's open PoolManager balances unchanged.
// UNSAFE: a harness copy of AirlockLib's private genesis deposit stands in for the library's
rule hlMvOpeningTheVpammPositionSettlesBothLegs(env e, bytes32 id, uint256 ftLeg, uint256 rtLeg) {
    requireAirlockDeltaPoolManagerApart();
    address pm = _AirlockDelta.poolManagerAddress();
    address leg0 = _AirlockDelta.vpammLeg0Of(id);
    address leg1 = _AirlockDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1];

    _AirlockDelta.mintvpAMM(e, id, ftLeg, rtLeg);

    assert(ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1] == open1Before,
        "the opening pays the PoolManager both legs it charged, in full");
}

// MV-HL-162: adding to the vpAMM position leaves both of the protocol's open PoolManager balances unchanged.
rule hlMvAddingVpammDepthSettlesBothLegs(env e, bytes32 id, uint256 rIn, uint256 fIn) {
    requireAirlockDeltaPoolManagerApart();
    address pm = _AirlockDelta.poolManagerAddress();
    address leg0 = _AirlockDelta.vpammLeg0Of(id);
    address leg1 = _AirlockDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1];

    _AirlockDelta.pushvpAMM(e, id, rIn, fIn);

    assert(ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1] == open1Before,
        "the top-up pays the PoolManager both legs it charged, in full");
}

// MV-HL-163: a pull from the vpAMM position leaves both of the protocol's open PoolManager balances unchanged.
rule hlMvPullingFromTheVpammSettlesBothLegs(env e, bytes32 id, uint256 rWanted) {
    requireAirlockDeltaPoolManagerApart();
    address pm = _AirlockDelta.poolManagerAddress();
    address leg0 = _AirlockDelta.vpammLeg0Of(id);
    address leg1 = _AirlockDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1];

    _AirlockDelta.pullvpAMM(e, id, rWanted);

    assert(ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1] == open1Before,
        "the pull takes both legs the PoolManager credits, in full");
}

// MV-HL-164: a depth removal leaves both of the protocol's open PoolManager balances unchanged.
rule hlMvRemovingDepthSettlesBothLegs(env e, bytes32 id, uint256 rOut) {
    requireAirlockDeltaPoolManagerApart();
    address pm = _AirlockDelta.poolManagerAddress();
    address leg0 = _AirlockDelta.vpammLeg0Of(id);
    address leg1 = _AirlockDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1];

    _AirlockDelta.removeDepth(e, id, rOut);

    assert(ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_AirlockDelta][leg1] == open1Before,
        "whatever the removal pulls from the pool, it takes in full");
}
