// A hub pull above its hub, a binder given the zero address, a venue's unread delisting, a deployment past its cap
// or on an untrusted read, and a NAV read inside a running call are refused. Own file: by topic only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- Definitions ---

// Whether a stand-in venue refuses its valuation read at its current state.
function mvRefusesValuation(address venue) returns bool {
    if (venue == _AycVenueA) {
        return _AycVenueA.refusesValuationAt(_AycVenueA.stateCount());
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.refusesValuationAt(_AycVenueB.stateCount());
    }
    return false;
}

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

// --- reverts ---

// MV-RV-132: a pull from a hub is refused above the currency's own hub.
rule rvMvPullFromHubRefusesMoreThanItsHub(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool aboveHub = VALID_CURRENCY(id) && to_mathint(amount) > ghostMvOneCurrencyHU256;

    _MetaVifi.pullFromHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(aboveHub => reverted, "no pull takes more than the currency's own hub");
}

// MV-RV-133: the vault, factory and keeper binders each refuse the zero address.
// NOTE: No setup call: the setup binds all three, so no zero check is reached.
rule rvMvABinderRefusesTheZeroAddress(env e, uint8 binder) {
    if (binder == 0) {
        _MetaVifi.setVault@withrevert(e, 0);
    } else if (binder == 1) {
        _MetaVifi.setFactory@withrevert(e, 0);
    } else {
        _MetaVifi.setKeeper@withrevert(e, 0);
    }
    bool reverted = lastReverted;

    assert(reverted, "no binder binds the zero address");
}

// MV-RV-146: a venue delisting is refused while the venue does not answer its valuation.
rule rvMvDelistAdapterRefusesAVenueThatDoesNotAnswer(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unreadable = mvRefusesValuation(venue);

    _MetaVifi.delistAdapter@withrevert(e, venue);

    assert(unreadable => lastReverted, "no venue leaves the list unread");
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

// MV-RV-134: the protocol's NAV cannot be read while a protocol function is running.
rule rvMvNavRefusesInsideACoreDoor(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.nav@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no nav is read while a core door is still running");
}
