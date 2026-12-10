// A hub pull above its hub, and a binder given the zero address, are refused. Own file: by topic only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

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
