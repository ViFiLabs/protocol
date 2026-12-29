// The sUSDS venue on the client's settings, a day after a mark, as its price passes 30 days with no new relay.

import "MetaVifi_ayc_cap_slice_definitions.spec";
import "MetaVifi_ayc_fund_dispatch.spec";
import "../waterfall/MetaVifi_waterfall_slice_read_word.spec";

using AirlockLib as _LateRelayAirlockLib;
using AycLib as _LateRelayAycLib;
using GuarantorLib as _LateRelayGuarantorLib;
using MintLib as _LateRelayMintLib;
using OtcLib as _LateRelayOtcLib;
using TerminationLib as _LateRelayTerminationLib;
using VARQLib as _LateRelayVARQLib;
using WaterfallLib as _LateRelayWaterfallLib;

// When the savings rate last reached the chain; the venue's price carries this time.
definition MV_LATE_RELAY_AT() returns mathint = 1794873600;

// What the core has booked for the venue, the deposit and nine days of interest, 40,036.801802 USDC.
definition MV_LATE_RELAY_BOOKED() returns mathint = 40036801802;

// What the venue is worth at the first read, 40,040.722507 USDC, and at the second one two hours later.
definition MV_LATE_RELAY_FIRST_VALUE() returns uint256 = 40040722507;
definition MV_LATE_RELAY_SECOND_VALUE() returns uint256 = 40041063456;

// The venue's settings and its booked value.
function mvLateRelayVenue() {
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age)
    require(_AycSlice.ayc.params[_AycVenueA].maxAge == 2592000,
        "SCOPE: a price age of 30 days at most, as the deployment lists sUSDS");
    require(_AycSlice.exposureCapOf(_AycVenueA) == 50000000000,
        "SCOPE: the cap of 50,000 USDC a second venue gets in a core with 1,000,000 USDC");
    require(to_mathint(_AycSlice.markedOf(_AycVenueA)) == MV_LATE_RELAY_BOOKED(),
        "SCOPE: a deposit of 40,000 USDC and the interest one mark booked nine days later");
}

// The core's USDC, a token the deployment wires.
function mvLateRelayUsdc() {
    address usdc = _AycSlice.usdcTokenOf();
    require(to_mathint(usdc) > 65535 && usdc != _LateRelayAirlockLib && usdc != _LateRelayAycLib
        && usdc != _LateRelayGuarantorLib && usdc != _LateRelayMintLib && usdc != _LateRelayOtcLib
        && usdc != _LateRelayTerminationLib && usdc != _LateRelayVARQLib && usdc != _LateRelayWaterfallLib,
        "SCOPE: the USDC is a token of its own, no precompile and none of the core's libraries");
}

// The rest of the listing that this scene's code reads: the gas limits, and that the venue is listed and open.
function mvLateRelayListing() {
    require(to_mathint(_AycVenueA) > 65535 && _AycVenueA != _AycSlice.usdcTokenOf(),
        "SCOPE: the venue is a contract of its own: no precompile and not the USDC");
    require(_AycVenueA != _LateRelayAirlockLib && _AycVenueA != _LateRelayAycLib
        && _AycVenueA != _LateRelayGuarantorLib && _AycVenueA != _LateRelayMintLib
        && _AycVenueA != _LateRelayOtcLib && _AycVenueA != _LateRelayTerminationLib
        && _AycVenueA != _LateRelayVARQLib && _AycVenueA != _LateRelayWaterfallLib,
        "SCOPE: the venue is none of the core's libraries");
    // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.read_gas)
    require(_AycSlice.ayc.params[_AycVenueA].readGas == 70000,
        "SCOPE: the gas the core forwards to a read, as the config sets it for sUSDS");
    // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.write_gas)
    require(_AycSlice.ayc.params[_AycVenueA].writeGas == 260000,
        "SCOPE: the gas the core forwards to a withdrawal, as the config sets it for sUSDS");
    require(_AycSlice.ayc.listed[_AycVenueA] && !_AycSlice.ayc.closed[_AycVenueA], "SCOPE: a venue listed and open");
}

// The contracts the two reads never call: the core's eight libraries and the second venue.
function mvLateRelayIdleContracts() {
    require(to_mathint(_LateRelayAirlockLib) > 65535 && to_mathint(_LateRelayAycLib) > 65535
        && to_mathint(_LateRelayGuarantorLib) > 65535 && to_mathint(_LateRelayMintLib) > 65535
        && to_mathint(_LateRelayOtcLib) > 65535 && to_mathint(_LateRelayTerminationLib) > 65535
        && to_mathint(_LateRelayVARQLib) > 65535 && to_mathint(_LateRelayWaterfallLib) > 65535
        && to_mathint(_AycVenueB) > 65535 && _AycVenueB != _AycSlice.usdcTokenOf(),
        "SCOPE: the libraries and the second venue are no precompile, and the second venue is not the USDC");
}

// The venue's answers at the first read, one hour before the price turns 30 days old.
function mvLateRelayAnswers() {
    // valuationInUSDC() and priceUpdatedAt()
    require(ghostWfVenueAnswers[_AycVenueA][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[_AycVenueA][to_bytes4(0xb11c4eec)], "SCOPE: the venue answers both reads");
    require(ghostWfVenueValue[_AycVenueA] == MV_LATE_RELAY_FIRST_VALUE()
        && to_mathint(ghostWfVenuePriceTime[_AycVenueA]) == MV_LATE_RELAY_AT(),
        "SCOPE: the position's worth at the savings rate, and the time of the last relay");
}

// The start and the two blocks: the first read one hour before the price turns 30 days old, the second one hour after.
function setupMvLateRelay(env e1, env e2) {
    setupMvAycCapSlice(e1);
    setupEnv(e2);
    require(to_mathint(e1.block.timestamp) == MV_LATE_RELAY_AT() + 2592000 - 3600
        && to_mathint(e2.block.timestamp) == MV_LATE_RELAY_AT() + 2592000 + 3600,
        "SCOPE: two reads two hours apart, with no relay and nothing booked between them");
    mvLateRelayUsdc();
    mvLateRelayVenue();
    mvLateRelayListing();
    mvLateRelayIdleContracts();
    mvLateRelayAnswers();
}

// Two hours of interest: the venue's own value moves on, its price time does not.
function mvLateRelayTwoHoursPass() {
    ghostWfVenueValue[_AycVenueA] = MV_LATE_RELAY_SECOND_VALUE();
}
