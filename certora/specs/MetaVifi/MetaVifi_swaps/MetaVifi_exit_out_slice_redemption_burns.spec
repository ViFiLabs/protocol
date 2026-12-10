// A contraction burns no redemption token without fiat. Own file: by topic only; it could join exit_out_slice_excess.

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

// MV-VT-28: a contraction burns no redemption token without fiat but in an exercise whose fiat rounds to zero.
// NOTE: Both contraction modes and the desk run here as code.
rule vtMvAContractionBurnsRedemptionTokensOnlyWithFiat(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    mathint ftBefore = ghostERC20TotalSupply256[ft];
    mathint rtBefore = ghostERC20TotalSupply256[rt];

    _VarqExit.contraction(e, id, amount, data);

    mathint rtBurned = rtBefore - ghostERC20TotalSupply256[rt];
    bool fiatHeld = ghostERC20TotalSupply256[ft] == ftBefore;
    assert(rtBurned > 0 && fiatHeld => rtBurned * (ftBefore * WAD_EXITMATH() / rtBefore) < WAD_EXITMATH(),
        "a redemption burn with no fiat burn is never above dust");
}
