// A pull debits only its own currency's hub. Own file: the core with no setup, the claim holds over any storage.

import "../setup/core/MetaVifi_upgrade_surface.spec";

using MetaVifiHarness as _MetaVifi;

// --- high_level ---

// MV-HL-126: a pull lowers its own currency's hub by the amount.
// NOTE: The registry view reverts on an unknown id, so both ids read here are registered.
rule hlMvAPullLowersItsOwnCurrencysHubByTheAmount(env e, bytes32 a, bytes32 b, uint256 amount) {
    require(a != b, "SCOPE: a pull on one registered id, read on the other");

    DataTypes.Currency ownBefore = _MetaVifi.currency(e, a);
    DataTypes.Currency otherBefore = _MetaVifi.currency(e, b);

    _MetaVifi.pullFromHub(e, a, amount);

    DataTypes.Currency ownAfter = _MetaVifi.currency(e, a);
    assert(to_mathint(ownAfter.hU) == ownBefore.hU - amount, "the pull lowers its own currency's hub by the amount");
}

// --- variable_transitions ---

// MV-VT-75: a pull leaves another currency's hub as it was.
// NOTE: The registry view reverts on an unknown id, so both ids read here are registered.
rule vtMvAPullDebitsOnlyItsOwnCurrencysHub(env e, bytes32 a, bytes32 b, uint256 amount) {
    require(a != b, "SCOPE: a pull on one registered id, read on the other");

    DataTypes.Currency ownBefore = _MetaVifi.currency(e, a);
    DataTypes.Currency otherBefore = _MetaVifi.currency(e, b);

    _MetaVifi.pullFromHub(e, a, amount);

    DataTypes.Currency otherAfter = _MetaVifi.currency(e, b);
    assert(otherAfter.hU == otherBefore.hU, "the pull leaves the other currency's hub as it was");
}
