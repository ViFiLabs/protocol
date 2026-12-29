// Entry file for the pair's USDC cover at addLiquidity. Own file: its start holds the fiat the keeper sends first.

import "MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts all but addLiquidity

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

use invariant custodySlackNonNegativeAcrossCurrencies {
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc) {
        SETUP_MV(e, eFunc);
        require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
                + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
                >= ghostMvAU256 + ghostMvTU256 + MV_REGISTRY_USDC_BOOKS()
                    + (ghostMvCurrencyRwaFiat[id] == _MetaVifi.usdc() ? to_mathint(fiatAmount) : 0),
            "UNSAFE: the keeper moves the fiat leg into the core before addLiquidity (VifiKeeper.addLiquidity)");
    }
}
