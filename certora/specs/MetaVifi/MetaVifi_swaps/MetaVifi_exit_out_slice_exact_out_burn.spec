// With the desk off, what an exact-out exit burns and parks. Own file: by topic; it could join exit_out_slice_books.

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

// MV-UT-260: with the desk off, exact-out exits burn RT per dollar, FT at the floored rate, and park the rest.
// NOTE: The rate is the FT supply over the RT supply in WAD, floored, read before the call; the pool's leg is the
// PoolManager's FT balance rise.
rule utMvAnExactOutExitBurnsItsDollarsInRtAndFtAtTheFlooredRate(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    address pm = _VarqExit.poolManagerAddress();
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(e.msg.sender != pm && e.msg.sender != _VarqExit,
        "SCOPE: the caller is neither the PoolManager nor the core");
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the desk fills nothing, read before the call");
    require(amount > 0, "SCOPE: an exact-out exit");
    uint256 gamma = _VarqExit.gammaOf(id);
    mathint ftSupply = ghostERC20TotalSupply256[ft];
    mathint rtSupply = ghostERC20TotalSupply256[rt];
    mathint poolFt = ghostERC20Balances128[ft][pm];
    mathint parked = _VarqExit.zFOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint rate = (ftSupply * 10^18) / rtSupply;
    mathint rtBurned = rtSupply - ghostERC20TotalSupply256[rt];
    mathint ftBurned = ftSupply - ghostERC20TotalSupply256[ft];
    mathint toPool = ghostERC20Balances128[ft][pm] - poolFt;
    assert(rtBurned == grossUpVARQMathCVL(usdcOut, gamma) * 10^12, "one RT is burned per dollar redeemed");
    assert(ftBurned == (rtBurned * rate) / 10^18, "the FT burned is the RT burned at the floored rate, rounded down");
    assert(_VarqExit.zFOf(id) - parked == ftIn - toPool - ftBurned,
        "the FT taken beyond the pool's leg and the burn is parked");
}
