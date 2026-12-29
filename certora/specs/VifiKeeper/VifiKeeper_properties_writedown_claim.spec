// A write-down passes on what its caller gave, and a held leg's claim what the pool paid. Own file: its own models.

import "setup/VifiKeeper_base.spec";
import "setup/VifiKeeper_solo.spec";
import "setup/VifiKeeper_properties_writedown_claim_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiKeeperModels() {
    setupVifiKeeperNeighbours();
}

// The core's currency row with its ssAMM pool key, which the core model leaves free at every read.
override function mvCurrencyCVL(bytes32 id) returns DataTypes.Currency {
    return vkCurrencyWithItsSsammKeyCVL(id);
}

// --- high_level ---

// VK-HL-69: a write-down through the keeper passes on the venue its caller named.
rule hlVkWriteDownCarriesTheVenueItWasGiven(env e, address venue, uint256 w, bytes32 evidence) {
    setupVifiKeeper(e);

    _VifiKeeper.writeDown(e, venue, w, evidence);

    address venueSent = ghostVkWriteDownVenue;

    assert(venueSent == venue, "the keeper hands the core the venue the caller named");
}

// VK-HL-70: a write-down through the keeper passes on the venue value its caller stated.
rule hlVkWriteDownCarriesTheValueItWasGiven(env e, address venue, uint256 w, bytes32 evidence) {
    setupVifiKeeper(e);

    _VifiKeeper.writeDown(e, venue, w, evidence);

    uint256 worthSent = ghostVkWriteDownWorth;

    assert(worthSent == w, "the keeper hands the core the value the caller stated");
}

// VK-HL-71: a write-down through the keeper passes on the evidence hash its caller gave.
rule hlVkWriteDownCarriesTheEvidenceItWasGiven(env e, address venue, uint256 w, bytes32 evidence) {
    setupVifiKeeper(e);

    _VifiKeeper.writeDown(e, venue, w, evidence);

    bytes32 evidenceSent = ghostVkWriteDownEvidence;

    assert(evidenceSent == evidence, "the keeper hands the core the evidence the caller gave");
}

// VK-HL-72: a held leg's claim through the keeper asks only the named currency's stable pool, once.
rule hlVkClaimEscrowAsksTheNamedCurrencysPoolOnce(env e, bytes32 id) {
    setupVifiKeeper(e);
    address ssammHook = ghostVkSsammHook[id];

    mathint claimsBefore = ghostVkHookClaims[ssammHook];
    mathint allBefore = ghostVkAllClaims;

    _VifiKeeper.claimEscrow(e, id);

    mathint claimsAfter = ghostVkHookClaims[ssammHook];
    mathint allAfter = ghostVkAllClaims;

    assert(claimsAfter == claimsBefore + 1 && allAfter == allBefore + 1,
        "the claim reaches the named currency's hook once and no other hook");
}

// VK-HL-73: a held leg's claim through the keeper returns the FT the stable pool reports paid.
rule hlVkClaimEscrowReturnsTheFtThePoolPaid(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireSsammPairsTheLegs(id);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimEscrow(e, id);

    uint256 ftPaid = ghostVkClaimPaid[ghostMvCvlCurrencyFt[id]];

    assert(ftOut == ftPaid, "a claim returns the FT leg first, whichever token the pool lists first");
}

// VK-HL-74: a held leg's claim through the keeper returns the rwaFiat the stable pool reports paid.
rule hlVkClaimEscrowReturnsTheRwaFiatThePoolPaid(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireSsammPairsTheLegs(id);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimEscrow(e, id);

    uint256 fiatPaid = ghostVkClaimPaid[ghostMvCvlCurrencyRwaFiat[id]];

    assert(fiatOut == fiatPaid, "a claim returns the rwaFiat leg second, whichever token the pool lists first");
}

// --- reachability ---

// VK-RC-15: a claim can pay unequal amounts from a stable pool listing the FT first.
rule rcVkAClaimCanPayFromAPoolThatListsTheFtFirst(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireSsammPairsTheLegs(id);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimEscrow(e, id);

    satisfy(ghostVkHookCurrency0[ghostVkSsammHook[id]] == ghostMvCvlCurrencyFt[id] && ftOut > fiatOut,
        "a claim completes at a pool whose first token is the FT");
}

// VK-RC-16: a claim can pay unequal amounts from a stable pool listing the rwaFiat first.
rule rcVkAClaimCanPayFromAPoolThatListsTheRwaFiatFirst(env e, bytes32 id) {
    setupVifiKeeper(e);
    vkRequireSsammPairsTheLegs(id);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _VifiKeeper.claimEscrow(e, id);

    satisfy(ghostVkHookCurrency0[ghostVkSsammHook[id]] == ghostMvCvlCurrencyRwaFiat[id] && ftOut > fiatOut,
        "a claim completes at a pool whose first token is the rwaFiat");
}

// VK-RC-17: a write-down through the keeper can state a venue value above zero with evidence.
rule rcVkAWriteDownCanStateAValueAboveZeroWithEvidence(env e, address venue, uint256 w, bytes32 evidence) {
    setupVifiKeeper(e);

    _VifiKeeper.writeDown(e, venue, w, evidence);

    satisfy(w > 0 && venue != 0 && evidence != to_bytes32(0), "a write-down with every argument set completes");
}
