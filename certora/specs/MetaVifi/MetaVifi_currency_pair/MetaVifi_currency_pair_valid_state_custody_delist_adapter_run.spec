// Entry file for the pair's USDC cover at delistAdapter. Own file: its start holds the rounding reserve unspent.

import "MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts all but delistAdapter

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

use invariant custodySlackNonNegativeAcrossCurrencies {
    preserved delistAdapter(address venue) with (env eFunc) {
        SETUP_MV(e, eFunc);
        require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
                + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
                >= ghostMvAU256 + ghostMvTU256 + MV_REGISTRY_USDC_BOOKS() + currentContract.ayc.roundingReserve,
            "UNSAFE: the rounding reserve is unspent at the start; MV-HL-313b shows a second retirement overspend it");
    }
}
