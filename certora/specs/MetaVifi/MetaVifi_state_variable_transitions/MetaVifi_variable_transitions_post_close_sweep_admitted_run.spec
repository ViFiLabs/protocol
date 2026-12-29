// Entry file for the sweep after the close over the core's start, pool and book. Own file: those premises.

import "MetaVifi_variable_transitions_post_close_sweep.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";

// The scene's setup word for word, then the core's start, the ssAMM key's order and spacing and the hook's book, each
// as the code keeps it, so a counterexample does not start from a pool no writer leaves.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMvAdmittedStart(e);
    // The one currency's ssAMM pool as registration and v4 leave it, and its book as the hook keeps it.
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    require(ghostMvOneCurrencyFt != 0
        => ghostMvOneCurrencySsammKeyCurrency0 < ghostMvOneCurrencySsammKeyCurrency1
            && ghostMvOneCurrencySsammKeyTickSpacing24 >= 1 && ghostMvOneCurrencySsammKeyTickSpacing24 <= 32767,
        "SAFE: registerCurrency's _checkHookKey refuses an unsorted ssAMM key, v4's initialize a spacing out of range");
    require(ghostSsCvlTotalShares256[ssHook] + ghostSsCvlTotalPending256[ssHook] > 0
        => ghostSsCvlReserve0128[ssHook] > 0 && ghostSsCvlReserve1128[ssHook] > 0,
        "SAFE: _getAmountIn takes both legs, _getAmountOut floors, _quote and sweep never empty a leg alone");
    require(ghostSsCvlTotalShares256[ssHook] + ghostSsCvlTotalPending256[ssHook]
        <= ghostSsCvlReserve0128[ssHook] * ghostSsCvlWadScale064[ssHook]
            + ghostSsCvlReserve1128[ssHook] * ghostSsCvlWadScale164[ssHook],
        "SAFE: ssAMMHook keeps D at or above the share supply, and ssAMMMath.d never passes the legs' WAD sum");
    require(ghostMvOneCurrencyTerminated => ghostMvOneCurrencyLockedD256 > 1000000000000000000,
        "UNSAFE: the locked rate stays above 1e18, the oracle gate's floor; no code checks the locked rate itself");
}

// NOTE: The rule as written, over the setup above.
use rule hlMvAPostCloseSweepLowersTheEscrowOfTheFtItParks;
