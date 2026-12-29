// The deployment's limits that a trade never uses, and the core's own addresses, for the examples whose whole start is
// a real one.

import "MetaVifi_real_registration_definitions.spec";

// The factory's fee ceiling, and the core's windows and theta ceiling, all set once by the two constructors. The grace
// window's own floor and ceiling are left out: the constructor alone reads them, and the deployed code keeps neither.
function mvRealUnreadLimits() {
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
    // (config: config.toml termination.grace_window, termination.theta_min_ceiling,
    // governance.windows.pending_loss_window)
    require(_MetaVifi.i_graceWindow == 604800 && _MetaVifi.i_thetaMinCeiling == 500000000000000000
        && _MetaVifi.i_pendingLossWindow == 604800,
        "SCOPE: the core's grace and loss windows and its theta ceiling at the deployment's config");
}

// The core and its eight libraries, each a deployed contract, so none at a precompile's address.
function mvRealCoreOffPrecompiles() {
    require(mvRealIsAPlainAddress(_MetaVifi), "SCOPE: the core is no precompile and none of its own libraries");
    require(to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: no library of the core sits at a precompile's address");
}
