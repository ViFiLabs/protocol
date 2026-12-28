// Yield and loss marks of the waterfall. Own file: these rules run on the WaterfallLib harness alone, not on the whole core.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_definitions.spec";
import "../setup/venues/MetaVifi_ayc_fund_dispatch.spec";

// MV-HL-150: the yield mark never hands back more loss-absorbing float than it was given.
rule hlMvTheMarkNeverRaisesTheFloat(env e, uint256 aU, uint256 tU) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);
    assert(newAU <= aU, "the mark never raises the loss-absorbing float");
}

// MV-HL-151: a yield mark never writes down a Guarantors' rent book.
rule hlMvTheMarkNeverWritesDownTheRentBook(env e, uint256 aU, uint256 tU, bytes32 id) {
    uint256 rentBefore = _WaterfallMark.rentOf(id);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 rentAfter = _WaterfallMark.rentOf(id);

    assert(rentAfter == rentBefore, "a mark leaves every Guarantors' rent book as it was");
}

// MV-HL-152: a mark lowers a currency's hub only once the loss-absorbing float is spent.
// NOTE: A sibling states it on the loss step the mark runs per readable venue.
rule hlMvTheMarkSpendsTheFloatBeforeAnyHub(env e, uint256 aU, uint256 tU, bytes32 id) {
    uint256 hubBefore = _WaterfallMark.hubOf(id);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 hubAfter = _WaterfallMark.hubOf(id);

    assert(hubAfter < hubBefore => newAU == 0, "a hub falls only once the float is spent");
}

// MV-HL-153: a mark returns a shortfall only once float, live hubs and fee shares are spent.
// NOTE: Proved per venue step, the whole mark by the loop's structure, the chain checked on the source by script.
// PROVED: hlMvTheLossStepReturnsAShortfallOnlyPastTheVaultClaim, hlMvTheLossStepNeverRaisesAHubAFeeShareOrTheFloat
// PROVED: hlMvTheGainStepKeepsTheHubsSharesRentBooksAndFloat, hlMvTheGainStepLowersNoEscrow
// PROVED: hlMvTheLossStepKeepsTheTerminatedFlagsAndBothLists, hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists
// PROVED: hlMvThePendingCreditKeepsTheHubsSharesRentBooksFlagsAndLists
// PROVED: hlMvThePendingCreditLowersNoEscrowAndLiftsNoTerminatedOne
// PROVED: hlMvThePendingCreditKeepsTheFloatAndAddsNoShortfall
rule hlMvTheMarkReturnsAShortfallOnlyPastTheVaultClaim(env e, uint256 aU, uint256 tU, uint256 i) {
    uint256 countBefore = _WaterfallMark.currencyCount();
    require(i < countBefore, "SAFE: binds i to a registered currency");
    bytes32 other = _WaterfallMark.currencyAt(i);
    bool otherTerminated = _WaterfallMark.isTerminated(other);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 otherHubAfter = _WaterfallMark.hubOf(other);
    uint256 otherFeeAfter = _WaterfallMark.vaultFeeOf(other);

    assert(shortfall > 0 => newAU == 0, "a shortfall comes back only once the float is spent");
    assert(shortfall > 0 && !otherTerminated => otherHubAfter == 0 && otherFeeAfter == 0,
        "a shortfall comes back only once every live hub and fee share is spent");
}

// MV-HL-154: a yield mark never moves a terminated currency's hub, vault fee share or escrow.
// NOTE: Proved per venue step, the whole mark by the loop's structure, the chain checked on the source by script.
// PROVED: hlMvTheLossStepLeavesATerminatedCurrencysBooksAlone, hlMvTheGainStepLeavesATerminatedCurrencysBooksAlone
// PROVED: hlMvTheGainStepKeepsTheHubsSharesRentBooksAndFloat, hlMvTheGainStepLowersNoEscrow
// PROVED: hlMvTheLossStepKeepsTheTerminatedFlagsAndBothLists, hlMvTheGainStepKeepsTheTerminatedFlagsAndBothLists
// PROVED: hlMvThePendingCreditKeepsTheHubsSharesRentBooksFlagsAndLists
// PROVED: hlMvThePendingCreditLowersNoEscrowAndLiftsNoTerminatedOne
rule hlMvTheMarkLeavesATerminatedCurrencysBooksAlone(env e, uint256 aU, uint256 tU, bytes32 id) {
    bool terminated = _WaterfallMark.isTerminated(id);
    uint256 hubBefore = _WaterfallMark.hubOf(id);
    uint256 feeBefore = _WaterfallMark.vaultFeeOf(id);
    uint256 escrowBefore = _WaterfallMark.escrowOf(id);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 hubAfter = _WaterfallMark.hubOf(id);
    uint256 feeAfter = _WaterfallMark.vaultFeeOf(id);
    uint256 escrowAfter = _WaterfallMark.escrowOf(id);

    assert(terminated => hubAfter == hubBefore && feeAfter == feeBefore && escrowAfter == escrowBefore,
        "a mark leaves a terminated currency's books as they were");
}

