// Entry file for the relist reach rules over the core's start. Own file: that premise.

import "MetaVifi_reverts_relist_retired.spec";
import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The core's setup word for word, then the core's start, whose listing bounds hold a listed venue's gas caps inside
// the bounds listAdapter and stepAdapterCap check, so a reach does not start from caps they refuse.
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
}

// NOTE: The rules as written, over the setup above.
use rule rcMvAVenueDelistedWithoutAPrincipalCanBeListedAgain;
use rule rcMvAVenueDelistedWithAPrincipalIsRefusedAListing;
