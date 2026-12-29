// One currency nobody has traded and one listed venue, a day after its listing. Two runs share it, each with its books.

import "../core/MetaVifi_real_unread_limits_definitions.spec";

// The currency as its registration left it, and what the deployment sets.
function mvOneVenueCurrency(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed");
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    mvRealNothingOpenWithV4();
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealGenesisBooks();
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
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
}

// The first stand-in, the one venue listed, with the settings the deployment gives its first venue. Its cap is set by
// each run.
function mvOneVenueAsListed(env e) {
    require(e.block.timestamp == 1795046400, "SCOPE: the call comes two days after the registration");
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == _AycVenueA && ghostMvAycListed[_AycVenueA]
        && !ghostMvAycClosed[_AycVenueA], "SCOPE: one open venue listed, the first stand-in");
    require(mvRealIsAPlainAddress(_AycVenueA) && mvRealIsAPlainAddress(_AycVenueB),
        "SCOPE: neither stand-in is a precompile or one of the core's libraries");
    // (config: config.toml ayc.gas.8453, the first venue's row, read_gas and write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000,
        "SCOPE: the first venue's gas limits in the config");
    // (config: config.toml ayc.max_age, ayc.freeze_window, ayc.max_gain_rate_bps)
    require(ghostMvAycParamsMaxAge256[_AycVenueA] == 2592000 && ghostMvAycParamsFreezeWindow256[_AycVenueA] == 604800
        && ghostMvAycParamsMaxGainBps256[_AycVenueA] == 2000,
        "SCOPE: a price age of 30 days, a freeze window of 7 days and a gain of 20% a year, as the config sets");
    require(ghostMvAycCapRaisedAt256[_AycVenueA] == 1794960000 && ghostMvAycSilentSince256[_AycVenueA] == 0,
        "SCOPE: the venue listed a day before the call, and never silent");
    require(currentContract.ayc.roundingBound[_AycVenueA] == 1 && currentContract.ayc.roundingCovered[_AycVenueA]
        && currentContract.ayc.roundingLiability == 1 && currentContract.ayc.roundingReserve == 0
        && currentContract.ayc.pendingGain == 0,
        "SCOPE: the rounding books as a first deposit into one venue leaves them, and no pending gain");
}

// The venue answers its reads before the call, its price of this block.
function mvOneVenueAnswers(env e, uint256 s, mathint value, mathint principal) {
    require(to_mathint(s) < 2^128, "SAFE: a stand-in's state index counts its moves from zero");
    require(!_AycVenueA.refusesValuationAt(s) && to_mathint(_AycVenueA.valuationAt(s)) == value,
        "SCOPE: the venue answers its value read");
    require(!_AycVenueA.refusesPriceUpdatedAtAt(s) && _AycVenueA.priceUpdatedAtAt(s) == e.block.timestamp,
        "SCOPE: the venue's price is of this block, as a lending vault's always is");
    require(!_AycVenueA.refusesPrincipalAt(s) && to_mathint(_AycVenueA.principalAt(s)) == principal,
        "SCOPE: the venue answers its principal read");
}

// --- the deposit that zeroes a watermark ---

// The books after 400,000 USDC of deposits, the registration and a first venue deposit of 2 raw units, of which the
// venue's value shows one. The other one was booked against the float.
function mvOneUnitWatermarkBooks() {
    require(ghostMvAU256 == 308999999999 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: a float of 309,000 USDC less one raw unit and 1,000 USDC of entry fees, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 409999999998,
        "SCOPE: the core's idle USDC, 410,000 less the two raw units deposited");
    require(ghostMvAycMarked256[_AycVenueA] == 1, "SCOPE: the venue's watermark is one raw unit");
}

// The venue around the deposit. The real adapter refuses one that costs over 2 raw units (BaseAYCAdapter.deposit).
// The cap here leaves room for one, and that unit and the one the venue already held are the most it can cost.
function mvOneUnitWatermarkVenue(env e) {
    require(ghostMvAycParamsExposureCap256[_AycVenueA] == 3,
        "SCOPE: governance cut the venue's cap to 3 raw units, one above what was put in");
    uint256 s = _AycVenueA.stateCount();
    mvOneVenueAnswers(e, s, 1, 2);
    require(!_AycVenueA.refusesDepositAt(s), "SCOPE: the venue takes the deposit");
    uint256 next = require_uint256(s + 1);
    require(!_AycVenueA.refusesValuationAt(next) && _AycVenueA.valuationAt(next) == 0,
        "SCOPE: after the deposit the venue's value rounds down to zero");
}

// --- the draw that pulls the venue ---

// The settled claim the vault draws, 308,726.25 USDC, and what the venue has to pay of it, over the 110,000 idle.
definition MV_VENUE_DRAW_CLAIM() returns mathint = 308726250000;
definition MV_VENUE_DRAW_ASK() returns mathint = 198726250000;

// The books after 400,000 USDC of deposits, the registration, 300,000 USDC put into the venue, and one settled claim
// that takes the whole float; the exit fee has taken what was left of it. How many shares it burned is not pinned.
function mvVenueDrawBooks() {
    require(ghostMvAU256 == MV_VENUE_DRAW_CLAIM() && ghostMvAResU256 == MV_VENUE_DRAW_CLAIM(),
        "SCOPE: the float is 308,726.25 USDC, all of it reserved for one settled claim");
    require(ghostMvTU256 == 1273750000, "SCOPE: 1,000 USDC of entry fee and 273.75 of the exit fee are booked");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110000000000,
        "SCOPE: the core's idle USDC at 110,000, less than the claim");
    require(ghostMvAycMarked256[_AycVenueA] == 300000000000, "SCOPE: the venue marked at the 300,000 USDC put in");
}

// The venue around the draw: it pays exactly what it is asked and gives up exactly that much value.
function mvVenueDrawVenue(env e) {
    // (config: config.toml ayc.exposure_cap)
    require(ghostMvAycParamsExposureCap256[_AycVenueA] == 500000000000,
        "SCOPE: a cap of 500,000 USDC, as the config sets");
    uint256 s = _AycVenueA.stateCount();
    mvOneVenueAnswers(e, s, 300000000000, 300000000000);
    require(!_AycVenueA.refusesWithdrawableAt(s) && _AycVenueA.withdrawableAt(s) == 300000000000
        && !_AycVenueA.refusesWithdrawAt(s), "SCOPE: the venue can pay all it holds, and does not refuse");
    require(to_mathint(_AycVenueA.deliveredAt(s)) == MV_VENUE_DRAW_ASK()
        && to_mathint(_AycVenueA.consumedAt(s)) == MV_VENUE_DRAW_ASK(),
        "SCOPE: the venue pays 198,726.25 USDC, what the claim is short of, and its value falls by the same");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_AycVenueA] == 300000000000,
        "SCOPE: the stand-in holds the USDC that was put into it");
}
