// The Curator's write-down of a silent venue. Own file: new rules only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";

// IAYCRegistry's WRITE_DOWN_LEAD, one day: the write-down opens that long before the freeze window ends.
definition MV_WRITE_DOWN_LEAD_CVL() returns mathint = 86400;

// The scene's start, as the venue scene's core rules take it.
function setupMvWriteDown(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
}

// Venue A's own read is trusted now (AycLib.read): its value and price time answer and the time is within its age,
// or it answers a zero principal.
function mvWriteDownVenueATrusted(env e) returns bool {
    uint256 s = _AycVenueA.stateCount();
    mathint t = _AycVenueA.priceUpdatedAtAt(s);
    bool fresh = !_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesPriceUpdatedAtAt(s)
        && t <= to_mathint(e.block.timestamp)
        && e.block.timestamp - t <= to_mathint(currentContract.ayc.params[_AycVenueA].maxAge);
    bool empty = !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0;
    return fresh || empty;
}

// --- high_level ---

// MV-HL-267a: a write-down of a silent venue sets its watermark to the written value.
// UNSAFE: a raise leaves a silent venue's watermark as it is; we lose a raise that moves it
// NOTE: The Curator writes a silent venue down through the keeper
// (VifiKeeper.writeDown, MetaVifi.writeDown) and WaterfallLib.writeDown sets the watermark to w; a stale read then
// returns it (MV-HL-262a).
rule hlMvAWriteDownSetsTheVenuesWatermarkToTheWrittenValue(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);

    _MetaVifi.writeDown(e, venue, w, evidence);

    assert(to_mathint(currentContract.aycMarked[venue]) == to_mathint(w),
        "a write-down leaves the venue's watermark at the written value");
}

// --- reverts ---

// MV-RV-257: a write-down refuses a venue the registry does not list.
rule rvMvAWriteDownRefusesAVenueOffTheList(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    bool unlisted = !currentContract.ayc.listed[venue];

    _MetaVifi.writeDown@withrevert(e, venue, w, evidence);
    bool reverted = lastReverted;

    assert(unlisted => reverted, "only a listed venue is written down");
}

// MV-RV-258: a write-down refuses a value not below the venue's watermark.
rule rvMvAWriteDownRefusesAValueNotBelowTheWatermark(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    bool notBelow = to_mathint(w) >= to_mathint(currentContract.aycMarked[venue]);

    _MetaVifi.writeDown@withrevert(e, venue, w, evidence);
    bool reverted = lastReverted;

    assert(notBelow => reverted, "a write-down only lowers the watermark");
}

// MV-RV-259: a write-down refuses a venue no mark has found silent.
rule rvMvAWriteDownRefusesAVenueNoMarkFoundSilent(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    bool unstamped = currentContract.ayc.silentSince[venue] == 0;

    _MetaVifi.writeDown@withrevert(e, venue, w, evidence);
    bool reverted = lastReverted;

    assert(unstamped => reverted, "a write-down needs a silence a mark has stamped");
}

// MV-RV-260: a write-down refuses before the venue's freeze window comes within a day of its end.
rule rvMvAWriteDownRefusesBeforeTheFreezeWindowNearsItsEnd(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    mathint since = currentContract.ayc.silentSince[venue];
    mathint window = currentContract.ayc.params[venue].freezeWindow;
    bool early = e.block.timestamp + MV_WRITE_DOWN_LEAD_CVL() < since + window;

    _MetaVifi.writeDown@withrevert(e, venue, w, evidence);
    bool reverted = lastReverted;

    assert(early => reverted, "a write-down waits until the freeze window is within a day of its end");
}

// MV-RV-261: a write-down refuses a venue whose own read is trusted now.
rule rvMvAWriteDownRefusesAVenueWhoseReadIsTrusted(env e, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    require(currentContract.ayc.venues.length > 0 && currentContract.ayc.venues[0] == _AycVenueA,
        "SCOPE: venue A heads the registry's list");
    bool trusted = mvWriteDownVenueATrusted(e);

    _MetaVifi.writeDown@withrevert(e, _AycVenueA, w, evidence);
    bool reverted = lastReverted;

    assert(trusted => reverted, "a venue whose read is trusted is never written down");
}
