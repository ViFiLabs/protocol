// The start of MV-RC-13: the first venue silent with its principal in it, the second one down 1,000 USDC.

import "MetaVifi_venue_slice_emptied_venue_start_definitions.spec";

// Two ERC-4626 vaults, both on the settings the config gives a venue with no row of its own, and the first one's gas.
// NOTE: The second venue is no sUSDS one, whose price does not fall. Governance lists any venue the code admits.
function mvSilentVenueRows(env e) {
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first pays first");
    requireWfMarkVenueOffPrecompiles(_AycVenueA);
    requireWfMarkVenueOffPrecompiles(_AycVenueB);
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas,
    // ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        && currentContract.ayc.params[_AycVenueB].readGas == 280000
        && currentContract.ayc.params[_AycVenueB].writeGas == 690000,
        "SCOPE: the gas caps the deployment's config gives its ERC-4626 vault");
    // (config: config.toml ayc.max_age, ayc.max_gain_rate_bps, ayc.max_gain_bps, ayc.freeze_window)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueA].maxGainRateBps == 2000
        && currentContract.ayc.params[_AycVenueB].maxGainRateBps == 2000
        && ghostWfMarkAycMaxGainBps[_AycVenueA] == 2000 && ghostWfMarkAycMaxGainBps[_AycVenueB] == 2000
        && ghostWfMarkAycFreezeWindow[_AycVenueA] == 604800 && ghostWfMarkAycFreezeWindow[_AycVenueB] == 604800,
        "SCOPE: a price age of 30 days, a gain rate and ceiling of 20%, a freeze window of 7 days, as the config sets");
    // (config: config.toml ayc.exposure_cap, -)
    require(_WaterfallMark.exposureCapOf(_AycVenueA) == 500000000000
        && _WaterfallMark.exposureCapOf(_AycVenueB) == 180000000000,
        "SCOPE: the first listing's cap of 500,000 USDC, and the second venue's cap stepped to 40% of the assets");
    require(ghostWfMarkAycCapRaisedAt[_AycVenueA] == MV_EMPTIED_LISTED_AT()
        && ghostWfMarkAycCapRaisedAt[_AycVenueB] == MV_EMPTIED_LAST_RAISE_AT(),
        "SCOPE: the first venue's cap set at its listing, the second one's last raised seven weeks later");
    require(!ghostWfMarkAycClosed[_AycVenueA] && !ghostWfMarkAycClosed[_AycVenueB]
        && ghostWfMarkAycSilentSince[_AycVenueA] == 0 && ghostWfMarkAycSilentSince[_AycVenueB] == 0,
        "SCOPE: neither venue closed, neither seen silent by a mark");
    require(ghostWfMarkAycRoundingBound[_AycVenueA] == 1 && ghostWfMarkAycRoundingBound[_AycVenueB] == 1
        && ghostWfMarkAycRoundingLiability == 2 && ghostWfMarkAycRoundingReserve == 1,
        "SCOPE: the rounding books after a first deposit into each venue, one raw unit of bound apiece");
    requireWfMarkVenueAsAdmitted(e, _AycVenueA);
    requireWfMarkVenueAsAdmitted(e, _AycVenueB);
    requireWfMarkTwoOnTheList(_AycVenueA, _AycVenueB);
}

// What the two venues answer, and when a mark or a first deposit last stamped each.
function mvSilentVenueAnswers(env e) {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(_AycVenueA.refusesValuationAt(sA), "SCOPE: the case, the first venue refuses its value read");
    require(!_AycVenueA.refusesPrincipalAt(sA) && _AycVenueA.principalAt(sA) == 260000000000,
        "SCOPE: the first venue still holds the 260,000 USDC put in, so the mark finds it silent, not empty");
    require(!_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 179000000000
        && !_AycVenueB.refusesPriceUpdatedAtAt(sB) && _AycVenueB.priceUpdatedAtAt(sB) == e.block.timestamp
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) == 180000000000,
        "SCOPE: the second venue answers 179,000 USDC at this block's price, 1,000 less than was put in");
    require(to_mathint(ghostEmptiedMarkedAt[_AycVenueA]) == MV_EMPTIED_LISTED_AT()
        && to_mathint(ghostEmptiedMarkedAt[_AycVenueB]) == MV_EMPTIED_LAST_RAISE_AT(),
        "SCOPE: no mark since each venue's first deposit, at its listing and on the day of its last raise");
}

// The whole start: 450,000 USDC of assets on the payout examples' books, 1,000 of them lost and not marked yet.
function setupMvSilentVenueBesideALoss(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);
    require(to_mathint(e.block.timestamp) == MV_EMPTIED_PAYOUT_AT(),
        "SCOPE: the mark runs the day after the second venue's last raise and first deposit");
    mvSilentVenueRows(e);
    mvExampleBooks();
    require(aU == MV_EXAMPLE_FLOAT() && tU == MV_EXAMPLE_FEES(),
        "SCOPE: the vault's float and the manager's fees the deposits and the registration leave");
    require(ghostERC20Balances128[_WaterfallMark.usdcToken()][_WaterfallMark] == 10000000000,
        "SCOPE: the core's idle USDC at 10,000");
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 260000000000
        && _WaterfallMark.watermarkOf(_AycVenueB) == 180000000000,
        "SCOPE: the venues marked at the 260,000 and 180,000 USDC the Allocator deployed");
    mvSilentVenueAnswers(e);
    mvEmptiedVenueAddresses(e);
}
