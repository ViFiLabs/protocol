// Two dust venues retired one after the other, from one start. Own file: its first rule is expected to fail.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/venues/MetaVifi_venue_delist_two_retirements_point_definitions.spec";

// --- high_level ---

// MV-HL-313b: from one real start, two retired venues take no more than the rounding reserve.
// UNSAFE: one currency and two closed venues, each deposit of 2 raw USDC units now worth none; we lose other starts
rule hlMvTwoRetiredDustVenuesTakeNoMoreThanTheReserveFromOneStart(env e) {
    setupMvTwoRetirementsPoint(e);

    mathint reserveBefore = currentContract.ayc.roundingReserve;
    mathint markA = ghostMvAycMarked256[_AycVenueA];
    mathint markB = ghostMvAycMarked256[_AycVenueB];

    _MetaVifi.delistAdapter(e, _AycVenueA);
    _MetaVifi.delistAdapter(e, _AycVenueB);

    assert(markA + markB <= reserveBefore, "two retirements fit inside one reserve");
}

// --- reachability ---

// MV-RC-251b: two retirements can leave the core's books one raw unit above its USDC.
// UNSAFE: one currency and two closed venues, each deposit of 2 raw USDC units now worth none; we lose other starts
rule rcMvTwoRetirementsCanLeaveTheBooksAboveTheUsdcHeld(env e) {
    setupMvTwoRetirementsPoint(e);
    mathint marksBefore = ghostMvAycMarked256[_AycVenueA] + ghostMvAycMarked256[_AycVenueB];
    bool coveredBefore = MV_TWO_DUST_IDLE() + marksBefore >= MV_TWO_DUST_OWED();

    _MetaVifi.delistAdapter(e, _AycVenueA);
    _MetaVifi.delistAdapter(e, _AycVenueB);

    satisfy(coveredBefore && ghostMvAycMarked256[_AycVenueA] == 0 && ghostMvAycMarked256[_AycVenueB] == 0
        && ghostMvAycVenuesLength == 0
        && MV_TWO_DUST_OWED() == ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] + 1,
        "the USDC and the marks covered the books before, and are one raw unit short after both retire");
}
