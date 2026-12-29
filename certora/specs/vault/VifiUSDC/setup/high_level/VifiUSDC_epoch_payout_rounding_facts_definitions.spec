// The rounding facts of one payout out of an epoch, stated once: the soundness file proves them on the exact integers,
// and the rule on the vault's own calls takes them for the figures those calls booked.

import "../core/VifiUSDC_two_run_claims_table_definitions.spec";

// An epoch's claimed shares at its rate less what it delivered, in USDC times the shares requested, is never negative
// and stays under one unit per payout: one raw USDC unit or one raw share's USDC, the larger.
definition VU_PR_BOUND(mathint claimed, mathint delivered, mathint payouts, mathint batch, mathint owed) returns bool =
    claimed * owed - delivered * batch >= 0
    && (claimed * owed - delivered * batch < payouts * (batch > owed ? batch : owed)
        || payouts == 0 && claimed * owed - delivered * batch == 0);

// A redemption or a dust discharge: the shares' USDC is rounded down (VifiUSDC._settlementAssets).
function vuPrAFlooredPayoutKeepsTheBound(mathint c0, mathint d0, mathint p0, mathint c1, mathint d1, mathint p1,
    mathint batch, mathint owed) returns bool
{
    return VU_PR_BOUND(c0, d0, p0, batch, owed) && c1 > c0 && p1 == p0 + 1 && batch > 0
        && d1 - d0 == ghostVuMulDivQuotient(c1 - c0, owed, batch, false)
        => VU_PR_BOUND(c1, d1, p1, batch, owed);
}

// A withdrawal: the USDC's shares are rounded up (VifiUSDC.withdraw).
function vuPrARoundedUpPayoutKeepsTheBound(mathint c0, mathint d0, mathint p0, mathint c1, mathint d1, mathint p1,
    mathint batch, mathint owed) returns bool
{
    return VU_PR_BOUND(c0, d0, p0, batch, owed) && d1 > d0 && p1 == p0 + 1 && owed > 0
        && c1 - c0 == ghostVuMulDivQuotient(d1 - d0, batch, owed, true)
        => VU_PR_BOUND(c1, d1, p1, batch, owed);
}
