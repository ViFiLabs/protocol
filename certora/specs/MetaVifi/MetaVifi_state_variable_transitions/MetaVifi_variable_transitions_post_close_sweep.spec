// Whether a sweep after the close lowers the escrow held for the FT it parks. Own file: a high level rule of one door.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-HL-117: a post-close sweep that parks FT worth a raw USDC unit lowers the escrow.
// NOTE: The parked FT is worth a unit when a fiat claim of it at the locked rate would pay one.
// UNSAFE: it starts from an unsettled depth formula; by reading, nothing rests on it; we lose settled ones
// UNSAFE: the failing example is a gift sent to the hook; we lose the issue's own case, shares with no owner
rule hlMvAPostCloseSweepLowersTheEscrowOfTheFtItParks(env e, bytes32 id) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(ghostMvOneCurrencyTerminated, "SCOPE: a currency terminated before the call");
    mathint parkedBefore = ghostMvOneCurrencyZF256;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint claimRate = ghostMvOneCurrencyLockedD256;

    sweepssAMM(e, id);

    bool parksAUnit = (ghostMvOneCurrencyZF256 - parkedBefore) * 1000000 >= claimRate;
    assert(claimRate > 0 && escrowBefore > 0 && parksAUnit => ghostMvOneCurrencySU256 < escrowBefore,
        "FT parked after the close takes its escrow with it");
}
