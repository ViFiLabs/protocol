// Entry file for the payable venues' rules, their gas caps as admitted. Own file: each run verifies one entry file.

import "MetaVifi_venue_slice_payable_fund.spec";

// The two capacity venues' setup for the re-runs below: the pending-bound body, and the venues' gas caps as
// listing and a raise admit them.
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
}

// Every gasleft() read is at least fund's floor for one ask at the caps' top: two reads of 1,200,000 and two writes
// of 3,000,000 with the 1/64 reserve (AycLib._requireAsk, _withReserve), under the 2^24 the transaction is held to.
hook GAS uint256 g {
    require(g >= 8533334, "SCOPE: the call holds fund's gas floor at every ask");
}

// Runs, as written, the payout rule and its refusal reach over the setup above.
use rule rvMvAPayoutNeverRefusesWhileTheVenuesCanPayIt;
use rule rcMvAPayoutCanRefuseWhileTheVenuesCanPayIt;
