// Entry file for the payout rule, two partly liquid venues reporting zero, caps as admitted. Own file: that premise.

import "MetaVifi_venue_slice_payable_fund.spec";

// The gas-caps run's setup word for word, then the two venues' premise: each valued above what it can pay, and each
// reporting zero withdrawable, so fund asks each for the whole shortfall up to its value.
override function setupMvVenueSlicePayable(env e) {
    setupMvVenueSlice(e);
    address token = _WaterfallMark.usdcToken();
    require(_AycVenueCapA != _AycVenueCapB && !AYC_VENUE_STAND_IN(_AycVenueCapA) && !AYC_VENUE_STAND_IN(_AycVenueCapB)
        && _AycVenueCapA != _WaterfallMark && _AycVenueCapB != _WaterfallMark && _AycVenueCapA != token
        && _AycVenueCapB != token && _AycVenueCapA != 0 && _AycVenueCapB != 0,
        "SCOPE: the two capacity venues are deployed contracts of their own, neither the core nor its USDC");
    require(_AycVenueCapA.token() == token && _AycVenueCapB.token() == token,
        "TRUSTED: a listed venue moves its reported USDC, which listAdapter checks is the core's (AycLib.listAdapter)");
    require(_WaterfallMark.pendingGainOf(e) <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
    // The caps' writers: listAdapter and stepAdapterCap after _requireGasCaps; delistAdapter deletes with the listing.
    require(currentContract.ayc.params[_AycVenueCapA].readGas >= 50000
        && currentContract.ayc.params[_AycVenueCapA].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueCapA].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueCapA].writeGas <= 3000000
        && currentContract.ayc.params[_AycVenueCapB].readGas >= 50000
        && currentContract.ayc.params[_AycVenueCapB].readGas <= 1200000
        && currentContract.ayc.params[_AycVenueCapB].writeGas >= 150000
        && currentContract.ayc.params[_AycVenueCapB].writeGas <= 3000000,
        "SAFE: a listed venue's caps passed _requireGasCaps, read 50,000-1,200,000 and write 150,000-3,000,000");
    uint256 sA = _AycVenueCapA.stateCount();
    uint256 sB = _AycVenueCapB.stateCount();
    require(_AycVenueCapA.valuationAt(sA) > _AycVenueCapA.payableAt(sA)
        && _AycVenueCapB.valuationAt(sB) > _AycVenueCapB.payableAt(sB)
        && _AycVenueCapA.withdrawableAt(sA) == 0 && _AycVenueCapB.withdrawableAt(sB) == 0,
        "UNSAFE: two partly liquid venues that both report zero, where fund's comment says a payout can still revert");
}

// Every gasleft() read is at least fund's floor for one ask at the caps' top: two reads of 1,200,000 and two writes
// of 3,000,000 with the 1/64 reserve (AycLib._requireAsk, _withReserve), under the 2^24 the transaction is held to.
hook GAS uint256 g {
    require(g >= 8533334, "SCOPE: the call holds fund's gas floor at every ask");
}

// Runs, as written, the payout rule over the setup above.
use rule rvMvAPayoutNeverRefusesWhileTheVenuesCanPayIt;
