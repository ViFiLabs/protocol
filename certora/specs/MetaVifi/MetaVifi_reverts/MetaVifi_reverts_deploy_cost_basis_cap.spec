// A deployment past the venue's cap is refused. Own file: by topic only; it could join reverts_hub_and_binders.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// The principal a stand-in venue reports at its current state; zero for any other address.
function mvPrincipalOf(address venue) returns mathint {
    if (venue == _AycVenueA) {
        return _AycVenueA.principalAt(_AycVenueA.stateCount());
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.principalAt(_AycVenueB.stateCount());
    }
    return 0;
}

// MV-RV-138: a deployment is refused when the venue's principal and the amount together pass its cap.
rule rvMvDeployIdleRefusesPastTheCapOnTheCostBasis(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint cap = ghostMvAycParamsExposureCap256[venue];
    mathint principal = mvPrincipalOf(venue);

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(principal + amount > cap => reverted, "no deployment takes a venue's principal past its cap");
}
