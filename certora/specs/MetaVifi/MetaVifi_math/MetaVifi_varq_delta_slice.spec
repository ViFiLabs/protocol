// A pool sale or buy of RT leaves the protocol's open pool balances. Own file: it runs on the VARQ delta harness alone.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/math/MetaVifi_varq_delta_slice_definitions.spec";

// MV-HL-165: a vpAMM sale of RT leaves both of the protocol's open PoolManager balances unchanged.
rule hlMvSellingRedemptionOnTheVpammSettlesBothLegs(env e, bytes32 id, uint256 rIn) {
    requireVarqDeltaKeyMatchesTokens(id);
    requireVarqDeltaPoolManagerApart();
    address pm = _VarqDelta.poolManagerAddress();
    address leg0 = _VarqDelta.vpammLeg0Of(id);
    address leg1 = _VarqDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg1];

    _VarqDelta.swapRForF(e, id, rIn);

    assert(ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg1] == open1Before,
        "the sale pays its tokens in and takes its output, in full");
}

// MV-HL-166: a vpAMM buy of RT leaves both of the protocol's open PoolManager balances unchanged.
rule hlMvBuyingRedemptionOnTheVpammSettlesBothLegs(env e, bytes32 id, uint256 rOut, uint256 maxFIn) {
    requireVarqDeltaKeyMatchesTokens(id);
    requireVarqDeltaPoolManagerApart();
    address pm = _VarqDelta.poolManagerAddress();
    address leg0 = _VarqDelta.vpammLeg0Of(id);
    address leg1 = _VarqDelta.vpammLeg1Of(id);
    mathint open0Before = ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg0];
    mathint open1Before = ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg1];

    _VarqDelta.swapFForRExactOut(e, id, rOut, maxFIn);

    assert(ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg0] == open0Before
        && ghostPoolManagerCurrencyDelta[pm][_VarqDelta][leg1] == open1Before,
        "the purchase pays its charge and takes its tokens, in full");
}
