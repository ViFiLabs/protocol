// A contraction and the convertible excess. Own file: by topic only; it could join exit_out_slice_books.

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

// The escrow a conversion moves to the hub at the cap rrMax: the escrow above ceil(rrMax times the redemption supply
// in USDC units, over one in WAD), the keep AirlockLib.convertExcessHeadroom computes, or nothing.
function convertibleExcess(bytes32 id, uint256 rrMax) returns mathint {
    mathint redemptionUsd = ghostERC20TotalSupply256[_VarqExit.rtOf(id)] / 10^12;
    mathint retained = (rrMax * redemptionUsd + 10^18 - 1) / 10^18;
    mathint escrow = _VarqExit.sUOf(id);
    return escrow > retained ? escrow - retained : 0;
}

// What an exit's rounding can add to the excess: one unit for the cap's ceil, plus the dollar the exact-in exit's
// floored supply can fall past the escrow it books (none exact-out or at the desk); beyond it, rrMax - 1 on the burn.
function exitRoundingSlack(bytes32 id, mathint redemptionBefore, mathint escrowBefore) returns mathint {
    return 1 + (redemptionBefore - ghostERC20TotalSupply256[_VarqExit.rtOf(id)] / 10^12)
        - (escrowBefore - _VarqExit.sUOf(id));
}

// MV-VT-29: a contraction never raises a currency's convertible excess beyond the exit's rounding.
// NOTE: Both contraction modes and the desk run here as code; rrMax is any cap the core's constructor admits.
rule vtMvAContractionNeverRaisesTheConvertibleExcess(env e, bytes32 id, int256 amount, bytes data, uint256 rrMax) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(rrMax >= 10^18, "SAFE: the core's constructor refuses a reserve-ratio cap below one (RrMaxBelowPar)");
    mathint before = convertibleExcess(id, rrMax);
    mathint redemptionBefore = ghostERC20TotalSupply256[rt] / 10^12;
    mathint escrowBefore = _VarqExit.sUOf(id);

    _VarqExit.contraction(e, id, amount, data);

    assert(convertibleExcess(id, rrMax) <= before + exitRoundingSlack(id, redemptionBefore, escrowBefore),
        "the escrow a conversion could move grows in an exit by its rounding at most");
}

// MV-RC-76: a contraction can raise a currency's convertible excess beyond the exit's rounding.
rule rcMvAContractionCanRaiseTheConvertibleExcess(env e, bytes32 id, int256 amount, bytes data, uint256 rrMax) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(rrMax >= 10^18, "SCOPE: a reserve-ratio cap the core's constructor admits (at least one)");
    mathint before = convertibleExcess(id, rrMax);
    mathint redemptionBefore = ghostERC20TotalSupply256[rt] / 10^12;
    mathint escrowBefore = _VarqExit.sUOf(id);

    _VarqExit.contraction(e, id, amount, data);

    satisfy(convertibleExcess(id, rrMax) > before + exitRoundingSlack(id, redemptionBefore, escrowBefore),
        "an exit can grow the escrow a conversion could move past its rounding");
}
