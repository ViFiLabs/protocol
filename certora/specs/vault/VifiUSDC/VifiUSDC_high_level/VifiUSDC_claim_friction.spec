// What a claim costs the holders who stay: the venue loss spare cash covers, two units a pull, one unit of price. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// --- high_level ---

// VU-HL-53: a claim never costs the holders who stay more than the venue loss spare cash covers.
// NOTE: Exact while the claim releases no other obligation and the holders' value stays above zero; an epoch that
// closes returns its unclaimable remainder to them.
rule hlVuAClaimCostsTheStayersExactlyTheFrictionTheFloatAbsorbs(env e, method f, uint256 amount, address receiver,
    address controller)
filtered { f -> f.selector == sig:redeem(uint256, address, address).selector
    || f.selector == sig:withdraw(uint256, address, address).selector } {
    setupVifiUSDCValidState(e);

    mathint navBefore = liveNav(e);
    mathint floatBefore = ghostMvCvlAU256;
    mathint owedBefore = ghostVuOutstandingObligation256;

    mathint assets;
    if (f.selector == sig:redeem(uint256, address, address).selector) {
        assets = redeem(e, amount, receiver, controller);
    } else {
        withdraw(e, amount, receiver, controller);
        assets = amount;
    }

    mathint absorbed = floatBefore - ghostMvCvlAU256 - assets;
    mathint navAfter = liveNav(e);

    assert(navAfter + absorbed * USDC_TO_WAD_VU_CVL() >= navBefore,
        "the holders lose no more than the venue loss covered for the claim");
    assert(owedBefore - ghostVuOutstandingObligation256 == assets && navAfter > 0
        => navAfter + absorbed * USDC_TO_WAD_VU_CVL() == navBefore,
        "and they lose exactly that loss when nothing else is released");
}

// VU-HL-54: a withdrawal or a redemption never lowers the holders' share price by more than one unit.
rule hlVuAClaimNeverLowersTheStayersSharePriceByMoreThanOneUnit(env e, method f, uint256 amount, address receiver,
    address controller)
filtered { f -> f.selector == sig:redeem(uint256, address, address).selector
    || f.selector == sig:withdraw(uint256, address, address).selector } {
    setupVifiUSDCValidState(e);

    bool inScope = ghostERC20TotalSupply256[_VifiUSDC] != 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0;
    mathint before = sharePrice(e);

    if (f.selector == sig:redeem(uint256, address, address).selector) {
        redeem(e, amount, receiver, controller);
    } else {
        withdraw(e, amount, receiver, controller);
    }

    assert(inScope => sharePrice(e) + 1 >= before, "no claim lowers the price of the holders who stay");
}

// VU-HL-54a: a claim costs the holders who stay at most two raw USDC units for each venue pull it makes.
// NOTE: A claim draws once, pulling each listed venue at most once and no more times than idle lacks raw units;
// the claimant bears what spare cash leaves and any tolerated dust unit, at most 10 raw units, or the claim reverts.
rule hlVuAClaimCostsTheStayersAtMostTwoUnitsPerVenuePull(env e, method f, uint256 amount, address receiver,
    address controller)
filtered { f -> f.selector == sig:redeem(uint256, address, address).selector
    || f.selector == sig:withdraw(uint256, address, address).selector } {
    setupVifiUSDCValidState(e);

    mathint navBefore = liveNav(e);

    if (f.selector == sig:redeem(uint256, address, address).selector) {
        redeem(e, amount, receiver, controller);
    } else {
        withdraw(e, amount, receiver, controller);
    }

    assert(liveNav(e) + 2 * ghostMvCvlDrawPulls256 * USDC_TO_WAD_VU_CVL() >= navBefore,
        "the stayers lose at most two raw units of value per venue pull of the claim");
}

// --- reachability ---

// VU-RC-44: a redemption can be paid while spare cash covers a venue loss, the holders paying exactly it.
rule rcVuARedemptionCanBePaidWhileTheFloatAbsorbsFriction(env e, uint256 shares, address receiver, address controller)
{
    setupVifiUSDCValidState(e);

    mathint navBefore = liveNav(e);
    mathint floatBefore = ghostMvCvlAU256;

    uint256 assets = redeem(e, shares, receiver, controller);

    mathint absorbed = floatBefore - ghostMvCvlAU256 - assets;
    mathint navAfter = liveNav(e);

    satisfy(absorbed > 0 && navAfter > 0 && navAfter + absorbed * USDC_TO_WAD_VU_CVL() == navBefore,
        "the holders pay exactly the covered venue loss on a paid redemption");
}
