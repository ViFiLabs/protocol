// A creation hands its inputs to one creation step and moves nothing outside it. Own file: it records the step.

import "setup/VifiKeeper_creation_handover_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// --- high_level ---

// VK-HL-75: creating a currency runs one creation step, on the inputs the caller gave.
// NOTE: The name and the signature are not compared; no assert on the step reads either.
rule hlVkCreateCurrencyHandsItsInputsToOneCreationStep(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit)
{
    setupVifiKeeper(e);

    mathint stepsBefore = ghostVkCreationSteps;

    bytes32 id = createCurrency(e, p, permit);

    assert(ghostVkCreationSteps == stepsBefore + 1, "one call runs one creation step");
    assert(VK_STEP_TOOK_PARAMS(p), "the step takes the currency parameters the caller gave");
    assert(VK_STEP_TOOK_PERMIT(permit), "the step takes the permit the caller gave");
    assert(id == ghostVkCreationStepId, "the caller is answered the id the step registered");
}

// VK-HL-76: creating a currency moves no token, allowance or protocol book outside its creation step.
rule hlVkCreateCurrencyMovesNothingOutsideItsCreationStep(env e, ViFiFactory.CurrencyParams p,
    VifiKeeper.IssuerPermit permit, address token, address holder, address spender, mathint door)
{
    setupVifiKeeper(e);

    mathint balanceBefore = ghostERC20Balances128[token][holder];
    mathint allowanceBefore = ghostERC20Allowances256[token][holder][spender];
    mathint callsBefore = ghostMvCvlDoorCalls[door];
    mathint claimsBefore = ghostVkEscrowClaims;
    mathint navBefore = MV_CVL_NAV_WAD();

    createCurrency(e, p, permit);

    assert(ghostERC20Balances128[token][holder] == balanceBefore, "no token moves outside the step");
    assert(ghostERC20Allowances256[token][holder][spender] == allowanceBefore, "no allowance moves outside the step");
    assert(ghostMvCvlDoorCalls[door] == callsBefore, "no core call runs outside the step");
    assert(ghostVkEscrowClaims == claimsBefore, "no held leg is claimed outside the step");
    assert(MV_CVL_NAV_WAD() == navBefore, "the core's NAV does not move outside the step");
}
