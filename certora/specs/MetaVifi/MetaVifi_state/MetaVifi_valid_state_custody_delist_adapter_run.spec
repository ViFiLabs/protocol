// Entry file for the USDC cover at delistAdapter. Own file: its start holds the rounding reserve unspent.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts all but delistAdapter

use invariant custodySlackNonNegative {
    preserved delistAdapter(address venue) with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
        requireInvariant unlistedVenueHasNoWatermark(e);
        requireInvariant venueListUnique(e);
        require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
                + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
                >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS() + currentContract.ayc.roundingReserve,
            "UNSAFE: the rounding reserve is unspent at the start; MV-HL-313b shows a second retirement overspend it");
    }
}
