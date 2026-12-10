// Entry file for the liquidity backing rule over the core's start, custody, ages and books. Own file: those premises.

import "MetaVifi_high_level_vault_liquidity_backing.spec";
import "../setup/waterfall/MetaVifi_high_level_vault_liquidity_backing_admitted_definitions.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The scene's setup word for word, the core's start, the custody relation the valid state leaves open, the stand-ins'
// price age as AycLib leaves it, and the float, the purse and both marks within the USDC's supply.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMvAdmittedStart(e);
    requireMvCustodyAsUndecided();
    requireMvPriceAgeAsWritten(_AycVenueA);
    requireMvPriceAgeAsWritten(_AycVenueB);
    require(ghostMvAU256 <= max_uint128 && ghostMvTU256 <= max_uint128
        && ghostMvAycMarked256[_AycVenueA] <= max_uint128 && ghostMvAycMarked256[_AycVenueB] <= max_uint128,
        "UNSAFE: the float, the fee purse and both venues' marks fit the token's 128-bit supply");
}

// NOTE: The rule as written, over the setup above.
use rule hlMvAnUnbookedLossNeverLowersTheBackingBelowTheHeldReservation;
