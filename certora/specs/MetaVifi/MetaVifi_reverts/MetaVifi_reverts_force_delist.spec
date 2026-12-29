// When governance may remove a silent venue by force. Own file: a removal and a listing in one run.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Whether a stand-in venue refuses its valuation at its current state.
function mvForceDelistVenueIsSilent(address venue) returns bool {
    if (venue == _AycVenueA) {
        return _AycVenueA.refusesValuationAt(_AycVenueA.stateCount());
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.refusesValuationAt(_AycVenueB.stateCount());
    }
    return false;
}

// --- reverts ---

// MV-RV-267: a forced removal is refused for a venue that is not listed.
rule rvMvForceDelistAdapterRefusesAnUnlistedVenue(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unlisted = !ghostMvAycListed[venue];

    _MetaVifi.forceDelistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(unlisted => reverted, "only a listed venue is removed by force");
}

// MV-RV-268: a forced removal is refused while no mark has found the venue silent.
rule rvMvForceDelistAdapterRefusesAVenueNotMarkedSilent(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notSilent = ghostMvAycSilentSince256[venue] == 0;

    _MetaVifi.forceDelistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(notSilent => reverted, "only a venue marked silent is removed by force");
}

// MV-RV-269: a forced removal is refused until the silent venue's freeze is over.
rule rvMvForceDelistAdapterRefusesBeforeTheFreezeEnds(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint since = ghostMvAycSilentSince256[venue];
    bool frozen = since != 0 && to_mathint(e.block.timestamp) < since + ghostMvAycParamsFreezeWindow256[venue];

    _MetaVifi.forceDelistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(frozen => reverted, "no silent venue is removed by force before its freeze window ends");
}

// MV-RV-270: a forced removal is refused while the core still counts value at the venue.
rule rvMvForceDelistAdapterRefusesAVenueWithAWatermark(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool marked = ghostMvAycMarked256[venue] != 0;

    _MetaVifi.forceDelistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(marked => reverted, "no venue is removed by force while the core counts value there");
}

// MV-RV-271: a forced removal is refused for a caller the governance does not allow at once.
rule rvMvForceDelistAdapterRefusesACallerTheGovernanceDoesNotAllow(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:forceDelistAdapter(address).selector);

    _MetaVifi.forceDelistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows removes a venue by force");
}

// MV-RV-272: a venue removed by force is refused when governance lists it again.
// NOTE: The core has no view of the retired mark, so the rule runs the removal and the new listing one after the other.
rule rvMvListAdapterRefusesAVenueRemovedByForce(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.forceDelistAdapter(e, venue);
    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(reverted, "a venue removed by force is never listed again");
}

// --- reachability ---

// MV-RC-297: a silent venue written down to zero can be removed by force.
rule rcMvASilentVenueCanBeRemovedByForce(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool silent = mvForceDelistVenueIsSilent(venue);

    _MetaVifi.forceDelistAdapter(e, venue);

    satisfy(silent && !ghostMvAycListed[venue], "a venue that refuses its valuation leaves the list");
}
