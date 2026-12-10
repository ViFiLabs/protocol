// The pricing parity rules' accrual parts: the NAV net of claims that the vault's time-fee accrual leaves before a
// deposit or a mint prices, as CVL functions of the state before the call. Each step takes the code's branches and
// its library calls in their own argument order, through the summary each call takes (VifiUSDC._accrueTimeFees).

// The management fee the accrual bills, in WAD, on the NAV net of claims n, at the block time the env gives, and
// never more than n itself.
function vuPpAccrualMgmtWad(env e, mathint n) returns mathint {
    mathint present = e.block.timestamp % 2^64;
    mathint last = ghostVuLastFeeAccrual64;
    if (ghostVuMgmtFeeBps16 == 0 || present == last) {
        return 0;
    }
    mathint owed = mulDivRoundingCVL(n, ghostVuMgmtFeeBps16 * (present - last),
        BPS_VU_CVL() * SECONDS_PER_YEAR_VU_CVL(), false);
    return owed < n ? owed : n;
}

// The performance fee the accrual bills, in WAD, on the price over s shares after the management fee, above the mark.
function vuPpAccrualPerfWad(mathint n, mathint s, mathint mgmt) returns mathint {
    if (ghostVuPerfFeeBps16 == 0) {
        return 0;
    }
    mathint net = n > mgmt ? n - mgmt : 0;
    mathint price = mulDivRoundingCVL(net + USDC_TO_WAD_VU_CVL(), 10^18, s + 10^DECIMALS_OFFSET_VU_CVL(), false);
    if (price <= ghostVuHighWaterMark256) {
        return 0;
    }
    return mulDivRoundingCVL(mulDivRoundingCVL(price - ghostVuHighWaterMark256, s, 10^18, false),
        ghostVuPerfFeeBps16, BPS_VU_CVL(), false);
}

// The NAV net of claims, in WAD, that the accrual leaves from n over s shares: n less the whole USDC it queues, the
// carried remainder included, and n itself when no time fee is in force or no share is live.
function vuPpNavAfterAccrual(env e, mathint n, mathint s) returns mathint {
    if ((ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0) || s == 0) {
        return n;
    }
    mathint mgmt = vuPpAccrualMgmtWad(e, n);
    mathint queued = (mgmt + vuPpAccrualPerfWad(n, s, mgmt) + ghostVuFeeDustWad256) / USDC_TO_WAD_VU_CVL();
    return n > queued * USDC_TO_WAD_VU_CVL() ? n - queued * USDC_TO_WAD_VU_CVL() : 0;
}
