// The start of the venue slice's payout examples, which import this file: one currency and two funded venues on the
// deployment's settings, then the first venue's answers before and after the payout of an example.

import "MetaVifi_venue_slice_definitions.spec";
import "MetaVifi_venue_slice_mark_principal_dispatch.spec";
import "MetaVifi_venue_slice_pull_gain_admitted_definitions.spec";

methods {
    function _WaterfallMark.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.rentOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
    function _WaterfallMark.pendingGainOf() external returns (uint256) envfree;
    function _WaterfallMark.exposureCapOf(address) external returns (uint256) envfree;
}

// The vault's float after 140,000 USDC of deposits, one registration and one raw unit for the rounding reserve.
definition MV_EXAMPLE_FLOAT() returns uint256 = 49649999999;

// The manager's fee book, the 0.25% entry fee of those deposits.
definition MV_EXAMPLE_FEES() returns uint256 = 350000000;

// The venue list and its rows: both venues open, never silent, on the settings the deployment lists them with.
function mvExampleVenueRows(env e) {
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins, the first pays first");
    requireWfMarkVenueOffPrecompiles(_AycVenueA);
    requireWfMarkVenueOffPrecompiles(_AycVenueB);
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas,
    // ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas,
    // ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.read_gas,
    // ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.write_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        && currentContract.ayc.params[_AycVenueB].readGas == 70000
        && currentContract.ayc.params[_AycVenueB].writeGas == 260000,
        "SCOPE: the gas caps the deployment's config gives its two venues");
    // (config: config.toml ayc.max_age, ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].maxAge == 2592000,
        "SCOPE: a price age of 30 days, as the deployment's config sets");
    // (config: config.toml ayc.max_gain_rate_bps, ayc.max_gain_rate_bps)
    require(currentContract.ayc.params[_AycVenueA].maxGainRateBps == 2000
        && currentContract.ayc.params[_AycVenueB].maxGainRateBps == 2000,
        "SCOPE: a gain rate of 20% a year, as the deployment's config sets");
    // (config: config.toml ayc.max_gain_bps, ayc.max_gain_bps)
    require(ghostWfMarkAycMaxGainBps[_AycVenueA] == 2000 && ghostWfMarkAycMaxGainBps[_AycVenueB] == 2000,
        "SCOPE: a gain ceiling of 20%, as the deployment's config sets");
    // (config: config.toml ayc.exposure_cap, -)
    require(_WaterfallMark.exposureCapOf(_AycVenueA) == 500000000000
        && _WaterfallMark.exposureCapOf(_AycVenueB) == 180000000000,
        "SCOPE: the first listing's cap of 500,000 USDC, and the second venue's cap stepped to 40% of the assets");
    require(!ghostWfMarkAycClosed[_AycVenueA] && !ghostWfMarkAycClosed[_AycVenueB]
        && ghostWfMarkAycSilentSince[_AycVenueA] == 0 && ghostWfMarkAycSilentSince[_AycVenueB] == 0,
        "SCOPE: neither venue closed, neither seen silent by a mark");
    requireWfMarkVenueAsAdmitted(e, _AycVenueA);
    requireWfMarkVenueAsAdmitted(e, _AycVenueB);
    requireWfMarkTwoOnTheList(_AycVenueA, _AycVenueB);
    require(ghostWfMarkAycRoundingLiability == 2 && ghostWfMarkAycRoundingReserve == 1,
        "SCOPE: the rounding books after a first deposit into each venue, one raw unit of bound apiece");
}

// The books: one live currency after its registration and 300,000 USDC of fiat purchases at the 0.2% fee.
function mvExampleBooks() {
    require(_WaterfallMark.currencyCount() == 1, "SCOPE: one currency, the deployment's count");
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    require(!_WaterfallMark.isTerminated(c0), "SCOPE: the currency is live");
    require(_WaterfallMark.escrowOf(c0) == 399400000000 && _WaterfallMark.vaultFeeOf(c0) == 600000000
        && _WaterfallMark.hubOf(c0) == 0 && _WaterfallMark.rentOf(c0) == 0,
        "SCOPE: 399,400 USDC of escrow and 600 of vault fees, no hub book and no rent book");
    require(_WaterfallMark.pendingGainOf() == 0, "SCOPE: no pending gain before the payout");
}

// The first venue answers the payout's reads: its value, and zero as its payable amount, the answer AycLib takes as
// unknown and the one the deployment's first vault gives.
function mvExampleFirstVenueIsWorth(uint256 worth) {
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == worth,
        "SCOPE: the first venue answers this value before the payout");
    require(!_AycVenueA.refusesWithdrawableAt(s) && _AycVenueA.withdrawableAt(s) == 0,
        "SCOPE: the first venue reports zero as payable, as a Morpho V2 vault does");
    require(ghostERC20Balances128[_WaterfallMark.usdcToken()][_AycVenueA] == worth,
        "SCOPE: the first venue can pay its whole value");
}

// The first venue pays the pull in full and its value falls by consumed, as BaseAYCAdapter.withdrawExact reports.
function mvExampleFirstVenuePays(uint256 pull, uint256 consumed) {
    uint256 s = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesWithdrawAt(s) && _AycVenueA.deliveredAt(s) == pull
        && _AycVenueA.consumedAt(s) == consumed,
        "SCOPE: the first venue pays exactly the pull and reports the fall of its own value");
}

// What the first venue answers after the pull: a value at a fresh price, and the principal withdrawExact scales down.
function mvExampleFirstVenueIsLeftWith(env e, uint256 worth, uint256 principal) {
    uint256 s = mvVenueNextState(_AycVenueA.stateCount());
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == worth
        && !_AycVenueA.refusesPriceUpdatedAtAt(s) && _AycVenueA.priceUpdatedAtAt(s) == e.block.timestamp,
        "SCOPE: the first venue answers this value after the pull, its price fresh");
    require(!_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == principal,
        "SCOPE: the principal BaseAYCAdapter.withdrawExact leaves after the pull");
}
