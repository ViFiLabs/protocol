// Whether a sweep after the close lowers the escrow held for the FT it parks. Own file: by topic only.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-31: a sweep after the close that parks FT worth a raw USDC unit lowers the escrow held for fiat claims.
// NOTE: The parked FT is worth a unit when a fiat claim of it at the locked rate would pay one.
rule vtMvAPostCloseSweepLowersTheEscrowOfTheFtItParks(env e, bytes32 id) {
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
