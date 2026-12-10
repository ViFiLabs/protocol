// A loss's hub stage takes at most its need, from live hubs only. Own file: it runs on the absorb harness alone.

import "../setup/waterfall/MetaVifi_waterfall_slice_hub_stage_definitions.spec";

// MV-UT-117: the hub stage of a loss takes at most its need, from live hubs only, and moves no other book.
rule utMvTheHubStageTakesAtMostItsNeedFromLiveHubsOnly(env e, uint256 need, bytes32 id) {
    uint256 hubBefore = _WaterfallAbsorb.hubOf(id);
    uint256 feeBefore = _WaterfallAbsorb.vaultFeeOf(id);
    uint256 rentBefore = _WaterfallAbsorb.rentOf(id);
    uint256 escrowBefore = _WaterfallAbsorb.escrowOf(id);
    bool terminated = _WaterfallAbsorb.isTerminated(id);

    uint256 taken = _WaterfallAbsorb.absorbHubStage(e, need);

    uint256 hubAfter = _WaterfallAbsorb.hubOf(id);
    assert(taken <= need, "the stage takes no more than it was asked");
    assert(_WaterfallAbsorb.escrowOf(id) == escrowBefore && _WaterfallAbsorb.vaultFeeOf(id) == feeBefore
        && _WaterfallAbsorb.rentOf(id) == rentBefore, "the stage moves no escrow, vault fee or rent book");
    assert(hubAfter <= hubBefore && (terminated => hubAfter == hubBefore), "the stage only lowers live hubs");
}
