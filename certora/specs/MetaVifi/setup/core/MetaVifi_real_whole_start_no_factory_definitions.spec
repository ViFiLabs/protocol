// What a real start holds beside its own figures, for the scenes that have no factory model.

import "MetaVifi_real_registration_definitions.spec";

// Every real holder counted against the fiat supply, the core's windows and theta ceiling, and an empty venue list.
// The caller says whether a venue was ever listed: the first listing spends the exemption, and nothing gives it back.
function mvRealWholeStartNoFactory(bool aVenueWasListed) {
    mvRealFiatHolders();
    // (config: config.toml termination.grace_window, termination.theta_min_ceiling,
    // governance.windows.pending_loss_window)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_thetaMinCeiling == 500000000000000000
        && _MetaVifi.i_pendingLossWindow == 604800,
        "SCOPE: the core's grace and loss windows and its theta ceiling at the deployment's config");
    require(mvRealIsAPlainAddress(_MetaVifi), "SCOPE: the core is no precompile and none of its own libraries");
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0,
        "SCOPE: no address left in the empty venue list");
    require(ghostMvAycExemptionSpent == aVenueWasListed,
        "SCOPE: the first listing's exemption is spent only where a venue was listed before");
}
