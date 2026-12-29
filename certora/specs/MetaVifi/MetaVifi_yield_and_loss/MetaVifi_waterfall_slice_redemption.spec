// A yield mark never takes a live escrow below its redemption value. Own file: it runs on the redemption harness alone.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_redemption_definitions.spec";

// MV-HL-182: a live escrow that covers its redemption supply still covers it after a yield mark.
// NOTE: This rule reads on its own run, not through a loss-step rule on the escrow.
// PROVED: hlMvTheGainStepKeepsTheHubsSharesRentBooksAndFloat, hlMvTheGainStepLowersNoEscrow
// PROVED: hlMvTheLossStepKeepsTheTerminatedFlagsAndBothLists, hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists
// UNSAFE: we assume the escrow covers the redemption supply; we lose a short escrow
rule hlMvTheMarkNeverTakesEscrowBelowTheRedemptionSupply(env e, uint256 aU, uint256 tU, bytes32 id) {
    address rt = _WaterfallMark.redemptionTokenOf(id);
    bool live = _WaterfallMark.fiatTokenOf(id) != 0 && !_WaterfallMark.isTerminated(id);
    require(live => to_mathint(_WaterfallMark.escrowOf(id)) >= wfTokenSupplyCVL(rt) / 10^12,
        "UNSAFE: the escrow covers the redemption supply, unproven past the MetaVifi scene (MV-VS-03)");

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    assert(live => to_mathint(_WaterfallMark.escrowOf(id)) >= wfTokenSupplyCVL(rt) / 10^12,
        "a mark leaves a live currency's escrow covering its redemption supply");
}
