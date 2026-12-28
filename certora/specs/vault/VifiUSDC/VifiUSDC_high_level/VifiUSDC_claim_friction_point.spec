// What a claim paid from a venue costs the holder who stays, from one start. Own file: its rule is expected to fail.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/high_level/VifiUSDC_claim_friction_point_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// --- high_level ---

// VU-HL-54b: from one real start, no claim lowers the share price by more than one unit.
// UNSAFE: one whole claim, paid in part by the sUSDS venue at one rate the client recorded; we lose other starts
rule hlVuAClaimNeverLowersTheStayersSharePriceByMoreThanOneUnitFromOneStart(env e, address stayer) {
    SETUP_VU(e, e);
    setupVuClaimFriction(e, stayer);
    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;
    mathint before = sharePrice(e);
    mathint floatBefore = ghostMvCvlAU256;

    uint256 assets = redeem(e, require_uint256(VU_FRICTION_LEAVER_SHARES()), e.msg.sender, e.msg.sender);
    vuFrictionVenueAnswered(floatBefore, assets);

    assert(inScope => sharePrice(e) + 1 >= before, "no claim lowers the price of the holders who stay");
}

// --- reachability ---

// VU-RC-134: a claim paid from a venue can cost the holder who stays one raw unit.
// UNSAFE: one whole claim, paid in part by the sUSDS venue at one rate the client recorded; we lose other starts
rule rcVuAClaimPaidFromAVenueCanCostTheHolderWhoStaysOneUnit(env e, address stayer) {
    SETUP_VU(e, e);
    setupVuClaimFriction(e, stayer);
    mathint before = sharePrice(e);
    mathint floatBefore = ghostMvCvlAU256;

    uint256 assets = redeem(e, require_uint256(VU_FRICTION_LEAVER_SHARES()), e.msg.sender, e.msg.sender);
    vuFrictionVenueAnswered(floatBefore, assets);

    satisfy(to_mathint(assets) == VU_FRICTION_OBLIGATION()
        && ghostERC20Balances128[_VifiUSDC.asset()][e.msg.sender] == VU_FRICTION_OBLIGATION()
        && ghostVuOutstandingObligation256 == 0 && ghostMvCvlAResU256 == 0
        && before == 999999999799498746 && to_mathint(sharePrice(e)) == 999999999598997493,
        "the claimant gets all 194,026.218750 USDC and the share price falls by 200,501,253 units");
}
