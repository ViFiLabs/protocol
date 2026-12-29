// What each pair mark and termination external function can return from. Own file: the reach beside the assert copy.

import "../MetaVifi_currency_pair/MetaVifi_currency_pair_valid_state.spec";
import "../setup/currency/MetaVifi_currency_pair_mark_termination_solo.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// UNSAFE: conf cuts addLiquidity from every property

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// Every preserved block's start state keeps the lane's currency zeroing for the fiat token row only.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// --- reachability ---

// MV-RC-252: with two currencies registered, each mark and termination function can complete.
// NOTE: One witness per external function the termination group runs at; every pair invariant holds at the start.
// UNSAFE: addLiquidity and registration are not checked; we lose a break in them
rule rcMvEachTerminationDoorReturnsFromTheRegisteredPairState(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !f.isView } {
    setupMetaVifiCurrencyPairValidState(e);

    f(e, args);

    satisfy(true, "the door returns from the registered pair state");
}
