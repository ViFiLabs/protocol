// MV-HL-202 with its premise required before the call: the same implication. Own file: that twin.

import "MetaVifi_exit_out_slice_excess.spec";

// MV-HL-202 (hlMvAnExactOutExitBooksTheGrossOfItsTarget) timed out at 75 min (13 tasks
// done, 1 pending). Its assert reads `deskFillsNothing && amount > 0 => …`, where deskFillsNothing is pRevOf(id) == 0
// read before the call and amount is an input: both are pre-state terms. The rule below requires them before the
// call and asserts the conclusion alone. The claim is the same implication: a path that breaks the premise passes the
// shipped assert vacuously, and here it is cut. The row of MV-HL-202 may fill from it; the shipped rule stays as it is.

// --- high_level ---

// MV-HL-202b: with the desk off, an exact-out exit lowers the escrow by payout plus booked fee.
rule hlMvAnExactOutExitWithTheDeskOffBooksTheGrossOfItsTarget(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the desk fills nothing, MV-HL-202's own premise, read before the call");
    require(amount > 0, "SCOPE: an exact-out exit, MV-HL-202's own premise");
    uint256 gamma = _VarqExit.gammaOf(id);
    mathint escrowBefore = _VarqExit.sUOf(id);
    mathint feesBefore = _VarqExit.qUOf(id) + _VarqExit.bUOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint gross = grossUpVARQMathCVL(usdcOut, gamma);
    assert(escrowBefore - _VarqExit.sUOf(id) == gross
        && _VarqExit.qUOf(id) + _VarqExit.bUOf(id) - feesBefore == gross - usdcOut,
        "sU falls by grossUp(usdcOut), qU + bU rise by that gross less usdcOut");
}
