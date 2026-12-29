// Two venues on the client's settings, each read a tenth below its watermark, and the two amounts a raise cuts.

import "MetaVifi_ayc_cap_slice_two_lowerings_definitions.spec";
import "../waterfall/MetaVifi_waterfall_slice_read_word.spec";

// What the core has booked for each venue, 100,000 and 40,000 USDC.
definition MV_TWO_CUTS_MARK_A() returns uint256 = 100000000000;
definition MV_TWO_CUTS_MARK_B() returns uint256 = 40000000000;

// What each venue reads after its loss, 90,000 and 36,000 USDC.
definition MV_TWO_CUTS_VALUE_A() returns uint256 = 90000000000;
definition MV_TWO_CUTS_VALUE_B() returns uint256 = 36000000000;

// The amounts of the raise's two cuts, 3,000 and 1,000 USDC of a loss of 14,000.
definition MV_TWO_CUTS_REALIZED() returns uint256 = 3000000000;
definition MV_TWO_CUTS_WRITTEN_OFF() returns uint256 = 1000000000;

// The settings of the two venues, Morpho Prime listed first and sUSDS second.
function mvTwoCutsSettings() {
    // (config: config.toml ayc.max_age, ayc.exposure_cap)
    require(currentContract.ayc.params[_AycVenueA].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueA].exposureCap == 500000000000,
        "SCOPE: the first venue's price age of 30 days and cap of 500,000 USDC, as the deployment lists it");
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age, -)
    require(currentContract.ayc.params[_AycVenueB].maxAge == 2592000
        && currentContract.ayc.params[_AycVenueB].exposureCap == 50000000000,
        "SCOPE: a price age of 30 days for sUSDS, and the cap of 50,000 USDC a second venue gets at 1,000,000 USDC");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && currentContract.ayc.params[_AycVenueA].writeGas == 690000
        // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.read_gas)
        && currentContract.ayc.params[_AycVenueB].readGas == 70000
        // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.write_gas)
        && currentContract.ayc.params[_AycVenueB].writeGas == 260000,
        "SCOPE: the gas caps of the two venues as the deployment's config sets them");
}

// The two venues' watermarks and their answers, both prices fresh.
function mvTwoCutsBooksAndAnswers(env e) {
    require(e.block.timestamp == 1794960000, "SCOPE: one block, which both prices are read in");
    require(_AycOrder.markedOf(_AycVenueA) == MV_TWO_CUTS_MARK_A()
        && _AycOrder.markedOf(_AycVenueB) == MV_TWO_CUTS_MARK_B(), "SCOPE: the watermarks before the raise");
    // valuationInUSDC() and priceUpdatedAt()
    require(ghostWfVenueAnswers[_AycVenueA][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[_AycVenueA][to_bytes4(0xb11c4eec)]
        && ghostWfVenueAnswers[_AycVenueB][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[_AycVenueB][to_bytes4(0xb11c4eec)], "SCOPE: both venues answer both reads");
    require(ghostWfVenueValue[_AycVenueA] == MV_TWO_CUTS_VALUE_A()
        && ghostWfVenueValue[_AycVenueB] == MV_TWO_CUTS_VALUE_B(), "SCOPE: each venue lost a tenth of its watermark");
    require(ghostWfVenuePriceTime[_AycVenueA] == 1794960000 && ghostWfVenuePriceTime[_AycVenueB] == 1794873600,
        "SCOPE: the first venue's price of this block, and sUSDS's last relay one day old");
}

// The two amounts the raise cuts.
function mvTwoCutsAmounts(uint256 realized, uint256 writtenOff) {
    require(realized == MV_TWO_CUTS_REALIZED() && writtenOff == MV_TWO_CUTS_WRITTEN_OFF(),
        "SCOPE: 3,000 USDC realized and 1,000 USDC written off");
}
