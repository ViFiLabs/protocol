// Entry file for the delisting reach rules, each listed venue as listAdapter admits it. Own file: that premise.

import "MetaVifi_venue_delist_written_down.spec";
import "../setup/venues/MetaVifi_venue_delist_written_down_admitted_definitions.spec";

// The core's setup word for word, then the two pinned venues' rows and the venue list as AycLib's writers leave
// them, so a reach does not start from a venue listAdapter refuses.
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
    requireMvCoreVenueAsAdmitted(e, ghostMvVenueOne);
    requireMvCoreVenueAsAdmitted(e, ghostMvVenueTwo);
    requireMvCoreRoundingAsKept();
    mathint pauseMax = _MetaVifi.pauseMax(e);
    require((ghostMvAycListed[ghostMvVenueOne] => ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] <= pauseMax)
        && (ghostMvAycListed[ghostMvVenueTwo] => ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] <= pauseMax),
        "SAFE: listAdapter holds a venue's freeze window under the core's pauseMax, an immutable");
    if (ghostMvAycVenuesLength == 1) {
        requireMvCoreOneOnTheList(ghostMvAycVenuesElements[0]);
    } else if (ghostMvAycVenuesLength == 2) {
        requireMvCoreTwoOnTheList(ghostMvAycVenuesElements[0], ghostMvAycVenuesElements[1]);
    }
}

// NOTE: The rules as written, over the setup above.
use rule rcMvAVenueWrittenDownToZeroWithItsBasisCanBeDelisted;
use rule rcMvAVenueWrittenDownToZeroWithNoBasisCanBeDelisted;
