// A payout paid exactly writes off no watermark and keeps the custody slack. Own file: the single-currency floor.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/depth/MetaVifi_high_level_custody_exact_ask_definitions.spec";

// --- high_level ---

// MV-HL-99: an exactly paid payout, zeroing no watermark early, leaves USDC and marks covering the books.
// UNSAFE: a contraction's payout is not checked, only claimFiat, claimRent, collectManagerFee and drawFloat; we lose it
// NOTE: The claim passed at all four payouts from any start the setup allows. The example comes from a narrower start,
// at drawFloat: one venue pays exactly the 198,726.25 USDC it is asked for.
rule hlMvAnExactlyPaidPayerDoorWithNoWriteOffKeepsTheCustodySlack(env e, method f, calldataarg args) filtered {
    f -> PAYER_FUNCTION_MV(f)
} {
    env eFunc;
    setupCustodySlackStep(e, eFunc);
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();
    uint256 consumedA = _AycVenueA.consumedAt(_AycVenueA.stateCount());
    uint256 consumedB = _AycVenueB.consumedAt(_AycVenueB.stateCount());
    mathint markedA = ghostMvAycMarked256[_AycVenueA];
    mathint markedB = ghostMvAycMarked256[_AycVenueB];

    f(eFunc, args);

    bool paidExactly = paidExactlyItsAsk(callsA, callsB);
    bool writtenOff = watermarkWrittenOff(markedA, consumedA, _AycVenueA.withdrawCalls() != callsA,
            ghostMvAycMarked256[_AycVenueA], _AycVenueA.lastAsked())
        || watermarkWrittenOff(markedB, consumedB, _AycVenueB.withdrawCalls() != callsB,
            ghostMvAycMarked256[_AycVenueB], _AycVenueB.lastAsked());
    assert((paidExactly && !writtenOff) => custodySlackHolds(),
        "the core's USDC and marks still cover its books after the payout");
}

// MV-HL-100: an exactly paid payout zeroes no watermark above what the venue gave up.
// UNSAFE: a contraction's payout is not checked, only claimFiat, claimRent, collectManagerFee and drawFloat; we lose it
rule hlMvAnExactlyPaidPayerDoorWritesOffNoWatermark(env e, method f, calldataarg args) filtered {
    f -> PAYER_FUNCTION_MV(f)
} {
    env eFunc;
    setupCustodySlackStep(e, eFunc);
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();
    uint256 consumedA = _AycVenueA.consumedAt(_AycVenueA.stateCount());
    uint256 consumedB = _AycVenueB.consumedAt(_AycVenueB.stateCount());
    mathint markedA = ghostMvAycMarked256[_AycVenueA];
    mathint markedB = ghostMvAycMarked256[_AycVenueB];

    f(eFunc, args);

    bool paidExactly = paidExactlyItsAsk(callsA, callsB);
    bool writtenOff = watermarkWrittenOff(markedA, consumedA, _AycVenueA.withdrawCalls() != callsA,
            ghostMvAycMarked256[_AycVenueA], _AycVenueA.lastAsked())
        || watermarkWrittenOff(markedB, consumedB, _AycVenueB.withdrawCalls() != callsB,
            ghostMvAycMarked256[_AycVenueB], _AycVenueB.lastAsked());
    assert(paidExactly => !writtenOff, "no pulled venue's watermark drops to zero from above what it took");
}

// --- reachability ---

// MV-RC-233: payouts can pull an exactly paying venue, zeroing no watermark above what it gave up.
rule rcMvAnExactlyPaidPayoutCanPullAVenueWithNoWriteOff(env e, method f, calldataarg args) filtered {
    f -> PAYER_FUNCTION_MV(f)
} {
    env eFunc;
    setupCustodySlackStep(e, eFunc);
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();
    uint256 consumedA = _AycVenueA.consumedAt(_AycVenueA.stateCount());
    uint256 consumedB = _AycVenueB.consumedAt(_AycVenueB.stateCount());
    mathint markedA = ghostMvAycMarked256[_AycVenueA];
    mathint markedB = ghostMvAycMarked256[_AycVenueB];

    f(eFunc, args);

    bool pulled = _AycVenueA.withdrawCalls() != callsA || _AycVenueB.withdrawCalls() != callsB;
    bool paidExactly = paidExactlyItsAsk(callsA, callsB);
    bool writtenOff = watermarkWrittenOff(markedA, consumedA, _AycVenueA.withdrawCalls() != callsA,
            ghostMvAycMarked256[_AycVenueA], _AycVenueA.lastAsked())
        || watermarkWrittenOff(markedB, consumedB, _AycVenueB.withdrawCalls() != callsB,
            ghostMvAycMarked256[_AycVenueB], _AycVenueB.lastAsked());
    satisfy(pulled && paidExactly && !writtenOff, "a venue pulled, paid exactly its ask, no write-off");
}
