// With the desk off, an exact-out exit's books and fee. Own file: by topic only; it could join exit_out_slice_excess.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/libraries/VARQMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../../shared/models/VARQCallback_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/math/MetaVifi_exit_out_slice_definitions.spec";

// MV-UT-71: with the desk off, an exact-out exit lowers the escrow by its target's gross and books the fee.
rule utMvAnExactOutExitBooksTheGrossOfItsTarget(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    bool deskFillsNothing = _VarqExit.pRevOf(id) == 0;
    uint256 gamma = _VarqExit.gammaOf(id);
    mathint escrowBefore = _VarqExit.sUOf(id);
    mathint feesBefore = _VarqExit.qUOf(id) + _VarqExit.bUOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint gross = grossUpVARQMathCVL(usdcOut, gamma);
    assert(deskFillsNothing && amount > 0 => escrowBefore - _VarqExit.sUOf(id) == gross
        && _VarqExit.qUOf(id) + _VarqExit.bUOf(id) - feesBefore == gross - usdcOut,
        "sU falls by grossUp(usdcOut), qU + bU rise by that gross less usdcOut");
}
