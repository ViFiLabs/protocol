// Entry file for the forced removal's reach over the core's start. Own file: that premise.

import "MetaVifi_reverts_force_delist.spec";
import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The core's setup word for word, then the core's start, so the reach does not begin from a venue record the core
// never holds.
override function setupMetaVifi(env e) {
    setupEnv(e);
    setupBoundariesMetaVifi();
    setupERC20();
    setupReentrancyGuardTransient(_MetaVifi);
    require(_MetaVifi.reentrancyGuardWord() == 0,
        "SAFE: transient storage is clear at a transaction's start");
    require(e.msg.value == 0, "SAFE: no function of this scene is payable");
    require(ghostMvVault != 0, "TRUSTED: the deploy binds the vault through setVault, from initialize");
    require(ghostMvFactory != 0, "TRUSTED: the deploy binds the factory through setFactory, from initialize");
    require(ghostMvKeeper != 0, "TRUSTED: the deploy binds the keeper through setKeeper, from initialize");
    require(forall address v. !VALID_VENUE(v) => (
        !ghostMvAycListed[v]
        && ghostMvAycParamsExposureCap256[v] == 0
        && ghostMvAycParamsMaxGainBps256[v] == 0
        && ghostMvAycParamsMaxAge256[v] == 0
        && ghostMvAycParamsFreezeWindow256[v] == 0
        && ghostMvAycSilentSince256[v] == 0
        && ghostMvAycCapRaisedAt256[v] == 0
        && !ghostMvAycClosed[v]
        && ghostMvAycMarked256[v] == 0
    ), "UNSAFE: a venue outside the two pinned venues was never listed, so every row of it is empty");
    requireMvAdmittedStart(e);
    require(forall address v. ghostMvAycListed[v] => ghostMvAycParamsFreezeWindow256[v] >= 345600,
        "SAFE: listAdapter refuses a freeze window under 4 days, and no other function writes it");
}

// NOTE: The rule as written, over the setup above.
use rule rcMvASilentVenueCanBeRemovedByForce;
