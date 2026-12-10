// The pricing parity rules' parts: the vault's own price steps as CVL functions of the NAV, the supply and the entry
// fee, each through the summary its library call takes, and the scope with no time fee.

// The entry fee on a gross of USDC, rounded up (VifiUSDC._entryFee).
function vuPpEntryFee(mathint assets, mathint fee) returns mathint {
    return mulDivRoundingCVL(assets, fee, BPS_VU_CVL(), true);
}

// The shares a net of USDC buys at a NAV of n (WAD) over s shares, floored (VifiUSDC._toShares).
function vuPpShares(mathint net, mathint n, mathint s) returns mathint {
    return mulDivRoundingCVL(net * USDC_TO_WAD_VU_CVL(), s + 10^DECIMALS_OFFSET_VU_CVL(), n + USDC_TO_WAD_VU_CVL(),
        false);
}

// The gross USDC a mint of shares costs at a NAV of n over s shares, the entry fee included (VifiUSDC._grossForShares).
function vuPpGross(mathint shares, mathint n, mathint s, mathint fee) returns mathint {
    uint256 wad = mulDivRoundingCVL(shares, n + USDC_TO_WAD_VU_CVL(), s + 10^DECIMALS_OFFSET_VU_CVL(), true);
    mathint net = ceilDivCVL(wad, require_uint256(USDC_TO_WAD_VU_CVL()));
    return mulDivRoundingCVL(net, BPS_VU_CVL(), BPS_VU_CVL() - fee, true);
}

// The share price at a NAV of n over s shares (VifiUSDC.sharePrice).
function vuPpPrice(mathint n, mathint s) returns mathint {
    return mulDivRoundingCVL(n + USDC_TO_WAD_VU_CVL(), 10^18, s + 10^DECIMALS_OFFSET_VU_CVL(), false);
}

// The scope of the two claim parts: the epoch at the controller's claim cursor is the head, so the walk discharges no
// earlier epoch and releases no float before the function reads its claimable.
function vuPpHeadWalkDischargesNothing(env e, address controller, uint64 ep) {
    require(controllerEpochAt(e, controller, require_uint256(ghostVuClaimHead256[controller])) == ep,
        "SCOPE: the head walk discharges nothing, the epoch at the claim cursor being the head");
}

// The scope of the deposit and mint parts: no time fee, so each function prices on the NAV read before it.
function vuPpNoTimeFee() {
    require(ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0,
        "SCOPE: no time fee, so _accrueTimeFees queues nothing before the price");
}
