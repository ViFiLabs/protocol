// A vault whose one venue lost 200,000 of its 300,000 USDC while its redeemers wait: the mark cannot place all of it.

import "../core/MetaVifi_real_registration_definitions.spec";

// ==================== Definitions ====================

// The venue's fall since the last mark: marked at the 300,000 USDC put in, worth 100,000 now.
definition MV_UNPLACED_VENUE_MARK() returns mathint = 300000000000;
definition MV_UNPLACED_VENUE_VALUE() returns mathint = 100000000000;

// The USDC set aside for redeemers whose epoch was fulfilled: 200,000 less the 25 bps exit fee.
definition MV_UNPLACED_RESERVED() returns mathint = 199500000000;

// The core's idle USDC, 400,000 deposited and 10,000 paid at the registration, less the 300,000 put into the venue.
definition MV_UNPLACED_IDLE() returns mathint = 110000000000;

// The one currency as its registration left it: nobody has traded.
function mvUnplacedLossCurrency(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed");
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealNothingOpenWithV4();
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealGenesisBooks();
    require(ghostMvOneCurrencyLockedD256 == 0, "SCOPE: no closing rate, as the currency was never closed");
    mvRealFiatHolders();
    require(MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager()),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: governance co-signed no termination");
}

// The vault's books: 90,000 USDC of the float went into the registration, and 200,000 is owed to one fulfilled epoch.
function mvUnplacedLossVaultBooks(env e) {
    require(ghostMvAU256 == 308500000000 && ghostMvAResU256 == MV_UNPLACED_RESERVED(),
        "SCOPE: a float of 308,500 USDC, of which 199,500 is reserved, so 109,000 can take a loss");
    require(ghostMvTU256 == 1500000000, "SCOPE: 1,000 USDC of entry fees and 500 of the exit fee are booked");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == MV_UNPLACED_IDLE(),
        "SCOPE: the core's idle USDC at 110,000");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise yet");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The first stand-in, the one venue listed, with the settings the deployment gives its first venue. It answers its
// reads: 100,000 USDC of the 300,000 put in.
function mvUnplacedLossVenue(env e) {
    require(e.block.timestamp == 1795046400, "SCOPE: the call comes two days after the registration");
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == _AycVenueA && ghostMvAycListed[_AycVenueA]
        && !ghostMvAycClosed[_AycVenueA] && ghostMvAycExemptionSpent,
        "SCOPE: one open venue listed, the first, so its cap skipped the ramp");
    require(mvRealIsAPlainAddress(_AycVenueA) && mvRealIsAPlainAddress(_AycVenueB),
        "SCOPE: neither stand-in is a precompile or one of the core's libraries");
    // Storage no code of this scene reads cannot be read here either, so these come through the core's own getters.
    DataTypes.AdmissionParams listing = _MetaVifi.admissionParams(e, _AycVenueA);
    // (config: config.toml ayc.gas.8453, the first venue's row, read_gas and write_gas, and ayc.max_gain_rate_bps)
    require(listing.readGas == 280000 && listing.writeGas == 690000 && listing.maxGainRateBps == 2000,
        "SCOPE: the first venue's gas limits and its yearly gain limit in the config");
    // (config: config.toml ayc.exposure_cap, ayc.max_age, ayc.freeze_window, ayc.max_gain_bps)
    require(ghostMvAycParamsExposureCap256[_AycVenueA] == 500000000000
        && ghostMvAycParamsMaxAge256[_AycVenueA] == 2592000 && ghostMvAycParamsFreezeWindow256[_AycVenueA] == 604800
        && ghostMvAycParamsMaxGainBps256[_AycVenueA] == 2000,
        "SCOPE: a cap of 500,000 USDC and the age, freeze window and gain ceiling the config sets");
    require(ghostMvAycCapRaisedAt256[_AycVenueA] == 1794960000 && ghostMvAycSilentSince256[_AycVenueA] == 0,
        "SCOPE: the venue listed a day before the call, and never silent");
    require(_MetaVifi.pendingGain(e) == 0, "SCOPE: no paid-out gain waits for this mark");
    require(ghostMvAycMarked256[_AycVenueA] == MV_UNPLACED_VENUE_MARK(),
        "SCOPE: the venue marked at the 300,000 USDC put in");
    uint256 s = _AycVenueA.stateCount();
    require(to_mathint(s) < 2^128, "SAFE: a stand-in's state index counts its moves from zero");
    require(!_AycVenueA.refusesValuationAt(s) && to_mathint(_AycVenueA.valuationAt(s)) == MV_UNPLACED_VENUE_VALUE(),
        "SCOPE: the venue answers its value read with 100,000 USDC");
    require(!_AycVenueA.refusesPriceUpdatedAtAt(s) && _AycVenueA.priceUpdatedAtAt(s) == e.block.timestamp,
        "SCOPE: the venue's price is of this block, as a lending vault's always is");
    require(!_AycVenueA.refusesPrincipalAt(s) && to_mathint(_AycVenueA.principalAt(s)) == MV_UNPLACED_VENUE_MARK(),
        "SCOPE: the venue answers its principal read with the 300,000 USDC put in");
}

// The second stand-in, never listed, so its row is empty.
function mvUnplacedLossSecondVenue() {
    require(ghostMvAycVenuesElements[1] == 0 && !ghostMvAycListed[_AycVenueB] && !ghostMvAycClosed[_AycVenueB]
        && ghostMvAycParamsExposureCap256[_AycVenueB] == 0 && ghostMvAycParamsMaxGainBps256[_AycVenueB] == 0
        && ghostMvAycParamsMaxAge256[_AycVenueB] == 0 && ghostMvAycParamsFreezeWindow256[_AycVenueB] == 0
        && ghostMvAycSilentSince256[_AycVenueB] == 0 && ghostMvAycCapRaisedAt256[_AycVenueB] == 0
        && ghostMvAycMarked256[_AycVenueB] == 0, "SCOPE: the second stand-in was never listed");
}

// What the deployment sets, and who calls.
function mvUnplacedLossDeployment(env e) {
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml termination.grace_window, termination.theta_min_ceiling)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_thetaMinCeiling == 500000000000000000
        // (config: config.toml governance.windows.pending_loss_window)
        && _MetaVifi.i_pendingLossWindow == 604800,
        "SCOPE: the core's grace and loss windows and its theta ceiling at the deployment's config");
    require(mvRealIsAPlainAddress(_MetaVifi), "SCOPE: the core is no precompile and none of its own libraries");
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
    require(e.msg.sender == ghostMvKeeper && e.msg.value == 0, "SCOPE: the core's keeper calls");
}

// The whole start of the mark.
function setupMvMarkUnplacedLoss(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvUnplacedLossCurrency(e);
    mvUnplacedLossVaultBooks(e);
    mvUnplacedLossVenue(e);
    mvUnplacedLossSecondVenue();
    mvUnplacedLossDeployment(e);
}

// The library's mark of this venue, by its own steps: its fall is all the books miss. The free float takes it, then the
// headroom, the hub and fee book being empty. Nothing is written, so the escrow keeps what the code would spend.
function mvUnplacedLossMarkAnswer(uint256 aU) returns (uint256, uint256, uint256, uint256) {
    mathint loss = MV_UNPLACED_VENUE_MARK() - MV_UNPLACED_VENUE_VALUE();
    mathint fromFloat = to_mathint(aU) < loss ? to_mathint(aU) : loss;
    mathint afterFloat = loss - fromFloat;
    mathint headroom = libHeadroomCVL();
    mathint shortfall = afterFloat > headroom ? afterFloat - headroom : 0;
    return (0, require_uint256(aU - fromFloat), require_uint256(shortfall),
        require_uint256(MV_UNPLACED_IDLE() + MV_UNPLACED_VENUE_VALUE()));
}
