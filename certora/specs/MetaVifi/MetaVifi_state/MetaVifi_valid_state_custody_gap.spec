// How far the core's books may run past its USDC and watermarks. Own file: the old files' runs keep their closures.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_valid_state_custody_gap_definitions.spec";

// --- valid_state ---

// MV-VS-02a: only a venue's retirement widens a gap in the core's backing, within the rounding reserve.
// NOTE: The backing is the core's USDC and the venue watermarks; the gap is what the books exceed it by.
// NOTE: delistAdapter retires a closed venue and clears a watermark within the reserve, with nothing booked.
// UNSAFE: registration, the mark, the write-down, the raise and termination are not checked; we lose a break in them
// UNSAFE: at addLiquidity the currency's fiat token is not the USDC; we lose a break where it is
rule custodyGapWidensOnlyByARetirementWithinTheReserve(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    setupMvCustodyGap(e);
    require(f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector
            => ghostMvOneCurrencyRwaFiat != _MetaVifi.usdc(),
        "UNSAFE: the client never takes the USDC as a currency's rwaFiat (IViFiFactory.createCurrency)");

    mathint gapBefore = mvCustodyGap();
    mathint reserve = currentContract.ayc.roundingReserve;
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();

    f(e, args);

    require(mvEveryPullPaidItsAsk(callsA, callsB), "UNSAFE: a venue pays exactly the USDC it is asked for");
    mathint allowed = f.selector == sig:delistAdapter(address).selector ? reserve : 0;
    assert(mvCustodyGap() <= gapBefore + allowed,
        "the books run past the USDC and watermarks no further than before, but for a retired venue's rounding");
}

// MV-VS-02b: a write-down opens no gap in the core's backing beyond the other venue's unbooked gain.
// NOTE: The backing is the core's USDC and the venue watermarks; a gap from before the call may stay as wide.
// NOTE: Unbooked gain pays for a write-down first, with nothing booked, and the watermark still falls.
rule custodyGapAfterAWriteDownIsTheOtherVenuesUnbookedGain(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvCustodyGap(e);

    mathint gapBefore = mvCustodyGap();
    mathint gain = mvUnbookedGain(venue == ghostMvVenueOne ? ghostMvVenueTwo : ghostMvVenueOne);
    require(ghostMvAycMarked256[venue] - w <= mvVaultClaim(),
        "UNSAFE: the write-down is no larger than the vault's claim, so it does not reach the raise");

    _MetaVifi.writeDown(e, venue, w, evidence);

    mathint gapAfter = mvCustodyGap();
    assert(gapAfter <= gapBefore || gapAfter <= gain,
        "a write-down opens no gap beyond the gain the other venue has not booked");
}
