// A contraction's or exit's books, burns, charge, payout, callback and convertible excess. Own file: by topic only.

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

// MV-HL-202: with the desk off, an exact-out exit lowers escrow by its gross, booking the fee.
// NOTE: The gross is the USDC paid out grossed up for the fee; the fee is the gross less that payout.
rule hlMvAnExactOutExitBooksTheGrossOfItsTarget(env e, bytes32 id, int256 amount, bytes data) {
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

// MV-HL-326: with the desk off, an exact-out exit burns one RT per dollar redeemed.
rule hlMvAnExactOutExitBurnsItsDollarsInRtAndFtAtTheFlooredRate(env e, bytes32 id, int256 amount, bytes data) {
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
    mathint rtSupply = ghostERC20TotalSupply256[rt];

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint rtBurned = rtSupply - ghostERC20TotalSupply256[rt];
    assert(rtBurned == grossUpVARQMathCVL(usdcOut, gamma) * 10^12, "one RT is burned per dollar redeemed");
}

// MV-HL-326a: with the desk off, an exact-out exit burns FT at the floored rate per RT.
// NOTE: The rate is the FT supply over the RT supply in WAD, floored, read before the call.
// NOTE: The FT burned is the RT burned times that rate, rounded down.
// NOTE: The example burns 1 of 3 raw FT. Its RT is the core, its pool holds more FT than exists; the sum uses neither.
// UNSAFE: the example has an FT supply of 3 raw units; we lose real supplies
rule hlMvAnExactOutExitBurnsFtAtTheFlooredRate(env e, bytes32 id, int256 amount, bytes data) {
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
    mathint ftSupply = ghostERC20TotalSupply256[ft];
    mathint rtSupply = ghostERC20TotalSupply256[rt];

    _VarqExit.contraction(e, id, amount, data);

    mathint rate = (ftSupply * 10^18) / rtSupply;
    mathint rtBurned = rtSupply - ghostERC20TotalSupply256[rt];
    mathint ftBurned = ftSupply - ghostERC20TotalSupply256[ft];
    assert(ftBurned == (rtBurned * rate) / 10^18, "the FT burned is the RT burned at the floored rate, rounded down");
}

// MV-HL-326b: with the desk off, an exact-out exit parks the FT neither pooled nor burned.
// NOTE: The FT pooled is the PoolManager's FT balance rise.
// NOTE: The example's fiat supply is 2 raw units, which no currency has. It pools 2, burns 1 and parks 1.
// UNSAFE: the example has an FT supply of 2 raw units; we lose real supplies
rule hlMvAnExactOutExitParksTheFtBeyondThePoolsLegAndTheBurn(env e, bytes32 id, int256 amount, bytes data) {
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
    mathint ftSupply = ghostERC20TotalSupply256[ft];
    mathint poolFt = ghostERC20Balances128[ft][pm];
    mathint parked = _VarqExit.zFOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint ftBurned = ftSupply - ghostERC20TotalSupply256[ft];
    mathint toPool = ghostERC20Balances128[ft][pm] - poolFt;
    assert(_VarqExit.zFOf(id) - parked == ftIn - toPool - ftBurned,
        "the FT taken beyond the pool's leg and the burn is parked");
}

// MV-HL-307: with the desk off, a contraction pays under its FT's worth plus one wei.
// NOTE: The worth is the FT over the protocol rate read before the call; the one wei is of FT.
rule hlMvAContractionPaysAtMostItsFiatOverTheProtocolRate(env e, bytes32 id, int256 amount, bytes data) {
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

// MV-HL-309: with the desk off, a contraction pays under its burned FT's worth plus one wei.
// NOTE: The worth is the FT over the protocol rate read before the call; the one wei is of FT.
rule hlMvAContractionPaysAtMostTheFiatItBurnsOverTheProtocolRate(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    bool deskFillsNothing = _VarqExit.pRevOf(id) == 0;
    address ft = _VarqExit.ftOf(id);
    mathint ftSupply = ghostERC20TotalSupply256[ft];
    mathint rtSupply = ghostERC20TotalSupply256[_VarqExit.rtOf(id)];
    // the protocol rate both exits read before their burn
    uint256 rate = mulDivDownCVL(require_uint256(ftSupply), require_uint256(10^18), require_uint256(rtSupply));
    uint256 ftIn; uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);
    mathint burned = ftSupply - ghostERC20TotalSupply256[ft];
    assert(deskFillsNothing => usdcOut * 10^12 * rate < (burned + 1) * 10^18,
        "the payout is at most the FT burned over the protocol rate");
}

// MV-HL-127: a contraction burns RT without FT only when the FT due rounds to zero.
// NOTE: Both contraction modes and the desk run here as code.
rule hlMvAContractionBurnsRedemptionTokensOnlyWithFiat(env e, bytes32 id, int256 amount, bytes data) {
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

// MV-HL-312: with the desk off, a contraction burns, pools and parks exactly the FT taken.
// NOTE: The pool's share is the PoolManager's FT balance rise; the parked share is the zF rise.
rule hlMvAContractionSpendsExactlyItsFiatOnBurnPoolAndPark(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    address pm = _VarqExit.poolManagerAddress();
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(e.msg.sender != pm && e.msg.sender != _VarqExit,
        "SCOPE: the caller is neither the PoolManager nor the core");
    bool deskFillsNothing = _VarqExit.pRevOf(id) == 0;
    mathint ftSupply = ghostERC20TotalSupply256[ft];
    mathint poolFt = ghostERC20Balances128[ft][pm];
    mathint parked = _VarqExit.zFOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    mathint burned = ftSupply - ghostERC20TotalSupply256[ft];
    mathint toPool = ghostERC20Balances128[ft][pm] - poolFt;
    mathint parkedRise = _VarqExit.zFOf(id) - parked;
    assert(deskFillsNothing => burned + toPool + parkedRise == ftIn,
        "the FT burned, paid to the pool and parked is the FT in");
}

// MV-HL-203: with the desk off, an exact-out exit charges at least the supply ratio per RT.
// NOTE: The supply ratio is the FT supply over the RT supply before the call; the RT is what the exit buys.
rule hlMvAnExactOutExitChargesTheSupplyRatioRoundedUp(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    bool deskFillsNothing = _VarqExit.pRevOf(id) == 0;
    uint256 gamma = _VarqExit.gammaOf(id);
    mathint ftSupply = ghostERC20TotalSupply256[_VarqExit.ftOf(id)];
    mathint rtSupply = ghostERC20TotalSupply256[_VarqExit.rtOf(id)];
    mathint parkedBefore = _VarqExit.zFOf(id);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, amount, data);

    // The exit parks the charge less the fiat its exercise burns, both read off the supplies before its burn.
    mathint optR = grossUpVARQMathCVL(usdcOut, gamma) * 10^12;
    uint256 rate = mulDivDownCVL(require_uint256(ftSupply), require_uint256(10^18), require_uint256(rtSupply));
    mathint required = mulDivDownCVL(require_uint256(optR), rate, require_uint256(10^18));
    mathint charged = _VarqExit.zFOf(id) - parkedBefore + required;
    assert(deskFillsNothing && amount > 0 => charged * rtSupply >= optR * ftSupply,
        "charged times the RT supply covers optR times the FT supply");
}

// MV-HL-254: a contraction's callback, when it runs, goes to its own caller.
rule hlMvAContractionCallsBackOnlyItsCaller(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    mathint callsBefore = ghostVARQCallbackCalls;

    _VarqExit.contraction(e, id, amount, data);

    assert(ghostVARQCallbackCalls > callsBefore => ghostVARQCallbackLastPayer == e.msg.sender,
        "a contraction's callback goes to its own caller");
}
