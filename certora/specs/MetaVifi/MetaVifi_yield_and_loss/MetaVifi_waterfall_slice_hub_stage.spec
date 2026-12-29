// A loss's hub stage takes at most its need, from live hubs only; a payout's friction past the free float is taken
// from live hubs, vault fee books and headroom only. Own file: it runs on the absorb harness alone.

import "../setup/waterfall/MetaVifi_waterfall_slice_hub_stage_definitions.spec";

// MV-HL-237: the hub stage of a loss takes at most its need.
rule hlMvTheHubStageTakesAtMostItsNeed(env e, uint256 need) {
    uint256 taken = _WaterfallAbsorb.absorbHubStage(e, need);

    assert(taken <= need, "the stage takes no more than it was asked");
}

// MV-HL-237g: the hub stage of a loss moves no escrow, vault fee book or rent book.
rule hlMvTheHubStageMovesNoEscrowFeeOrRentBook(env e, uint256 need, bytes32 id) {
    uint256 feeBefore = _WaterfallAbsorb.vaultFeeOf(id);
    uint256 rentBefore = _WaterfallAbsorb.rentOf(id);
    uint256 escrowBefore = _WaterfallAbsorb.escrowOf(id);

    _WaterfallAbsorb.absorbHubStage(e, need);

    assert(_WaterfallAbsorb.escrowOf(id) == escrowBefore && _WaterfallAbsorb.vaultFeeOf(id) == feeBefore
        && _WaterfallAbsorb.rentOf(id) == rentBefore, "the stage moves no escrow, vault fee or rent book");
}

// MV-HL-237h: the hub stage of a loss lowers only live hubs.
rule hlMvTheHubStageLowersOnlyLiveHubs(env e, uint256 need, bytes32 id) {
    uint256 hubBefore = _WaterfallAbsorb.hubOf(id);
    bool terminated = _WaterfallAbsorb.isTerminated(id);

    _WaterfallAbsorb.absorbHubStage(e, need);

    uint256 hubAfter = _WaterfallAbsorb.hubOf(id);
    assert(hubAfter <= hubBefore && (terminated => hubAfter == hubBefore), "the stage only lowers live hubs");
}

// MV-HL-237a: a payout's friction past the free float leaves unmet at most the friction itself.
rule hlMvFrictionPastTheFloatLeavesUnmetAtMostTheFriction(env e, uint256 friction) {
    uint256 unmet = _WaterfallAbsorb.absorbFriction(e, friction);

    assert(unmet <= friction, "what the claim stages leave unmet is at most the friction");
}

// MV-HL-237b: a payout's friction past the free float moves no currency's rent book.
rule hlMvFrictionPastTheFloatLeavesEveryRentBook(env e, uint256 friction, bytes32 id) {
    uint256 rentBefore = _WaterfallAbsorb.rentOf(id);

    _WaterfallAbsorb.absorbFriction(e, friction);

    assert(_WaterfallAbsorb.rentOf(id) == rentBefore, "the friction moves no rent book");
}

// MV-HL-237c: friction past the float never raises a hub, vault fee book or escrow.
rule hlMvFrictionPastTheFloatOnlyLowersHubsFeeBooksAndEscrow(env e, uint256 friction, bytes32 id) {
    uint256 hubBefore = _WaterfallAbsorb.hubOf(id);
    uint256 feeBefore = _WaterfallAbsorb.vaultFeeOf(id);
    uint256 escrowBefore = _WaterfallAbsorb.escrowOf(id);

    _WaterfallAbsorb.absorbFriction(e, friction);

    assert(_WaterfallAbsorb.hubOf(id) <= hubBefore && _WaterfallAbsorb.vaultFeeOf(id) <= feeBefore
        && _WaterfallAbsorb.escrowOf(id) <= escrowBefore, "the friction raises no hub, vault fee book or escrow");
}

// MV-HL-237d: friction past the float leaves a terminated currency's hub, vault fee book and escrow unmoved.
rule hlMvFrictionPastTheFloatLeavesATerminatedCurrencysBooks(env e, uint256 friction, bytes32 id) {
    require(_WaterfallAbsorb.isTerminated(id), "SCOPE: a terminated currency");
    uint256 hubBefore = _WaterfallAbsorb.hubOf(id);
    uint256 feeBefore = _WaterfallAbsorb.vaultFeeOf(id);
    uint256 escrowBefore = _WaterfallAbsorb.escrowOf(id);

    _WaterfallAbsorb.absorbFriction(e, friction);

    assert(_WaterfallAbsorb.hubOf(id) == hubBefore && _WaterfallAbsorb.vaultFeeOf(id) == feeBefore
        && _WaterfallAbsorb.escrowOf(id) == escrowBefore, "the friction leaves a terminated currency's books");
}

// MV-HL-237e: with one currency, friction past the float costs its books exactly what they absorb.
// NOTE: The books are the hub, the vault fee book and the escrow; they absorb the friction less what is left unmet.
rule hlMvFrictionPastTheFloatTakesExactlyWhatItAbsorbsFromOneCurrency(env e, uint256 friction) {
    require(_WaterfallAbsorb.currencyCount(e) == 1, "SCOPE: one registered currency");
    bytes32 id = _WaterfallAbsorb.currencyIdAt(e, 0);
    mathint booksBefore = _WaterfallAbsorb.hubOf(id) + _WaterfallAbsorb.vaultFeeOf(id) + _WaterfallAbsorb.escrowOf(id);

    uint256 unmet = _WaterfallAbsorb.absorbFriction(e, friction);

    mathint booksAfter = _WaterfallAbsorb.hubOf(id) + _WaterfallAbsorb.vaultFeeOf(id) + _WaterfallAbsorb.escrowOf(id);
    assert(booksBefore - booksAfter == friction - unmet,
        "the hub, vault fee book and escrow fall by exactly the friction the stages absorb");
}

// MV-RC-270: friction past the float can lower a live currency's vault fee book.
rule rcMvFrictionPastTheFloatCanLowerALiveVaultFeeBook(env e, uint256 friction) {
    require(_WaterfallAbsorb.currencyCount(e) == 1, "SCOPE: one registered currency");
    bytes32 id = _WaterfallAbsorb.currencyIdAt(e, 0);
    require(!_WaterfallAbsorb.isTerminated(id), "SCOPE: the currency is live");
    uint256 feeBefore = _WaterfallAbsorb.vaultFeeOf(id);
    mathint hubAndFee = _WaterfallAbsorb.hubOf(id) + feeBefore;
    require(_WaterfallAbsorb.escrowOf(id) + hubAndFee + _WaterfallAbsorb.rentOf(id) <= 10^17,
        "SCOPE: the currency's dollar books within 100 billion USDC");
    require(friction <= hubAndFee, "SCOPE: the hub and the vault fee book cover the friction, so no headroom is read");

    _WaterfallAbsorb.absorbFriction(e, friction);

    satisfy(_WaterfallAbsorb.vaultFeeOf(id) < feeBefore, "the friction takes from a live vault fee book");
}
