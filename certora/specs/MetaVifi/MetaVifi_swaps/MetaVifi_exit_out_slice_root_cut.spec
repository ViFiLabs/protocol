// An exact-in exit's buy-back against the root it sizes from. Own file: its harness adds the root and the zR reads.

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

methods {
    function _VarqExit.zROf(bytes32) external returns (uint256) envfree;
    function _VarqExit.exitRootOf(bytes32, uint256) external returns (uint256) envfree;
}

// MV-HL-305: with the desk off, an exact-in exit buys back its root within 1e12 RT wei.
// NOTE: The RT bought is the burn plus the zR rise; the root is read before the call, on the reserves the exit reads.
// NOTE: The run that its emptiness check found buys back nothing: the root there is 2 RT wei.
rule hlMvAnExactInExitBuysBackItsRootCutToWholeDollars(env e, bytes32 id, int256 amount, uint256 ftIn, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the desk's reverse price is zero, the desk off");
    require(ftIn > 0 && to_mathint(amount) == 0 - to_mathint(ftIn), "SCOPE: an exact-in contraction of ftIn fiat");
    mathint root = _VarqExit.exitRootOf(id, ftIn);
    mathint rtBefore = ghostERC20TotalSupply256[rt];
    mathint parkedBefore = _VarqExit.zROf(id);

    _VarqExit.contraction(e, id, amount, data);

    mathint bought = rtBefore - ghostERC20TotalSupply256[rt] + _VarqExit.zROf(id) - parkedBefore;
    assert(bought <= root, "the exit buys back no more RT than its root");
    assert(bought + 10^12 >= root, "the exit buys back at most 1e12 RT wei under its root");
}
