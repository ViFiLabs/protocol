// One sUSDS venue above its gain ceiling, and the core's pull of the whole value it counts.

import "SusdsAdapter_properties_rate_definitions.spec";

// The value the venue counts, 120,000 USDC in 6 decimals: the basis and a fifth of it.
definition AY_SUSDS_CEILING_POINT_PULL() returns uint256 = 120000000000;

// The value the pull leaves in the venue, 4,999.999998 USDC.
definition AY_SUSDS_CEILING_POINT_LEFT() returns mathint = 4999999998;

// The USDC, sUSDS or PSM3 itself.
definition AY_SUSDS_CEILING_POINT_TOKEN_OR_PSM(address a) returns bool =
    a == USDC_AY_CVL() || a == SUSDS_AY_CVL() || a == PSM3_AY_CVL();

// The core's float, fees and cash once LPs put in 2,100,000 USDC, two venues got 600,000 and a claim is due.
function aySusdsCeilingPointCoreLedger(address core) {
    require(ghostMvCvlUsdc == _SusdsAdapter.usdc(), "SCOPE: the core holds the adapter's USDC");
    require(ghostMvCvlAU256 == 2089737468668 && ghostMvCvlTU256 == 10262531329,
        "SCOPE: the core's float and manager fees after the entry and exit fees and the deposits' rounding");
    require(ghostMvCvlAResU256 == 2000000000000, "SCOPE: 2,000,000 USDC reserved for the claim being paid");
    require(ghostERC20Balances128[_SusdsAdapter.usdc()][core] == 1500000000000,
        "SCOPE: the core's idle USDC, 500,000 short of the claim");
    require(ghostMvCvlResidual256 == 0 && ghostMvCvlNavRest256 == 0 && ghostMvCvlPausedUntil256 == 0,
        "SCOPE: no loss to book, no currency registered and no pause");
}

// The core's row for this venue, listed second behind a vault that got 500,000 USDC, and its totals over both.
function aySusdsCeilingPointCoreVenueRow() {
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age)
    require(ghostMvCvlMaxAge256[_SusdsAdapter] == 2592000, "SCOPE: the venue's longest price age, as the config sets");
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.freeze_window)
    require(ghostMvCvlFreezeWindow256[_SusdsAdapter] == 345600, "SCOPE: the venue's freeze window, as the config sets");
    require(ghostMvCvlExposureCap256[_SusdsAdapter] == 100000000000,
        "SCOPE: a cap of 100,000 USDC, under the 5% of the core's funds a second listing may take");
    require(ghostMvCvlAycMarked256[_SusdsAdapter] == 99999999999,
        "SCOPE: the core's record of the 100,000 USDC deposit, a unit less by PSM3's rounding");
    require(ghostMvCvlAdapterCount256 == 2 && ghostMvCvlAycTotal256 == 619999999999
        && ghostMvCvlAycFrozenHeld256 == 0,
        "SCOPE: two venues, worth 499,999.999999 and 120,000 USDC as the core counts them, neither silent");
}

// The core, its keeper and factory, PSM3's pocket and its rate source: no precompile, and none another's address.
function aySusdsCeilingPointAddresses(address core) {
    address keeper = ghostMvCvlKeeper;
    address factory = ghostMvCvlFactory;
    address pocket = ghostPSM3RatePocket;
    address provider = ghostPSM3RateProvider;
    require(to_mathint(core) > 65535 && to_mathint(keeper) > 65535 && to_mathint(factory) > 65535
        && to_mathint(pocket) > 65535 && to_mathint(provider) > 65535,
        "SCOPE: no neighbour of the adapter sits at a precompile's address");
    require(keeper != core && keeper != factory && keeper != pocket && keeper != provider && keeper != _SusdsAdapter
        && factory != core && factory != pocket && factory != provider && factory != _SusdsAdapter
        && provider != core && provider != pocket && provider != _SusdsAdapter,
        "SCOPE: the keeper, the factory and PSM3's rate source are contracts of their own");
    require(!AY_SUSDS_CEILING_POINT_TOKEN_OR_PSM(keeper) && !AY_SUSDS_CEILING_POINT_TOKEN_OR_PSM(factory)
        && !AY_SUSDS_CEILING_POINT_TOKEN_OR_PSM(provider) && pocket != USDC_AY_CVL() && pocket != SUSDS_AY_CVL(),
        "SCOPE: none of them is the USDC, sUSDS or PSM3, though PSM3 may be its own pocket");
}

// The venue after one deposit of 100,000 USDC and a gift of sUSDS bought for 25,000 USDC, the core its caller.
function setupSusdsCeilingPoint(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    address core = _SusdsAdapter.metaVifi();
    // (config: config.toml ayc.max_gain_bps)
    require(ghostMvCvlMaxGainBps256[_SusdsAdapter] == 2000, "SCOPE: the gain ceiling of 20%, as the config sets");
    require(ghostPSM3RateAt[e.block.timestamp] == 1108156666934249563000000000,
        "SCOPE: Sky's sUSDS rate on Base that the config quotes");
    require(ghostAyPrincipal256 == 100000000000, "SCOPE: the basis one deposit of 100,000 USDC leaves");
    require(ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter] == 112799935000000000000000,
        "SCOPE: the sUSDS PSM3 sold for the deposit and for a gift of 25,000 USDC, worth 124,999.999999 USDC");
    require(e.msg.sender == core && to == core, "SCOPE: the core pulls to itself, as its funding does");
    require(ghostPSM3RatePocket != core && ghostPSM3RatePocket != _SusdsAdapter,
        "SCOPE: PSM3 keeps its USDC outside the protocol");
    require(e.block.timestamp == 1788296549, "SCOPE: a block time in September 2026, when that rate held");
    aySusdsCeilingPointCoreLedger(core);
    aySusdsCeilingPointCoreVenueRow();
    aySusdsCeilingPointAddresses(core);
}
