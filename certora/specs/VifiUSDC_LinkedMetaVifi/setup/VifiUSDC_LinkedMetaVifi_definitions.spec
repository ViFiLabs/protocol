// The helper functions of the VifiUSDC LinkedMetaVifi valid state spec, which imports this file.

function requireVifiUSDCLinkedMetaVifiInvariants(env e) {
    requireInvariant epochFundingAtMostItsObligation(e);
    requireInvariant epochIndexAtLeastOne(e);
    requireInvariant settlementEpochAtLeastOne(e);
    requireInvariant usdcImmutablesAgree();
    requireInvariant assetIsNonzero();
}

function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
}
