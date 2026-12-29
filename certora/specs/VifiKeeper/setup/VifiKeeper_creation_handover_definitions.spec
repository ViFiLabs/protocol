// The record of what createCurrency hands its creation step, for the handover spec, which imports this file.

import "VifiKeeper_base.spec";
import "VifiKeeper_solo.spec";
import "VifiKeeper_properties_definitions.spec";
import "VifiKeeper_writedown_escrow.spec";

methods {
    // SCOPE: recorded here, not run; its own rules read tokens, core calls, allowances, NAV; hooks at short inputs only
    function VifiKeeper._createCurrency(ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit)
        internal returns (bytes32) => vkRecordCreationStepCVL(p, permit);
}

// A count of the step's calls, the id the step answers, and the fields of its last call.
persistent ghost mathint ghostVkCreationSteps;

persistent ghost bytes32 ghostVkCreationStepId;

persistent ghost mapping(mathint => address) ghostVkCreationStepAddress;

persistent ghost mapping(mathint => mathint) ghostVkCreationStepNumber;

function vkRecordCreationStepCVL(ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) returns bytes32 {
    ghostVkCreationSteps = ghostVkCreationSteps + 1;
    ghostVkCreationStepAddress[1] = p.rwaFiat;
    ghostVkCreationStepAddress[2] = p.rateSource;
    ghostVkCreationStepAddress[3] = p.issuer;
    ghostVkCreationStepAddress[4] = p.ssammHook;
    ghostVkCreationStepAddress[5] = p.varqHook;
    ghostVkCreationStepNumber[1] = p.provision;
    ghostVkCreationStepNumber[2] = p.premium;
    ghostVkCreationStepNumber[3] = p.buffer;
    ghostVkCreationStepNumber[4] = p.gamma;
    ghostVkCreationStepNumber[5] = p.thetaMin;
    ghostVkCreationStepNumber[6] = p.alphaBps;
    ghostVkCreationStepNumber[7] = p.ssammA;
    ghostVkCreationStepNumber[8] = p.ssammFee;
    ghostVkCreationStepNumber[9] = p.vpammFee;
    ghostVkCreationStepNumber[10] = p.vpammTickSpacing;
    ghostVkCreationStepNumber[11] = permit.usdcAmount;
    ghostVkCreationStepNumber[12] = permit.rwaAmount;
    ghostVkCreationStepNumber[13] = permit.nonce;
    ghostVkCreationStepNumber[14] = permit.deadline;
    return ghostVkCreationStepId;
}

// Whether the latest step was handed the currency parameters p, its name aside.
definition VK_STEP_TOOK_PARAMS(ViFiFactory.CurrencyParams p) returns bool =
    ghostVkCreationStepAddress[1] == p.rwaFiat && ghostVkCreationStepAddress[2] == p.rateSource
    && ghostVkCreationStepAddress[3] == p.issuer && ghostVkCreationStepAddress[4] == p.ssammHook
    && ghostVkCreationStepAddress[5] == p.varqHook && ghostVkCreationStepNumber[1] == to_mathint(p.provision)
    && ghostVkCreationStepNumber[2] == to_mathint(p.premium) && ghostVkCreationStepNumber[3] == to_mathint(p.buffer)
    && ghostVkCreationStepNumber[4] == to_mathint(p.gamma) && ghostVkCreationStepNumber[5] == to_mathint(p.thetaMin)
    && ghostVkCreationStepNumber[6] == to_mathint(p.alphaBps) && ghostVkCreationStepNumber[7] == to_mathint(p.ssammA)
    && ghostVkCreationStepNumber[8] == to_mathint(p.ssammFee) && ghostVkCreationStepNumber[9] == to_mathint(p.vpammFee)
    && ghostVkCreationStepNumber[10] == to_mathint(p.vpammTickSpacing);

// Whether the latest step was handed the Issuer's permit, its signature aside.
definition VK_STEP_TOOK_PERMIT(VifiKeeper.IssuerPermit permit) returns bool =
    ghostVkCreationStepNumber[11] == to_mathint(permit.usdcAmount)
    && ghostVkCreationStepNumber[12] == to_mathint(permit.rwaAmount)
    && ghostVkCreationStepNumber[13] == to_mathint(permit.nonce)
    && ghostVkCreationStepNumber[14] == to_mathint(permit.deadline);
