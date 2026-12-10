// With the desk off, what a contraction pays against its FT. Own file: by topic only; it could join the charge file.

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

// MV-UT-239: with the desk off, a contraction pays at most its FT over the protocol rate, within one FT wei.
rule utMvAContractionPaysAtMostItsFiatOverTheProtocolRate(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    bool deskFillsNothing = _VarqExit.pRevOf(id) == 0;
    mathint ftSupply = ghostERC20TotalSupply256[_VarqExit.ftOf(id)];
    mathint rtSupply = ghostERC20TotalSupply256[_VarqExit.rtOf(id)];
    // the protocol rate both exits read before their burn
    uint256 rate = mulDivDownCVL(require_uint256(ftSupply), require_uint256(10^18), require_uint256(rtSupply));

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    assert(deskFillsNothing => usdcOut * 10^12 * rate < (ftIn + 1) * 10^18,
        "the payout is at most the FT in over the protocol rate");
}
