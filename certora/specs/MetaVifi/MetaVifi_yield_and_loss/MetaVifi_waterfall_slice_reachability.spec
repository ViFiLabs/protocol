// How far a yield mark can carry a loss. Own file: its own reachability definitions.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_reachability_definitions.spec";
import "../setup/venues/MetaVifi_ayc_fund_dispatch.spec";

// MV-RC-04: a yield mark can write a loss off the float.
rule rcMvTheMarkCanLowerTheFloat(env e, uint256 aU, uint256 tU) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);
    satisfy(newAU < aU, "a mark can write the float down");
}

// MV-RC-09: a yield mark can return a loss larger than the vault's whole claim as a shortfall.
rule rcMvTheMarkCanReturnAShortfall(env e, uint256 aU, uint256 tU) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    satisfy(shortfall > 0, "a mark can return a shortfall");
}

// MV-RC-10: a yield mark can book a venue's gain to the live currencies.
rule rcMvTheMarkCanBookAGain(env e, uint256 aU, uint256 tU) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    satisfy(y > 0, "a mark can book a gain");
}
