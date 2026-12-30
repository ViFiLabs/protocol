// One start the calls reach: the deployment's genesis books, one more deposit, one funded redemption and a venue loss.

import "ViFiLens_LinkedMetaVifi_raise_share_definitions.spec";

methods {
    function _MetaVifi.tU() external returns (uint256) envfree;
    function _MetaVifi.usdc() external returns (address) envfree;
    function _MetaVifi.poolManager() external returns (address) envfree;
    function _MetaVifi.adapters(uint256) external returns (address) envfree;
    function _MetaVifi.aycMarked(address) external returns (uint256) envfree;
    function _MetaVifi.pendingLossSinceView() external returns (uint256) envfree;
}

// The need of the start's loss: 65,000 USDC less the free float of 10,504.699248 and the headroom of 50,000.
definition LENS_START_NEED() returns mathint = 4495300752;

// The currency's books near genesis, and the pool's legs. v4's rounding is kept, so this is not a state the code
// produces.
function pinLensStartCurrency(env e, bytes32 id) {
    DataTypes.Currency c = _MetaVifi.currency(e, id);
    require(!c.terminated && !c.ftIsCurrency0 && c.ft != 0 && c.rt != 0 && c.ft != c.rt,
        "SCOPE: a live currency, its fiat token as currency1");
    require(ghostERC20TotalSupply256[c.ft] == 66450000 * 10^18 && ghostERC20TotalSupply256[c.rt] == 50000 * 10^18,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(c.sU == 100000 * 10^6 && c.hU == 0 && c.qU == 0 && c.bU == 0,
        "SCOPE: the escrow of the provision, its hub moved into it, and no fee or rent yet");
    require(c.zF == 49173000000000000000000004 && c.zR == 21820 && c.xR == 49999999999999999978180,
        "SCOPE: the parked books near genesis, v4's rounding kept");
    require(ghostLensShareRedemptionLeg(c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee,
            c.vpammKey.tickSpacing, c.vpammKey.hooks, false) == 49999999999999999978180
        && ghostLensShareFiatLeg(c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee,
            c.vpammKey.tickSpacing, c.vpammKey.hooks, false) == 3322499999999999999999996,
        "SCOPE: the two legs of the ledger near genesis, v4's rounding kept");
    require(ghostOptimalR(13954500 * 10^18, 49999999999999999978180, 3322499999999999999999996, 1329 * 10^18)
        == 9884033678782713277007, "SAFE: the exit root the code computes at these books");
    require(ghostLensShareCapacity(21820, 49173000000000000000000004, 1329 * 10^18, 40115966321217286701173,
        49999999999999999978180, 3322499999999999999999996) == 38947368421,
        "SAFE: the capacity the code computes at these books");
}

// The vault's books: 458,625 USDC of float after a deposit of 450,000, then a redemption funded with 447,000
function pinLensStartVault(env e) {
    require(_MetaVifi.aU() == 457504699248 && _MetaVifi.tU() == 2495300752 && _MetaVifi.aResU() == 447000 * 10^6,
        "SCOPE: the float, the manager's fees and the reserve after the redemption's exit fee");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 60000 * 10^6,
        "SCOPE: 560,000 USDC came in and 500,000 went to the venue");
    require(_MetaVifi.pendingLossSinceView() == 0, "SCOPE: no loss is pending before the call");
}

// The venue: 500,000 USDC deposited, 435,000 left, its price read in this block
function pinLensStartVenue(env e) {
    require(_MetaVifi.adapterCount() == 1, "UNSAFE: one listed venue");
    address venue = _MetaVifi.adapters(0);
    DataTypes.AdmissionParams params = _MetaVifi.admissionParams(e, venue);
    // (config: config.toml ayc.exposure_cap, ayc.max_age, ayc.freeze_window)
    require(params.exposureCap == 500000 * 10^6 && params.maxAge == 2592000 && params.freezeWindow == 604800,
        "SCOPE: the venue's admission at the deployment's config");
    require(_MetaVifi.aycMarked(venue) == 500000 * 10^6, "SCOPE: the venue is marked at its deposit");
    require(ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)] && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)]
        && ghostWfVenueValue[venue] == 435000 * 10^6 && ghostWfVenuePriceTime[venue] == e.block.timestamp,
        "SCOPE: the venue answers with a fresh price and 65,000 USDC less than its mark");
}

// Pins the start and returns its currency
function pinLensRaiseShareStart(env e) returns bytes32 {
    require(_MetaVifi.currencyCount() == 1, "UNSAFE: one registered currency");
    bytes32 id = _MetaVifi.currencyAt(0);
    pinLensStartCurrency(e, id);
    pinLensStartVault(e);
    pinLensStartVenue(e);
    return id;
}
