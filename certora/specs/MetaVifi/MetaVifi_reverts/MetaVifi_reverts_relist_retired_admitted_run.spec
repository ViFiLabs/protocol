// Entry file for the relist reach rules from one start with two listed venues. Own file: that start.

import "MetaVifi_reverts_relist_retired.spec";
import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";
import "../setup/venues/MetaVifi_relist_two_venues_point_definitions.spec";

// The core's setup word for word, then the core's start and in it one real state: a venue closed after it lost all its
// USDC, a venue never funded, and a caller the governance lets delist and list.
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
    // the core's start without its two lists of invariants, all of which the fixed figures below meet
    requireMvStartListingBounds();
    requireMvStartVpammKeyAsBuilt();
    requireMvStartUsdcAsWired();
    requireMvStartStandInCounters();
    mvRelistTwoVenuesStart(e);
}

// NOTE: The rules as written, over the setup above; their other run file takes any start.
// NOTE: The new listing's values stay free, and so do the venue's answers to the listing's own questions, all but its
// rounding bound.
use rule rcMvAVenueDelistedWithoutAPrincipalCanBeListedAgain;
use rule rcMvAVenueDelistedWithAPrincipalIsRefusedAListing;
