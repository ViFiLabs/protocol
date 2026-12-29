// The pending credit books what it takes off the pending gain. Own file: it runs on the pending step harness alone.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_pending_step_definitions.spec";

// MV-HL-05f: the pending credit books exactly what it takes off the pending gain.
rule hlMvThePendingCreditBooksWhatItTakesOffThePendingGain(env e, uint256 aU, uint256 tU, uint256 gainBacking) {
    mathint booksBefore = mvWaterfallBooks(aU);
    mathint pendingBefore = _WaterfallMark.pendingGainOf();

    _WaterfallMark.markPendingStep(e, aU, tU, gainBacking);

    assert(mvWaterfallBooks(aU) - booksBefore == pendingBefore - _WaterfallMark.pendingGainOf(),
        "the credit raises the books by what it takes off the pending gain");
}

// MV-HL-150e: the pending credit keeps every hub, fee share, rent book, terminated flag and both lists.
rule hlMvThePendingCreditKeepsTheHubsSharesRentBooksFlagsAndLists(env e, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id, uint256 i, uint256 j)
{
    uint256 hubBefore = _WaterfallMark.hubOf(id);
    uint256 feeBefore = _WaterfallMark.vaultFeeOf(id);
    uint256 rentBefore = _WaterfallMark.rentOf(id);
    bool terminatedBefore = _WaterfallMark.isTerminated(id);
    uint256 currencyCountBefore = _WaterfallMark.currencyCount();
    bytes32 currencyBefore = _WaterfallMark.currencyAt(i);
    uint256 venueCountBefore = _WaterfallMark.venueCount();
    address venueBefore = _WaterfallMark.venueAt(j);

    _WaterfallMark.markPendingStep(e, aU, tU, gainBacking);

    assert(_WaterfallMark.hubOf(id) == hubBefore && _WaterfallMark.vaultFeeOf(id) == feeBefore
        && _WaterfallMark.rentOf(id) == rentBefore,
        "the credit leaves every hub, fee share and rent book as it was");
    assert(_WaterfallMark.isTerminated(id) == terminatedBefore, "the credit leaves every terminated flag as it was");
    assert(_WaterfallMark.currencyCount() == currencyCountBefore && _WaterfallMark.currencyAt(i) == currencyBefore,
        "the credit leaves the currency list's count and slots as they were");
    assert(_WaterfallMark.venueCount() == venueCountBefore && _WaterfallMark.venueAt(j) == venueBefore,
        "the credit leaves the venue list's count and slots as they were");
}

// MV-HL-150g: the pending credit lowers no escrow and raises no terminated currency's escrow.
rule hlMvThePendingCreditLowersNoEscrowAndLiftsNoTerminatedOne(env e, uint256 aU, uint256 tU,
    uint256 gainBacking, bytes32 id)
{
    uint256 escrowBefore = _WaterfallMark.escrowOf(id);
    bool terminatedBefore = _WaterfallMark.isTerminated(id);

    _WaterfallMark.markPendingStep(e, aU, tU, gainBacking);

    assert(_WaterfallMark.escrowOf(id) >= escrowBefore
        && (terminatedBefore => _WaterfallMark.escrowOf(id) == escrowBefore),
        "the credit lowers no escrow and raises no terminated currency's");
}

// MV-HL-150f: the pending credit keeps the float and adds nothing to the shortfall.
rule hlMvThePendingCreditKeepsTheFloatAndAddsNoShortfall(env e, uint256 aU, uint256 tU, uint256 gainBacking,
    uint256 shortfallBefore)
{
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markPendingTail(e, aU, tU, gainBacking, shortfallBefore);

    assert(newAU == aU, "the credit returns the float the venue loop left");
    assert(shortfall == shortfallBefore, "the credit adds nothing to the shortfall");
}
