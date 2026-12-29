// Entry file for the USDC cover at addLiquidity. Own file: its start holds the fiat the keeper sends before the call.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts all but addLiquidity

use invariant custodySlackNonNegative {
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listVenuesAreListed(e);
        requireInvariant listedVenueInList(e);
        requireInvariant unlistedVenueHasNoWatermark(e);
        requireInvariant venueListUnique(e);
        require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
                + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
                >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS()
                    + (ghostMvOneCurrencyRwaFiat == _MetaVifi.usdc() ? to_mathint(fiatAmount) : 0),
            "UNSAFE: the keeper moves the fiat leg into the core before addLiquidity (VifiKeeper.addLiquidity)");
    }
}
