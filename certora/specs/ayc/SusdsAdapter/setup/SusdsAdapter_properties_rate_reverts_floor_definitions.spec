// One sUSDS venue in December 2028, when Sky's rate has passed the adapter's premium bound, and the core its caller.

import "SusdsAdapter_properties_rate_ceiling_point_definitions.spec";

// The core comes to deposit into a venue that took 100,000 USDC in September 2026. At this rate PSM3 quotes every
// amount above zero under the adapter's floor, and nothing on the way to that check can refuse the call.
function setupSusdsQuoteUnderTheFloorPoint(env e) {
    address core = _SusdsAdapter.metaVifi();
    address usdc = _SusdsAdapter.usdc();
    address adapter = _SusdsAdapter;
    require(e.msg.sender == core, "SCOPE: the core deposits, the one caller the adapter lets past its first check");
    // (config: config.toml ayc.susds_max_premium_bps)
    require(_SusdsAdapter.getMaxPremiumBps() == 2000, "SCOPE: the premium bound of 20%, as the config sets");
    require(e.block.timestamp == 1859716800,
        "SCOPE: a block time in December 2028, two years after the config's last reading of the rate");
    require(ghostPSM3RateAt[e.block.timestamp] == 1205506838952000000000000000,
        "SCOPE: the rate the config read, 1.118858, after two years at the 3.80% a year it names");
    require(ghostAyPrincipal256 == 100000000000, "SCOPE: the basis one deposit of 100,000 USDC left");
    require(ghostERC20Balances128[SUSDS_AY_CVL()][adapter] == 90239948000000000000000,
        "SCOPE: the sUSDS PSM3 sold for that deposit, at the rate of September 2026");
    require(ghostERC20Balances128[SUSDS_AY_CVL()][PSM3_AY_CVL()] == 10000000000000000000000000,
        "SCOPE: PSM3 holds 10,000,000 sUSDS, enough to pay any deposit the core can make here");
    require(ghostERC20Balances128[usdc][core] == 400000000000,
        "SCOPE: the core's idle USDC, 400,000, as much as the config's cap of 500,000 still leaves the venue");
    require(ghostERC20Balances128[usdc][adapter] == 0, "SCOPE: the adapter keeps no USDC between calls");
    require(to_mathint(adapter) > 65535, "SCOPE: the adapter does not sit at a precompile's address");
    aySusdsCeilingPointAddresses(core);
}
