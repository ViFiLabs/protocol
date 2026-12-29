// A raise returns on the setup of the pair's USDC cover. Own file: the reach beside the cover's assert at the raise.

import "MetaVifi_currency_pair_mark_termination_custody_run.spec";
import "../setup/termination/MetaVifi_custody_raise_reach_cuts.spec";

// The PoolManager model's removal tie is off, as at the cover's own run: the pull is bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The start keeps the lane's currency zeroing for the fiat token row only, as at the cover's own run.
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// --- reachability ---

// MV-RC-314: with two closed currencies, a raise can cut what one still owes its token holders.
// NOTE: It starts where the USDC cover invariant starts at the raise, with every other pair invariant on top.
// UNSAFE: one listed venue carries the whole 1,000 USDC the first currency owes; no other dollar is booked.
rule rcMvARaiseCutsAClosedCurrencysClaimsWhereTheUsdcCoverIsChecked(env e) {
    setupMetaVifiCurrencyPairValidState(e);
    bytes32 one = ghostMvCurrencyIdOne;
    bytes32 two = ghostMvCurrencyIdTwo;
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
    require(ghostMvCurrencyTerminated[one] && ghostMvCurrencyTerminated[two], "UNSAFE: both currencies are closed");
    require(ghostMvCurrencySU256[one] == 1000000000 && ghostMvCurrencySU256[two] == 0
        && ghostMvCurrencyBU256[one] == 0 && ghostMvCurrencyBU256[two] == 0,
        "UNSAFE: the first currency owes its holders 1,000 USDC, the second nothing, and no rent is owed");
    require(ghostMvAU256 == 0 && ghostMvTU256 == 0 && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 0,
        "UNSAFE: no float, no manager fees and no USDC in the core");
    require(ghostMvAycVenuesLength == 1 && ghostMvAycVenuesElements[0] == ghostMvVenueOne
        && ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && ghostMvAycMarked256[ghostMvVenueOne] == 1000000000 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "UNSAFE: one listed venue, booked at the 1,000 USDC owed");

    _MetaVifi.realizeForLoss(e);

    satisfy(ghostMvCurrencySU256[one] < 1000000000, "the raise returns, the closed currency's claims cut");
}
