// A loss step returns a shortfall only once headroom is spent. Own file: it runs on its own branch harness alone.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_redemption_loss_step_headroom_definitions.spec";

// --- unit_tests ---

// MV-UT-173: one venue's loss step returns a shortfall only once every live currency's headroom is spent.
rule utMvTheLossStepReturnsAShortfallOnlyPastEveryHeadroom(env e, address venue, uint256 live, uint256 aU,
    uint256 tU, uint256 backing, uint256 i)
{
    require(i < _WaterfallMark.currencyCount(), "SAFE: binds i to a registered currency");
    bytes32 other = _WaterfallMark.currencyAt(i);
    bool otherTerminated = _WaterfallMark.isTerminated(other);
    address rt = _WaterfallMark.redemptionTokenOf(other);

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, live, aU, tU, backing);

    assert(shortfall > 0 && !otherTerminated
        => to_mathint(_WaterfallMark.escrowOf(other)) <= wfTokenSupplyCVL(rt) / 10^12,
        "a shortfall comes back only after the claim drained every live currency's headroom");
}
