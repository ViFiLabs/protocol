// MV-HL-127 split by contraction mode, one rule per mode. Own file: that split, as the excess mode split.

import "MetaVifi_exit_out_slice_excess.spec";

// MV-HL-127 (hlMvAContractionBurnsRedemptionTokensOnlyWithFiat) timed out at 75 min with both modes and the desk run
// as code (13 tasks done, 1 pending). The two rules below are its body with the mode
// required. Together they cover
// every call that returns: VARQLib.contraction reverts ZeroAmount on a zero amount, and the assert
// reads only a call that returns. The row of MV-HL-127 fills only when both pass; the shipped rule stays as it is.

// --- variable_transitions ---

// MV-HL-127b: an exact-in contraction burns RT alone only where its fiat rounds to zero.
rule hlMvAnExactInContractionBurnsRedemptionTokensOnlyWithFiat(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(amount < 0, "SCOPE: an exact-in contraction, the half of VARQLib.contraction this rule answers for");
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    mathint ftBefore = ghostERC20TotalSupply256[ft];
    mathint rtBefore = ghostERC20TotalSupply256[rt];

    _VarqExit.contraction(e, id, amount, data);

    mathint rtBurned = rtBefore - ghostERC20TotalSupply256[rt];
    bool fiatHeld = ghostERC20TotalSupply256[ft] == ftBefore;
    assert(rtBurned > 0 && fiatHeld => rtBurned * (ftBefore * WAD_EXITMATH() / rtBefore) < WAD_EXITMATH(),
        "an exact-in redemption burn with no fiat burn is never above dust");
}

// MV-HL-127c: an exact-out contraction burns RT alone only where its fiat rounds to zero.
rule hlMvAnExactOutContractionBurnsRedemptionTokensOnlyWithFiat(env e, bytes32 id, int256 amount, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(amount > 0, "SCOPE: an exact-out contraction, the half of VARQLib.contraction this rule answers for");
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    mathint ftBefore = ghostERC20TotalSupply256[ft];
    mathint rtBefore = ghostERC20TotalSupply256[rt];

    _VarqExit.contraction(e, id, amount, data);

    mathint rtBurned = rtBefore - ghostERC20TotalSupply256[rt];
    bool fiatHeld = ghostERC20TotalSupply256[ft] == ftBefore;
    assert(rtBurned > 0 && fiatHeld => rtBurned * (ftBefore * WAD_EXITMATH() / rtBefore) < WAD_EXITMATH(),
        "an exact-out redemption burn with no fiat burn is never above dust");
}
