// The rate a termination locks, before and after one purchase. Own file: its first rule is expected to fail.

import "../setup/math/MetaVifi_high_level_lock_rate_purchase_point_definitions.spec";

// --- high_level ---

// MV-HL-265a: from one real start, a purchase never lowers the rate a termination locks.
// UNSAFE: one new currency on the client's settings, and one purchase of 1,000 USDC at genesis; we lose other starts
rule hlMvAPurchaseNeverLowersTheRateATerminationLocks() {
    setupMvLockRatePurchasePoint();
    mathint before = lockRateAt(LOCK_RATE_SQRT_PRICE_MV_CVL());

    uint160 soldInto = mvLockRatePurchase();
    mathint after = lockRateAt(soldInto);

    assert(after >= before, "a purchase does not lower the rate a termination locks");
}

// --- reachability ---

// MV-RC-307: a 1,000 USDC purchase can raise a 1,000 USDC termination claim to 1,001.848927.
// UNSAFE: one new currency on the client's settings, and one purchase of 1,000 USDC at genesis; we lose other starts
rule rcMvAPurchaseCanRaiseWhatATerminationClaimPays() {
    setupMvLockRatePurchasePoint();
    mathint before = lockRateAt(LOCK_RATE_SQRT_PRICE_MV_CVL());

    uint160 soldInto = mvLockRatePurchase();
    mathint after = lockRateAt(soldInto);

    // claimFiat's own two floors for a holder of 1,395,450 fiat tokens, with no loss cut from the escrow
    mathint held = 1395450 * 10^18;
    mathint claimBefore = held * 10^18 / before / 10^12;
    mathint claimAfter = held * 10^18 / after / 10^12;

    satisfy(before == 1395449999999999999999 && after == 1392874675193479726678
        && claimBefore == 1000000000 && claimAfter == 1001848927,
        "the rate falls from 1,395.45 to 1,392.87 and the claim rises by 1.848927 USDC");
}
