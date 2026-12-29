// One loss step keeps a live escrow over its redemption value. Own file: it runs on the redemption branch harness.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_redemption_loss_step_definitions.spec";

// MV-HL-182b: a live escrow that covers its redemption supply still covers it after a loss step.
// UNSAFE: we assume the escrow covers the redemption supply; we lose a short escrow
rule hlMvTheLossStepKeepsALiveEscrowOverTheRedemptionSupply(env e, address venue, uint256 venueLive, uint256 aU,
    uint256 tU, uint256 backing, bytes32 id)
{
    require(MV_MARKED_VENUE(venue), "UNSAFE: only one of the first three venues on the list is checked");
    address rt = _WaterfallMark.redemptionTokenOf(id);
    bool live = _WaterfallMark.fiatTokenOf(id) != 0 && !_WaterfallMark.isTerminated(id);
    require(live => to_mathint(_WaterfallMark.escrowOf(id)) >= wfTokenSupplyCVL(rt) / 10^12,
        "UNSAFE: the escrow covers the redemption supply, unproven past the MetaVifi scene (MV-VS-03)");

    uint256 newAU;
    uint256 shortfall;
    newAU, shortfall = _WaterfallMark.markLossStep(e, venue, venueLive, aU, tU, backing);

    assert(live => to_mathint(_WaterfallMark.escrowOf(id)) >= wfTokenSupplyCVL(rt) / 10^12,
        "a loss step leaves a live currency's escrow covering its redemption supply");
}
