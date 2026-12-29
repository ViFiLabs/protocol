// Two listed venues, one closed after it lost all its USDC and one never funded, for a delisting and a new listing.

import "MetaVifi_one_venue_point_definitions.spec";

// The USDC the first venue took and lost, 100,000 USDC, which its adapter still reports as its principal.
definition MV_RELIST_LOST() returns mathint = 100000000000;

// The books after 400,000 USDC of deposits at the 0.25% entry fee, the registration, and the venue's loss, which a
// mark booked against the float.
function mvRelistBooks() {
    require(ghostMvAU256 == 209000000000 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: a float of 309,000 USDC less the 100,000 lost, 1,000 USDC of entry fees, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 310000000000,
        "SCOPE: the core's idle USDC, 410,000 less the 100,000 put into the venue");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The registry eight days after the registration: the deployment's two venues on its own listing values.
function mvRelistVenues(env e) {
    require(e.block.timestamp == 1795564800, "SCOPE: the call comes eight days after the registration");
    require(ghostMvAycVenuesLength == 2 && ghostMvAycVenuesElements[0] == _AycVenueA
        && ghostMvAycVenuesElements[1] == _AycVenueB && ghostMvAycListed[_AycVenueA] && ghostMvAycListed[_AycVenueB]
        && ghostMvAycExemptionSpent,
        "SCOPE: the registry lists both venues, so the first listing's exemption is spent");
    require(ghostMvAycClosed[_AycVenueA] && ghostMvAycParamsExposureCap256[_AycVenueA] == 0,
        "SCOPE: governance closed the first venue after its loss, by a cap step to zero");
    require(!ghostMvAycClosed[_AycVenueB] && ghostMvAycParamsExposureCap256[_AycVenueB] == 20000000000,
        "SCOPE: the second venue open at a cap of 20,000 USDC, within 5% of the 410,000 USDC held at its listing");
    // (config: config.toml ayc.max_gain_bps, ayc.max_gain_rate_bps)
    require(ghostMvAycParamsMaxGainBps256[_AycVenueA] == 2000 && ghostMvAycParamsMaxGainBps256[_AycVenueB] == 2000
        && currentContract.ayc.params[_AycVenueA].maxGainRateBps == 2000
        && currentContract.ayc.params[_AycVenueB].maxGainRateBps == 2000,
        "SCOPE: both venues' gain limits at the deployment's config");
    // (config: config.toml ayc.max_age, ayc.freeze_window,
    // ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age,
    // ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.freeze_window)
    require(ghostMvAycParamsMaxAge256[_AycVenueA] == 2592000 && ghostMvAycParamsFreezeWindow256[_AycVenueA] == 604800
        && ghostMvAycParamsMaxAge256[_AycVenueB] == 2592000 && ghostMvAycParamsFreezeWindow256[_AycVenueB] == 345600,
        "SCOPE: both venues' price age and freeze window at the deployment's config");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas,
    // ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas,
    // ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.read_gas,
    // ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        && currentContract.ayc.params[_AycVenueB].readGas == 70000
        && currentContract.ayc.params[_AycVenueB].writeGas == 260000,
        "SCOPE: both venues' gas limits at the deployment's config");
    require(ghostMvAycCapRaisedAt256[_AycVenueA] == 1794877200 && ghostMvAycCapRaisedAt256[_AycVenueB] == 1794963600
        && ghostMvAycSilentSince256[_AycVenueA] == 0 && ghostMvAycSilentSince256[_AycVenueB] == 0,
        "SCOPE: the venues listed an hour and a day after the registration, and never silent");
    require(ghostMvAycMarked256[_AycVenueA] == 0 && ghostMvAycMarked256[_AycVenueB] == 0,
        "SCOPE: the first venue's watermark cut to zero by the mark that booked its loss, the second never funded");
    require(currentContract.ayc.roundingBound[_AycVenueA] == 1 && currentContract.ayc.roundingBound[_AycVenueB] == 1
        && currentContract.ayc.roundingCovered[_AycVenueA] && !currentContract.ayc.roundingCovered[_AycVenueB]
        && currentContract.ayc.roundingLiability == 1 && currentContract.ayc.roundingReserve == 0
        && currentContract.ayc.pendingGain == 0,
        "SCOPE: the rounding books as deposits into the first venue alone leave them, and no pending gain");
}

// The venues' reads: the first is worth nothing and still reports its principal, the second is empty.
function mvRelistReads(env e) {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    mvOneVenueAnswers(e, sA, 0, MV_RELIST_LOST());
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 0
        && !_AycVenueB.refusesPriceUpdatedAtAt(sB) && _AycVenueB.priceUpdatedAtAt(sB) == e.block.timestamp
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) == 0,
        "SCOPE: the second venue answers no value, no principal and a price of this block");
    require(!_AycVenueB.refusesSweepAt(e, sB) && _AycVenueB.sweptAt(e, sB) == 0,
        "SCOPE: the second venue takes the delisting's sweep and has nothing to pay");
    require(ghostAycVenueRoundingBound[_AycVenueA] == 1 && ghostAycVenueRoundingBound[_AycVenueB] == 1,
        "SCOPE: a new listing hears a rounding bound of 1 raw unit, which both of the project's adapters always give");
}

// The two venues as contracts of their own, and a caller the governance lets delist and list at once, so no call is
// refused for want of the right. The core's roles and the caller are kept off the venues by the shared helpers.
function mvRelistCallerAndVenues(env e) {
    require(mvRealIsAPlainAddress(_AycVenueA) && mvRealIsAPlainAddress(_AycVenueB),
        "SCOPE: neither stand-in is a precompile or one of the core's libraries");
    mvRealHolder(e.msg.sender);
    require(VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi, to_bytes4(sig:delistAdapter(address).selector))
        && VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi,
            to_bytes4(sig:listAdapter(address, DataTypes.AdmissionParams).selector)),
        "SCOPE: the caller has the right to delist and to list a venue at once");
}

// The whole start.
function mvRelistTwoVenuesStart(env e) {
    mvOneVenueCurrency(e);
    mvRelistBooks();
    mvRelistVenues(e);
    mvRelistReads(e);
    mvRelistCallerAndVenues(e);
}
