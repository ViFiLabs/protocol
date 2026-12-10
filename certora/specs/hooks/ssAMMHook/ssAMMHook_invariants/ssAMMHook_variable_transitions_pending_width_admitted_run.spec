// Entry file for the pending row rule, the hook as written and the book's D line. Own file: the hook's admitted start.

import "ssAMMHook_variable_transitions_pending_width.spec";
import "../setup/ssAMMHook_admitted_start_definitions.spec";
import "../setup/ssAMMHook_rent_book_admitted_definitions.spec";

// The scene's contracts, which the hook's start refuses as its PoolManager or a leg.
definition SS_START_SCENE_CONTRACT(address a) returns bool = a == _ssAMMHook || a == _HelperCVL;

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The scene's valid-state setup, the hook's admitted start, the rent bound and the call's premises, the book's D
// line (an assumption: no code line holds it, the list leaves it open), no pending row at address 0, none at the hook.
override function setupssAMMHookValidState(env e) {
    setupssAMMHook(e);
    requiressAMMHookInvariants(e);
    requireSsAMMHookAdmittedStart();
    requireSsRentBookWithinSupply();
    requireSsAMMHookAdmittedCall(e);
    require(SS_SHARE_SUPPLY()
        <= ghostSsReserveZero128 * ghostSsWadScaleZero64 + ghostSsReserveOne128 * ghostSsWadScaleOne64,
        "UNSAFE: the share supply is at most the legs' WAD sum; no code line holds it and the list leaves it open");
    // The locked minimum sits at address 0; it never turns pending, as no caller of the core is address 0.
    require(ghostSsPendingShares256[0] == 0, "TRUSTED: no pending row at address 0, never a caller");
    require(ghostSsShares256[_ssAMMHook] == 0 && ghostSsPendingShares256[_ssAMMHook] == 0,
        "TRUSTED: the core names a Guarantor, never the hook");
}

// v4 refuses a zero swap amount before any hook; the core passes VifiKeeper's caller as owner, never address 0,
// so requestRemoveLiquidity and claimBook never reach the locked minimum row.
override function callSsPendingWidthFunction(env e, method f, calldataarg args) {
    if (f.selector == sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector) {
        address sender;
        PoolIdLibrary.PoolKey key;
        Hooks.SwapParams params;
        bytes hookData;
        require(params.amountSpecified != 0, "TRUSTED: v4's swap refuses a zero amount before any hook");
        _ssAMMHook.beforeSwap(e, sender, key, params, hookData);
    } else if (f.selector == sig:requestRemoveLiquidity(address, uint256).selector) {
        address requester;
        uint256 sharesOut;
        require(requester != 0, "TRUSTED: the core passes its caller as owner, never address 0");
        _ssAMMHook.requestRemoveLiquidity(e, requester, sharesOut);
    } else if (f.selector == sig:claimBook(address).selector) {
        address claimer;
        require(claimer != 0, "TRUSTED: the core passes its caller as owner, never address 0");
        _ssAMMHook.claimBook(e, claimer);
    } else {
        f(e, args);
    }
}

// NOTE: The rule as written, over the setup above.
use rule vtSsAPendingRowStaysWithinTheSignedPayoutWidth;
