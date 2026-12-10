// The vault claim's shortfall and a terminated currency's books in one venue's step. Own file: principal answered.

import "MetaVifi_waterfall_slice_step_order.spec";

// MV-UT-06a: when one venue's loss step returns a shortfall, the float and every live hub and fee share are zero.
rule utMvTheLossStepReturnsAShortfallOnlyPastTheVaultClaim(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing, uint256 i)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: loop_iter 3: markYield marks only the first three venues");
    require(i < _WaterfallMark.currencyCount(), "SAFE: binds i to a registered currency");
    bytes32 other = _WaterfallMark.currencyAt(i);
    bool otherTerminated = _WaterfallMark.isTerminated(other);

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(shortfall > 0 => newAU == 0, "a loss step returns a shortfall only once the float is spent");
    assert(shortfall > 0 && !otherTerminated
        => _WaterfallMark.hubOf(other) == 0 && _WaterfallMark.vaultFeeOf(other) == 0,
        "a loss step returns a shortfall only once every live hub and fee share is spent");
}

// MV-UT-07a: one venue's loss step never moves a terminated currency's hub, vault fee share or escrow.
rule utMvTheLossStepLeavesATerminatedCurrencysBooksAlone(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 backing, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: loop_iter 3: markYield marks only the first three venues");
    bool terminated = _WaterfallMark.isTerminated(id);
    uint256 hubBefore = _WaterfallMark.hubOf(id);
    uint256 feeBefore = _WaterfallMark.vaultFeeOf(id);
    uint256 escrowBefore = _WaterfallMark.escrowOf(id);

    _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(terminated => _WaterfallMark.hubOf(id) == hubBefore && _WaterfallMark.vaultFeeOf(id) == feeBefore
        && _WaterfallMark.escrowOf(id) == escrowBefore,
        "a loss step leaves a terminated currency's books as they were");
}

// MV-UT-07b: one venue's gain step never moves a terminated currency's escrow.
rule utMvTheGainStepLeavesATerminatedCurrencysBooksAlone(env e, address venue, uint256 live, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: loop_iter 3: markYield marks only the first three venues");
    bool terminated = _WaterfallMark.isTerminated(id);
    uint256 escrowBefore = _WaterfallMark.escrowOf(id);

    _WaterfallMark.markGainStep(e, venue, live, aU, tU, gainBacking);

    assert(terminated => _WaterfallMark.escrowOf(id) == escrowBefore,
        "a gain step leaves a terminated currency's escrow as it was");
}
