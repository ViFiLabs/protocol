// Entry file for the payout past a refusing venue, from the slice's admitted start. Own file: that premise.

import "../MetaVifi_venues/MetaVifi_venue_slice.spec";
import "../setup/venues/MetaVifi_venue_slice_pull_gain_admitted_definitions.spec";

// The pending-bound run's setup, then both stand-ins off the precompiles, their rows and the venue list as AycLib's
// writers leave them, so no counterexample starts from gas caps no listing writes.
override function setupMvVenueSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
    require(_WaterfallMark.pendingGainOf(e) <= max_uint128,
        "SAFE: the paid-out gain sums USDC that left the venues, far below the 2^128 token amounts are held to");
    requireWfMarkVenueOffPrecompiles(_AycVenueA);
    requireWfMarkVenueOffPrecompiles(_AycVenueB);
    requireWfMarkVenueAsAdmitted(e, _AycVenueA);
    requireWfMarkVenueAsAdmitted(e, _AycVenueB);
    requireWfMarkRoundingAsKept();
    requireWfMarkListAsPushed(e);
}

// The venue list as listAdapter pushes it, whichever venues it names: at most four, each entry as listAdapter admits
// it, no venue twice, and one mark over the whole list within a transaction.
function requireWfMarkListAsPushed(env e) {
    uint256 n = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    address v1 = _WaterfallMark.venueAt(1);
    address v2 = _WaterfallMark.venueAt(2);
    address v3 = _WaterfallMark.venueAt(3);
    address v4 = _WaterfallMark.venueAt(4);
    require(n <= AYC_MAX_VENUES_CVL(), "SAFE: listAdapter lists at most four venues");
    requireWfMarkEntryAsPushed(e, n > 0, v0);
    requireWfMarkEntryAsPushed(e, n > 1, v1);
    requireWfMarkEntryAsPushed(e, n > 2, v2);
    requireWfMarkEntryAsPushed(e, n > 3, v3);
    requireWfMarkEntryAsPushed(e, n > 4, v4);
    require(n > 1 => v1 != v0, "SAFE: listAdapter refuses a venue already listed");
    require(n > 2 => (v2 != v0 && v2 != v1), "SAFE: listAdapter refuses a venue already listed");
    require(n > 3 => (v3 != v0 && v3 != v1 && v3 != v2), "SAFE: listAdapter refuses a venue already listed");
    require(n > 4 => (v4 != v0 && v4 != v1 && v4 != v2 && v4 != v3),
        "SAFE: listAdapter refuses a venue already listed");
    mathint reads = (n > 0 ? to_mathint(currentContract.ayc.params[v0].readGas) : 0)
        + (n > 1 ? to_mathint(currentContract.ayc.params[v1].readGas) : 0)
        + (n > 2 ? to_mathint(currentContract.ayc.params[v2].readGas) : 0)
        + (n > 3 ? to_mathint(currentContract.ayc.params[v3].readGas) : 0)
        + (n > 4 ? to_mathint(currentContract.ayc.params[v4].readGas) : 0);
    require(AYC_NEEDED_GAS_N_CVL(n, reads) <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: _requireFits keeps one mark within a transaction");
}

// One entry while it is on the list, as listAdapter admits a venue, and its row.
function requireWfMarkEntryAsPushed(env e, bool onList, address v) {
    if (onList) {
        requireWfMarkVenueOffPrecompiles(v);
        require(ghostWfMarkAycListed[v], "SAFE: listAdapter lists a venue as it pushes it");
        require(nativeCodesize[v] > 0, "SAFE: listAdapter admits only a venue with code");
        require(v != _WaterfallMark && v != _AycUsdcStub,
            "SAFE: listAdapter asks metaVifi(), which core and USDC lack");
        requireWfMarkVenueAsAdmitted(e, v);
    }
}

// Every gasleft() read is at least fund's floor for one ask at the caps' top: two reads of 1,200,000 and two writes
// of 3,000,000 with the 1/64 reserve (AycLib._requireAsk, _withReserve), under the 2^24 the transaction is held to.
hook GAS uint256 g {
    require(g >= 8533334, "SCOPE: the call holds fund's gas floor at every ask");
}

// NOTE: The rule as written, over the setup above, and the two reaches of its skip from the same start.
use rule rvMvFundSkipsAVenueThatRefusesToPay;
use rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstRefusesToPay;
use rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstIsSilent;
