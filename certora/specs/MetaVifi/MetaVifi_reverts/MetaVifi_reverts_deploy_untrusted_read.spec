// A deployment to a venue with an untrusted read is refused. Own file: by topic only; it could join reverts_hub_and_binders.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// Whether a stand-in venue's read at its current state is untrusted: its value or price time refused, or its price
// time in the future or older than the venue's maximum age. Any other venue reads as trusted here.
function mvUntrustedRead(env e, address venue) returns bool {
    if (venue == _AycVenueA) {
        uint256 s = _AycVenueA.stateCount();
        mathint timeA = _AycVenueA.priceUpdatedAtAt(s);
        return _AycVenueA.refusesValuationAt(s) || _AycVenueA.refusesPriceUpdatedAtAt(s)
            || timeA > to_mathint(e.block.timestamp) || e.block.timestamp - timeA > ghostMvAycParamsMaxAge256[venue];
    }
    if (venue == _AycVenueB) {
        uint256 t = _AycVenueB.stateCount();
        mathint timeB = _AycVenueB.priceUpdatedAtAt(t);
        return _AycVenueB.refusesValuationAt(t) || _AycVenueB.refusesPriceUpdatedAtAt(t)
            || timeB > to_mathint(e.block.timestamp) || e.block.timestamp - timeB > ghostMvAycParamsMaxAge256[venue];
    }
    return false;
}

// MV-RV-137: a deployment to a venue is refused while the venue's read is not trusted.
rule rvMvDeployIdleRefusesAnUntrustedRead(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool untrusted = mvUntrustedRead(e, venue);

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(untrusted => reverted, "no deployment goes to a venue whose read is not trusted");
}
